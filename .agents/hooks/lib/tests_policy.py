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

import dataclasses
import json
import os
import re
import shlex
import subprocess
import sys

POLICY = os.path.join(".agents", "policy.json")


class Unreadable(Exception):
    """The tree's policy.json exists but is unreadable: not a JSON object, or a
    key (`tests`, `qa`) with a malformed shape."""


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
    """Whether a relative path matches any glob. A leading `./` on either side
    is dropped, so `./t/a.sh` names the same file as `t/a.sh`."""
    rel = rel.removeprefix("./")
    return any(glob_regex(g.removeprefix("./")).match(rel) for g in globs or [])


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


LIST_KEYS = ("files", "exclude", "support", "formatter_commits", "generated")
DATE = re.compile(r"\d{4}-\d{2}-\d{2}\Z")


def string_list(value, where):
    """A list of strings, or `Unreadable` naming the key. A lone string is
    refused rather than read as one glob: the shape is the contract."""
    if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
        raise Unreadable(f"{POLICY}: {where} must be a list of strings")
    return value


@dataclasses.dataclass(frozen=True)
class RunEntry:
    """How to run the tests a glob names: a command template with `{path}`,
    and a satellite's own pattern for output that means the run could not
    judge (None when the entry sets none)."""

    command: str
    inconclusive: re.Pattern | None


class Policy:
    """One tree's testing settings. A key with the wrong shape raises
    `Unreadable` here, so a malformed entry never reads as "no entries" and
    silently unprotects a sanctioned test."""

    def __init__(self, doc):
        doc = doc or {}
        tests = doc.get("tests")
        if tests is not None and not isinstance(tests, dict):
            raise Unreadable(f"{POLICY}: tests must be an object")
        self.configured = tests is not None
        self.tests = tests or {}
        for key in LIST_KEYS:
            if key in self.tests:
                string_list(self.tests[key], f"tests.{key}")
        self._run = self._read_run(self.tests.get("run", {}))
        self._entries = self._read_entries(self.tests.get("sanctioned", []))
        self._quarantine = self._read_quarantine(self.tests.get("quarantine", []))
        qa = doc.get("qa")
        if qa is not None and not isinstance(qa, dict):
            raise Unreadable(f"{POLICY}: qa must be an object")
        self.qa = qa or {}
        self._state_paths = string_list(self.qa.get("state_paths", []), "qa.state_paths")
        owed = doc.get("owed")
        self.suite = owed.get("suite") if isinstance(owed, dict) else None
        self.check_time = doc.get("check_time")

    @staticmethod
    def _read_run(raw):
        """{glob: RunEntry} in file order. An entry is a command string or an
        object with `command` and an optional `inconclusive` regex."""
        if not isinstance(raw, dict):
            raise Unreadable(f"{POLICY}: tests.run must map globs to run entries")
        out = {}
        for glob, value in raw.items():
            where = f"tests.run[{glob!r}]"
            fields = value if isinstance(value, dict) else {"command": value}
            extra = set(fields) - {"command", "inconclusive"}
            if extra:
                raise Unreadable(f"{POLICY}: {where} has unknown keys {sorted(extra)}")
            command = fields.get("command")
            if not isinstance(command, str):
                raise Unreadable(f"{POLICY}: {where} needs a command string")
            try:
                words = shlex.split(command)
            except ValueError as error:
                raise Unreadable(f"{POLICY}: {where} command is not a valid command line: {error}") from None
            if not words:
                raise Unreadable(f"{POLICY}: {where} command is empty")
            pattern = None
            if "inconclusive" in fields:
                source = fields["inconclusive"]
                if not isinstance(source, str):
                    raise Unreadable(f"{POLICY}: {where}.inconclusive must be a regular expression string")
                try:
                    pattern = re.compile(source)
                except re.error as error:
                    raise Unreadable(f"{POLICY}: {where}.inconclusive is not a valid regular expression: {error}") from None
                if pattern.search(""):
                    raise Unreadable(f"{POLICY}: {where}.inconclusive matches the empty string")
            out[glob] = RunEntry(command, pattern)
        return out

    @staticmethod
    def _read_entries(raw):
        if not isinstance(raw, list):
            raise Unreadable(f"{POLICY}: tests.sanctioned must be a list of entries")
        out = []
        for n, entry in enumerate(raw):
            where = f"tests.sanctioned[{n}]"
            if not isinstance(entry, dict) or "tests" not in entry:
                raise Unreadable(f"{POLICY}: {where} must be an object with a tests list")
            out.append({
                "tests": string_list(entry["tests"], f"{where}.tests"),
                "depends_on": string_list(entry.get("depends_on", []), f"{where}.depends_on"),
            })
        return out

    @staticmethod
    def _read_quarantine(raw):
        if not isinstance(raw, list):
            raise Unreadable(f"{POLICY}: tests.quarantine must be a list of entries")
        for n, entry in enumerate(raw):
            where = f"tests.quarantine[{n}]"
            if not isinstance(entry, dict) or not isinstance(entry.get("path"), str):
                raise Unreadable(f"{POLICY}: {where} must be an object with a path")
            if not isinstance(entry.get("expires"), str) or not DATE.match(entry["expires"]):
                raise Unreadable(f"{POLICY}: {where}.expires must be a YYYY-MM-DD date")
        return raw

    def _list(self, key):
        return self.tests.get(key, [])

    @property
    def files_configured(self):
        return bool(self._list("files"))

    def is_test_file(self, rel):
        return matches(self._list("files"), rel) and not matches(self._list("exclude"), rel)

    def is_support(self, rel):
        return matches(self._list("support"), rel)

    def entries(self):
        return self._entries

    def is_sanctioned_test(self, rel):
        return any(matches(e["tests"], rel) for e in self.entries())

    def is_dependency(self, rel):
        return any(matches(e["depends_on"], rel) for e in self.entries())

    def is_protected(self, rel):
        """A sanctioned test or something one depends on. `policy.json` itself
        is protected by content, not path: see `policy_change`."""
        return self.is_sanctioned_test(rel) or self.is_dependency(rel)

    def run_entry(self, rel):
        """The first `run` entry whose glob matches, or None. Entries are
        tried in the order the file lists them."""
        for glob, entry in self._run.items():
            if matches([glob], rel):
                return entry
        return None

    def quarantine(self):
        return self._quarantine

    def state_paths(self):
        return self._state_paths

    def protected_view(self):
        """What a change to policy.json must not alter unnoticed: the `tests`
        key, the suite command and the `check_time` key, which sets the
        CPU-time gate's limits and which checks are rebaselined."""
        return json.dumps({"tests": self.tests if self.configured else None, "suite": self.suite,
                           "check_time": self.check_time}, sort_keys=True)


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
    """True when the working tree's policy.json changes the `tests` key,
    `owed.suite` or `check_time` against HEAD. Raises `Unreadable` when either side does not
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
