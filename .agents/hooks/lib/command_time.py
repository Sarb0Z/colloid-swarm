#!/usr/bin/env python3
"""Tell the agent how long a slow command took, and what time it is now.

Usage: command_time.py <config.json>
Input  (stdin JSON): {"event": "PostToolUse"|"PostToolUseFailure",
                      "duration_ms": <number or null>, "background": bool}
Output: one additionalContext object for a command that held the agent for
hooks.command_time.seconds (60) or longer; nothing otherwise.

Claude Code leaves approval waits out of `duration_ms`. A command launched in,
or moved to, the background is still running when its call returns, so its
`duration_ms` is not how long it took, and it gets no note.
"""

import json
import sys
from datetime import datetime

import config

DEFAULT_SECONDS = 60


def length(seconds: float) -> str:
    """`45 s`, `4 min 12 s`, `1 h 4 min`."""
    whole = int(seconds)
    if whole < 60:
        return f"{whole} s"
    if whole < 3600:
        return f"{whole // 60} min {whole % 60} s"
    return f"{whole // 3600} h {whole % 3600 // 60} min"


def number(value) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def note(payload: dict, limit: float, now: datetime) -> str | None:
    took = payload.get("duration_ms")
    if payload.get("background") or not number(took) or took < limit * 1000:
        return None
    return (f"That command took {length(took / 1000)}; it is now {now:%H:%M} on {now:%a} {now.day} {now:%b}. "
            "Before running it again, find a shorter way: a narrower check, steps side by side, "
            "or the background with a time limit.")


def main(argv: list[str]) -> None:
    if len(argv) != 1:
        sys.exit("usage: command_time.py <config.json>  (a normalized payload on stdin)")
    settings = config.load(argv[0])
    if not config.read(settings, "hooks.command_time.enabled", True):
        return
    limit = config.read(settings, "hooks.command_time.seconds", DEFAULT_SECONDS)
    if not number(limit) or limit <= 0:
        raise ValueError(f"hooks.command_time.seconds is {limit!r}, not a number of seconds above 0")
    payload = json.load(sys.stdin)
    text = note(payload, limit, datetime.now())
    if text:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": payload["event"], "additionalContext": text}}))


if __name__ == "__main__":
    main(sys.argv[1:])
