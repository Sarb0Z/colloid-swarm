#!/usr/bin/env bash
# Policy: after a slow foreground shell command, tell the agent how long it took
# and the time, so it looks for a shorter way before running it again.
#
# Events: PostToolUse and PostToolUseFailure on Bash, for every agent.
#
# Input  (stdin JSON): {"project_dir", "event", "duration_ms", "background"}
# Output: one additionalContext object for a command of hooks.command_time.seconds
#         (60) or longer, nothing otherwise (hooks/lib/command_time.py). Never
#         blocks: a failure is reported on stderr and the exit status is 0.
#         Toggle: hooks.command_time.enabled.
#
# Cost: this runs after every Bash call, so a command under FLOOR_MS leaves
# before a second python starts; a limit set below that counts as 10 seconds.
set -uo pipefail

FLOOR_MS=10000
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
payload="$(cat)"

[[ "$payload" =~ \"duration_ms\":\ ([0-9]+) ]] || exit 0
(( 10#${BASH_REMATCH[1]} >= FLOOR_MS )) || exit 0

printf '%s' "$payload" | python3 "$repo/.agents/hooks/lib/command_time.py" "$repo/.agents/config.json" \
  || echo "command-time: the time note failed, so this command's length is not shown" >&2
exit 0
