#!/usr/bin/env python3
"""Read the `tests` and `qa` keys of a tree's tracked `.agents/policy.json`.

The one reader of the testing settings: the edit-time warning, the reddening
check, the churn script, quarantine in `run-checks.py` and the QA fingerprint
all ask it, so they agree on what a test file and a protected path are.

These keys are read from `policy.json` alone, never from `config.json`: which
tests the operator sanctioned is a repository decision, as `dry_run_commands`
is for the publish guard.

Each file belongs to the tree it lives in — a lane worktree's file is judged
by that worktree's `policy.json` — because hook registrations point
`CLAUDE_PROJECT_DIR` at the main checkout.

Three states, kept apart so no caller mistakes "unknown" for "none":
- absent file, or no `tests` key: `Policy.configured` is false and there are
  no sanctioned entries;
- a file that is not a JSON object: `Unreadable` is raised;
- otherwise the keys as written.

CLI, for shell callers:
  tests_policy.py check <path>      one JSON line: tree, rel, test_file,
                                    protected, configured, or unreadable
  tests_policy.py state-paths <tree>  one glob per line
"""

import json
import os
import re
import subprocess
import sys

POLICY = os.path.join(".agents", "policy.json")


class Unreadable(Exception):
    """The tree's policy.json exists but is not a JSON object."""


def glob_regex(pattern):
    """A path glob as a regex over '/'-separated relative paths: `*` and `?`
    stay within one segment, `**/` matches zero or more whole segments, and a
    trailing `**` matches everything below."""
    out, i = [], 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out.append("(?:[^/]+/)*")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*")
            i += 2
        elif pattern[i] == "*":
            out.append("[^/]*")
            i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    return re.compile("".join(out) + r"\Z")


def matches(globs, rel):
    return any(glob_regex(g).match(rel) for g in globs or [])


def tree_of(path):
    """The top of the git tree a path lives in (its worktree, for a lane), or
    None outside any. The path need not exist yet: a Write creates it."""
    here = os.path.abspath(path)
    while here and not os.path.isdir(here):
        here = os.path.dirname(here)
    try:
        top = subprocess.run(
            ["git", "-C", here, "rev-parse", "--show-toplevel"],
            capture_output=True, text=True, timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if top.returncode != 0:
        return None
    return top.stdout.strip() or None


def read_document(text):
    """A policy document from text; `Unreadable` unless it is a JSON object."""
    try:
        doc = json.loads(text)
    except ValueError as error:
        raise Unreadable(f"{POLICY} is not valid JSON: {error}") from None
    if not isinstance(doc, dict):
        raise Unreadable(f"{POLICY} is not a JSON object")
    return doc


class Policy:
    def __init__(self, doc):
        doc = doc or {}
        tests = doc.get("tests")
        self.configured = isinstance(tests, dict)
        self.tests = tests if isinstance(tests, dict) else {}
        qa = doc.get("qa")
        self.qa = qa if isinstance(qa, dict) else {}
        owed = doc.get("owed")
        self.suite = owed.get("suite") if isinstance(owed, dict) else None

    def _list(self, key):
        value = self.tests.get(key)
        return [v for v in value if isinstance(v, str)] if isinstance(value, list) else []

    @property
    def files_configured(self):
        return bool(self._list("files"))

    def is_test_file(self, rel):
        return matches(self._list("files"), rel) and not matches(self._list("exclude"), rel)

    def is_support(self, rel):
        return matches(self._list("support"), rel)

    def entries(self):
        raw = self.tests.get("sanctioned")
        if not isinstance(raw, list):
            return []
        out = []
        for entry in raw:
            if isinstance(entry, dict):
                tests = [g for g in entry.get("tests", []) if isinstance(g, str)]
                deps = [g for g in entry.get("depends_on", []) if isinstance(g, str)]
                out.append({"tests": tests, "depends_on": deps})
        return out

    def is_sanctioned_test(self, rel):
        return any(matches(e["tests"], rel) for e in self.entries())

    def is_dependency(self, rel):
        return any(matches(e["depends_on"], rel) for e in self.entries())

    def is_protected(self, rel):
        """A sanctioned test or something one depends on. `policy.json` itself
        is protected by content, not path: see `policy_change`."""
        return self.is_sanctioned_test(rel) or self.is_dependency(rel)

    def run_template(self, rel):
        """The first `run` template whose glob matches, or None. Templates are
        tried in the order the file lists them."""
        run = self.tests.get("run")
        if not isinstance(run, dict):
            return None
        for glob, template in run.items():
            if isinstance(template, str) and matches([glob], rel):
                return template
        return None

    def quarantine(self):
        raw = self.tests.get("quarantine")
        return [q for q in raw if isinstance(q, dict) and isinstance(q.get("path"), str)] if isinstance(raw, list) else []

    def state_paths(self):
        raw = self.qa.get("state_paths")
        return [p for p in raw if isinstance(p, str)] if isinstance(raw, list) else []

    def protected_view(self):
        """What a change to policy.json must not alter unnoticed: the `tests`
        key and the suite command."""
        return json.dumps({"tests": self.tests if self.configured else None, "suite": self.suite}, sort_keys=True)


def load(tree):
    """The tree's Policy. Absent file: an unconfigured Policy. Unreadable:
    raises `Unreadable`."""
    path = os.path.join(tree, POLICY)
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except FileNotFoundError:
        return Policy({})
    except OSError as error:
        raise Unreadable(f"{POLICY} cannot be read: {error}") from None
    return Policy(read_document(text))


def head_policy(tree):
    """policy.json as committed at HEAD, or an unconfigured Policy when HEAD
    has none. Raises `Unreadable` when HEAD's copy does not parse."""
    shown = subprocess.run(
        ["git", "-C", tree, "show", f"HEAD:{POLICY}"],
        capture_output=True, text=True, timeout=10,
    )
    if shown.returncode != 0:
        return Policy({})
    return Policy(read_document(shown.stdout))


def policy_change(tree):
    """True when the working tree's policy.json changes the `tests` key or
    `owed.suite` against HEAD. Raises `Unreadable` when either side does not
    parse."""
    return load(tree).protected_view() != head_policy(tree).protected_view()


def check(path):
    """The verdict on one path, for the warning hook."""
    tree = tree_of(path)
    if tree is None:
        return {"path": path, "tree": None}
    rel = os.path.relpath(os.path.realpath(path), os.path.realpath(tree)).replace(os.sep, "/")
    out = {"path": path, "tree": tree, "rel": rel}
    try:
        policy = load(tree)
        out.update(
            configured=policy.configured,
            test_file=policy.is_test_file(rel),
            protected=policy.is_protected(rel),
        )
        if rel == POLICY.replace(os.sep, "/"):
            out["protected"] = policy_change(tree)
    except Unreadable as error:
        out["unreadable"] = str(error)
    return out


def main(argv):
    if len(argv) == 3 and argv[1] == "check":
        print(json.dumps(check(argv[2]), sort_keys=True))
        return 0
    if len(argv) == 3 and argv[1] == "state-paths":
        try:
            for glob in load(argv[2]).state_paths():
                print(glob)
        except Unreadable as error:
            print(error, file=sys.stderr)
            return 2
        return 0
    print("usage: tests_policy.py check <path> | state-paths <tree>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
