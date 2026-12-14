#!/usr/bin/env python3
"""Report how much agent time goes to tests, from Claude Code session transcripts.

Read-only; writes nothing; plain figures with no threshold, so it is a trend
report. A session tree is a main transcript plus its subagent ("cell")
transcripts. Every Bash call is timed from its call to its result. A call that
moved to the background (its result says "running in background with ID",
"manually backgrounded by user with ID" or "moved to the background (ID") is
timed from launch to the task notification naming its task id, or to the
TaskStop call naming it, whichever comes first. A background call that has
neither stays out of every run count and share; the hours it would add run to
the last event in the window and are reported as `unknown_end_test_hours`.
Each call is capped at MAX_CALL_S.

Figures, overall and for the busiest projects:

* test runs and their hours, summed over runs;
* wall time of the session trees: capped gaps (IDLE_CAP_S) between events of a
  main or cell transcript, and every call in flight. Of it, the share with a
  test running (a test call in flight anywhere in the tree, or a test cell
  alive), and the share spent only waiting on tests: test running with no
  other work. Other work is a non-test call in flight or an agent's own
  activity, meaning its capped gaps outside its own foreground test calls
  (model turns, Read, Edit, Grep, Agent calls) where the gap does not end at a
  task notification or a user message. An agent that backgrounds a suite and
  works meanwhile is not waiting. A test cell is a qa-verifier or a generic
  cell whose description starts with "QA"; its whole alive time counts as
  test running. Any other cell contributes its own test calls and its activity;
* breadth of each run: whole-suite, package or narrow;
* reruns with no edit (Edit, Write, MultiEdit, NotebookEdit) since the same
  command last ran in the tree;
* scaffold checks run in satellites, and those with no edit under `.agents/`
  since the same check last ran.

Satellites are the repositories named in docs/notes/satellite-sync.md (or the
file --satellite-doc names), read at run time because private names stay out of
this file: a project folder under Projects is a satellite when its repository
name (the folder name without its group, and without a worktree suffix) is a
hyphenated word of that document, and is not a group folder the document
shows in a `~/Projects/<group>/<repo>` path. colloid-swarm and its worktrees,
and every folder the document does not name (a temp folder, a group folder), are
not satellites. Scaffold-check rule: a call in a satellite is a scaffold
check when its kind is a whole-suite or scaffold test (full-suite,
scaffold-test, redden, lane-verify), or, whatever its kind, when its result
carries the `selection: N of M checks` line that suite.sh and run-checks.py
print, as a push through the pre-push hook does. Where that line is present the
figures also add N (checks ran) and M (checks listed); a run without it counts
as one scaffold check by its kind.

Classifier: this script matches the command text with regexes (KINDS) and
counts whole suites (suite.sh, check-all.sh, run-checks.py), redden runs and
workloop lane verifies as test time, since the question is time spent running
tests. cell-time.py ranks a command's parsed programs into test, check, build
and others, and does not treat those as tests. A `test-wait` poll loop is
counted in the shares, because it is waiting on a test, and in no run, breadth
or hours, because it overlaps the run it waits on. `bash -n`, `wc -l` or
`git add` on a test script, and `workloop.py check --recorded` or on a
fan-out, are not tests.

Edits made by shell commands are not seen, so the rerun and scaffold-untouched
counts are upper bounds.

Usage: time-in-tests.py (--days N | --since YYYY-MM-DD [--until YYYY-MM-DD])
       [--root DIR]... [--json]
"""

import argparse
import datetime
import json
import os
import re
import sys
import time
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from typing import NamedTuple

IDLE_CAP_S = 300.0
MAX_CALL_S = 3600.0
TOP_PROJECTS = 8
WORKERS = 6
DEFAULT_ROOTS = ("~/.claude/projects", "~/.claude-personal/projects")

# A command word, or the script after an interpreter, at the start of a command or after a separator.
# An interpreter word must not be the tail of a path (`.sh `), and `bash -n` only parses.
RUN = (r"(?:^|[;&|(]\s*|(?<![\w./-])(?:bash|sh|python3?|time|exec|uv run)\s+(?:-(?!n\b)\w+\s+)*)\S*")
# The first match names a command's kind, so order matters.
KINDS = (
    ("lane-verify", re.compile(
        r"workloop\.py\s+(?:--\S+\s+\S+\s+)*(?:(?:integrate|land|submit|qa)\b|check\b(?![^;&|\n]*(?:--recorded|\bfanout-)))")),
    ("rebase-x", re.compile(r"git (?:-C \S+ )?rebase\b.*\s(-x|--exec)\b")),
    ("git-push", re.compile(r"\bgit (?:-C \S+ )?push\b")),
    ("test-wait", re.compile(r"(?s)\b(until|while|for)\b.*\bsleep\b.*(suite|check-all|test|pytest|vitest|redden)")),
    ("full-suite", re.compile(RUN + r"(suite\.sh|check-all\.sh|run-checks\.py)\b")),
    ("redden", re.compile(RUN + r"redden\.py\b")),
    ("scaffold-test", re.compile(RUN + r"test-[\w.-]+\.(sh|py)\b|" + RUN + r"tests?/run\.sh\b")),
    ("poll-wait", re.compile(r"(?s)\b(until|while|for)\b.*\bsleep\b")),
    ("pytest", re.compile(r"\bpytest\b|-m unittest\b")),
    ("js-test", re.compile(r"\b(vitest|jest|playwright test|mocha)\b|\b(npm|pnpm|bun|yarn)( run)? test\b|\bnpx (vitest|jest)\b")),
    ("other-test", re.compile(r"\b(go test|cargo test|flutter test|xcodebuild test|swift test|deno test|rspec|phpunit)\b")),
    ("typecheck", re.compile(r"\btsc\b.*--noEmit|\bpyright\b|\bmypy\b|\bdart analyze\b|\bflutter analyze\b")),
    ("lint", re.compile(r"\beslint\b|\bruff\b|\bshellcheck\b|\bbiome\b|\blint\b")),
    ("build", re.compile(r"\b(npm|pnpm|bun|yarn)( run)? build\b|\bnext build\b|\bcargo build\b|\bgo build\b")),
)
TEST_KINDS = {"full-suite", "redden", "scaffold-test", "pytest", "js-test", "other-test", "lane-verify", "rebase-x"}
SHARE_KINDS = TEST_KINDS | {"test-wait"}
SCAFFOLD_KINDS = {"full-suite", "scaffold-test", "redden", "lane-verify"}
WHOLE_SUITE_KINDS = {"full-suite", "lane-verify", "rebase-x"}
NARROW_KINDS = {"scaffold-test", "redden"}
# A test runner pointed at one file, test name or filter.
NARROW_ARGS = re.compile(r"::|\s-k\s|\s--grep\b|\s-t\s|\s-run\s|\s--filter[= ]\S+|"
                         r"\s\S+\.(test|spec)\.[jt]sx?\b|\s\S*tests?/\S+\.py\b|\s\S*test_\S+\.py\b|_test\.(go|dart)\b")
TEST_CELL_DESCRIPTION = re.compile(r"QA\b")
BACKGROUNDED = re.compile(r"Command (?:running in background with ID: |was manually backgrounded by user with ID: "
                          r"|was moved to the background \(ID: )(\w+)")
NOTIFIED_ID = re.compile(r"<task-id>(\w+)</task-id>")
SELECTION = re.compile(r"selection: (\d+) of (\d+) checks")
LEADING_CD = re.compile(r"^\s*cd\s+\S+\s*(&&|;)\s*")
EDIT_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit"}
SATELLITE_DOC = os.path.join("docs", "notes", "satellite-sync.md")
PROJECTS_PATH = re.compile(r"~/projects/([\w.-]+)/")
UNDER_PROJECTS = re.compile(r"-Users-[^-]+-Projects-(.*)")
HOME_PROJECT = re.compile(r"colloid-swarm(--|$)")
HYPHENATED_WORD = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")


class Call(NamedTuple):
    kind: str
    command: str
    start: float
    end: float
    background: bool
    selection: tuple


class Transcript(NamedTuple):
    events: list       # (time, passive): passive events are user messages and task notifications
    edits: list
    calls: list        # calls with a known end
    unknown: list      # background calls with no notification and no TaskStop
    unreadable_lines: int
    cell_is_test: bool


class Window(NamedTuple):
    lo: float
    hi: float


def kind_of(command):
    for name, pattern in KINDS:
        if pattern.search(command):
            return name
    return "other"


def breadth(kind, command):
    """whole-suite (the full check list or a lane verify), narrow (a file, test name or filter),
    or package (a test runner over a whole project or package)."""
    if kind in WHOLE_SUITE_KINDS:
        return "whole-suite"
    if kind in NARROW_KINDS:
        return "narrow"
    return "narrow" if NARROW_ARGS.search(" " + command) else "package"


def parse_time(value):
    return datetime.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()


def result_text(block):
    content = block.get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(part.get("text", "") for part in content if isinstance(part, dict))
    return ""


def read_transcript(path, window):
    """Events, file edits and Bash calls of one transcript inside the window."""
    events, edits, calls = [], [], []
    open_calls, background = {}, {}
    unreadable = 0

    def finish(call, end, selection=()):
        kind, command, start, in_background = call
        calls.append(Call(kind, command, start, min(end, start + MAX_CALL_S), in_background, selection))

    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if '"timestamp"' not in line:
                continue
            try:
                event = json.loads(line)
                # A line that only mentions "timestamp" in its text has none of its own: not an event.
                if "timestamp" not in event:
                    continue
                now = parse_time(event["timestamp"])
            except (ValueError, TypeError, AttributeError):
                unreadable += 1
                continue
            if not window.lo <= now < window.hi:
                continue
            texts = []
            passive = False
            # A finished background task arrives as a queue-operation whose text is top-level.
            if event.get("type") == "queue-operation":
                passive = True
                if event.get("operation") == "enqueue" and isinstance(event.get("content"), str):
                    texts.append(event["content"])
            content = (event.get("message") or {}).get("content")
            if isinstance(content, str):
                texts.append(content)
                passive = passive or event.get("type") == "user"
            for part in content if isinstance(content, list) else []:
                if not isinstance(part, dict):
                    continue
                kind = part.get("type")
                if kind == "text":
                    texts.append(part.get("text", ""))
                    passive = passive or event.get("type") == "user"
                elif kind == "tool_use":
                    given = part.get("input") or {}
                    if part.get("name") in EDIT_TOOLS:
                        edits.append((now, given.get("file_path") or given.get("notebook_path") or ""))
                    elif part.get("name") == "TaskStop":
                        stopped = background.pop(given.get("task_id") or given.get("shell_id"), None)
                        if stopped is not None:
                            finish(stopped, now)
                    elif part.get("name") == "Bash":
                        command = given.get("command", "")
                        open_calls[part.get("id")] = (kind_of(command), command, now)
                elif kind == "tool_result":
                    call = open_calls.pop(part.get("tool_use_id"), None)
                    if call is None:
                        continue
                    text = result_text(part)
                    launched = BACKGROUNDED.match(text)
                    if launched:
                        background[launched.group(1)] = call + (True,)
                    else:
                        found = SELECTION.search(text)
                        finish(call + (False,), now, tuple(int(n) for n in found.groups()) if found else ())
            events.append((now, passive))
            for text in texts:
                for task_id in NOTIFIED_ID.findall(text):
                    call = background.pop(task_id, None)
                    if call is not None:
                        finish(call, now)
    last = max((t for t, _ in events), default=0.0)
    unknown = [Call(k, c, s, min(last, s + MAX_CALL_S), True, ()) for k, c, s, _ in background.values()]
    return Transcript(events, edits, calls, unknown, unreadable, False)


def subagent_meta(path):
    """(agentType, description) from the transcript's .meta.json."""
    with open(path[:-len(".jsonl")] + ".meta.json", encoding="utf-8") as handle:
        meta = json.load(handle)
    return meta.get("agentType") or "", meta.get("description") or ""


def merge(spans):
    merged = []
    for start, end in sorted((s[0], s[1]) for s in spans):
        if end <= start:
            continue
        if merged and start <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], end)
        else:
            merged.append([start, end])
    return merged


def total(merged):
    return sum(end - start for start, end in merged)


def subtract(base, cut):
    """base minus cut, both merged span lists."""
    out, first = [], 0
    for start, end in base:
        cursor = start
        while first < len(cut) and cut[first][1] <= cursor:
            first += 1
        index = first
        while index < len(cut) and cut[index][0] < end:
            if cut[index][0] > cursor:
                out.append([cursor, cut[index][0]])
            cursor = max(cursor, cut[index][1])
            index += 1
        if cursor < end:
            out.append([cursor, end])
    return out


def normalise(command):
    """The command without a leading cd and with whitespace folded, so a rerun matches."""
    return " ".join(LEADING_CD.sub("", command).split())[:300]


def capped_gaps(transcript):
    """(start, capped end, ends at a user message or notification) for each gap between events."""
    events = sorted(transcript.events)
    return [(a, min(b, a + IDLE_CAP_S), passive) for (a, _), (b, passive) in zip(events, events[1:])]


def wall_shares(transcripts):
    """(wall, test, test-only) seconds of one session tree; the first transcript is the main one."""
    wall, test, other = [], [], []
    for index, transcript in enumerate(transcripts):
        gaps = capped_gaps(transcript)
        wall += [(a, b) for a, b, _ in gaps]
        if index and transcript.cell_is_test:
            test += [(a, b) for a, b, _ in gaps]
        else:
            foreground = merge([(c.start, c.end) for c in transcript.calls
                                if c.kind in SHARE_KINDS and not c.background])
            active = merge([(a, b) for a, b, passive in gaps if not passive])
            other += subtract(active, foreground)
        for call in transcript.calls:
            wall.append((call.start, call.end))
            (test if call.kind in SHARE_KINDS else other).append((call.start, call.end))
    wall, test, other = merge(wall), merge(test), merge(other)
    return total(wall), total(test), total(subtract(test, other))


def tree_stats(job):
    """Counters of one session tree: wall shares, runs, breadth, reruns and scaffold checks."""
    main, subagents, window, satellite = job
    stats = defaultdict(float)
    transcripts = []
    unreadable_files = []
    for path in [main] + subagents:
        try:
            read = read_transcript(path, window)
        except OSError as error:
            unreadable_files.append(f"{path}: {error}")
            if path == main:
                return stats, unreadable_files
            continue
        stats["unreadable_lines"] += read.unreadable_lines
        if path == main and not read.events:
            return stats, unreadable_files
        if path != main:
            try:
                agent_type, description = subagent_meta(path)
            except (OSError, ValueError) as error:
                unreadable_files.append(f"{path[:-len('.jsonl')]}.meta.json: {error}")
                agent_type, description = "", ""
            read = read._replace(cell_is_test=agent_type == "qa-verifier" or bool(TEST_CELL_DESCRIPTION.match(description)))
        transcripts.append(read)
    stats["sessions"] = 1
    stats["wall"], stats["test_wall"], stats["test_only_wall"] = wall_shares(transcripts)
    stats["unknown_s"] = sum(c.end - c.start for t in transcripts for c in t.unknown if c.kind in TEST_KINDS)

    edits = sorted(e for t in transcripts for e in t.edits)
    checks = sorted((c for t in transcripts for c in t.calls if c.kind in TEST_KINDS or c.selection),
                    key=lambda c: c.start)
    last_start = {}
    for call in checks:
        seconds = call.end - call.start
        key = normalise(call.command)
        is_run = call.kind in TEST_KINDS
        if is_run:
            stats["runs"] += 1
            stats["run_s"] += seconds
            scope = breadth(call.kind, call.command)
            stats[f"{scope}_runs"] += 1
            stats[f"{scope}_s"] += seconds
        scaffold = satellite and (call.kind in SCAFFOLD_KINDS or bool(call.selection))
        if scaffold:
            stats["satellite_runs"] += 1
            stats["satellite_s"] += seconds
            if call.selection:
                stats["selection_runs"] += 1
                stats["checks_ran"] += call.selection[0]
                stats["checks_listed"] += call.selection[1]
        previous = last_start.get(key)
        if previous is not None:
            between = [path for when, path in edits if previous <= when < call.start]
            if is_run and not between:
                stats["rerun_runs"] += 1
                stats["rerun_s"] += seconds
            if scaffold and not any("/.agents/" in path for path in between):
                stats["untouched_runs"] += 1
                stats["untouched_s"] += seconds
        last_start[key] = call.start
    return stats, unreadable_files


def find_trees(roots, window):
    """(main transcript, its subagent transcripts, window, project folder name) for every session
    whose file changed inside the window, each real file once even when two roots lead to it."""
    jobs, seen, unreadable = [], set(), []
    for root in roots:
        for project in sorted(os.listdir(root)):
            folder = os.path.join(root, project)
            if not os.path.isdir(folder):
                continue
            name = os.path.basename(os.path.realpath(folder))
            try:
                entries = sorted(os.listdir(folder))
            except OSError as error:
                unreadable.append(f"{folder}: {error}")
                continue
            for entry in entries:
                main = os.path.join(folder, entry)
                real = os.path.realpath(main)
                if not entry.endswith(".jsonl") or real in seen:
                    continue
                cells = os.path.join(folder, entry[:-len(".jsonl")], "subagents")
                try:
                    if os.path.getmtime(main) < window.lo:
                        continue
                    subagents = sorted(os.path.join(cells, f) for f in os.listdir(cells) if f.endswith(".jsonl")) \
                        if os.path.isdir(cells) else []
                except OSError as error:
                    unreadable.append(f"{main}: {error}")
                    continue
                seen.add(real)
                jobs.append((main, subagents, window, name))
    return jobs, unreadable


def find_satellite_doc():
    """The document in the nearest ancestor of this script that holds it: the checkout, or for a lane
    worktree the main checkout above it, since docs/notes is not tracked."""
    folder = os.path.dirname(os.path.abspath(__file__))
    while True:
        candidate = os.path.join(folder, SATELLITE_DOC)
        if os.path.isfile(candidate):
            return candidate
        parent = os.path.dirname(folder)
        if parent == folder:
            raise SystemExit(f"time-in-tests: no {SATELLITE_DOC} above {__file__}; pass --satellite-doc FILE")
        folder = parent


def satellite_matcher(doc_path):
    """A function telling whether a project folder name is a satellite named in the document.
    Project folders are the working directory with "/" and "." turned into "-", so a worktree adds
    "--agents-worktrees-...", and the repository follows "-Projects-" after an optional group folder; a folder elsewhere (a temp directory) is no satellite."""
    with open(doc_path, encoding="utf-8") as handle:
        text = handle.read().lower()
    groups = set(PROJECTS_PATH.findall(text))
    names = set(HYPHENATED_WORD.findall(text)) - groups
    if not names:
        raise SystemExit(f"time-in-tests: {doc_path} names no satellite")

    def is_satellite(folder):
        under = UNDER_PROJECTS.match(folder)
        if HOME_PROJECT.search(folder) or not under:
            return False
        tail = under.group(1).split("--", 1)[0].lower()
        return tail in names or tail.partition("-")[2] in names

    return is_satellite


def share(part, whole):
    return round(100 * part / whole) if whole else 0


def figures(stats):
    def hours(key):
        return round(stats[key] / 3600, 2)

    return {
        "sessions": int(stats["sessions"]),
        "wall_hours": hours("wall"),
        "test_runs": int(stats["runs"]),
        "test_hours": hours("run_s"),
        "test_running_share_pct": share(stats["test_wall"], stats["wall"]),
        "test_only_share_pct": share(stats["test_only_wall"], stats["wall"]),
        "unknown_end_test_hours": hours("unknown_s"),
        "breadth": {scope: {"runs": int(stats[f"{scope}_runs"]), "hours": hours(f"{scope}_s")}
                    for scope in ("whole-suite", "package", "narrow")},
        "reruns_no_edit": {"runs": int(stats["rerun_runs"]), "hours": hours("rerun_s")},
        "scaffold_in_satellite": {"runs": int(stats["satellite_runs"]), "hours": hours("satellite_s"),
                                  "runs_with_selection": int(stats["selection_runs"]),
                                  "checks_ran": int(stats["checks_ran"]),
                                  "checks_listed": int(stats["checks_listed"])},
        "scaffold_in_satellite_no_agents_change": {"runs": int(stats["untouched_runs"]),
                                                   "hours": hours("untouched_s")},
    }


def collect(roots, window, label, is_satellite):
    overall = defaultdict(float)
    by_project = defaultdict(lambda: defaultdict(float))
    jobs, unreadable_files = find_trees(roots, window)
    names = [name for *_, name in jobs]
    work = [(main, subs, window, is_satellite(name)) for main, subs, window, name in jobs]
    with ProcessPoolExecutor(WORKERS) as pool:
        for name, (stats, bad) in zip(names, pool.map(tree_stats, work, chunksize=4)):
            unreadable_files += bad
            for key, value in stats.items():
                overall[key] += value
                by_project[name][key] += value
    top = sorted(by_project.items(), key=lambda item: -item[1]["wall"])[:TOP_PROJECTS]
    return {
        "window": label,
        "overall": figures(overall),
        "projects": {name: figures(stats) for name, stats in top},
        "unreadable_lines": int(overall["unreadable_lines"]),
        "unreadable_files": unreadable_files,
    }


def render(report):
    def block(label, f):
        b, s = f["breadth"], f["scaffold_in_satellite"]
        return [
            f"{label}: {f['sessions']} sessions, {f['wall_hours']} h wall; "
            f"{f['test_runs']} test runs, {f['test_hours']} h",
            f"  test running {f['test_running_share_pct']}% of wall; only waiting on tests "
            f"{f['test_only_share_pct']}%; background tests with no known end {f['unknown_end_test_hours']} h",
            "  breadth: " + ", ".join(f"{k} {v['runs']} runs / {v['hours']} h" for k, v in b.items()),
            f"  reruns with no edit since the same command: {f['reruns_no_edit']['runs']} runs / "
            f"{f['reruns_no_edit']['hours']} h",
            f"  scaffold checks in satellites: {s['runs']} runs / {s['hours']} h; "
            f"{s['runs_with_selection']} report a selection, {s['checks_ran']} of {s['checks_listed']} checks ran; "
            f"nothing under .agents/ changed since the previous run: "
            f"{f['scaffold_in_satellite_no_agents_change']['runs']} runs / "
            f"{f['scaffold_in_satellite_no_agents_change']['hours']} h",
        ]

    lines = [f"Test time, {report['window']}"] + block("overall", report["overall"])
    for name, f in report["projects"].items():
        lines += [""] + block(name, f)
    if report["unreadable_lines"] or report["unreadable_files"]:
        lines += ["", f"skipped {report['unreadable_lines']} unparseable lines and "
                      f"{len(report['unreadable_files'])} unreadable files"]
        lines += [f"  {entry}" for entry in report["unreadable_files"]]
    return "\n".join(lines)


def parse_day(text, name):
    try:
        return datetime.datetime.strptime(text, "%Y-%m-%d").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        raise SystemExit(f"time-in-tests: {name} must be YYYY-MM-DD, got {text!r}")


def parse_args(argv, now):
    parser = argparse.ArgumentParser(description="How much agent time goes to tests, from session transcripts (read-only).")
    parser.add_argument("--days", type=float, help="the last N days; shorthand for a window ending now")
    parser.add_argument("--since", help="first day of the window, YYYY-MM-DD (UTC)")
    parser.add_argument("--until", help="last day of the window, YYYY-MM-DD (UTC), inclusive; default: no end")
    parser.add_argument("--root", action="append", default=[],
                        help="a Claude projects folder; repeatable (default: ~/.claude/projects and ~/.claude-personal/projects)")
    parser.add_argument("--satellite-doc", help=f"the document naming the satellites (default: the nearest {SATELLITE_DOC})")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    if (args.days is None) == (args.since is None) or (args.days is not None and args.until):
        raise SystemExit("time-in-tests: pass --days N, or --since DAY with an optional --until DAY")
    if args.days is not None:
        args.window = Window(now - args.days * 86400, float("inf"))
        args.label = f"the last {args.days:g} days"
    else:
        first = parse_day(args.since, "--since")
        last = parse_day(args.until, "--until") if args.until else None
        if last is not None and last < first:
            raise SystemExit("time-in-tests: --until is before --since")
        args.window = Window(first.timestamp(), (last + datetime.timedelta(days=1)).timestamp() if last else float("inf"))
        args.label = f"{args.since} to {args.until or 'now'}"
    args.root = args.root or [p for p in map(os.path.expanduser, DEFAULT_ROOTS) if os.path.isdir(p)]
    missing = [r for r in args.root if not os.path.isdir(r)]
    if missing or not args.root:
        raise SystemExit(f"time-in-tests: not a directory: {', '.join(missing) or 'no projects folder found'}; pass --root DIR")
    return args


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv, time.time())
    report = collect(args.root, args.window, args.label, satellite_matcher(args.satellite_doc or find_satellite_doc()))
    print(json.dumps(report, indent=2) if args.json else render(report))
    return 0


if __name__ == "__main__":
    sys.exit(main())
