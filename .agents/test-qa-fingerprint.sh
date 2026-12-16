#!/usr/bin/env bash
# Firing tests for the qa-fingerprint policy, through the Claude adapter with
# fixture payloads: a QA cell that changes `qa.state_paths` state is named to the
# lead once; a cell that changes nothing is never reported.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

dir="$scratch/fixture"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" "$dir/.claude/hooks" "$dir/state"
cp "$repo/.agents/hooks/policy/qa-fingerprint.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,state_fingerprint,tests_policy,write_targets,cell_markers,agent_records,product_folder}.py "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"
cp "$repo/.agents/claude/adapter.sh" "$dir/.claude/hooks/adapter.sh"
git -C "$dir" init -q
printf '{"qa":{"state_paths":["state/**"]}}\n' >"$dir/.agents/policy.json"
echo seed >"$dir/state/seed.txt"
store="$dir/.agents/.readout/fingerprints"
transcript="$scratch/projects/p/s1.jsonl"
mkdir -p "$scratch/projects/p/s1/subagents"

# fire <json fields merged over the base payload> -> the context the hook adds
fire() {
  python3 - "$dir" "$transcript" "$1" <<'PY' | bash "$dir/.claude/hooks/adapter.sh" --agent main qa-fingerprint.sh \
    | python3 -c 'import json,sys
t=sys.stdin.read()
print(json.loads(t)["hookSpecificOutput"]["additionalContext"] if t.strip() else "", end="")'
import json, sys
dir_, transcript, extra = sys.argv[1:4]
payload = {"session_id": "s1", "cwd": dir_, "transcript_path": transcript}
payload.update(json.loads(extra))
print(json.dumps(payload))
PY
}
dispatch() {  # <tool_use_id> <subagent_type> <prompt> -> context
  fire "$(python3 -c 'import json,sys; print(json.dumps({"hook_event_name":"PreToolUse","tool_name":"Agent","tool_use_id":sys.argv[1],"tool_input":{"subagent_type":sys.argv[2],"prompt":sys.argv[3],"description":sys.argv[4]}}))' "$1" "$2" "$3" "${4:-cell $1}")"
}
after() {  # <tool_use_id> <status> [agentId] -> context (PostToolUse on Agent)
  fire "{\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Agent\",\"tool_use_id\":\"$1\",\"tool_input\":{},\"tool_response\":{\"status\":\"$2\",\"agentId\":\"${3:-}\"}}"
}
stopfail() {  # <agent_id> (StopFailure of a cell)
  printf '{"hook_event_name":"StopFailure","agent_id":"%s","agent_type":"qa-verifier","session_id":"s1","cwd":"%s","transcript_path":"%s"}' "$1" "$dir" "$transcript" \
    | bash "$dir/.claude/hooks/adapter.sh" --agent subagent qa-fingerprint.sh | python3 -c 'import json,sys
t=sys.stdin.read()
print(json.loads(t)["hookSpecificOutput"]["additionalContext"] if t.strip() else "", end="")'
}
cell_ends() {  # <agent_id> <answer|working> -> the cell's transcript ends so
  python3 - "$scratch/projects/p/s1/subagents/agent-$1.jsonl" "$2" <<'PY'
import json, sys
path, how = sys.argv[1:3]
block = {"type": "text", "text": "done"} if how == "answer" else {"type": "tool_use", "id": "u1", "name": "Bash", "input": {}}
stop = "end_turn" if how == "answer" else "tool_use"
record = {"type": "assistant", "timestamp": "2026-12-06T10:00:00Z", "cwd": "/x", "message": {"stop_reason": stop, "content": [block]}}
open(path, "w").write(json.dumps(record, separators=(",", ":")) + "\n")
PY
}
batch() { fire '{"hook_event_name":"PostToolBatch"}'; }
prompt() {  # <text> -> context (UserPromptSubmit)
  fire "$(python3 -c 'import json,sys; print(json.dumps({"hook_event_name":"UserPromptSubmit","prompt":sys.argv[1]}))' "$1")"
}
notify() {  # <tool_use_id> <status> -> context
  prompt "<task-notification><task-id>x</task-id><tool-use-id>$1</tool-use-id><status>$2</status></task-notification>"
}
meta() {  # <agent_id> <tool_use_id>
  printf '{"agentType":"general-purpose","toolUseId":"%s"}' "$2" >"$scratch/projects/p/s1/subagents/agent-$1.meta.json"
}
snapshots() { ls "$store"/*.json 2>/dev/null | wc -l | tr -d ' '; }
reset() { rm -rf "$store" "$dir/state"; mkdir -p "$dir/state"; echo seed >"$dir/state/seed.txt"; }

# ── a foreground QA cell ─────────────────────────────────────────────────────
[[ -z "$(dispatch t1 qa-verifier 'check the page')" ]] || fail "a configured dispatch added context"
[[ "$(snapshots)" == 1 ]] || fail "no snapshot after a QA dispatch"
echo changed >"$dir/state/seed.txt"
[[ -z "$(after t1 completed)" ]] || fail "the comparison reported at PostToolUse instead of the next batch"
out="$(batch)"
[[ "$out" == *"state/seed.txt"* && "$out" == *"modified"* ]] || fail "a changed file was not named: $out"
[[ -z "$(batch)" && -z "$(prompt 'next')" ]] || fail "a path was reported twice"
[[ "$(snapshots)" == 0 ]] || fail "the snapshot stayed after the comparison"
ok "qa-verifier writes: named once at the next batch, snapshot closed"

reset
dispatch t2 qa-verifier 'check the page' >/dev/null
[[ -z "$(after t2 completed)$(batch)$(prompt 'next')" && "$(snapshots)" == 0 ]] || fail "a cell that wrote nothing was reported"
ok "writing nothing: nothing during or after"

reset
dispatch t3 general-purpose $'READ-ONLY QA\nclick through the app' >/dev/null
echo new >"$dir/state/created.txt"
rm "$dir/state/seed.txt"
after t3 completed >/dev/null
out="$(prompt 'next')"
[[ "$out" == *"added state/created.txt"* && "$out" == *"removed state/seed.txt"* ]] || fail "a READ-ONLY QA cell's writes were not named: $out"
ok "a generic cell whose first line is 'READ-ONLY QA' is covered; additions and removals are named"

reset
dispatch t3b general-purpose $'Review the code\nQA of the app' >/dev/null
dispatch t3c general-purpose $'QAT and XQA are not the word\nbody' >/dev/null
dispatch t3d Explore $'look at it\nQA in the body'
[[ "$(snapshots)" == 0 ]] || fail "QA off the first line, or inside another word, made a QA cell: $(snapshots) snapshots"
dispatch t3e general-purpose $'QA the app, then report\nbody' >/dev/null
[[ "$(snapshots)" == 1 ]] || fail "only a dispatch with QA as a whole word on the first line or the qa-verifier type is a QA cell: $(snapshots) snapshots"
ok "QA must be a whole word on the first line"

# ── a background cell ────────────────────────────────────────────────────────
reset
dispatch t4 qa-verifier 'check the page' >/dev/null
after t4 async_launched >/dev/null
[[ "$(snapshots)" == 1 ]] || fail "an async launch closed the snapshot"
[[ -z "$(batch)$(prompt 'still going')" ]] || fail "a running background cell was reported"
[[ -z "$(notify t4 completed)$(batch)" && "$(snapshots)" == 0 ]] || fail "a background cell that wrote nothing was reported"
ok "background cell writing nothing: no report while it runs, none after its result"

reset
dispatch t5 qa-verifier 'check the page' >/dev/null
after t5 async_launched >/dev/null
echo changed >"$dir/state/seed.txt"
[[ -z "$(batch)" ]] || fail "a running cell was compared at a batch"
out="$(notify t5 completed)"
[[ "$out" == *"state/seed.txt"* ]] || fail "a finished background cell's change was not reported at its notification: $out"
ok "a background cell is compared once, when its notification arrives"

# ── a cell that died ─────────────────────────────────────────────────────────
reset
dispatch t6 qa-verifier 'check the page' >/dev/null
after t6 async_launched >/dev/null
meta a6 t6
echo changed >"$dir/state/seed.txt"
fire '{"hook_event_name":"PostToolUse","tool_name":"TaskStop","tool_input":{"task_id":"a6"}}' >/dev/null
out="$(batch)"
[[ "$out" == *"orphaned"* && "$out" == *"state/seed.txt"* ]] || fail "a stopped cell was not reported as orphaned with its path: $out"
[[ -z "$(notify t6 killed)" ]] || fail "the notification of a stopped cell reported again"
ok "TaskStop after a write: orphaned, path named, reported once"

reset
dispatch t7 qa-verifier 'check the page' >/dev/null
after t7 async_launched a7 >/dev/null
echo changed >"$dir/state/seed.txt"
out="$(stopfail a7)"
[[ -z "$out" ]] || fail "a StopFailure reported at the stop instead of the next batch: $out"
out="$(batch)"
[[ "$out" == *"state/seed.txt"* && "$out" == *"may recover"* ]] || fail "a cell that died of an API error was not reported: $out"
[[ "$(snapshots)" == 1 ]] || fail "a StopFailure closed the record of a cell that can recover"
echo again >"$dir/state/seed.txt"
out="$(notify t7 completed)"
[[ "$out" == *"state/seed.txt"* ]] || fail "a write after the recovery was not reported at the notification: $out"
[[ -z "$(batch)" && "$(snapshots)" == 0 ]] || fail "the recovered cell's record stayed after its notification"
ok "StopFailure reports and rebaselines, keeps the record; the notification closes it"

# Case C: no toolUseId in the metadata, so only the stored agentId finds the record.
reset
dispatch t7c qa-verifier 'check the page' >/dev/null
after t7c async_launched a7c >/dev/null
printf '{"agentType":"general-purpose"}' >"$scratch/projects/p/s1/subagents/agent-a7c.meta.json"
echo changed >"$dir/state/seed.txt"
stopfail a7c >/dev/null
out="$(batch)"
[[ "$out" == *"state/seed.txt"* ]] || fail "metadata without toolUseId lost the cell at StopFailure: $out"
fire '{"hook_event_name":"PostToolUse","tool_name":"TaskStop","tool_input":{"task_id":"a7c"}}' >/dev/null
[[ "$(snapshots)" == 0 ]] || fail "TaskStop did not find the record by its agentId"
ok "metadata without toolUseId: StopFailure and TaskStop match by the stored agentId"

# A cell that ends with no stop hook at all is found by its transcript.
reset
dispatch t7d qa-verifier 'check the page' >/dev/null
after t7d async_launched a7d >/dev/null
echo changed >"$dir/state/seed.txt"
cell_ends a7d working
[[ -z "$(batch)" && "$(snapshots)" == 1 ]] || fail "a cell still at work was compared"
cell_ends a7d answer
out="$(batch)"
[[ "$out" == *"orphaned"* && "$out" == *"state/seed.txt"* && "$(snapshots)" == 0 ]] || fail "an ended open cell was not swept as orphaned: $out"
ok "an open record whose cell has ended is compared as orphaned at the next batch"

# ── QA cells in one turn ─────────────────────────────────────────────────────
reset
dispatch ta qa-verifier 'cell A' 'cell A' >/dev/null
after ta async_launched >/dev/null
echo changed >"$dir/state/seed.txt"
dispatch tb qa-verifier 'cell B' 'cell B' >/dev/null
after tb async_launched >/dev/null
out="$(notify ta completed)"
[[ "$out" == *"cell A"* && "$out" == *"state/seed.txt"* ]] || fail "the writing cell was not named: $out"
out="$(notify tb completed)"
[[ -z "$out" ]] || fail "the cell that wrote nothing was named: $out"
ok "non-overlapping QA cells stay distinct; only the writer is named"

# Overlapping runs cannot be told apart: a write inside both windows is named for both (a spec-named gap).
reset
dispatch tc qa-verifier 'cell C' 'cell C' >/dev/null
dispatch td qa-verifier 'cell D' 'cell D' >/dev/null
after tc async_launched >/dev/null
after td async_launched >/dev/null
echo changed >"$dir/state/seed.txt"
out="$(notify tc completed)$(notify td completed)"
[[ "$out" == *"cell C"* && "$out" == *"cell D"* ]] || fail "overlapping cells were not both named for a shared write: $out"
ok "overlapping QA cells: a write inside both windows is named for both (the named gap)"

# ── limits and configuration ─────────────────────────────────────────────────
reset
python3 - "$dir/state" <<'PY'
import os, sys
os.makedirs(os.path.join(sys.argv[1], "many"))
for i in range(5001):
    open(os.path.join(sys.argv[1], "many", f"{i}.txt"), "w").close()
PY
dispatch t8 qa-verifier 'check the page' >/dev/null
after t8 completed >/dev/null
out="$(batch)"
[[ "$out" == *"over limit"* && "$out" == *"coverage gap"* ]] || fail "more than 5,000 files did not report a coverage gap: $out"
ok "over 5,000 matching files: over limit, a coverage gap"

reset
dispatch t9 qa-verifier 'check the page' >/dev/null
after t9 denied >/dev/null
[[ -z "$(batch)$(prompt next)" && "$(snapshots)" == 0 ]] || fail "a truly denied dispatch left a snapshot or a report"
dispatch t11 qa-verifier 'check the page' >/dev/null
[[ -z "$(batch)$(prompt next)" && "$(snapshots)" == 0 ]] || fail "a dispatch another hook denied (no PostToolUse at all) left a snapshot or a report"
ok "a denied QA dispatch compares equal: no report, no snapshot left"

reset
dispatch t10 qa-verifier 'check the page' >/dev/null
echo tampered >"$dir/state/seed.txt"
fire '{"hook_event_name":"PostToolUseFailure","tool_name":"Agent","tool_use_id":"t10","tool_input":{},"error":"failed"}' >/dev/null
out="$(batch)"
[[ "$out" == *"state/seed.txt"* && "$(snapshots)" == 0 ]] || fail "a change before a PostToolUseFailure was dropped: $out"
reset
dispatch t11b qa-verifier 'check the page' >/dev/null
echo tampered >"$dir/state/seed.txt"
out="$(prompt next)"
[[ "$out" == *"state/seed.txt"* && "$(snapshots)" == 0 ]] || fail "a change with no closing hook was dropped: $out"
ok "a change before a failure, or with no closing hook, is reported, then the record is closed"

reset
printf '{"qa":{"state_paths":[]}}\n' >"$dir/.agents/policy.json"
out="$(dispatch t12 qa-verifier 'check the page')"
[[ -z "$out" && "$(snapshots)" == 0 ]] || fail "an empty state_paths must be silent at the dispatch: $out"
printf '{"qa": ' >"$dir/.agents/policy.json"
out="$(dispatch t13 qa-verifier 'check the page')"
[[ "$out" == *"not fingerprinted"* && "$out" == *"not valid JSON"* ]] || fail "an unreadable policy.json was not said: $out"
ok "empty state_paths is silent; unreadable policy.json is still reported at dispatch"

# absolute and ~ globs
reset
other="$scratch/outside"; mkdir -p "$other"; echo v >"$other/data.db"
printf '{"qa":{"state_paths":["%s/*.db"]}}\n' "$other" >"$dir/.agents/policy.json"
dispatch t14 qa-verifier 'check the page' >/dev/null
echo w >"$other/data.db"
after t14 completed >/dev/null
out="$(batch)"
[[ "$out" == *"$other/data.db"* ]] || fail "an absolute glob was not fingerprinted: $out"
ok "an absolute glob is fingerprinted"

# toggle and non-QA dispatch
printf '{"qa":{"state_paths":["state/**"]}}\n' >"$dir/.agents/policy.json"
reset
dispatch t15 general-purpose 'build the feature' >/dev/null
[[ "$(snapshots)" == 0 ]] || fail "a non-QA dispatch was fingerprinted"
printf '{"hooks":{"qa_fingerprint":{"enabled":false}}}\n' >"$dir/.agents/config.json"
dispatch t16 qa-verifier 'check the page' >/dev/null
[[ "$(snapshots)" == 0 ]] || fail "the toggle did not turn the hook off"
rm "$dir/.agents/config.json"
ok "a non-QA dispatch and a disabled hook leave no snapshot"

# a hook failure never blocks
set +e
printf 'not json' | bash "$dir/.claude/hooks/adapter.sh" --agent main qa-fingerprint.sh >/dev/null 2>&1
rc=$?
set -e
[[ $rc -eq 0 ]] || fail "a malformed payload exited $rc"
ok "a malformed payload exits 0"
echo "all qa-fingerprint checks passed"
