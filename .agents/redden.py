#!/usr/bin/env python3
"""Reddening check: does each test the diff adds or changes fail without the
change it was written for?

Run by the lead in the code-review step. It works in a scratch copy of HEAD's
committed tree, so the checkout is never touched. Each added or modified test
file runs as committed; then every other file the diff modified or deleted goes
back to <base> (`support` and `depends_on` matches stay, files the diff added
stay) and the tests that passed run again.

One line per test file:
  no run template <path>
  fails before revert <path>: <first error line>
  reddened <path>
  still passes <path>                  an added file: it does not fail without
                                       the change it was written for
  still passes (changed file) <path>   for the lead to judge: a refactor's test
                                       edit passes legitimately
  inconclusive <path>: <first error line>
  no test files changed

Exit 2 when `tests.files` is not configured or policy.json is unreadable.

Known gap: the unit is the file. A changed file with one rewritten case that
reddens hides a vacuous new case beside it. Read the diff of every file that
prints `reddened`.

Every setting comes from hooks/lib/tests_policy.py, read from HEAD's policy.json.
"""

import argparse
import importlib.util
import os
import pathlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("tests_policy", HERE / "hooks" / "lib" / "tests_policy.py")
assert _spec and _spec.loader, "cannot load tests_policy.py"
tp = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tp)

# git invoked by a hook or `git rebase -x` exports GIT_DIR and friends; they
# would redirect every git call below to that repository.
for _name in [n for n in os.environ if n.startswith("GIT_")]:
    del os.environ[_name]

INCONCLUSIVE_CODES = (126, 127)
INCONCLUSIVE_TEXT = re.compile(r"ImportError|ModuleNotFoundError|SyntaxError")
DEPENDENCY_FOLDERS = ("node_modules", ".venv")


def git(tree, *args, input_bytes=None, check=True):
    done = subprocess.run(
        ["git", "--literal-pathspecs", "-C", tree, *args],
        input=input_bytes, capture_output=True, timeout=300,
    )
    if check and done.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)}: {done.stderr.decode(errors='replace').strip()}")
    return done


def changed_files(tree, base):
    """{path: status} between <base> and HEAD, renames split into delete + add."""
    out = git(tree, "diff", "--name-status", "--no-renames", "-z", base, "HEAD").stdout
    parts = out.decode(errors="surrogateescape").split("\0")
    changes = {}
    for i in range(0, len(parts) - 1, 2):
        changes[parts[i + 1]] = parts[i][0]
    return changes


def main_checkout(tree):
    """The primary checkout: the lane worktrees keep no dependency folders."""
    common = git(tree, "rev-parse", "--path-format=absolute", "--git-common-dir").stdout.decode().strip()
    return os.path.dirname(common) if os.path.basename(common) == ".git" else tree


def link_dependencies(tree, copy):
    """Symlink the ignored dependency folders of the main checkout into the copy."""
    source = main_checkout(tree)
    listing = git(source, "ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z").stdout
    for entry in listing.decode(errors="surrogateescape").split("\0"):
        rel = entry.rstrip("/")
        if not rel or os.path.basename(rel) not in DEPENDENCY_FOLDERS:
            continue
        target = os.path.join(copy, rel)
        if os.path.lexists(target):
            continue
        os.makedirs(os.path.dirname(target), exist_ok=True)
        os.symlink(os.path.join(source, rel), target)


def make_copy(tree, scratch):
    """HEAD's committed tree in <scratch>, read by `read-tree` as suite.sh does."""
    head = git(tree, "rev-parse", "HEAD^{commit}").stdout.decode().strip()
    copy = os.path.join(scratch, "tree")
    git(tree, "clone", "-q", "--shared", "--no-checkout", tree, copy)
    git(copy, "read-tree", "-u", "--reset", head)
    git(copy, "remote", "remove", "origin")
    link_dependencies(tree, copy)
    return copy


def matching_line(text, pattern):
    """The first output line the pattern matches in, or None. The pattern is
    searched in each line, so `^` anchors to a line's start and no match spans
    lines."""
    if pattern is None:
        return None
    return next((line.strip() for line in text.splitlines() if pattern.search(line)), None)


def first_error_line(text, code, pattern):
    """The line to print for a run that did not pass: the one the entry's own
    pattern matched, else the most telling error line."""
    own = matching_line(text, pattern)
    if own is not None:
        return own
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    for line in lines:
        if INCONCLUSIVE_TEXT.search(line):
            return line
    for line in lines:
        if re.search(r"error|fail|not found|denied|assert", line, re.I):
            return line
    return lines[-1] if lines else f"exit {code}"


def test_environment(copy, home):
    """The environment tests run in: check-env.sh's, when the tree has one (a
    temporary home holding only a git identity, no token), else the caller's.
    Bytecode is never written, so a run cannot serve a stale module to the next."""
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    script = os.path.join(copy, ".agents", "check-env.sh")
    if os.path.isfile(script):
        done = subprocess.run(["bash", script, "print", home], capture_output=True, text=True, timeout=120)
        if done.returncode != 0:
            raise RuntimeError(f"check-env.sh print failed: {done.stderr.strip()}")
        for line in done.stdout.splitlines():
            if line.startswith("unset "):
                env.pop(line[len("unset "):].strip(), None)
            elif "=" in line:
                name, value = line.split("=", 1)
                env[name] = value
    return env


def run_test(copy, template, path, timeout, env):
    """(exit code, output) of one test run in the copy; code None on a timeout."""
    # The path is substituted after splitting, so a space in it stays one word.
    argv = [part.replace("\0", path) for part in shlex.split(template.replace("{path}", "\0"))]
    try:
        done = subprocess.run(argv, cwd=copy, capture_output=True, timeout=timeout, env=env)
    except subprocess.TimeoutExpired:
        return None, f"timed out after {timeout}s"
    except OSError as error:
        return 127, str(error)
    return done.returncode, (done.stdout + done.stderr).decode(errors="replace")


def inconclusive(code, text, entry):
    """A run that could not judge: a timeout, a shell that found no command, a
    failing Python run whose output names an import or syntax error, or a
    failing run with a line the entry's own `inconclusive` pattern matches.
    Error text in a passing run proves nothing, and error text from another
    language counts only through the entry's pattern."""
    if code is None or code in INCONCLUSIVE_CODES:
        return True
    if code == 0:
        return False
    is_python = any(os.path.basename(word).startswith("python") for word in shlex.split(entry.command))
    return (is_python and bool(INCONCLUSIVE_TEXT.search(text))) or matching_line(text, entry.inconclusive) is not None


def restore_base(copy, base, paths):
    if paths:
        payload = ("\0".join(paths) + "\0").encode(errors="surrogateescape")
        git(copy, "checkout", base, "--pathspec-from-file=-", "--pathspec-file-nul", input_bytes=payload)


def check(tree, base, timeout):
    try:
        policy = tp.head_policy(tree)
    except tp.Unreadable as error:
        print(f"{error}; protected paths unknown", file=sys.stderr)
        return 2
    if not policy.configured or not policy.files_configured:
        print("tests.files is not configured in .agents/policy.json", file=sys.stderr)
        return 2
    base = git(tree, "rev-parse", "--verify", f"{base}^{{commit}}").stdout.decode().strip()
    changes = changed_files(tree, base)
    tests = sorted(p for p, s in changes.items() if s in ("A", "M") and policy.is_test_file(p))
    if not tests:
        print("no test files changed")
        return 0

    results = {}
    pending = []
    scratch = tempfile.mkdtemp(prefix="redden.")
    try:
        copy = make_copy(tree, scratch)
        env = test_environment(copy, os.path.join(scratch, "home"))
        for path in tests:
            entry = policy.run_entry(path)
            if entry is None:
                results[path] = f"no run template {path}"
                continue
            code, text = run_test(copy, entry.command, path, timeout, env)
            if inconclusive(code, text, entry):
                results[path] = f"inconclusive {path}: {first_error_line(text, code, entry.inconclusive)}"
            elif code != 0:
                results[path] = f"fails before revert {path}: {first_error_line(text, code, entry.inconclusive)}"
            else:
                pending.append((path, entry))

        revert = sorted(
            p for p, s in changes.items()
            if s in ("M", "D")
            and p != tp.POLICY.replace(os.sep, "/")
            and not policy.is_test_file(p)
            and not policy.is_support(p)
            and not policy.is_dependency(p)
        )
        restore_base(copy, base, revert)
        # Whatever the first runs left (caches, build output) must not serve
        # the second; the linked dependency folders stay.
        git(copy, "clean", "-fdxq", "-e", "node_modules", "-e", ".venv")

        for path, entry in pending:
            code, text = run_test(copy, entry.command, path, timeout, env)
            if inconclusive(code, text, entry):
                results[path] = f"inconclusive {path}: {first_error_line(text, code, entry.inconclusive)}"
            elif code != 0:
                results[path] = f"reddened {path}"
            elif changes[path] == "A":
                results[path] = f"still passes {path}"
            else:
                results[path] = f"still passes (changed file) {path}"
    finally:
        shutil.rmtree(scratch, ignore_errors=True)

    for path in tests:
        print(results[path])
    return 0


def main(argv):
    parser = argparse.ArgumentParser(
        prog="redden.py",
        description=(__doc__ or "").split("Every setting comes from")[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("base", help="the commit the diff <base>..HEAD starts from")
    parser.add_argument("--timeout", type=int, default=300, metavar="SECONDS",
                        help="per-test run limit; a test over it prints inconclusive (default 300)")
    args = parser.parse_args(argv[1:])
    tree = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    if tree.returncode != 0:
        print("redden.py must run inside a git repository", file=sys.stderr)
        return 2
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    signal.signal(signal.SIGHUP, lambda *_: sys.exit(129))
    try:
        return check(tree.stdout.strip(), args.base, args.timeout)
    except RuntimeError as error:
        print(f"redden.py: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
