#!/usr/bin/env bash
# Engine-agnostic policy: after a tool call changes a sanctioned test, or
# something one depends on, tell the session to name the change and its reason
# to the operator. A PostToolUse *context* policy, never a gate: it adds
# context and asks or denies nothing, in the main agent and in subagents.
#
# What is protected is decided by hooks/lib/tests_policy.py alone, from the
# policy.json of the tree the file lives in (a lane worktree has its own).
#
# Fires for:
#   - Edit, Write, MultiEdit and NotebookEdit on a protected path;
#   - Bash and PowerShell commands that write one, found with the shell parser
#     guard-destructive.py provides: rm, git rm, mv, git mv, cp (its target),
#     tee, git checkout [<ref>] -- <path>, git restore, sed -i, perl -i,
#     truncate, ln -sf, patch, git apply, a redirection, and PowerShell's
#     Remove-Item family;
#   - `git reset --hard`, `git stash` and `git stash pop|apply`, which name no
#     file: they warn when `git status` (after a stash, also the new stash
#     entry; after `reset --hard <ref>`, also `git diff ORIG_HEAD HEAD`) lists
#     a protected path. A change `reset --hard` discarded from the working
#     tree cannot be seen.
# An operand stands for what it names: a folder, a git pathspec (`:(glob)…`) or
# a wildcard is expanded to the tracked files under it (`git ls-files
# --with-tree=HEAD`, so a path already moved away is still found), and `cd` and
# `git -C` change where later operands are read from.
# An unparseable policy.json makes every editor-tool call warn that protected
# paths are unknown.
#
# Input  (stdin JSON): {"project_dir": "...", "tool_name": "...",
#   "files": ["..."], "command": "...", "cwd": "..."}
# Output (STDOUT): a JSON object carrying hookSpecificOutput.additionalContext,
#   or nothing. Always exit 0; a failure is reported on stderr.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"
enabled="$(python3 "$lib/config.py" "$repo/.agents/config.json" hooks.protected_warn.enabled=true)"
[[ "$enabled" == "no" ]] && exit 0

payload="$(cat)"
warning="$(python3 -c "$(cat <<'PY'
import importlib.util
import json
import os
import re
import subprocess
import sys

lib = sys.argv[1]


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(lib, file))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tests_policy = load("tests_policy", "tests_policy.py")
payload = json.loads(sys.stdin.read() or "{}")
tool = payload.get("tool_name") or ""
cwd = payload.get("cwd") or payload.get("project_dir") or os.getcwd()
UNREADABLE = "policy.json is unreadable; protected paths unknown"
EDITORS = ("Edit", "Write", "MultiEdit", "NotebookEdit")


def absolute(name, base=None):
    return os.path.normpath(os.path.join(base or cwd, os.path.expanduser(name)))


def verdict(path):
    """(protected, unreadable) for one path, by tests_policy's own check."""
    result = tests_policy.check(path)
    return bool(result.get("protected")), "unreadable" in result


def sentence(paths):
    names = ", ".join(dict.fromkeys(paths))
    return (f"{names} is a sanctioned test or something one depends on. "
            "Tell the operator what you changed and why.")


# --- editor tools ---
if tool in EDITORS:
    hits, unreadable = [], False
    for name in payload.get("files") or []:
        protected, broken = verdict(absolute(name))
        unreadable = unreadable or broken
        if protected:
            hits.append(name)
    if unreadable:
        print(UNREADABLE)
    elif hits:
        print(sentence(hits))
    sys.exit(0)

if tool not in ("Bash", "PowerShell"):
    sys.exit(0)

# --- shell commands ---
destructive = load("guard_destructive", "guard-destructive.py")
command = payload.get("command") or ""
POWERSHELL = {
    "remove-item", "ri", "del", "erase", "rd", "rmdir", "move-item", "mi", "move", "copy-item",
    "copy", "set-content", "sc", "add-content", "ac", "clear-content", "out-file",
    "rename-item", "rni", "ren", "new-item", "ni",
}
SED_INPLACE = re.compile(r"^(?:--in-place\b.*|-[nEersuzb]*i.*)$")
PERL_INPLACE = re.compile(r"^-[nplaswWtTuUcCSX]*i.*$")
WRITES_ALL = {"rm", "tee", "truncate", "patch"}


def operands(args):
    """Words that are not options; everything after `--` counts."""
    out, rest = [], False
    for word in args:
        if rest:
            out.append(word)
        elif word == "--":
            rest = True
        elif not word.startswith("-"):
            out.append(word)
    return out


def patched_files(args):
    """Paths a patch file names, for `git apply <patch>`."""
    paths = []
    for name in operands(args):
        try:
            with open(absolute(name), encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    match = re.match(r"^(?:\+\+\+|---) (?:[ab]/)?(\S+)", line)
                    if match and match.group(1) != "/dev/null":
                        paths.append(match.group(1))
        except OSError:
            continue
    return paths


def git_status_paths(top):
    out = subprocess.run(["git", "-C", top, "--no-optional-locks", "status", "--porcelain", "-z"],
                         capture_output=True, text=True, timeout=20)
    names = []
    entries = out.stdout.split("\0")
    index = 0
    while index < len(entries):
        entry = entries[index]
        if len(entry) > 3:
            names.append(entry[3:])
            if entry[0] in "RC":          # a rename's origin is the next field
                index += 1
                if index < len(entries) and entries[index]:
                    names.append(entries[index])
        index += 1
    return names


def stash_paths(top):
    out = subprocess.run(["git", "-C", top, "stash", "show", "--name-only", "stash@{0}"],
                         capture_output=True, text=True, timeout=20)
    return out.stdout.split("\n") if out.returncode == 0 else []


WILDCARD = re.compile(r"[*?\[]")
POLICY_REL = tests_policy.POLICY.replace(os.sep, "/")
policies = {}


def judge(top, rel):
    """Whether `rel` in the tree `top` is protected, by tests_policy's reader;
    a tree's policy is read once per call."""
    if top not in policies:
        try:
            policies[top] = tests_policy.load(top)
        except tests_policy.Unreadable:
            policies[top] = None
    policy = policies[top]
    if policy is None:
        return False
    if rel == POLICY_REL:
        try:
            return tests_policy.policy_change(top)
        except tests_policy.Unreadable:
            return False
    return policy.is_protected(rel)


def tracked(base, top, pathspec):
    """Files of `top` the index or HEAD's tree holds under a pathspec read from `base`: a
    folder, a git pathspec, or one that is already gone from the disk."""
    out = subprocess.run(["git", "-C", base, "ls-files", "-z", "--full-name", "--with-tree=HEAD", "--", pathspec],
                         capture_output=True, text=True, timeout=20)
    return [name for name in out.stdout.split("\0") if name] if out.returncode == 0 else []


def hits_of(name, base):
    """The protected files an operand stands for: itself, the tracked files under a folder or
    pathspec, and for a wildcard the tracked files its glob matches."""
    if name.startswith(":"):                      # git's own pathspec magic
        top = tests_policy.tree_of(base)
        return [f for f in tracked(base, top, name) if judge(top, f)] if top else []
    path = absolute(name, base)
    found = []
    if verdict(path)[0]:
        found.append(name)
    top = tests_policy.tree_of(path)
    if not top:
        return found
    rel = os.path.relpath(os.path.realpath(path), os.path.realpath(top)).replace(os.sep, "/")
    if WILDCARD.search(name):
        prefix = rel.split("*")[0].split("?")[0].split("[")[0]
        folder = prefix.rsplit("/", 1)[0] if "/" in prefix else "."
        pattern = tests_policy.glob_regex(rel)
        files = [f for f in tracked(top, top, folder) if pattern.match(f)]
    else:
        files = tracked(base, top, name)
    return found + [f for f in files if judge(top, f)]


def written(words, targets, base):
    """(operands a command writes, special) for one command run from `base`."""
    names = list(targets)
    run = destructive.lead(words)
    special = None
    if not run:
        return names, special, base
    program = destructive.base(run[0]).lower()
    args = run[1:]
    if program in ("cd", "pushd"):
        return names, special, absolute(operands(args)[0], base) if operands(args) else base
    if program == "git":
        # `git -C <dir>` moves where the operands are read from.
        index = 1
        while index < len(run) and run[index].startswith("-"):
            if run[index] == "-C" and index + 1 < len(run):
                base = absolute(run[index + 1], base)
            index += 2 if run[index] in destructive.GIT_VALUED else 1
        verb, rest = destructive.git_verb(run)
        if verb in ("rm", "mv", "restore"):
            names += operands(rest)
        elif verb == "checkout":
            # `git checkout <ref> -- <path>`, or `git checkout <ref> <path>`: a ref
            # named as a path matches no file, so every operand is judged.
            names += rest[rest.index("--") + 1:] if "--" in rest else operands(rest)
        elif verb == "apply":
            names += patched_files(rest)
        elif verb == "reset" and "--hard" in rest:
            special = "reset" if operands(rest) else "reset-head"
        elif verb == "stash" and (not rest or rest[0].startswith("-") or rest[0] in ("push", "save", "pop", "apply")):
            special = "status" if rest and rest[0] in ("pop", "apply") else "stash-entry"
    elif program in WRITES_ALL or program in POWERSHELL:
        names += operands(args)
    elif program == "mv":
        names += operands(args)
    elif program == "cp":
        names += operands(args)[-1:]
    elif program == "ln" and any(a.startswith("-") and "f" in a for a in args):
        names += operands(args)[-1:]
    elif program == "sed" and any(SED_INPLACE.match(a) for a in args if a.startswith("-")):
        names += operands(args)
    elif program == "perl" and any(PERL_INPLACE.match(a) for a in args if a.startswith("-")):
        names += operands(args)
    return names, special, base


def reverted_paths(top):
    """What `git reset` moved HEAD across, from ORIG_HEAD."""
    out = subprocess.run(["git", "-C", top, "diff", "--name-only", "-z", "ORIG_HEAD", "HEAD"],
                         capture_output=True, text=True, timeout=20)
    return [name for name in out.stdout.split("\0") if name] if out.returncode == 0 else []


hits, specials = [], set()
base = cwd
for item in destructive.normalize(command):
    names, special, base = written(item.words, item.targets, base)
    if special:
        specials.add((special, base))
    for name in names:
        hits += hits_of(name, base)

for special, where in specials:
    top = tests_policy.tree_of(where)
    if not top:
        continue
    changed = git_status_paths(top)
    if special == "reset":
        changed += reverted_paths(top)
    elif special == "stash-entry":
        changed += stash_paths(top)
    hits += [name for name in changed if judge(top, name)]

if hits:
    print(sentence(hits))
PY
)" "$lib" <<<"$payload")" || { echo "protected-warn.sh: could not judge this call; nothing warned" >&2; exit 0; }
[[ -n "$warning" ]] || exit 0
printf '%s' "$warning" | python3 "$lib/emit-context.py" PostToolUse
exit 0
