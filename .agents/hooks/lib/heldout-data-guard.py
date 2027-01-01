#!/usr/bin/env python3
"""Decide whether a tool call reads held-out test data or the local vault.

Usage: heldout-data-guard.py <repo>    # normalized payload on stdin

Blocks Read, Grep, and shell calls (Bash, Monitor, PowerShell) that target
`/var/colloid-vault`, `/private/var/colloid-vault`, invoke `colloid-vault`,
or touch any path declared under `tests.heldout_paths` in `.agents/policy.json`.
Exit 2 with the reason on stderr denies; exit 0 allows. Guarded files are never opened.

Misses: symlinks or `/var` ancestor searches targeting `/var/colloid-vault` in
an unconfigured repo fast-exit before Python — kernel `EACCES` on
`root:_colloidvault 0750` is the hard wall. Dynamic paths, interpreters, and
wrapped CLI calls also bypass this nudge (and `colloid-vault` requires sudo).
"""

import importlib.util
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import config  # noqa: E402

DEFAULT_ROOTS = ("/var/colloid-vault", "/private/var/colloid-vault")
SEARCH_VALUE_FLAGS = {
    "-e", "--regexp", "-f", "--file", "-g", "--glob", "-t", "--type",
    "-T", "--type-not", "-A", "-B", "-C", "-m", "--max-count", "--include", "--exclude",
}


def load_paths():
    spec = importlib.util.spec_from_file_location("proxy_file_guard", os.path.join(HERE, "proxy-file-guard.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def expand_in(value, base, paths):
    text = paths.expand(value)
    return text if os.path.isabs(text) else os.path.normpath(os.path.join(base, text))


def load_configured_roots(repo, paths):
    raw = config.read(config.read_json(os.path.join(repo, ".agents", "policy.json")), "tests.heldout_paths", None)
    if raw is None:
        return []
    if not isinstance(raw, list) or not all(isinstance(x, str) and x.strip() for x in raw):
        print("heldout-data-guard: tests.heldout_paths must be a list of non-empty strings; ignoring it", file=sys.stderr)
        return []
    repo_norm = os.path.normpath(repo)
    return [expand_in(entry.strip(), repo_norm, paths) for entry in raw]


def is_under(path, roots):
    cands = {path, os.path.realpath(path)}
    for root in roots:
        for r in (root, os.path.realpath(root)):
            if any(p == r or p.startswith(r + "/") for p in cands):
                return True
    return False


def is_ancestor_of(path, configured_roots, repo):
    if not configured_roots:
        return False
    home = os.path.expanduser("~").rstrip("/")
    repo_norm = os.path.normpath(repo)
    boundaries = {repo_norm, os.path.realpath(repo_norm)}
    if home:
        boundaries |= {home, os.path.realpath(home)}
    for cand in {path, os.path.realpath(path)}:
        if cand in boundaries or not any(cand.startswith(b + "/") for b in boundaries):
            continue
        for root in configured_roots:
            if any(t.startswith(cand + "/") for t in (root, os.path.realpath(root))):
                return True
    return False


def search_path_args(segment):
    i = 0
    while i < len(segment) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", segment[i]):
        i += 1
    i += 1  # skip search tool itself
    has_pattern_flag = False
    positional = []
    after_dash = False
    while i < len(segment):
        word = segment[i]
        if not after_dash and word == "--":
            after_dash = True
            i += 1
            continue
        if not after_dash and word.startswith("-"):
            if word in ("-e", "--regexp", "-f", "--file") or word.startswith(("--regexp=", "--file=")):
                has_pattern_flag = True
            i += 2 if word in SEARCH_VALUE_FLAGS else 1
            continue
        positional.append(word)
        i += 1
    return positional if has_pattern_flag else positional[1:]


def command_touches_vault(command, base, all_roots, configured_roots, repo, paths):
    for segment in paths.words_of(command):
        cmd = paths.search_tool(segment)
        if cmd == "colloid-vault":
            return True
        if cmd in paths.SEARCH_TOOLS:
            for arg in search_path_args(segment):
                expanded = expand_in(arg, base, paths)
                if is_under(expanded, all_roots) or is_ancestor_of(expanded, configured_roots, repo):
                    return True
            continue
        for word in segment:
            for cand in paths.candidates(word):
                if cand and not cand.startswith("-") and is_under(expand_in(cand, base, paths), all_roots):
                    return True
    return False


def touches_heldout(payload, repo, configured_roots, paths):
    all_roots = list(DEFAULT_ROOTS) + configured_roots
    cwd = payload.get("cwd")
    base = cwd if isinstance(cwd, str) and cwd else repo

    file_path = payload.get("file_path")
    if isinstance(file_path, str) and file_path and is_under(expand_in(file_path, base, paths), all_roots):
        return True

    path = payload.get("path")
    path_expanded = expand_in(path, base, paths) if isinstance(path, str) and path else ""
    if path_expanded and (is_under(path_expanded, all_roots) or (
        payload.get("output_mode") == "content" and is_ancestor_of(path_expanded, configured_roots, repo)
    )):
        return True

    command = payload.get("command")
    if isinstance(command, str) and command:
        return command_touches_vault(command, base, all_roots, configured_roots, repo, paths)
    return False


def main():
    if len(sys.argv) != 2:
        raise SystemExit("heldout-data-guard.py: usage: heldout-data-guard.py <repo>")
    repo = sys.argv[1]
    settings = config.load(os.path.join(repo, ".agents", "config.json"))
    if not config.read(settings, "hooks.heldout_data_guard.enabled", True):
        return 0
    try:
        payload = json.loads(sys.stdin.read() or "{}")
    except ValueError:
        print("heldout-data-guard: the payload is not JSON; the guard allows this call", file=sys.stderr)
        return 0
    if not isinstance(payload, dict):
        return 0
    paths = load_paths()
    if not touches_heldout(payload, repo, load_configured_roots(repo, paths), paths):
        return 0
    print(
        "heldout-data-guard: this call targets model-unreadable held-out test data or the operator vault "
        "(/var/colloid-vault or tests.heldout_paths). Do not read held-out fixtures or invoke colloid-vault; "
        "run visible tests normally and let the operator execute held-out tests with HELDOUT_TEST_DATA_DIR.",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
