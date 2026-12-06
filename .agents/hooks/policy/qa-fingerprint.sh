#!/usr/bin/env bash
# Engine-agnostic policy: tell the lead when a QA cell changed the saved state
# it must leave alone.
#
# Input (stdin JSON): {"project_dir", "event", "session_id", "agent_id",
#   "tool_name", "tool_input", "tool_use_id", "transcript_path", "cwd",
#   "agent_status", "prompt"}
# Output: additionalContext JSON, or nothing. Never a gate: a failure goes to
# stderr and the exit status is 0.
#
#   PreToolUse Agent               fingerprint `qa.state_paths` for a QA cell
#   PostToolUse/Failure Agent      compare and close, keep open, or drop
#   PostToolUse TaskStop           compare a stopped background cell: orphaned
#   StopFailure (a cell's)         compare a cell that died
#   UserPromptSubmit               a task notification compares a background
#                                  cell; pending reports reach the lead
#   PostToolBatch                  pending reports reach the lead
#
# States, the report text and the limits: hooks/lib/state_fingerprint.py.
# Toggle: hooks.qa_fingerprint.enabled.

set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"

enabled="$(python3 "$lib/config.py" "$repo/.agents/config.json" hooks.qa_fingerprint.enabled=true 2>/dev/null || echo yes)"
[[ "$enabled" == "no" ]] && exit 0

python3 "$lib/state_fingerprint.py" hook || echo "qa-fingerprint: the fingerprint step failed; nothing reported" >&2
exit 0
