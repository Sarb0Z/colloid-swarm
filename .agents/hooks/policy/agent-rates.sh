#!/usr/bin/env bash
# Engine-agnostic policy: tokens per second of each running subagent, as the
# session-scoped readout `agent-rates` the status strip draws on its own row.
#
# Runs on a subagent's tool batches (PostToolBatch) and on SubagentStop.
# agent_rates.py recomputes at most every 10 s per session, except at
# SubagentStop, which always runs and drops the stopping agent. The rate is
# each agent's output tokens over the time it spent producing replies, read
# from its transcript (see agent_rates.py). Switch: hooks.status_strip.enabled;
# off, nothing is written.
#
# Input (stdin JSON): {"project_dir", "event", "session_id", "agent_id", "transcript_path"}
# Output: none. A readout must never block a session: failures go to stderr, exit 0.

set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"

enabled="$(python3 "$lib/config.py" "$repo/.agents/config.json" hooks.status_strip.enabled=true)" || {
  echo "agent-rates: cannot read the status_strip toggle; nothing written" >&2
  exit 0
}
[[ "$enabled" == "no" ]] && exit 0

# The readout lives in the checkout the hook runs from, which the strip reads.
python3 "$lib/agent_rates.py" "$repo" || echo "agent-rates: agent_rates.py failed" >&2
exit 0
