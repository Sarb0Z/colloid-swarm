#!/usr/bin/env python3
"""Print the current turn's last assistant message in a JSONL transcript.

Usage: last-message.py <transcript-path> [--skip-prompt-file <path>] [--opening-prompt-file <path>]

--skip-prompt-file names a file holding the prompt being submitted: when the
transcript already ends on that typed row, it is skipped, so the reply judged
is the one before it. --opening-prompt-file receives the text of the typed row
the judged reply answered.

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
cost is the size of the current turn, not of the session.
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
    args = sys.argv[1:]
    options = {"--skip-prompt-file": None, "--opening-prompt-file": None}
    while len(args) >= 3 and args[-2] in options:
        options[args[-2]] = args[-1]
        args = args[:-2]
    if len(args) != 1:
        raise SystemExit("last-message.py: usage: last-message.py <transcript-path> "
                         "[--skip-prompt-file <path>] [--opening-prompt-file <path>]")
    skip = None
    try:
        if options["--skip-prompt-file"]:
            with open(options["--skip-prompt-file"], encoding="utf-8") as handle:
                skip = handle.read()
        _, texts, opening = reader().read_turn(args[0], newest_only=True, skip_prompt=skip)
    except OSError:
        return 0
    if options["--opening-prompt-file"]:
        with open(options["--opening-prompt-file"], "w", encoding="utf-8") as handle:
            handle.write(opening)
    print(texts[0] if texts else "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
