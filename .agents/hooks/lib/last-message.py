#!/usr/bin/env python3
"""Print the current turn's last assistant message in a JSONL transcript.

Usage: last-message.py <transcript-path>

The Stop payload carries `last_assistant_message` on most engines, and a
UserPromptSubmit payload carries no reply at all; this reads the reply from a
Claude Code transcript. It returns the text of the last assistant row of the
current turn that has text, so a turn ending on a tool call still yields what
the session said before it. It never crosses the last row the user typed: a
turn with no assistant text prints an empty line, not the previous turn's
reply. Codex transcripts keep replies under `payload` in `response_item` rows,
which this does not read, so they print nothing.

The file is read from the end through turn-text.py's reader, which also defines
what a turn is (user rows, sidechain and api-request-blob rows skipped), so the
cost is the size of the last reply, not of the session.
"""

import importlib.util
import os
import sys


def reader():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "turn-text.py")
    spec = importlib.util.spec_from_file_location("turn_text", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    if len(sys.argv) != 2:
        raise SystemExit("last-message.py: usage: last-message.py <transcript-path>")
    try:
        _, texts = reader().read_turn(sys.argv[1], newest_only=True)
    except OSError:
        return 0
    print(texts[0] if texts else "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
