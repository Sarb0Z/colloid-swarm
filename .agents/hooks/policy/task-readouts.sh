#!/usr/bin/env bash
# Engine-agnostic policy: the status strip's `tests` and `callers` readouts.
#
# Input (stdin JSON): {"project_dir", "event", "session_id", "agent_id",
#   "tool_name", "command", "run_in_background", "files", "background_task_id",
#   "interrupted", "is_interrupt", "error"}
# Output: none; the readouts are files (hooks/lib/readout.py). Never a gate:
# every failure is reported on stderr and the exit status is 0.
#
#   PostToolUse / PostToolUseFailure on Bash  the lead's test run writes
#                                             `tests pass` or `tests fail`
#   PostToolUse on Edit|Write|MultiEdit       any agent's code edit in this
#                                             checkout after a test run writes
#                                             `tests stale`
#   Stop (async)                              the session's edited .py files go
#                                             to removed-callers.py; `callers`
#   Rules and the readout texts: hooks/lib/task_readouts.py. Toggle:
#   hooks.status_strip.enabled.
#
# Cost: the adapter's normalizer is python and runs on every call the
# registration matches, so every Bash and editor call pays that start; the
# registrations are async to keep it off the turn. This script itself leaves
# before starting python when the call cannot matter: a subagent's Bash call, a
# command with no runner word, an edit of a file that is not code or before any
# test run, a Stop with no edit ledger. Only a call that can matter starts a
# second python.

set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
payload="$(cat)"

field() {  # <name> -> the string value of a top-level field, up to its closing quote
  local rest="${payload#*\"$1\": \"}"
  [[ "$rest" == "$payload" ]] && return 0
  printf '%s' "${rest%%\"*}"
}

session="$(field session_id)"
[[ -n "$session" ]] || exit 0

# The pre-filter below reads two names it does not own: the ledger key is
# edit-record.sh's (cksum of the session id, around its line 59), and the
# readout file name is readout.py's (`tests--<readout.clean_session>.json`).
# test-task-readouts.sh runs edit-record.sh into the Stop, so a drifted key fails.
key="$(printf '%s' "$session" | cksum | tr -d ' ')"

case "$payload" in
  *'"event": "Stop"'*)
    [[ "$payload" == *'"agent_id": ""'* ]] || exit 0
    [[ -f "$repo/.agents/.wrap-edits-$key" ]] || exit 0
    ;;
  *'"tool_name": "Bash"'*)
    [[ "$payload" == *'"agent_id": ""'* ]] || exit 0
    command="${payload#*\"command\": \"}"
    command="${command%%\", \"run_in_background\"*}"
    [[ "$command" =~ test|jest|rspec|phpunit|suite|check-all ]] || exit 0
    ;;
  *'"tool_name": "Edit"'* | *'"tool_name": "Write"'* | *'"tool_name": "MultiEdit"'*)
    files="${payload#*\"files\": [}"
    files="${files%%]*}"
    [[ "$files" =~ \.(py|[cm]?[jt]sx?|go|rs|rb)\" ]] || exit 0
    [[ -f "$repo/.agents/.readout/tests--${session//[^A-Za-z0-9_-]/}.json" ]] || exit 0
    ;;
  *) exit 0 ;;
esac

printf '%s' "$payload" | python3 "$repo/.agents/hooks/lib/task_readouts.py" "$repo" "$key" \
  || echo "task-readouts: the readout step failed; nothing written" >&2
exit 0
