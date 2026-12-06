#!/usr/bin/env python3
"""Fingerprint the saved state a QA cell must leave alone, and report a change.

Usage: state_fingerprint.py hook          a normalized hook payload on stdin
       state_fingerprint.py take <tree>   print the fingerprint of the tree's `qa.state_paths`

`qa.state_paths` (read from the tree's policy.json by tests_policy.py) lists
globs over data, saved state, fixtures and seed rows a verifier must not change
to get past an obstacle. A glob is relative to the cell's tree, or absolute, or
starts with `~`. The fingerprint is each match's size and SHA-256, for at most
5,000 files and 2 GB; past either the state is "over limit", a coverage gap the
report names.

The hook (qa-fingerprint.sh) keeps one record per QA cell under
`.agents/.readout/fingerprints/`, keyed by the dispatching call's `tool_use_id`:

  PreToolUse Agent        a QA cell (subagent_type qa-verifier, or `QA` as a whole
                          word on the prompt's first line) is fingerprinted: state
                          `dispatched`. No `qa.state_paths` says so, at once.
  PostToolUse Agent       `completed` compares and closes; `async_launched` moves
  PostToolUseFailure      the record to `open` and keeps the cell's `agentId`; a
                          `denied` or `failed` status, or a failure, compares and
                          closes too (a dispatch that never started compares equal
                          and reports nothing). A record still `dispatched` at the
                          next PostToolBatch or UserPromptSubmit had no closing hook
                          (another hook denied the call) and is compared and closed.
  UserPromptSubmit        a `<task-notification>` prompt names the finished cell's
                          `<tool-use-id>`: an `open` record is compared and closed.
  PostToolBatch,          an `open` record whose cell has ended (its transcript
  UserPromptSubmit        ends on an interruption, an answer, a handback or an API
                          error) with no result delivered is compared and closed
                          as orphaned.
  StopFailure             the cell's `agent_id` finds its record by the stored
                          `agentId`, else by `toolUseId` in
                          `subagents/agent-<agent_id>.meta.json`; compared, reported
                          and rebaselined, and the record stays: a cell can recover.
  PostToolUse TaskStop    the stopped cell's `task_id` finds its record the same
                          way; compared and closed as orphaned.

A comparison writes one pending report; the lead's next UserPromptSubmit or
PostToolBatch carries it as context and deletes it, so each changed path is
reported once per snapshot. SubagentStop compares nothing: it also fires on a
wait. Writes by the lead or an overlapping cell during a run are attributed to
that run, a named gap. Never blocks: a failure goes to stderr and the exit is 0.
"""

import hashlib
import json
import os
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import agent_records
import cell_markers
import tests_policy

MAX_FILES = 5000
MAX_BYTES = 2 * 1024 ** 3
LISTED = 20
STALE_SECONDS = 3 * 24 * 3600
STORE = os.path.join(".agents", ".readout", "fingerprints")
UNCONFIGURED = "no qa.state_paths configured; state not fingerprinted"
QA_WORD = re.compile(r"(?<![A-Za-z0-9_])QA(?![A-Za-z0-9_])")
ID = re.compile(r"[^A-Za-z0-9_-]")
TOOL_USE_ID = re.compile(r"<tool-use-id>\s*([^<\s]+)\s*</tool-use-id>")
STATUS = re.compile(r"<status>\s*([^<\s]+)\s*</status>")
GLOB_CHARS = re.compile(r"[*?\[]")


class OverLimit(Exception):
    """More than MAX_FILES files or MAX_BYTES bytes match the state globs."""


def clean(value):
    return ID.sub("", str(value or ""))


def is_qa(tool_input):
    if tool_input.get("subagent_type") == "qa-verifier":
        return True
    first = str(tool_input.get("prompt") or "").split("\n", 1)[0]
    return bool(QA_WORD.search(first))


def expand(tree, pattern):
    """(base directory, key prefix, regex) for one glob. Matches are keyed by
    their path relative to the tree, or by the absolute path for an absolute
    or `~` glob."""
    pattern = os.path.expanduser(pattern)
    absolute = os.path.isabs(pattern)
    full = pattern if absolute else os.path.join(tree, pattern)
    literal = []
    for part in full.split("/"):
        if GLOB_CHARS.search(part):
            break
        literal.append(part)
    base = "/".join(literal) or "/"
    if literal == full.split("/"):
        base = os.path.dirname(full) or "/"
    return base, full, absolute


def fingerprint(tree, globs):
    """{key: [size, sha256]} of every file the globs match. Raises OverLimit."""
    found = {}
    for pattern in globs:
        base, full, absolute = expand(tree, pattern)
        regex = tests_policy.glob_regex(full)
        walk = [(base, [], [os.path.basename(full)])] if os.path.isfile(full) else os.walk(base)
        for here, dirs, names in walk:
            dirs[:] = [d for d in dirs if d != ".git"]
            for name in names:
                path = os.path.join(here, name)
                if not regex.match(path):
                    continue
                key = path if absolute else os.path.relpath(path, tree).replace(os.sep, "/")
                found[key] = path
                if len(found) > MAX_FILES:
                    raise OverLimit()
    sizes, total = {}, 0
    for key, path in found.items():
        try:
            sizes[key] = os.stat(path).st_size
        except OSError:
            sizes[key] = -1
        total += max(sizes[key], 0)
        if total > MAX_BYTES:
            raise OverLimit()
    out = {}
    for key, path in sorted(found.items()):
        digest = hashlib.sha256()
        try:
            with open(path, "rb") as handle:
                for block in iter(lambda: handle.read(1 << 20), b""):
                    digest.update(block)
            out[key] = [sizes[key], digest.hexdigest()]
        except OSError:
            out[key] = [sizes[key], "unreadable"]
    return out


def compare(before, after):
    """Changed paths as (kind, path), sorted by path."""
    changes = []
    for key in sorted(set(before) | set(after)):
        if key not in before:
            changes.append(("added", key))
        elif key not in after:
            changes.append(("removed", key))
        elif before[key] != after[key]:
            changes.append(("modified", key))
    return changes


# ── records ──────────────────────────────────────────────────────────────────

def store_dir(project):
    return os.path.join(project, STORE)


def record_path(project, tool_use_id):
    return os.path.join(store_dir(project), f"{clean(tool_use_id)}.json")


def report_path(project, tool_use_id):
    return os.path.join(store_dir(project), f"{clean(tool_use_id)}.report")


def write_json(path, document):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temp = f"{path}.{os.getpid()}.tmp"
    with open(temp, "w", encoding="utf-8") as handle:
        json.dump(document, handle)
    os.replace(temp, path)


def read_json(path):
    try:
        with open(path, encoding="utf-8") as handle:
            document = json.load(handle)
    except (OSError, ValueError):
        return None
    return document if isinstance(document, dict) else None


def remove(path):
    try:
        os.remove(path)
    except OSError:
        pass


def records(project, session):
    """Every record of this session, as (tool_use_id, record)."""
    out = []
    try:
        names = sorted(os.listdir(store_dir(project)))
    except OSError:
        return out
    for name in names:
        if name.endswith(".json"):
            record = read_json(os.path.join(store_dir(project), name))
            if record and record.get("session") == session:
                out.append((name[:-5], record))
    return out


def prune(project):
    """Remove files a dead session left behind."""
    try:
        names = os.listdir(store_dir(project))
    except OSError:
        return
    now = time.time()
    for name in names:
        path = os.path.join(store_dir(project), name)
        try:
            if now - os.path.getmtime(path) > STALE_SECONDS:
                os.remove(path)
        except OSError:
            pass


# ── reports ──────────────────────────────────────────────────────────────────

def describe(record, how):
    label = record.get("label") or "QA cell"
    return f"{label} ({how})" if how else label


def changed_text(record, changes, how):
    shown = [f"{kind} {path}" for kind, path in changes[:LISTED]]
    if len(changes) > LISTED:
        shown.append(f"and {len(changes) - LISTED} more")
    head = f"QA STATE CHANGED: {describe(record, how)} left {len(changes)} path(s) under qa.state_paths different from before it ran"
    return head + ": " + "; ".join(shown) + ". A verifier must not change state to get past an obstacle; check each change and restore it or tell the operator."


def over_limit_text(record):
    return (f"QA STATE NOT FULLY FINGERPRINTED: {describe(record, '')} matches more than {MAX_FILES:,} files or "
            f"{MAX_BYTES // 1024 ** 3} GB under qa.state_paths (over limit), so a change to that state cannot be "
            "detected. This is a coverage gap; narrow qa.state_paths or check the state by hand.")


def queue_report(project, tool_use_id, record, text):
    write_json(report_path(project, tool_use_id), {"session": record.get("session"), "text": text})


def close(project, tool_use_id, record, how):
    """Compare a record's fingerprint with the state now, queue the report, delete the record."""
    remove(record_path(project, tool_use_id))
    if record.get("over_limit"):
        queue_report(project, tool_use_id, record, over_limit_text(record))
        return
    try:
        now = fingerprint(record["tree"], record["globs"])
    except OverLimit:
        queue_report(project, tool_use_id, record, over_limit_text(record))
        return
    changes = compare(record.get("files") or {}, now)
    if changes:
        queue_report(project, tool_use_id, record, changed_text(record, changes, how))


def deliver(project, session):
    """The text of every pending report of this session; each is deleted as read."""
    texts = []
    try:
        names = sorted(os.listdir(store_dir(project)))
    except OSError:
        return texts
    for name in names:
        if name.endswith(".report"):
            path = os.path.join(store_dir(project), name)
            report = read_json(path)
            if report and report.get("session") == session and isinstance(report.get("text"), str):
                texts.append(report["text"])
                remove(path)
    return texts


# ── events ───────────────────────────────────────────────────────────────────

def cell_tool_use_id(payload, agent_id):
    """The dispatching call's id for a cell, from Claude Code's own record of it."""
    transcript, session, agent = payload.get("transcript_path"), clean(payload.get("session_id")), clean(agent_id)
    if not (transcript and session and agent):
        return ""
    meta = read_json(os.path.join(os.path.dirname(transcript), session, "subagents", f"agent-{agent}.meta.json"))
    return clean((meta or {}).get("toolUseId"))


def snapshot(project, payload, tool_input):
    """PreToolUse on Agent: the context to add, or ''."""
    tool_use_id = clean(payload.get("tool_use_id"))
    if not tool_use_id or not is_qa(tool_input):
        return ""
    tree = tests_policy.tree_of(payload.get("cwd") or project) or project
    try:
        globs = tests_policy.load(tree).state_paths()
    except tests_policy.Unreadable as error:
        return f"QA state not fingerprinted: {error}; qa.state_paths unknown."
    if not globs:
        return UNCONFIGURED
    record = {
        "session": payload.get("session_id") or "", "tree": tree, "globs": globs, "state": "dispatched",
        "label": str(tool_input.get("description") or "").strip() or "QA cell", "created": time.time(),
    }
    try:
        record["files"] = fingerprint(tree, globs)
    except OverLimit:
        record.update(files={}, over_limit=True)
    write_json(record_path(project, tool_use_id), record)
    return ""


def after_agent(project, payload):
    """PostToolUse and PostToolUseFailure on Agent."""
    tool_use_id = clean(payload.get("tool_use_id"))
    record = read_json(record_path(project, tool_use_id)) if tool_use_id else None
    if record is None:
        return
    status = payload.get("agent_status") or ""
    if payload.get("event") == "PostToolUse" and status == "completed":
        close(project, tool_use_id, record, "")
    elif payload.get("event") == "PostToolUse" and status == "async_launched":
        record["state"] = "open"
        record["agent_id"] = clean(payload.get("agent_started"))
        write_json(record_path(project, tool_use_id), record)
    elif payload.get("event") == "PostToolUseFailure" or status in ("denied", "failed"):
        close(project, tool_use_id, record, "dispatch failed")


def notified(project, payload):
    """UserPromptSubmit: a task notification closes the background cell it names."""
    prompt = str(payload.get("prompt") or "")
    if not prompt.startswith("<task-notification>"):
        return
    status = STATUS.search(prompt)
    ended = status.group(1) if status else "completed"
    how = "" if ended == "completed" else f"ended {ended}"
    for tool_use_id in TOOL_USE_ID.findall(prompt):
        record = read_json(record_path(project, tool_use_id))
        if record and record.get("state") == "open":
            close(project, tool_use_id, record, how)


def cell_ended(payload, agent_id):
    """True when the cell's own transcript shows it has stopped working."""
    path = cell_markers.cell_file(payload.get("transcript_path") or "", clean(payload.get("session_id")), clean(agent_id), ".jsonl")
    try:
        last = cell_markers.last_turn(path)
        if last is None:
            return False
        if cell_markers.is_interruption(last):
            return True
        return agent_records.how_it_ends(Path(path))["end"] in ("answer", "handback", "api-error")
    except FileNotFoundError:
        return False  # Claude Code writes a cell's transcript asynchronously: none yet is not an end
    except (OSError, ValueError, KeyError) as error:
        print(f"qa-fingerprint: {path} cannot be judged ({error!r}); the cell stays open", file=sys.stderr)
        return False


def sweep(project, payload):
    """Close what no hook closed: a record still `dispatched` once its batch is over
    was denied by another hook; an `open` one whose cell has ended was orphaned."""
    for tool_use_id, record in records(project, payload.get("session_id") or ""):
        if record.get("state") == "dispatched":
            close(project, tool_use_id, record, "no closing hook")
        elif record.get("state") == "open" and record.get("agent_id") and cell_ended(payload, record["agent_id"]):
            close(project, tool_use_id, record, "orphaned: the cell ended before its result reached the lead")


def record_of_agent(project, payload, agent_id):
    """(tool_use_id, record) of a cell: by the `agentId` stored at launch, else by
    the `toolUseId` in its metadata."""
    agent = clean(agent_id)
    if not agent:
        return "", None
    for tool_use_id, record in records(project, payload.get("session_id") or ""):
        if record.get("agent_id") == agent:
            return tool_use_id, record
    tool_use_id = cell_tool_use_id(payload, agent)
    return tool_use_id, (read_json(record_path(project, tool_use_id)) if tool_use_id else None)


def ended(project, payload, agent_id, how):
    tool_use_id, record = record_of_agent(project, payload, agent_id)
    if record is not None:
        close(project, tool_use_id, record, how)


def failed(project, payload, agent_id, how):
    """A cell's StopFailure: report what changed and compare from here on, but keep
    the record, since the cell may recover and write again."""
    tool_use_id, record = record_of_agent(project, payload, agent_id)
    if record is None:
        return
    if record.get("over_limit"):
        queue_report(project, tool_use_id, record, over_limit_text(record))
        return
    try:
        now = fingerprint(record["tree"], record["globs"])
    except OverLimit:
        queue_report(project, tool_use_id, record, over_limit_text(record))
        return
    changes = compare(record.get("files") or {}, now)
    if changes:
        queue_report(project, tool_use_id, record, changed_text(record, changes, how))
    record["files"] = now
    write_json(record_path(project, tool_use_id), record)


def handle(payload):
    """The hook's JSON output for a normalized payload, or ''."""
    project = payload.get("project_dir") or ""
    event, tool, session = payload.get("event"), payload.get("tool_name"), payload.get("session_id") or ""
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    if not project:
        return ""
    texts = []
    if event == "PreToolUse" and tool in ("Agent", "Task"):
        note = snapshot(project, payload, tool_input)
        if note:
            texts.append(note)
    elif event in ("PostToolUse", "PostToolUseFailure") and tool in ("Agent", "Task"):
        after_agent(project, payload)
    elif event == "PostToolUse" and tool == "TaskStop":
        ended(project, payload, tool_input.get("task_id"), "orphaned: the cell was stopped before it finished")
    elif event == "StopFailure":
        failed(project, payload, payload.get("agent_id"), "the cell died of an API error or usage limit; it may recover")
    elif event == "UserPromptSubmit":
        notified(project, payload)
        sweep(project, payload)
        texts += deliver(project, session)
    elif event == "PostToolBatch":
        sweep(project, payload)
        texts += deliver(project, session)
    if texts:
        return json.dumps({"hookSpecificOutput": {"hookEventName": event, "additionalContext": "\n".join(texts)}})
    return ""


def main(argv):
    if len(argv) == 3 and argv[1] == "take":
        try:
            print(json.dumps(fingerprint(argv[2], tests_policy.load(argv[2]).state_paths()), sort_keys=True))
        except (OverLimit, tests_policy.Unreadable) as error:
            print(f"over limit or unreadable: {error!r}", file=sys.stderr)
            return 2
        return 0
    if len(argv) == 2 and argv[1] == "hook":
        try:
            payload = json.load(sys.stdin)
            if not isinstance(payload, dict):
                return 0
            if payload.get("event") == "PreToolUse":
                prune(payload.get("project_dir") or "")
            out = handle(payload)
        except Exception as error:  # a fingerprint failure must never block the session
            print(f"qa-fingerprint: {error!r}; nothing reported", file=sys.stderr)
            return 0
        if out:
            print(out)
        return 0
    print("usage: state_fingerprint.py hook | take <tree>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
