#!/usr/bin/env python3
"""Wait beside an idle session and wake it once for each agent that went silent
or runs too long, and each background command that runs too long.

Usage: stall_watch.py <config.json> <adapter pid> <seconds between looks>
Input  (stdin JSON): {"event": "Stop"|"SessionEnd", "project_dir", "session_id",
                      "transcript_path", "last_assistant_message", "background_tasks"}
Output: exit WAKE with the text for the session on stderr; exit 0 with nothing
to say. `hooks/policy/stall-watch.sh` turns WAKE into the exit 2 that Claude
Code's `asyncRewake` reads as "wake this session".

One look every POLL seconds, until the session becomes active, another waiter
takes over, the session or Claude Code ends, or MAX_SECONDS pass. SessionEnd,
which `/clear` fires too while Claude Code lives on, takes the session from its
waiter. A look that fails is tried again:

* An agent is silent once its own transcript has had no new message for
  `hooks.stall_watch.minutes`; an agent waiting on the operator (agent_waits.py)
  is not. A command is overdue that long after a waiter first saw it, since the
  Stop payload gives no start time. A line that waits on a server
  (server_command.py) is left out.
* An agent runs too long at AGENT_LIMITS times that limit after a waiter first
  saw it, however busy it looks: one that retries or polls in short steps is
  never silent.
* All of it is counted on `time.monotonic()`, which every process of one boot
  shares and which stands still while the machine sleeps. An agent's silence
  runs from the first look that saw its newest message, so what passed before
  any waiter ran is not counted.
* An idle session keeps writing to its own transcript, so only a user or
  assistant message or a queued prompt (a task notification is one) stamped
  after this waiter's start is activity, and the ended turn's own last message,
  which may be written late, is not.
* A headless run (`claude -p`) is not watched: nobody sits idle beside it, and it
  does not exit before its hooks have, so a waiter would hold it open.

`.agents/.readout/.stall-watch-<session>` holds {"owner", "items": {task id:
{"since", "at", "record", "told"}}}, replaced whole under a lock as agent_waits.py's
record is. A new waiter takes the ownership and keeps the items, so neither an
agent's silence nor any item's age starts again when the operator types. An
item is marked told before the session is woken, and is not named again until a
turn has ended without it.
"""

from __future__ import annotations

import contextlib
import fcntl
import io
import json
import os
import subprocess
import sys
import time
import uuid
from datetime import datetime
from pathlib import Path
from typing import Callable

import agent_effects
import agent_records
import agent_sessions
import agent_waits
import config
from agent_activity import clean as clean_name
from server_command import waits_on_server

WAKE = 10
DEFAULT_MINUTES = 10
AGENT_LIMITS = 3
MAX_SECONDS = 2 * 3600
PS_SECONDS = 5
FAILED_LOOKS = 3  # this many in a row are let pass; the next one ends the watch

OPENING = "From your own stall-watch hook (.agents/hooks/policy/stall-watch.sh):"
REQUEST = ("Look at it now and tell the user in one or two lines what it is doing and the clock time you expect it "
           "to finish. If it is stuck, or a faster way exists, stop it and take that way, but only when you started "
           "it and it can be rerun without losing work. Otherwise leave it running and ask.")


def transcript_of(agent: str, session_transcript: str) -> bytes:
    """The agent's transcript, empty before its first message."""
    try:
        return Path(agent_waits.agent_transcript(session_transcript, agent)).read_bytes()
    except FileNotFoundError:
        return b""


def watched(tasks: list, session_transcript: str) -> dict[str, dict]:
    """The running agents and commands to watch of a Stop payload's `background_tasks`, {id: task}.

    The payload lists the agents' commands beside the lead's and names no owner. A command is left
    to its agent while that agent runs, since the agent's silence covers it. An agent that ended its
    turn to wait for its own command is no longer listed, so then the command is all there is to see."""
    running = [task for task in tasks if task.get("status") == "running"]
    agents = [task for task in running if task["type"] == "subagent"]
    commands = [task for task in running if task["type"] == "shell" and not waits_on_server(task.get("command") or "")]
    spoken = b"".join(transcript_of(agent["id"], session_transcript) for agent in agents) if commands else b""
    return {task["id"]: task for task in [*agents, *(task for task in commands if task["id"].encode() not in spoken)]}


class Session:
    """The session's transcript from this waiter's start on."""

    def __init__(self, transcript: Path, last_message: str) -> None:
        self.path, self.last_message = transcript, last_message.strip()
        # The size is read first, so no record stamped after `started` lies before it.
        self.offset = transcript.stat().st_size
        self.started = time.time()

    def _own_last(self, record: dict) -> bool:
        # Claude Code writes one record per block, so the message's thinking comes as a record of
        # its own. A new turn is never thinking alone: its prompt is written first.
        return all(block["type"] in ("thinking", "redacted_thinking")
                   or block["type"] == "text" and block["text"].strip() in self.last_message
                   for block in record["message"]["content"])

    def _counts(self, record: dict) -> bool:
        kind = record.get("type")
        if kind == "queue-operation":
            wanted = record.get("operation") == "enqueue"
        else:
            wanted = kind == "user" or (kind == "assistant" and not self._own_last(record))
        return wanted and datetime.fromisoformat(record["timestamp"]).timestamp() > self.started

    def active(self) -> bool:
        """Whether anyone has spoken since the last call; the last line may still be being written."""
        with open(self.path, "rb") as stream:
            stream.seek(self.offset)
            data = stream.read()
        end = data.rfind(b"\n") + 1
        spoken = any(self._counts(json.loads(line)) for line in data[:end].splitlines() if line.strip())
        self.offset += end  # only now, so a line that could not be read is read again
        return spoken


class Ledger:
    """The session's state file, read, changed and replaced whole under its lock."""

    def __init__(self, agents_dir: Path, session: str) -> None:
        self.path = agents_dir / ".readout" / f".stall-watch-{clean_name(session)}"
        self.path.parent.mkdir(parents=True, exist_ok=True)

    @contextlib.contextmanager
    def held(self):
        """The state, written back when the block ends without an error."""
        with open(self.path.with_name(self.path.name + ".lock"), "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                state = json.loads(self.path.read_text())
            except FileNotFoundError:
                state = {"owner": "", "items": {}}
            yield state
            agent_effects.write_atomic(self.path, json.dumps(state, separators=(",", ":")))


def newest_messages(tasks: dict[str, dict], transcript: str) -> dict[str, float | None]:
    """When each watched agent last wrote a message; None before its first."""
    found = {}
    for task_id, task in tasks.items():
        if task["type"] == "subagent":
            try:
                found[task_id] = agent_records.how_it_ends(Path(agent_waits.agent_transcript(transcript, task_id)))["newest"]
            except FileNotFoundError:
                found[task_id] = None
    return found


def observe(items: dict, tasks: dict[str, dict], newest: dict[str, float | None], waiting: set[str], now: float) -> None:
    """Bring the ledger's items up to this look: `since` is when an item was first seen, and `at` is
    where its silence counts from (for a command, which writes no messages, the two are one). Both
    start again while the agent waits on the operator, whose time is not the agent's."""
    for task_id in tasks:
        item = items.setdefault(task_id, {"since": now, "at": now, "record": newest.get(task_id), "told": False})
        if task_id in waiting:
            item.update(since=now, at=now)
        elif newest.get(task_id) != item["record"]:
            item.update(at=now, record=newest.get(task_id))


def complaint(task: dict, item: dict, minutes: float, now: float) -> str | None:
    """What to tell the session about this item, or None while it is within its limits."""
    name = agent_waits.clean(task.get("description") or task.get("command") or task["id"])
    stalled = now - item["at"] >= minutes * 60
    if task["type"] != "subagent":
        return f"{name} has been running for over {minutes:g} minutes." if stalled else None
    if stalled:
        return f"{name} has shown no activity for {minutes:g} minutes."
    if now - item["since"] >= AGENT_LIMITS * minutes * 60:
        return (f"{name} has been running for over {AGENT_LIMITS * minutes:g} minutes: "
                "read its last steps for what it keeps waiting on or retrying.")
    return None


def watch(payload: dict, minutes: float, poll: float, host_alive: Callable[[], bool],
          operator_waits: Callable[[Path], set[str]]) -> str | None:
    """The text to wake the session with, or None when there is nothing to wake it for."""
    tasks, agents_dir = watched(payload["background_tasks"], payload["transcript_path"]), Path(payload["project_dir"]) / ".agents"
    ledger = Ledger(agents_dir, payload["session_id"])
    if not tasks and not ledger.path.exists():
        return None
    session = Session(Path(payload["transcript_path"]), payload["last_assistant_message"])
    me, ends, agents = uuid.uuid4().hex, time.monotonic() + MAX_SECONDS, any(task["type"] == "subagent" for task in tasks.values())

    def look(first: bool) -> list[str] | None:
        """What to wake the session with now, or None when this waiter is to leave."""
        if not first and (not host_alive() or time.monotonic() > ends):
            return None
        newest = newest_messages(tasks, payload["transcript_path"])
        waiting = operator_waits(agents_dir) if agents else set()
        with ledger.held() as state:
            if first:
                state["owner"] = me
                # An item the turn ended without is over: an agent resumed later starts afresh.
                state["items"] = {task_id: item for task_id, item in state["items"].items() if task_id in tasks}
            elif state["owner"] != me:
                return None
            now = time.monotonic()
            observe(state["items"], tasks, newest, waiting, now)
            untold = [task_id for task_id in tasks if not state["items"][task_id]["told"]]
            if not untold or session.active():
                return None
            # Not on the first look: the turn that just ended has told the user where things stand.
            if first:
                return []
            complaints = {task_id: complaint(tasks[task_id], state["items"][task_id], minutes, now) for task_id in untold}
            due = {task_id: text for task_id, text in complaints.items() if text}
            for task_id in due:
                state["items"][task_id]["told"] = True
        return list(due.values())

    first, failed = True, 0
    while True:
        try:
            due = look(first)
        except Exception:  # whatever made a look fail may pass; what does not is raised below and reported
            failed += 1
            if failed > FAILED_LOOKS:
                raise
        else:
            if due is None:
                return None
            if due:
                return " ".join([OPENING, *due, REQUEST])
            first, failed = False, 0
        time.sleep(poll)


def release(payload: dict) -> None:
    """Take the ended session from its waiter, which leaves at its next look."""
    ledger = Ledger(Path(payload["project_dir"]) / ".agents", payload["session_id"])
    if ledger.path.exists():
        with ledger.held() as state:
            state["owner"] = ""


def waiting_on_operator(agents_dir: Path) -> set[str]:
    """The agents of this checkout whose permission prompt is open."""
    dirs = agent_records.config_dirs(Path.home(), os.environ.get("CLAUDE_CONFIG_DIR", ""))
    entries, _ = agent_sessions.registry(dirs)
    return set(agent_waits.open_waits(agents_dir, *agent_effects.liveness(entries)))


def parent_of(pid: int) -> str:
    """The pid of the process's parent, "" when the process is gone."""
    return subprocess.run(["ps", "-o", "ppid=", "-p", str(pid)], capture_output=True, text=True, timeout=PS_SECONDS).stdout.strip()


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print("usage: stall_watch.py <config.json> <adapter pid> <seconds between looks>", file=sys.stderr)
        return 1
    settings, adapter, poll = config.load(argv[0]), int(argv[1]), float(argv[2])
    headless = os.environ.get("CLAUDE_CODE_ENTRYPOINT", "").startswith("sdk")
    if headless or not config.read(settings, "hooks.stall_watch.enabled", True):
        return 0
    minutes = config.read(settings, "hooks.stall_watch.minutes", DEFAULT_MINUTES)
    if isinstance(minutes, bool) or not isinstance(minutes, (int, float)) or minutes <= 0:
        raise ValueError(f"hooks.stall_watch.minutes is {minutes!r}, not a number of minutes above 0")
    payload = json.load(sys.stdin)
    if payload["event"] == "SessionEnd":
        release(payload)
        return 0
    # Claude Code starts the adapter itself; when it dies, the adapter gets another parent.
    claude = parent_of(adapter)
    # The readers' own warnings must not stand in front of the text the session is woken with.
    warnings, text = io.StringIO(), None
    try:
        with contextlib.redirect_stderr(warnings):
            text = watch(payload, minutes, poll, lambda: parent_of(adapter) == claude, waiting_on_operator)
    finally:
        print(text or warnings.getvalue(), end="", file=sys.stderr)
    return WAKE if text else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
