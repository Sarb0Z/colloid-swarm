#!/usr/bin/env bash
# Engine-agnostic policy: the status strip's `tests` and `callers` readouts.
#
# Input (stdin JSON): {"project_dir", "event", "session_id", "transcript_path",
#   "agent_id", "tool_name", "command", "run_in_background", "files",
#   "tool_response", "background_task_id", "error"}
# Output: none; the readouts are files (hooks/lib/readout.py). Never a gate:
# every failure is reported on stderr and the exit status is 0.
#
#   PostToolUse / PostToolUseFailure on Bash  a test run writes `tests pass` or
#                                             `tests fail`
#   PostToolUse on Edit|Write|MultiEdit       a code file after a test run
#                                             writes `tests stale`
#   Stop (async)                              the session's edited .py files go
#                                             to removed-callers.py; `callers`
#   Rules and the readout texts: hooks/lib/task_readouts.py. Toggle:
#   hooks.status_strip.enabled.
#
# This script runs on every Bash and editor call of the lead, so it leaves
# before any python when the call cannot matter: a subagent's call, a command
# with no runner word, an edit of a file that is not code or before any test
# run, a Stop with no edit ledger. Only a call that can matter starts python.

set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
payload="$(cat)"

field() {  # <name> -> the string value of a top-level field, up to its closing quote
  local rest="${payload#*\"$1\": \"}"
  [[ "$rest" == "$payload" ]] && return 0
  printf '%s' "${rest%%\"*}"
}

[[ "$payload" == *'"agent_id": ""'* ]] || exit 0
session="$(field session_id)"
[[ -n "$session" ]] || exit 0

# The ledger key edit-record.sh uses: cksum of the session id.
key="$(printf '%s' "$session" | cksum | tr -d ' ')"

case "$payload" in
  *'"event": "Stop"'*)
    [[ -f "$repo/.agents/.wrap-edits-$key" ]] || exit 0
    ;;
  *'"tool_name": "Bash"'*)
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
