#!/usr/bin/env python3
"""Decide whether a tool call reads an audit's keys file, `seo-audit/.env`.

Usage: audit-keys-guard.py <repo>    # normalized payload on stdin

An audit keeps the operator's service keys in `seo-audit/.env` inside the
product repository (decision `audit-keys-per-product`); the audit's `collect.py`
reads the file itself and passes the keys only to the processes it starts. So a
Read or Grep of the file, a content-mode Grep over its `seo-audit/` folder, and a
shell call (Bash, Monitor, PowerShell) with a word naming the file, or a search
tool run over that folder, are denied: a key never lands in a transcript. Exit 2
with the reason on stderr denies; exit 0 allows. The file is never opened.

Paths are read the way the proxy-file guard reads them (its `expand`,
`words_of`, `candidates` and `search_tool`, loaded from `proxy-file-guard.py`), so
`~/`, `$HOME/`, quotes, `--opt=PATH` and dot segments are covered.

Misses: a path built any other way (a variable, a glob, a link to the file,
`cd seo-audit` and a bare `.env`, an interpreter) and a recursive search from an
ancestor folder. This is a nudge for a session that follows the contract, not a
sandbox.
"""

import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import config  # noqa: E402

FOLDER = "seo-audit"
KEYS = ".env"


def load_paths():
    spec = importlib.util.spec_from_file_location("proxy_file_guard", os.path.join(HERE, "proxy-file-guard.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def is_keys(path):
    return os.path.basename(path) == KEYS and os.path.basename(os.path.dirname(path)) == FOLDER


def is_folder(path):
    return os.path.basename(path) == FOLDER


def reads_keys(payload, paths):
    """True when the call names the keys file, or searches its folder in a way that prints it."""
    for key in ("file_path", "path"):
        value = payload.get(key)
        if isinstance(value, str) and value and is_keys(paths.expand(value)):
            return True
    path = payload.get("path")
    if payload.get("output_mode") == "content" and isinstance(path, str) and path and is_folder(paths.expand(path)):
        return True
    command = payload.get("command")
    if isinstance(command, str) and command:
        for segment in paths.words_of(command):
            searching = paths.search_tool(segment) in paths.SEARCH_TOOLS
            for word in segment:
                for candidate in paths.candidates(word):
                    expanded = paths.expand(candidate)
                    if is_keys(expanded) or (searching and is_folder(expanded)):
                        return True
    return False


def main():
    if len(sys.argv) != 2:
        raise SystemExit("audit-keys-guard.py: usage: audit-keys-guard.py <repo>")
    settings = config.load(os.path.join(sys.argv[1], ".agents", "config.json"))
    if not config.read(settings, "hooks.audit_keys_guard.enabled", True):
        return 0
    try:
        payload = json.loads(sys.stdin.read() or "{}")
    except ValueError:
        print("audit-keys-guard: the payload is not JSON; the guard allows this call", file=sys.stderr)
        return 0
    if not isinstance(payload, dict) or not reads_keys(payload, load_paths()):
        return 0
    print("audit-keys-guard: this call reads seo-audit/.env, which holds the operator's service keys. "
          "Run the audit's collect.py, which passes the keys to the engine itself; to see which keys are "
          "set, read the run folder's coverage.txt.", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
