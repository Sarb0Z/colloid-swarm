#!/usr/bin/env bash
# Firing tests for the time note after a slow command (hooks/lib/command_time.py),
# through the commands settings.json registers and payloads shaped as Claude Code
# 2.1.341 sends them. They miss a change in Claude Code's real payload.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

dir="$scratch/fixture"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" "$dir/.claude/hooks"
cp "$repo/.agents/hooks/policy/command-time.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,command_time,write_targets}.py "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"
ln -s ../../.agents/claude/adapter.sh "$dir/.claude/hooks/adapter.sh"

registered() {  # <event> -> the command registered for Bash in every agent, not async
  jq -r --arg event "$1" '.hooks[$event][] | select(.matcher == "Bash") | .hooks[]
    | select((.command | endswith("adapter.sh\" command-time.sh")) and (.async // .asyncRewake // false | not)) | .command' \
    "$repo/.agents/claude/settings.json"
}
fire() {  # <event> <extra JSON fields> -> the hook's stdout
  local command
  command="$(registered "$1")"
  [[ -n "$command" ]] || fail "settings.json registers no synchronous $1 hook on Bash running command-time.sh"
  jq -cn --arg event "$1" --arg cwd "$dir" --argjson extra "$2" \
    '{session_id: "s1", hook_event_name: $event, cwd: $cwd, tool_name: "Bash", tool_input: {command: "make test"}} * $extra' \
    | (cd "$dir" && CLAUDE_PROJECT_DIR="$dir" bash -c "$command" 2>"$scratch/err")
}
noted() {  # <label> <event> <length> <stdout>
  local now pattern
  [[ "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$4")" == "$2" ]] || fail "$1: wrong event: $4 $(cat "$scratch/err")"
  now="$(LC_ALL=C date '+%a %-d %b')"
  pattern="^That command took $3; it is now [0-2][0-9]:[0-5][0-9] on $now\\. Before running it again, find a shorter way: a narrower check, steps side by side, or the background with a time limit\\.$"
  [[ "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$4")" =~ $pattern ]] || fail "$1: wrong note: $4"
  ok "$1"
}
silent() {  # <label> <stdout>
  [[ -z "$2" && ! -s "$scratch/err" ]] || fail "$1: expected silence, got: $2 $(cat "$scratch/err")"
  ok "$1"
}

noted "a 65-second command that passed gets the note" PostToolUse "1 min 5 s" \
  "$(fire PostToolUse '{"duration_ms": 65000, "tool_response": {"stdout": "ok"}}')"
noted "a 65-second command that failed gets the note" PostToolUseFailure "1 min 5 s" \
  "$(fire PostToolUseFailure '{"duration_ms": 65000, "error": "Exit code 1", "is_interrupt": false}')"
silent "a 5-second command gets nothing" "$(fire PostToolUse '{"duration_ms": 5000}')"
silent "a command that went to the background, whose duration is only its launch, gets nothing" \
  "$(fire PostToolUse '{"duration_ms": 65000, "tool_response": {"backgroundTaskId": "b1"}}')"

printf 'PASS: command-time policy\n'
