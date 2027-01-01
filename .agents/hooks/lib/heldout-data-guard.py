#!/usr/bin/env python3
"""Decide whether a tool call reads held-out test data or the local vault.

Usage: heldout-data-guard.py <repo>    # normalized payload on stdin

Blocks Read, Grep, Glob, and shell calls (Bash, Monitor, PowerShell) that target
`/var/colloid-vault`, `/private/var/colloid-vault`, invoke `colloid-vault` in
command/wrapper position, or touch any path declared under `tests.heldout_paths`
in `.agents/policy.json` (in either the main checkout or the active worktree).
Exit 2 with the reason on stderr denies; exit 0 allows. Guarded files are never opened.

Misses: symlinks or `/var` ancestor searches targeting `/var/colloid-vault` in
an unconfigured repo fast-exit before Python — kernel `EACCES` on
`root:_colloidvault 0750` is the hard wall. Dynamic paths or inline interpreter
code not naming a path also bypass this nudge.
"""

import importlib.util
import json
import os
import re
import sys
from typing import Any, NamedTuple

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import config  # noqa: E402

DEFAULT_ROOTS = ("/var/colloid-vault", "/private/var/colloid-vault")
_WRAPPERS = {"sudo", "env", "command", "exec", "nohup", "time", "nice"}
_WRAPPER_VALUE_FLAGS = {"-u", "-g", "-C", "-h", "-p", "-r", "-t", "-U", "-n"}
_SHELL_INTERPRETERS = {"bash", "sh", "zsh", "dash", "ksh"}
_COMMON_SEARCH_VALUE_FLAGS = {
    "-e", "--regexp", "-f", "--file", "-A", "-B", "-C", "--context",
    "-m", "--max-count", "-d", "--directories", "--devices", "--include",
    "--exclude", "--exclude-dir", "--label", "--color", "--colour",
    "--glob", "--iglob", "--type", "--type-not", "--type-add", "--type-clear",
    "--threads", "--max-depth", "--colors", "--sort", "--sortr", "--encoding",
    "--max-columns", "--max-filesize", "--engine", "--pre", "--pre-glob", "--replace",
}
_RG_ONLY_VALUE_FLAGS = {"-r", "-E", "-T", "-g", "-t", "-j", "-M"}
_GLOB_META = re.compile(r"[*?\[\]{]")


class GuardCtx(NamedTuple):
    repo: str
    tree: str
    base: str
    all_roots: list[str]
    configured_roots: list[str]
    paths: Any


def _load_paths():
    spec = importlib.util.spec_from_file_location("proxy_file_guard", os.path.join(HERE, "proxy-file-guard.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _expand_in(value, base, paths):
    text = paths.expand(value)
    return text if os.path.isabs(text) else os.path.normpath(os.path.join(base, text))


def _tree_of(base, fallback):
    """Find the active git checkout/worktree root containing `base` without spawning git."""
    cur = os.path.abspath(base)
    while cur and cur != os.path.dirname(cur):
        if os.path.exists(os.path.join(cur, ".git")) or os.path.isfile(os.path.join(cur, ".agents", "policy.json")):
            return cur
        cur = os.path.dirname(cur)
    return fallback


def _too_broad_set(repo, tree):
    home = os.path.expanduser("~").rstrip("/")
    base = {"/", "/var", "/private/var", "/Users", "/tmp", "/private/tmp", os.path.normpath(repo), os.path.normpath(tree)}
    if home:
        base.add(home)
    return base | {os.path.realpath(p) for p in base}


def load_configured_roots(repo, tree, paths):
    """Read and validate `tests.heldout_paths` from repo and active worktree policy.json."""
    too_broad = _too_broad_set(repo, tree)
    policy_dirs = [os.path.normpath(repo)]
    tree_norm = os.path.normpath(tree)
    if tree_norm != policy_dirs[0]:
        policy_dirs.append(tree_norm)
    roots = []
    for pdir in policy_dirs:
        raw = config.read(config.read_json(os.path.join(pdir, ".agents", "policy.json")), "tests.heldout_paths", None)
        if raw is None:
            continue
        if not isinstance(raw, list) or not all(isinstance(x, str) and x.strip() for x in raw):
            print("heldout-data-guard: tests.heldout_paths must be a list of non-empty strings; ignoring it", file=sys.stderr)
            continue
        for entry in raw:
            stripped = entry.strip()
            exp_bases = [pdir] if os.path.isabs(paths.expand(stripped)) else policy_dirs
            for eb in exp_bases:
                norm = _expand_in(stripped, eb, paths)
                if norm in too_broad or os.path.realpath(norm) in too_broad:
                    print(f"heldout-data-guard: tests.heldout_paths entry {entry!r} is too broad; ignoring it", file=sys.stderr)
                    continue
                if norm not in roots:
                    roots.append(norm)
    return roots


def _is_under(path, roots):
    cands = {path, os.path.realpath(path)}
    for root in roots:
        for r in (root, os.path.realpath(root)):
            if any(p == r or p.startswith(r + "/") for p in cands):
                return True
    return False


def _is_ancestor_of(path, ctx):
    if not ctx.configured_roots:
        return False
    home = os.path.expanduser("~").rstrip("/")
    boundaries = {os.path.normpath(ctx.repo), os.path.realpath(ctx.repo), os.path.normpath(ctx.tree), os.path.realpath(ctx.tree)}
    if home:
        boundaries |= {home, os.path.realpath(home)}
    for cand in {path, os.path.realpath(path)}:
        if cand in boundaries or not any(cand.startswith(b + "/") for b in boundaries):
            continue
        for root in ctx.configured_roots:
            if any(t.startswith(cand + "/") for t in (root, os.path.realpath(root))):
                return True
    return False


def _glob_prefix(pattern):
    m = _GLOB_META.search(pattern)
    return (pattern[:m.start()] if m else pattern).rstrip("/")


def _invokes_vault_cli(segment):
    """True when `colloid-vault` appears in command or wrapper position."""
    i = 0
    while i < len(segment):
        word = segment[i]
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", word):
            i += 1
            continue
        base = os.path.basename(word)
        if base == "colloid-vault":
            return True
        if base in _WRAPPERS:
            i += 1
            while i < len(segment) and segment[i].startswith("-"):
                i += 2 if segment[i] in _WRAPPER_VALUE_FLAGS else 1
            continue
        if base in _SHELL_INTERPRETERS:
            i += 1
            while i < len(segment) and segment[i].startswith("-"):
                if segment[i] == "-c":
                    return False
                i += 1
            return i < len(segment) and os.path.basename(segment[i]) == "colloid-vault"
        return False
    return False


def _parse_search_args(segment, cmd):
    """Return (file_flag_args, path_position_args) for a search tool segment."""
    value_flags = _COMMON_SEARCH_VALUE_FLAGS | (_RG_ONLY_VALUE_FLAGS if cmd == "rg" else set())
    i = 0
    while i < len(segment) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", segment[i]):
        i += 1
    i += 1
    no_positional_pattern = False
    file_args, positional = [], []
    after_dash = False
    while i < len(segment):
        word = segment[i]
        if not after_dash and word == "--":
            after_dash = True
            i += 1
            continue
        if not after_dash and word.startswith("-") and word != "-":
            if word in ("-f", "--file") and i + 1 < len(segment):
                no_positional_pattern = True
                file_args.append(segment[i + 1])
                i += 2
                continue
            if word.startswith("--file="):
                no_positional_pattern = True
                file_args.append(word.split("=", 1)[1])
                i += 1
                continue
            if word.startswith("-f") and len(word) > 2:
                no_positional_pattern = True
                file_args.append(word[2:])
                i += 1
                continue
            if word in ("-e", "--regexp", "--files") or word.startswith(("--regexp=", "-e")):
                no_positional_pattern = True
            i += 2 if word in value_flags else 1
            continue
        positional.append(word)
        i += 1
    return file_args, (positional if no_positional_pattern else positional[1:])


def _command_touches_vault(command, ctx):
    for segment in ctx.paths.words_of(command):
        if _invokes_vault_cli(segment):
            return True
        cmd = ctx.paths.search_tool(segment)
        if cmd in ctx.paths.SEARCH_TOOLS:
            file_args, path_args = _parse_search_args(segment, cmd)
            if any(_is_under(_expand_in(a, ctx.base, ctx.paths), ctx.all_roots) for a in file_args):
                return True
            for arg in (path_args or ["."]):
                expanded = _expand_in(arg, ctx.base, ctx.paths)
                if _is_under(expanded, ctx.all_roots) or _is_ancestor_of(expanded, ctx):
                    return True
            continue
        for word in segment:
            for cand in ctx.paths.candidates(word):
                if cand and not cand.startswith("-") and _is_under(_expand_in(cand, ctx.base, ctx.paths), ctx.all_roots):
                    return True
    return False


def touches_heldout(payload, ctx):
    tool = payload.get("tool_name") or ""
    file_path = payload.get("file_path")
    if isinstance(file_path, str) and file_path and _is_under(_expand_in(file_path, ctx.base, ctx.paths), ctx.all_roots):
        return True

    raw_path = payload.get("path")
    path_expanded = _expand_in(raw_path, ctx.base, ctx.paths) if isinstance(raw_path, str) and raw_path else ""
    if not path_expanded and tool in ("Grep", "Glob"):
        path_expanded = _expand_in(".", ctx.base, ctx.paths)
    if path_expanded and (_is_under(path_expanded, ctx.all_roots) or (
        (tool == "Glob" or payload.get("output_mode") == "content") and _is_ancestor_of(path_expanded, ctx)
    )):
        return True

    if tool == "Glob":
        pattern = payload.get("pattern")
        prefix = _glob_prefix(pattern) if isinstance(pattern, str) and pattern else ""
        if prefix and _is_under(_expand_in(prefix, path_expanded or ctx.base, ctx.paths), ctx.all_roots):
            return True

    command = payload.get("command")
    if isinstance(command, str) and command:
        return _command_touches_vault(command, ctx)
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
    paths = _load_paths()
    cwd = payload.get("cwd")
    base = cwd if isinstance(cwd, str) and cwd else repo
    tree = _tree_of(base, repo)
    configured = load_configured_roots(repo, tree, paths)
    ctx = GuardCtx(repo, tree, base, list(DEFAULT_ROOTS) + configured, configured, paths)
    if not touches_heldout(payload, ctx):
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
