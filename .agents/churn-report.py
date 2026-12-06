#!/usr/bin/env python3
"""Test churn report, from git alone.

Of the test lines added in a period, the share changed or deleted within 28
days and within 14 days, beside the same figures for the preceding period of
equal length, recomputed from git so no baseline file is saved. The period
defaults to 90 days and ends 28 days ago, so every counted line has had its
full 28 days.

A line is followed through history by simulating each commit's zero-context
diff on a per-file list of lines, on the first-parent line of history (a
merge counts as one change, dated at the merge). A line that is edited counts
as removed, and its replacement as newly added.

Excluded from the figures:
  - commits whose subject starts `style:`, and commits listed in
    `tests.formatter_commits` (a line they rewrite keeps its original date);
  - files matching `tests.generated`;
  - renames, followed with `--find-renames`.

Mutation score: when `tests.mutation_command` is set, it runs with `{ranges}`
replaced by one argument, the non-test lines added in the period that survive
at HEAD, as comma-separated `path:start-end`. Its last output line must be
`killed/total`. A tool that cannot take ranges is wrapped by the repository to
filter its own report. Without a command the report says "no mutation tool
configured".

Exit 2 when `tests.files` is not configured or policy.json is unreadable.

Settings come from hooks/lib/tests_policy.py.
"""

import argparse
import importlib.util
import os
import pathlib
import re
import shlex
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone

HERE = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("tests_policy", HERE / "hooks" / "lib" / "tests_policy.py")
assert _spec and _spec.loader, "cannot load tests_policy.py"
tp = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tp)

for _name in [n for n in os.environ if n.startswith("GIT_")]:
    del os.environ[_name]

DAY = 86400
HUNK = re.compile(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
COMMIT_MARK = "\x01"


class History:
    """What the commit walk learned: when each counted line was created, when
    each one was removed, and the lines alive at HEAD."""

    def __init__(self):
        self.created = []   # (added_ts, path)
        self.removed = []   # (added_ts, removed_ts, path)
        self.files = {}     # path -> [added_ts or None per line]


def is_style(subject, sha, formatter_commits):
    return subject.startswith("style:") or any(sha.startswith(f) for f in formatter_commits if f)


def apply_hunk(history, path, hunk, ts, style):
    old_start, old_count, new_start, new_count = hunk
    lines = history.files.setdefault(path, [])
    index = new_start - 1 if new_count > 0 else new_start
    index = max(0, min(index, len(lines)))
    gone = lines[index:index + old_count]
    if style:
        # A formatter rewrites a line without making it new: pair replaced and
        # replacement, so the original date follows the line.
        paired = gone[:new_count]
        fresh = paired + [None] * (new_count - len(paired))
    else:
        for added in gone:
            if added is not None:
                history.removed.append((added, ts, path))
        fresh = [ts] * new_count
        history.created.extend((ts, path) for _ in range(new_count))
    lines[index:index + old_count] = fresh


def parse(stream, wanted, formatter_commits):
    """Walk `git log -p` output, oldest commit first."""
    history = History()
    ts = 0
    style = False
    old_path = new_path = None
    pending = []

    def flush():
        nonlocal pending, old_path, new_path
        if new_path is None and old_path is None:
            return
        # A deleted file's new side is /dev/null: the list empties by its hunks.
        target = new_path or old_path
        source = old_path or new_path
        if source != target and source in history.files:
            history.files[target] = history.files.pop(source)
        if wanted(target) or wanted(source):
            for hunk in pending:
                apply_hunk(history, target, hunk, ts, style)
        else:
            history.files.pop(target, None)
        if target in history.files and not history.files[target] and new_path is None:
            del history.files[target]
        pending = []
        old_path = new_path = None

    in_diff = in_hunks = False
    for raw in stream:
        line = raw.rstrip("\n")
        if line.startswith(COMMIT_MARK):
            flush()
            sha, stamp, subject = (line[1:].split("\t", 2) + ["", ""])[:3]
            ts = int(stamp)
            style = is_style(subject, sha, formatter_commits)
            in_diff = in_hunks = False
            continue
        if not in_hunks and line.startswith("diff --git "):
            flush()
            in_diff = True
            continue
        if not in_diff:
            continue
        if line.startswith("@@"):
            match = HUNK.match(line)
            if match:
                in_hunks = True
                a, b, c, d = match.groups()
                pending.append((int(a), 1 if b is None else int(b), int(c), 1 if d is None else int(d)))
        elif in_hunks:
            # A removed line that starts with "-- " reads as a "--- " header
            # here, so only the part before the first hunk is parsed.
            if line.startswith("diff --git "):
                flush()
                in_hunks = False
        elif line.startswith("rename from "):
            old_path = line[len("rename from "):]
        elif line.startswith("rename to "):
            new_path = line[len("rename to "):]
        elif line.startswith("--- "):
            name = line[4:].split("\t")[0]
            old_path = None if name == "/dev/null" else name[2:]
        elif line.startswith("+++ "):
            name = line[4:].split("\t")[0]
            new_path = None if name == "/dev/null" else name[2:]
    flush()
    return history


def read_history(tree, pathspecs, wanted, formatter_commits):
    command = ["git", "-c", "core.quotepath=false", "-C", tree, "log", "--first-parent", "-m",
               "--reverse", "--topo-order", "--find-renames", "--src-prefix=a/", "--dst-prefix=b/", "--no-color", "--no-ext-diff",
               "--unified=0", "--format=" + COMMIT_MARK + "%H\t%ct\t%s", "-p", "--", *pathspecs]
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                          errors="surrogateescape") as proc:
        history = parse(proc.stdout, wanted, formatter_commits)
        error = proc.stderr.read()
    if proc.returncode != 0:
        raise RuntimeError(f"git log failed: {error.strip()}")
    return history


def window_stats(history, is_test, lo, hi):
    added = sum(1 for ts, path in history.created if lo <= ts < hi and is_test(path))
    stats = {"added": added}
    for days in (28, 14):
        stats[days] = sum(
            1 for born, died, path in history.removed
            if lo <= born < hi and died - born <= days * DAY and is_test(path)
        )
    return stats


def percent(n, total):
    return "n/a" if total == 0 else f"{100 * n / total:.0f}%"


def ranges_of(history, is_test, is_generated, lo, hi):
    """Surviving non-test lines added in [lo, hi), as `path:start-end`."""
    out, count = [], 0
    for path in sorted(history.files):
        if is_test(path) or is_generated(path):
            continue
        start = None
        stamps = history.files[path]
        for number, born in enumerate(stamps + [None], start=1):
            inside = born is not None and lo <= born < hi
            if inside and start is None:
                start = number
            elif not inside and start is not None:
                out.append(f"{path}:{start}-{number - 1}")
                count += number - start
                start = None
    return out, count


def mutation_report(command, ranges, count):
    if not command:
        return "mutation score: no mutation tool configured"
    if not ranges:
        return "mutation score: no changed non-test lines in the period"
    argument = shlex.quote(",".join(ranges))
    done = subprocess.run(command.replace("{ranges}", argument), shell=True, capture_output=True, text=True)
    last = (done.stdout.strip().splitlines() or [""])[-1].strip()
    match = re.fullmatch(r"(\d+)/(\d+)", last)
    if done.returncode != 0 or not match:
        detail = done.stderr.strip().splitlines()[-1:] or [f"last output line {last!r}"]
        return f"mutation score: the mutation command failed (exit {done.returncode}): {detail[0]}"
    killed, total = int(match.group(1)), int(match.group(2))
    return f"mutation score: {percent(killed, total)} ({killed} of {total} mutants killed) over {count} changed non-test lines in {len(ranges)} ranges"


def day(ts):
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%d")


def report(tree, period, as_of):
    try:
        policy = tp.load(tree)
    except tp.Unreadable as error:
        print(f"{error}; protected paths unknown", file=sys.stderr)
        return 2
    if not policy.configured or not policy.files_configured:
        print("tests.files is not configured in .agents/policy.json", file=sys.stderr)
        return 2

    generated = [g for g in policy.tests.get("generated", []) if isinstance(g, str)]
    formatter = [c for c in policy.tests.get("formatter_commits", []) if isinstance(c, str)]
    command = policy.tests.get("mutation_command")
    command = command if isinstance(command, str) else ""

    def is_generated(path):
        return tp.matches(generated, path)

    def is_test(path):
        return policy.is_test_file(path) and not is_generated(path)

    def wanted(path):
        return bool(path) and not is_generated(path)

    # Without a mutation command only test files matter, so git reads only them.
    pathspecs = ["."]
    if not command:
        pathspecs = [f":(glob){g}" for g in policy._list("files")] + [f":(exclude,glob){g}" for g in policy._list("exclude")]
    history = read_history(tree, pathspecs, wanted, formatter)

    end = as_of - 28 * DAY
    start = end - period * DAY
    before = start - period * DAY
    now = window_stats(history, is_test, start, end)
    prev = window_stats(history, is_test, before, start)

    print(f"test churn (first-parent history; work inside merged branches counts at the merge): {now['added']} test lines added {day(start)}..{day(end)} ({period} days); "
          f"each is followed for 28 days after it was added")
    for days in (28, 14):
        print(f"{days}-day churn: {percent(now[days], now['added'])} ({now[days]} of {now['added']}); "
              f"preceding period {day(before)}..{day(start)}: {percent(prev[days], prev['added'])} "
              f"({prev[days]} of {prev['added']})")
    ranges, count = ranges_of(history, is_test, is_generated, start, end) if command else ([], 0)
    print(mutation_report(command, ranges, count))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(
        prog="churn-report.py",
        description=(__doc__ or "").split("Settings come from")[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--period", type=int, default=90, metavar="DAYS",
                        help="length of the period and of the preceding one (default 90)")
    parser.add_argument("--as-of", metavar="YYYY-MM-DD",
                        help="read the history as of this day (UTC); default today")
    args = parser.parse_args(argv[1:])
    if args.period < 1:
        parser.error("--period must be at least 1")
    if args.as_of:
        try:
            as_of = int(datetime.strptime(args.as_of, "%Y-%m-%d").replace(tzinfo=timezone.utc).timestamp())
        except ValueError:
            parser.error("--as-of must be YYYY-MM-DD")
    else:
        as_of = int(time.time())
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    if top.returncode != 0:
        print("churn-report.py must run inside a git repository", file=sys.stderr)
        return 2
    try:
        return report(top.stdout.strip(), args.period, as_of)
    except RuntimeError as error:
        print(f"churn-report.py: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
