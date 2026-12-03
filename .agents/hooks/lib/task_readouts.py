#!/usr/bin/env python3
"""The session's `tests` and `callers` readouts, written from hook events.

Usage: task_readouts.py <repo> <ledger-key>      # normalized payload on stdin

`tests` follows the lead's own Bash calls (a Bash payload with `agent_id`
writes nothing):
  - a test run (test_runs.py) that exits 0 writes `tests pass`; one that exits
    non-zero writes `tests fail`;
  - an interrupted run, a run that timed out, a background run, or a response
    carrying a background task id writes nothing: no result was produced;
  - an edit of a code file by any agent, in this checkout and outside another
    worktree, after a test run writes `tests stale`.

`callers` is written at Stop from the session's edit ledger
(`.agents/.wrap-edits-<ledger-key>`, written by edit-record.sh): the `.py`
files of this tree the session edited go to removed-callers.py, and the result
is `N callers open`, `callers ?` when that check fails, or an empty strip
(the readout is cleared) when no removed definition is still called.

The `hooks.status_strip.enabled` toggle off writes nothing. A hook that must
not block: every failure goes to stderr and the exit status stays 0.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import config  # noqa: E402
import readout  # noqa: E402
import test_runs  # noqa: E402

OTHER_TREES = (".agents/worktrees/", ".claude/worktrees/")
CHECK_TIMEOUT = 60


def tests_text(repo, session):
    """The session's current `tests` strip, empty when none was written."""
    own = readout.clean_session(session)
    for record in readout.visible(repo, session):
        if record.readable and record.name == "tests" and record.session == own:
            return record.strip
    return ""


def after_bash(repo, session, payload):
    if payload.get("run_in_background") or payload.get("background_task_id"):
        return
    # No result: the person or the Bash time limit ended the run.
    if payload.get("is_interrupt") or payload.get("interrupted") or "Command timed out" in (payload.get("error") or ""):
        return
    command = payload.get("command")
    if not isinstance(command, str) or not test_runs.is_test_run(command):
        return
    failed = payload.get("event") == "PostToolUseFailure"
    readout.write(repo, "tests", strip="tests fail" if failed else "tests pass", session=session)


def in_this_checkout(repo, name):
    """Whether an edited file lies in this checkout and in no other worktree."""
    absolute = os.path.realpath(name if os.path.isabs(name) else os.path.join(repo, name))
    relative = os.path.relpath(absolute, os.path.realpath(repo)).replace(os.sep, "/")
    return not (relative == ".." or relative.startswith("../") or relative.startswith(OTHER_TREES))


def after_edit(repo, session, payload):
    files = [name for name in payload.get("files") or [] if isinstance(name, str)]
    if not any(test_runs.is_code(name) and in_this_checkout(repo, name) for name in files):
        return
    if tests_text(repo, session) in ("", "tests stale"):
        return
    readout.write(repo, "tests", strip="tests stale", session=session)


def edited_py(repo, key):
    """Absolute paths of the .py files of this tree the session's ledger names."""
    try:
        with open(os.path.join(repo, ".agents", f".wrap-edits-{key}"), encoding="utf-8") as ledger:
            lines = ledger.read().splitlines()
    except FileNotFoundError:
        return []
    found = {}
    for line in lines:
        _, _, name = line.partition("\t")
        if not name.endswith(".py") or name.startswith(OTHER_TREES):
            continue
        path = os.path.join(repo, name)
        if os.path.isfile(path):
            found[path] = None
    return list(found)


def callers_text(repo, paths):
    """`N callers open`, or "" when none, or `callers ?` when the check fails."""
    try:
        done = subprocess.run(
            [sys.executable, os.path.join(HERE, "removed-callers.py"), "--json", repo],
            input="\n".join(paths) + "\n", capture_output=True, text=True, timeout=CHECK_TIMEOUT,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"task-readouts: removed-callers.py did not run: {error}", file=sys.stderr)
        return "callers ?"
    if done.returncode != 0:
        print(f"task-readouts: removed-callers.py failed: {done.stderr.strip()}", file=sys.stderr)
        return "callers ?"
    try:
        answer = json.loads(done.stdout)
        names, sites = answer["names"], answer["sites"]
        if not isinstance(names, list) or isinstance(sites, bool) or not isinstance(sites, int):
            raise ValueError("unexpected shape")
    except (ValueError, KeyError, TypeError) as error:
        print(f"task-readouts: removed-callers.py answered {done.stdout.strip()[:80]!r}: {error}", file=sys.stderr)
        return "callers ?"
    return f"{sites} callers open" if sites > 0 else ""


def at_stop(repo, session, key):
    paths = edited_py(repo, key)
    if paths:
        readout.write(repo, "callers", strip=callers_text(repo, paths), session=session)


def main():
    repo, key = sys.argv[1], sys.argv[2]
    payload = json.loads(sys.stdin.read() or "{}")
    session = payload.get("session_id")
    event, tool = payload.get("event"), payload.get("tool_name")
    # Test runs and callers follow the lead; an edit by any agent stales `tests`.
    edit_tool = tool in ("Edit", "Write", "MultiEdit")
    if (payload.get("agent_id") and not edit_tool) or not isinstance(session, str) or not session:
        return 0
    if not config.read(config.load(os.path.join(repo, ".agents", "config.json")), "hooks.status_strip.enabled", True):
        return 0
    if event == "Stop":
        at_stop(repo, session, key)
    elif tool == "Bash" and event in ("PostToolUse", "PostToolUseFailure"):
        after_bash(repo, session, payload)
    elif edit_tool and event == "PostToolUse":
        after_edit(repo, session, payload)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:  # a recorder, never a gate
        print(f"task-readouts: {type(error).__name__}: {error}; no readout written", file=sys.stderr)
        sys.exit(0)
