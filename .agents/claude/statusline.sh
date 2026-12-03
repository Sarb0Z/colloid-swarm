#!/bin/bash
# Claude Code status line: the strip under the prompt. statusline.py draws it
# (identity and model on one row when the terminal is wide enough, then the
# unit readouts), so one process does the switch, the reader call and the
# layout at every refresh. Wired as the project statusLine in
# .agents/claude/settings.json; hooks.status_strip.enabled switches it off, and
# the person's own user status line runs instead.

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
exec python3 "$repo/.agents/claude/statusline.py" "$repo"
