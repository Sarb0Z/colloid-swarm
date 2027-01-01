#!/usr/bin/env python3
"""Print every assistant message of the current turn in a JSONL transcript.

Usage: turn-text.py [--turn-id | --handback-done] <transcript-path>

Messages are separated by a line holding only the record separator (U+001E),
so a reader can judge each message on its own. With --turn-id the first line
is the turn's identity: the uuid of the row that started it, or the string
"start" when the transcript holds no typed row.

The turn starts after the last row the user typed: a user row whose content is
a string, or a list holding a text block and no tool result. Tool results are
user rows too, but they are the host answering the model, not the user
speaking, so they never end a turn. Rows the host synthesizes under the user
role (Stop-hook feedback, skill preambles) carry isMeta and are skipped too,
as are sidechain rows, which belong to spawned cells. An interruption stays a
boundary: the user acted.

Only rows whose type is "user" or "assistant" are the conversation. Claude Code
also writes each API request into the transcript as api-request-blob rows,
which carry a message under the user, assistant or system role and no uuid:
they repeat earlier prompts and replies, so reading one would end the turn at
a prompt nobody just typed or put an old reply in this turn.

A Stop payload carries only the last assistant message, and a long turn buries
its claims dozens of messages earlier. This is what lets a policy judge the
turn rather than its final sentence.

The file is read from the end, because a PreToolUse gate calls this on every
tool call and a session transcript reaches tens of megabytes; the cost has to
be the size of the turn, not of the session.
"""

import json
import os
import sys

BLOCK = 1 << 16


def text_of(message):
    content = message.get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(block.get("text", "") for block in content
                         if isinstance(block, dict) and block.get("type") == "text")
    return None


def typed_by_user(message):
    content = message.get("content")
    if isinstance(content, str):
        return True
    if not isinstance(content, list):
        return False
    kinds = {block.get("type") for block in content if isinstance(block, dict)}
    return "text" in kinds and "tool_result" not in kinds


def lines_reversed(path):
    """Yield the file's lines last to first, without loading the whole file."""
    with open(path, "rb") as handle:
        handle.seek(0, os.SEEK_END)
        position = handle.tell()
        tail = b""
        while position > 0:
            step = min(BLOCK, position)
            position -= step
            handle.seek(position)
            chunk = handle.read(step) + tail
            parts = chunk.split(b"\n")
            tail = parts[0]
            for part in reversed(parts[1:]):
                yield part
        yield tail


SEPARATOR = "\n\x1e\n"
TURN_ROWS = ("user", "assistant")


def read_turn(path, newest_only=False, skip_prompt=None):
    """Return (turn_id, texts, prompt): the current turn's assistant texts,
    newest first, and the text of the typed row that opened it ("" when the
    transcript holds none).

    With skip_prompt, a typed user row at the very end of the transcript whose
    text equals it is the prompt being submitted right now, which the host may
    have written before running its hooks; it is skipped, so the turn judged is
    the one that prompt follows.

    With newest_only only the first assistant row that has text is kept. A turn with
    no assistant text yields an empty list, never an earlier turn's reply.
    """
    texts = []
    turn_id = "start"
    prompt = ""
    newest_row = True
    for raw in lines_reversed(path):
        raw = raw.strip()
        if not raw:
            continue
        try:
            row = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(row, dict) or row.get("type") not in TURN_ROWS:
            continue
        if row.get("isSidechain") or row.get("isMeta"):
            continue
        message = row.get("message") or {}
        if not isinstance(message, dict):
            continue
        role = message.get("role")
        at_end, newest_row = newest_row, False
        if role == "user" and typed_by_user(message):
            if (at_end and skip_prompt is not None
                    and (text_of(message) or "").strip() == skip_prompt.strip()):
                continue
            prompt = text_of(message) or ""
            turn_id = str(row.get("uuid") or row.get("timestamp") or "start")
            break
        if role == "assistant":
            found = text_of(message)
            if found and not (newest_only and texts):
                texts.append(found)
    return turn_id, texts, prompt


def _row_blocks(raw):
    """Return (role, content_blocks, is_typed_user) for a user/assistant transcript line, or None."""
    raw = raw.strip()
    if not raw:
        return None
    try:
        row = json.loads(raw)
    except ValueError:
        return None
    if not isinstance(row, dict) or row.get("type") not in TURN_ROWS or row.get("isMeta"):
        return None
    message = row.get("message")
    if not isinstance(message, dict):
        return None
    role = message.get("role")
    return role, message.get("content"), (role == "user" and typed_by_user(message))


def handback_done(path):
    """Return True when the current turn in a cell's transcript already ended
    in a SubagentHandback call whose tool_result was not an error.

    Reads a cell's own transcript, so sidechain rows are kept.
    """
    errored = set()
    for raw in lines_reversed(path):
        parsed = _row_blocks(raw)
        if parsed is None:
            continue
        role, content, is_typed = parsed
        if is_typed:
            break
        if not isinstance(content, list):
            continue
        if role == "user":
            errored.update(
                b["tool_use_id"] for b in content
                if isinstance(b, dict) and b.get("type") == "tool_result"
                and b.get("is_error") is True and isinstance(b.get("tool_use_id"), str)
            )
        elif role == "assistant":
            if any(
                isinstance(b, dict) and b.get("type") == "tool_use"
                and b.get("name") == "SubagentHandback"
                and not (isinstance(b.get("id"), str) and b["id"] in errored)
                for b in content
            ):
                return True
    return False


def main():
    args = sys.argv[1:]
    if args[:1] == ["--handback-done"]:
        if len(args) != 2:
            raise SystemExit("turn-text.py: usage: turn-text.py --handback-done <transcript-path>")
        try:
            print("yes" if handback_done(args[1]) else "no")
        except OSError:
            print("no")
        return 0
    with_id = args[:1] == ["--turn-id"]
    if with_id:
        args = args[1:]
    if len(args) != 1:
        raise SystemExit("turn-text.py: usage: turn-text.py [--turn-id] <transcript-path>")
    try:
        turn_id, turn, _ = read_turn(args[0])
    except OSError:
        return 0
    if with_id:
        print(turn_id)
    print(SEPARATOR.join(reversed(turn)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
