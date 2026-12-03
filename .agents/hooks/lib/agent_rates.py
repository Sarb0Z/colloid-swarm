#!/usr/bin/env python3
"""Tokens per second of each running subagent of a session, for the status strip.

    agent_rates.py <repo> < payload      # the normalized hook payload of agent-rates.sh

A subagent's rate is the output tokens of its replies divided by the time it spent
producing them, tool waits left out, over its whole transcript:

    rate = sum(output_tokens) / sum(reply end - reply start)

Claude Code writes one transcript line per content block of a reply, every line of one
reply carrying the reply's `message.id` and its usage, so each id counts once. A reply
starts at the `api-request` line just before its first block (the nearest earlier line
with a timestamp when there is none) and ends at its last block's timestamp. A transcript
is read on from a stored offset, so a refresh costs what the agent wrote since the last.

Running: the agent's `meta.json` says it has not finished, the session transcript holds
no verdict on it (agent_verdicts.Parents.told, the rule the death reader uses), nothing
named it in a SubagentStop, and its transcript was written within the last
`RUNNING_SECONDS`. A refresh runs at most every `INTERVAL_SECONDS` per session, except at
SubagentStop, which drops the stopping agent and always runs.

The readout `agent-rates` (session-scoped, `stale_after` 120 s) holds one segment:
`tok/s reviewer 61 · qa-verifier 74`, at most 60 characters; the slowest entries are
dropped to fit and the segment ends `+N`. It is written empty when no agent runs.
The state is a ledger in `.agents/.readout/` (`.agent-rates-<session>`), written at every
refresh, which readout.py's prune removes when a week old.

A label is the cell's name from its `WORKLOOP CELL BRIEF — <run>/<name>` header, else a
16-character slug of its description, else its `agentType`; a repeat gets `#2`, `#3`.
"""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

import agent_activity
import agent_records as ar
import agent_verdicts as av
import readout

INTERVAL_SECONDS = 10
RUNNING_SECONDS = 120
STALE_AFTER = 120
LABEL_MAX = 16
TIMESTAMP = re.compile(rb'"timestamp":"([^"]+)"')
STOPPING = "SubagentStop"


def epoch(stamp: str) -> float:
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def new_reading() -> dict:
    """A transcript's tallies: the replies closed so far (`tokens`, `secs`), the reply being
    read (`cur`, which may still gain blocks), the api-request start waiting for its reply
    (`api`) and the last timestamp seen."""
    return {"offset": 0, "tokens": 0, "secs": 0.0, "cur": None, "api": None, "last": None}


def read_on(path: Path, state: dict) -> None:
    """Read the complete lines written since `state['offset']` into the tallies."""
    with open(path, "rb") as stream:
        if stream.seek(0, os.SEEK_END) < state["offset"]:
            state.update(new_reading())
        stream.seek(state["offset"])
        data = stream.read()
    end = data.rfind(b"\n") + 1
    state["offset"] += end
    for line in data[:end].split(b"\n"):
        is_request = b'"type":"api-request"' in line
        if not (is_request or b'"type":"assistant"' in line):
            found = TIMESTAMP.search(line)
            if found:
                state["last"] = found.group(1).decode()
            continue
        try:
            record = json.loads(line)
        except ValueError:
            continue
        stamp = record.get("timestamp")
        if not isinstance(stamp, str):
            continue
        if record.get("type") == "api-request":
            state["api"] = stamp
        elif record.get("type") == "assistant":
            take(state, record, stamp)
        state["last"] = stamp


def take(state: dict, record: dict, stamp: str) -> None:
    message = record.get("message") or {}
    message_id = message.get("id")
    usage = message.get("usage") or {}
    tokens = usage.get("output_tokens")
    if not message_id or not isinstance(tokens, int):
        return
    cur = state["cur"]
    if cur and cur["id"] == message_id:
        cur["end"] = stamp
        cur["tokens"] = max(cur["tokens"], tokens)
        return
    close(state)
    start = state["api"] or state["last"] or stamp
    state["api"] = None
    state["cur"] = {"id": message_id, "start": start, "end": stamp, "tokens": tokens}


def close(state: dict) -> None:
    cur = state["cur"]
    if cur:
        state["tokens"] += cur["tokens"]
        state["secs"] += max(0.0, epoch(cur["end"]) - epoch(cur["start"]))
        state["cur"] = None


def rate(state: dict) -> int | None:
    """Whole tokens per second over the closed replies and the one being read; None before a reply took time."""
    tokens, secs = state["tokens"], state["secs"]
    cur = state["cur"]
    if cur:
        tokens += cur["tokens"]
        secs += max(0.0, epoch(cur["end"]) - epoch(cur["start"]))
    return round(tokens / secs) if secs > 0 else None


def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:LABEL_MAX].strip("-")


def label_of(path: Path, meta: dict) -> str:
    try:
        bound = agent_activity.cell_binding(path)
    except (OSError, ValueError):
        bound = None
    return (bound[1] if bound else "") or slug(meta["description"]) or meta["type"]


def numbered(labels: list[str]) -> list[str]:
    """Repeats of a label get `#2`, `#3`, in the order given."""
    seen: dict[str, int] = {}
    out = []
    for text in labels:
        seen[text] = seen.get(text, 0) + 1
        out.append(text if seen[text] == 1 else f"{text}#{seen[text]}")
    return out


def compose(entries: list[tuple[str, int]]) -> str:
    """`tok/s a 61 · b 74` in the given order; past the segment budget the slowest entries are
    dropped and the segment ends `+N`."""
    if not entries:
        return ""
    keep = list(range(len(entries)))
    dropped = 0
    while True:
        text = "tok/s " + " · ".join(f"{entries[i][0]} {entries[i][1]}" for i in keep)
        text += f" +{dropped}" if dropped else ""
        if len(text) <= readout.SEGMENT_MAX or len(keep) == 1:
            return text
        keep.remove(min(keep, key=lambda i: (entries[i][1], -i)))
        dropped += 1


def running(path: Path, session_folder: str, agent_id: str, parents: av.Parents, now: float):
    """The agent's meta when it is running, else None."""
    meta = ar.read_meta(path)
    if meta["finished"] or now - os.stat(path).st_mtime >= RUNNING_SECONDS:
        return None
    info = {"transcript": str(path), "session": session_folder, "meta": meta}
    told = parents.told(agent_id, info)
    # A verdict newer than the agent's last write ends it; a later write is a resumed agent.
    if told and told[0] >= os.stat(path).st_mtime:
        return None
    return meta


def load(ledger: Path) -> dict:
    try:
        data = json.loads(ledger.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except (OSError, ValueError):
        pass
    return {}


def save(ledger: Path, data: dict) -> None:
    ledger.parent.mkdir(parents=True, exist_ok=True)
    handle, temp = tempfile.mkstemp(dir=ledger.parent, prefix=".write-", suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as out:
            json.dump(data, out)
        os.replace(temp, ledger)
    except BaseException:
        Path(temp).unlink(missing_ok=True)
        raise


def agents_folder(transcript_path: str, session: str) -> Path:
    path = Path(transcript_path)
    return path.parent if path.parent.name == "subagents" else path.parent / session / "subagents"


def refresh(repo: Path, session: str, event: str, agent_id: str, transcript_path: str, now: float) -> None:
    ledger = readout.folder(repo) / f".agent-rates-{readout.clean_session(session)}"
    data = load(ledger)
    if event != STOPPING and now - float(data.get("at", 0)) < INTERVAL_SECONDS:
        return
    done = set(data.get("done", []))
    if event == STOPPING and agent_id:
        done.add(agent_id)
    folder = agents_folder(transcript_path, session)
    parents = av.Parents(data.setdefault("parents", {}))
    kept: dict[str, dict] = {}
    for path in sorted(folder.glob("agent-*.jsonl")) if folder.is_dir() else []:
        aid = path.name[len("agent-"):-len(".jsonl")]
        if aid in done:
            continue
        try:
            meta = running(path, folder.parent.name, aid, parents, now)
            if meta is None:
                continue
            old = data.get("agents", {}).get(aid) or {"order": now, "label": label_of(path, meta), **new_reading()}
            read_on(path, old)
            kept[aid] = old
        except FileNotFoundError:
            continue
        except (OSError, ValueError, KeyError) as error:
            print(f"agent_rates: {path} is skipped: {error}", file=sys.stderr)
    ordered = sorted(kept, key=lambda aid: (kept[aid]["order"], aid))
    labels = numbered([kept[aid]["label"] for aid in ordered])
    entries = [(label, value) for label, aid in zip(labels, ordered) if (value := rate(kept[aid])) is not None]
    strip = compose(entries)
    readout.write(repo, "agent-rates", strip=strip, session=session, stale_after=STALE_AFTER)
    data.update(at=now, agents=kept, done=sorted(done & {p.name[6:-6] for p in folder.glob("agent-*.jsonl")}) if folder.is_dir() else [])
    save(ledger, data)


def main() -> int:
    try:
        payload = json.loads(sys.stdin.read() or "{}")
        session = str(payload.get("session_id") or "")
        if not readout.clean_session(session):
            return 0
        repo = Path(sys.argv[1])
        refresh(repo, session, str(payload.get("event") or ""), str(payload.get("agent_id") or ""),
                str(payload.get("transcript_path") or ""), time.time())
    except Exception as error:  # a readout must never block the session it describes
        print(f"agent_rates: {type(error).__name__}: {error}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
