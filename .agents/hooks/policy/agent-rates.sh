#!/usr/bin/env bash
# Claude policy: tokens per second of each running subagent, as the
# session-scoped readout `agent-rates` the status strip draws on its own row. It
# reads Claude Code's transcript layout (agent_rates.py).
#
# Runs on a subagent's tool batches (PostToolBatch) and on SubagentStop.
# agent_rates.py recomputes at most every 10 s per session, except at
# SubagentStop, which always runs and drops the stopping agent. The rate is
# each agent's output tokens over the time it spent producing replies, read
# from its transcript. Switch: hooks.status_strip.enabled, read by
# agent_rates.py after its throttle check so a throttled call costs one
# interpreter; off, nothing is written.
#
# Input (stdin JSON): {"project_dir", "event", "session_id", "agent_id", "transcript_path"}
# Output: none. A readout must never block a session: failures go to stderr, exit 0.

set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
python3 "$repo/.agents/hooks/lib/agent_rates.py" "$repo" || echo "agent-rates: agent_rates.py failed" >&2
exit 0
