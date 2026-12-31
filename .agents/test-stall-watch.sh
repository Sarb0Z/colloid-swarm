#!/usr/bin/env bash
# Firing test for the hook that wakes an idle session once for each stalled or
# overlong agent or overdue command (hooks/lib/stall_watch.py), through the Stop command
# settings.json registers. "Ten minutes" is LIMIT seconds here and a look comes
# every half second. The scenarios run side by side, each in its own session.
# It misses a change in Claude Code's real payload or records, and whether its
# asyncRewake wakes an idle session.
set -euo pipefail
unset CLAUDE_CONFIG_DIR CLAUDE_PROJECT_DIR CLAUDE_CODE_ENTRYPOINT

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export HOME="$scratch/home" STALL_WATCH_POLL_SECONDS=0.5
LIMIT=5
fx="$scratch/checkout" store="$scratch/store"

HOOK_COMMAND="$(jq -r '.hooks.Stop[].hooks[] | select(.asyncRewake and (.command | endswith("--agent main stall-watch.sh"))) | .command' "$repo/.agents/claude/settings.json")"
[[ -n "$HOOK_COMMAND" ]] || fail "settings.json registers no asyncRewake Stop hook for stall-watch.sh"
export HOOK_COMMAND

# A checkout whose hooks are this repository's own, reached by links, with its own settings.
mkdir -p "$fx/.agents" "$fx/.claude/hooks" "$store"
ln -s "$repo/.agents/hooks" "$repo/.agents/claude" "$fx/.agents/"
ln -s ../../.agents/claude/adapter.sh "$fx/.claude/hooks/adapter.sh"
python3 -c "print('{\"hooks\":{\"stall_watch\":{\"minutes\":%s}}}' % ($LIMIT / 60))" > "$fx/.agents/config.json"

put() {  # <file> <JSON>: append the record, stamped now
  jq -c --arg at "$(python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).isoformat())')" '. + {timestamp: $at}' <<<"$2" >> "$1"
}
typed='{"type":"user","message":{"role":"user","content":"progress?"}}'
said='{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Started it."}]}}'
step='{"type":"assistant","cwd":"/","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}'
launched='{"type":"user","cwd":"/","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"Command running in background with ID: owned1."}]}}'

agent() { jq -cn --arg id "$1" '{id: $id, type: "subagent", status: "running", description: "Agent \($id)"}'; }
shell() { jq -cn --arg id "$1" --arg c "$2" '{id: $id, type: "shell", status: "running", description: "Command \($id)", command: $c}'; }
session() {  # <session> [<agent id>]: a session whose turn just ended, and its agent's transcript
  mkdir -p "$store/$1/subagents"
  put "$store/$1.jsonl" "$typed"; put "$store/$1.jsonl" "$said"
  [[ -z "${2:-}" ]] || put "$store/$1/subagents/agent-$2.jsonl" "$step"
}
payload() {  # <session> <task>...
  local name="$1"; shift
  jq -cn --arg s "$name" --arg t "$store/$name.jsonl" --arg cwd "$fx" '{session_id: $s, transcript_path: $t, cwd: $cwd, hook_event_name: "Stop",
    last_assistant_message: "Started it.", background_tasks: [inputs]}' <<<"$*"
}
start() {  # <run> <session> <task>...: end a turn; <run>.rc gets the hook's exit code and <run>.err its text
  local run="$1"; shift
  payload "$@" > "$scratch/$run.in"
  (cd "$fx"; code=0; CLAUDE_PROJECT_DIR="$fx" bash -c "$HOOK_COMMAND" < "$scratch/$run.in" 2> "$scratch/$run.err" || code=$?; echo "$code" > "$scratch/$run.rc") &
}
ended() {  # <run> <seconds>: the hook's exit code, once it ends
  for _ in $(seq $(( $2 * 5 ))); do [[ ! -s "$scratch/$1.rc" ]] || { cat "$scratch/$1.rc"; return; }; sleep 0.2; done
  echo "still running"
}
woke() { [[ "$(ended "$1" 20)" == 2 && "$(cat "$scratch/$1.err")" == *"$2"* ]] || fail "$1 did not wake the session with '$2': $(cat "$scratch/$1".{rc,err})"; }
quiet() { [[ "$(ended "$1" 3)" == 0 && ! -s "$scratch/$1.err" ]] || fail "$1 did not end quietly: $(cat "$scratch/$1.err")"; }

session silent a1; start silent silent "$(agent a1)"
# An agent that ended its turn to wait for its own command: Claude Code lists the command and not the agent.
session waits a2; put "$store/waits/subagents/agent-a2.jsonl" "$launched"; start waits waits "$(shell owned1 'python3 long.py 2>/dev/null')"
session busy a3; put "$store/busy/subagents/agent-a3.jsonl" "$launched"; start busy busy "$(agent a3)" "$(shell owned1 'sleep 900')"
session asks a4
jq -cn --arg t "$store/asks.jsonl" --arg cwd "$fx" '{agent_id: "a4", hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: {command: "git push"},
  session_id: "asks", transcript_path: $t, cwd: $cwd}' | CLAUDE_PROJECT_DIR="$fx" bash "$fx/.claude/hooks/adapter.sh" --agent subagent agent-waits.sh
start asks asks "$(agent a4)"
session typed; start typed typed "$(shell b1 'sleep 900')"
session server; start server server "$(shell b2 'cd web && npm run dev > dev.log 2>&1')"
session headless; CLAUDE_CODE_ENTRYPOINT=sdk-cli start headless headless "$(shell b3 'sleep 900')"
session carry; start carry carry "$(shell b4 'sleep 900')"
# This shell stands in for Claude Code, in a checkout with the real limit: it starts the hook and is killed.
host="$scratch/host"; cp -R "$fx" "$host"; rm "$host/.agents/config.json"
session gone; payload gone "$(shell b5 'sleep 900')" > "$scratch/gone.in"
CLAUDE_PROJECT_DIR="$host" bash -c 'cd "$1" && bash -c "$HOOK_COMMAND" < "$2"; true' claude "$host" "$scratch/gone.in" 2>/dev/null &
claude=$!
began=$SECONDS
for _ in $(seq 60); do [[ "$(ls "$fx"/.agents/.readout/.stall-watch-{silent,typed,carry} 2>/dev/null | wc -l)" -eq 3 ]] && break; sleep 0.1; done

# What Claude Code writes to an idle session: its own summaries, and the turn's last message once more.
put "$store/silent.jsonl" '{"type":"system","subtype":"away_summary","content":"1 agent out"}'; put "$store/silent.jsonl" "$said"
put "$store/typed.jsonl" "$typed"
(for _ in $(seq 60); do put "$store/busy/subagents/agent-a3.jsonl" "$step"; sleep 0.4; done) &

quiet typed; quiet server; quiet headless
echo "ok    a typed message ends the watch; servers and headless runs are not watched"

while (( SECONDS - began < LIMIT - 2 )); do sleep 0.1; done
put "$store/carry.jsonl" "$typed"; quiet carry
start carry2 carry "$(shell b4 'sleep 900')"; again=$SECONDS
woke carry2 "Command b4 has been running for over"
(( SECONDS - again < LIMIT )) || fail "the second waiter counted the command's age from its own start"
echo "ok    a command's age carries over when the user types"

woke silent "Agent a1 has shown no activity for"
start silent2 silent "$(agent a1)"; quiet silent2
woke waits "Command owned1 has been running for over"
echo "ok    a silent agent wakes the session once; so does the command of an agent that ended its turn to wait for it"

while (( SECONDS - began < 2 * LIMIT + 1 )); do sleep 0.2; done
[[ ! -s "$scratch/busy.rc" && ! -s "$scratch/asks.rc" ]] || fail "a busy agent or one asking for permission ended its watch: $(cat "$scratch"/{busy,asks}.err)"
echo "ok    a busy agent, its own command and an agent asking for permission wake nobody"
woke busy "Agent a3 has been running for over"
echo "ok    a busy agent that runs three times the limit wakes the session"

watching() { pgrep -f "stall_watch.py $host/" >/dev/null; }
watching || fail "the watch ended while its Claude Code process ran"
kill -9 "$claude"; wait "$claude" 2>/dev/null || true
for _ in $(seq 20); do watching || break; sleep 0.2; done
! watching || fail "the watch outlived its Claude Code process"
echo "ok    the watch ends with its Claude Code process"

python3 - "$repo/.agents/hooks/lib" <<'PY' || fail "a command was sorted wrongly"
import sys
sys.path.insert(0, sys.argv[1])
from server_command import waits_on_server
servers = ["npm run service:dev:local > api.log 2>&1", "npm exec -w web -- next dev --port 3000", "python3 -I -m http.server",
           'npm run dev; echo "exit=$?"', "tail -f app.log | grep ERROR", "docker compose up"]
commands = ["npm run test:dev", "claude -p 'explain what vitest --watch does'", "npm start & sleep 5; npm run e2e", "tail -f /dev/null | claude -p hi",
            "gh pr checks 5 --watch", "docker compose up -d"]
wrong = [c for c in servers if not waits_on_server(c)] + [c for c in commands if waits_on_server(c)]
sys.exit(f"sorted wrongly: {wrong}" if wrong else 0)
PY
printf 'PASS: stall-watch policy (%s s)\n' "$SECONDS"
