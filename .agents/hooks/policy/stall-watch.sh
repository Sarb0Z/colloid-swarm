#!/usr/bin/env bash
# Policy: when a turn ends with agents or commands still running, wait beside
# the idle session and wake it once for each agent that went silent and each
# command that ran past hooks.stall_watch.minutes (10), and each agent that ran
# past three times that.
#
# Events: Claude Code's Stop, main agent only, registered with `asyncRewake`: the
# hook runs in the background, never holds the turn's end, and its exit 2 wakes
# the session with what it wrote on stderr. SessionEnd, which `/clear` fires too,
# makes the session's waiter leave.
#
# Input  (stdin JSON): {"event", "project_dir", "session_id", "transcript_path",
#                       "last_assistant_message", "background_tasks"}
# Output: exit 2 and the text on stderr to wake the session; exit 0 otherwise.
#         A failure is reported on stderr and exits 0, so only stall_watch.py's
#         own code for a wake-up, 10, ever becomes 2. Rules and the state file:
#         hooks/lib/stall_watch.py. Toggle: hooks.stall_watch.enabled.
#         STALL_WATCH_POLL_SECONDS sets the seconds between looks (30).
set -uo pipefail

WAKE=10
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# $PPID is the adapter, which Claude Code itself started.
python3 "$repo/.agents/hooks/lib/stall_watch.py" "$repo/.agents/config.json" "$PPID" "${STALL_WATCH_POLL_SECONDS:-30}"
status=$?
(( status == WAKE )) && exit 2
(( status == 0 )) || echo "stall-watch: the watch ended early (exit $status), so nothing wakes this session for a stalled agent or command" >&2
exit 0
