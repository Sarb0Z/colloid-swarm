#!/usr/bin/env python3
"""Quarantine: a failing sanctioned check the operator lets the suite pass for
a while.

An entry of `tests.quarantine` in `.agents/policy.json` is
`{ "path", "expires": "YYYY-MM-DD", "why" }`. It is honoured only while its
`path` matches a glob of a sanctioned entry's `tests` (so an agent cannot
quarantine a disposable check to green) and through its expiry date, inclusive,
by the local date. `run-checks.py` applies it to the `check-all.sh` line whose
first file word, past `bash`, `python3` and `node`, equals the path;
`owed.py` records the earliest active expiry beside the suite pass; session
start reports the entries that expired or match no line.

CLI:
  quarantine.py report <repo> [<check-all.sh>]   one line per expired entry
        and per entry matching no check line (nothing when all is well)
"""

import datetime
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tests_policy

INTERPRETERS = {"bash", "python3", "python", "node", "sh"}
SUITE = os.path.join(".agents", "check-all.sh")


def check_lines(script_text):
    """The check lines of a check-all.sh: the heredoc between `cat <<'LIST'`
    and `LIST`, without blanks and comments."""
    inside, lines = False, []
    for line in script_text.splitlines():
        stripped = line.strip()
        if stripped == "cat <<'LIST'":
            inside = True
        elif stripped == "LIST":
            inside = False
        elif inside and stripped and not stripped.startswith("#"):
            lines.append(stripped)
    return lines


def line_path(root, line):
    """The first word of a check line, past the interpreters, that names an
    existing file under `root`; None when none does."""
    for word in line.split():
        if word in INTERPRETERS:
            continue
        name = word[2:] if word.startswith("./") else word
        if os.path.isfile(os.path.join(root, name)):
            return name
    return None


def parse_date(text):
    try:
        return datetime.date.fromisoformat(text)
    except (TypeError, ValueError):
        return None


class Entry:
    def __init__(self, raw, sanctioned):
        self.path = raw["path"]
        self.expires_text = raw.get("expires")
        self.expires = parse_date(self.expires_text)
        self.why = raw.get("why") if isinstance(raw.get("why"), str) else ""
        self.sanctioned = sanctioned

    def active(self, today):
        """Honoured today: sanctioned, and today is no later than the expiry."""
        return self.sanctioned and self.expires is not None and today <= self.expires

    def expired(self, today):
        return self.expires is not None and today > self.expires


def entries(tree):
    """The tree's quarantine entries. An absent or unconfigured policy has
    none; an unreadable one raises `tests_policy.Unreadable`."""
    policy = tests_policy.load(tree)
    return [Entry(raw, policy.is_sanctioned_test(raw["path"].removeprefix("./")))
            for raw in policy.quarantine()]


def earliest_expiry(tree, today):
    """The earliest expiry among the entries active today, or None."""
    dates = [e.expires for e in entries(tree) if e.active(today)]
    return min(dates) if dates else None


def report(tree, script=None):
    """Lines for session start: each expired entry, each entry matching no line."""
    today = datetime.date.today()
    found = entries(tree)
    if not found:
        return []
    script = script or os.path.join(tree, SUITE)
    try:
        with open(script, encoding="utf-8") as handle:
            paths = {line_path(tree, line) for line in check_lines(handle.read())}
    except OSError:
        paths = None
    out = []
    for entry in found:
        if entry.expired(today):
            out.append(f"quarantine expired {entry.expires_text}: {entry.path} gates the suite again ({entry.why})")
        elif entry.expires is None:
            out.append(f"quarantine ignored: {entry.path} has no valid expires date (YYYY-MM-DD)")
        if paths is not None and entry.path not in paths:
            out.append(f"quarantine entry {entry.path} matches no line of {os.path.relpath(script, tree)}")
    return out


def main(argv):
    if len(argv) in (3, 4) and argv[1] == "report":
        try:
            for line in report(argv[2], argv[3] if len(argv) == 4 else None):
                print(line)
        except tests_policy.Unreadable as error:
            print(f"quarantine: {error}; no entry is honoured", file=sys.stderr)
            return 2
        return 0
    print("usage: quarantine.py report <repo> [<check-all.sh>]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
