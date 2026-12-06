#!/usr/bin/env bash
# Firing tests for the agent-rates readout (hooks/policy/agent-rates.sh and
# hooks/lib/agent_rates.py): the rate arithmetic over fixture transcripts, which
# agents count as running, labels, the 60-character budget, the throttle,
# SubagentStop and the status_strip switch; plus one real reviewer transcript
# (test-data/agent-rates-reviewer.jsonl, its api-request and assistant lines)
# whose rate is recomputed by jq.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# A copy of the policy and its libraries, so readouts land in the scratch tree.
work="$scratch/repo"
mkdir -p "$work/.agents/hooks"
cp -R "$repo/.agents/hooks/policy" "$repo/.agents/hooks/lib" "$work/.agents/hooks/"
policy="$work/.agents/hooks/policy/agent-rates.sh"
projdir="$scratch/proj"
sess="11111111-aaaa-bbbb-cccc-222222222222"
subs="$projdir/$sess/subagents"
mkdir -p "$subs"
: > "$projdir/$sess.jsonl"

# Fixture builder: `fx agent <id> <type> <description> [finished] [brief]` makes the meta
# and a transcript opening; `fx reply <id> <msgid> <api-offset> <tokens> <offset>...`
# appends one reply whose blocks end at each offset (seconds before now).
fx() { python3 "$scratch/fx.py" "$subs" "$@"; }
cat > "$scratch/fx.py" <<'PY'
import json, sys, time
from datetime import datetime, timezone

subs, verb, *args = sys.argv[1:]
# One clock reading per fixture call: the offsets of one reply are exact, so a
# slow machine cannot stretch "2 s for 200 tokens" into 99 tok/s.
NOW = time.time()

def stamp(ago):
    return datetime.fromtimestamp(NOW - float(ago), timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"

def line(record):
    # Compact, as Claude Code writes its transcripts.
    return json.dumps(record, separators=(",", ":")) + "\n"

if verb == "agent":
    aid, kind, desc, *rest = args
    finished = (rest[0] if rest else "") == "finished"
    brief = rest[1] if len(rest) > 1 else "do a thing"
    shape = rest[2] if len(rest) > 2 else "background"
    meta = {"agentType": kind, "description": desc, "requestShape": shape, "toolUseId": "toolu_" + aid}
    if finished:
        meta["finished"] = True
    open(f"{subs}/agent-{aid}.meta.json", "w").write(json.dumps(meta))
    open(f"{subs}/agent-{aid}.jsonl", "w").write(line({"type": "user", "timestamp": stamp(300), "message": {"role": "user", "content": brief}}))
elif verb == "reply":
    aid, msg, api_ago, tokens, *ends = args
    out = [line({"type": "api-request-blob"})] if api_ago != "-" else []
    if api_ago != "-":
        out.append(line({"type": "api-request", "timestamp": stamp(api_ago)}))
    for ago in ends:
        out.append(line({"type": "assistant", "timestamp": stamp(ago),
                         "message": {"id": msg, "usage": {"output_tokens": int(tokens)}, "content": [{"type": "thinking"}]}}))
    open(f"{subs}/agent-{aid}.jsonl", "a").write("".join(out))
elif verb == "error":
    # The placeholder Claude Code writes for a failed request.
    aid, ago = args
    open(f"{subs}/agent-{aid}.jsonl", "a").write(line({
        "type": "assistant", "timestamp": stamp(ago), "isApiErrorMessage": True,
        "message": {"id": "0b9d1c2e-0000-4000-8000-000000000000", "model": "<synthetic>",
                    "usage": {"output_tokens": 0}, "content": [{"type": "text"}]}}))
elif verb == "result":
    # A foreground agent's verdict: its Agent call's result in the session transcript.
    aid, status = args
    open(f"{subs}/../../{sys.argv[1].split('/')[-2]}.jsonl", "a").write(line({
        "type": "user", "timestamp": stamp(0), "toolUseResult": {"agentId": aid, "status": status},
        "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_" + aid}]}}))
elif verb == "note":
    aid, status = args
    open(f"{subs}/../../{sys.argv[1].split('/')[-2]}.jsonl", "a").write(line({
        "type": "queue-operation", "operation": "enqueue", "timestamp": stamp(0),
        "content": f"<task-notification><task-id>{aid}</task-id><status>{status}</status><summary>x</summary></task-notification>"}))
PY

# One hook run. Optional agent_id makes it a SubagentStop for that agent.
run() {  # [event] [agent_id]
  local event="${1:-PostToolBatch}" aid="${2:-agentzzz}"
  printf '{"project_dir":"%s","event":"%s","session_id":"%s","agent_id":"%s","transcript_path":"%s"}' \
    "$work" "$event" "$sess" "$aid" "$projdir/$sess.jsonl" | bash "$policy"
}
unthrottle() { rm -f "$work/.agents/.readout/.agent-rates-$sess"; }
strip() {
  python3 - "$work/.agents/.readout/agent-rates--$sess.json" <<'PY'
import json, sys
try:
    print(json.load(open(sys.argv[1]))["strip"])
except FileNotFoundError:
    print("<no readout>")
PY
}
dbg() { cat "$work"/.agents/.readout/.agent-rates-* >&2 || true; }
expect() {  # <description> <expected strip>
  local got; got="$(strip)"
  [[ "$got" == "$2" ]] || { dbg; fail "$1: expected '$2', got '$got'"; }
  ok "$1"
}

# 1. A reply spread over several lines with thinking and tool blocks counts once:
# reply 1 runs 2 s for 100 tokens; reply 2 starts at its api-request 12 s ago, ends 8 s
# ago, over three lines, 300 tokens; 400 tokens over 6 s = 67.
fx agent a1 reviewer "Code review of the strip"
fx reply a1 msg1 40 100 38
fx reply a1 msg2 12 300 10 9 8
run
expect "a reply over several lines counts once, tool waits left out" "tok/s code-review-of-t 67"

# 2. The throttle: appended work shows nothing inside 10 s of the last refresh.
fx reply a1 msg3 6 600 2
run
expect "a refresh inside 10 s changes nothing" "tok/s code-review-of-t 67"
# Read on from the stored offset: 1000 tokens over 10 s = 100.
unthrottle_keep() { python3 - "$work/.agents/.readout/.agent-rates-$sess" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p)); d["at"] = 0; json.dump(d, open(p, "w"))
PY
}
unthrottle_keep
run
expect "an agent is read on from its stored offset" "tok/s code-review-of-t 100"

# 3. A cell brief names the label; a finished agent, one with no recent write, and one a
# killed notification names do not count; a killed agent has no `finished`.
fx agent b1 qa-verifier "QA of it" "" "WORKLOOP CELL BRIEF — strip-return/qa-run"
fx reply b1 m1 20 200 10
fx agent c1 reviewer "Finished one" finished
fx reply c1 m1 20 200 10
fx agent d1 reviewer "Idle one"
fx reply d1 m1 20 200 10
touch -t 202001010000 "$subs/agent-d1.jsonl"
fx agent k1 reviewer "Killed one"
fx reply k1 m1 20 200 10
fx note k1 killed
unthrottle
run
expect "a cell header names the label; finished, idle and killed agents are left out" "tok/s code-review-of-t 100 · qa-run 20"

# 4. SubagentStop drops its agent at once, whatever the throttle says.
run SubagentStop a1
expect "SubagentStop drops the stopping agent" "tok/s qa-run 20"
run SubagentStop b1
expect "the readout is empty when none runs" ""

# 5. Duplicate labels get #2; an agent type labels one with no description slug.
rm -f "$subs"/agent-*; rm -f "$work/.agents/.readout/.agent-rates-$sess"
for id in e1 e2; do fx agent $id reviewer "Same words"; fx reply $id m1 20 100 10; done
fx agent e3 explorer "!!!"; fx reply e3 m1 20 300 10
unthrottle
run
expect "repeats get #2 and an empty slug falls back to the agent type" "tok/s same-words 10 · same-words#2 10 · explorer 30"

# 6. The 60-character budget drops the slowest and ends +N.
rm -f "$subs"/agent-*; unthrottle
speed=100
for id in f1 f2 f3 f4 f5 f6; do
  fx agent $id reviewer "$id long label text"; fx reply $id m1 10 $((speed * 5)) 5; speed=$((speed + 100))
done
run
got="$(strip)"
(( ${#got} <= 60 )) || fail "budget: '$got' is ${#got} characters"
[[ "$got" == *" +"[0-9]* ]] || fail "budget: '$got' does not end +N"
[[ "$got" != *"f1-long"* && "$got" == *"f6-long"* ]] || fail "budget: the slowest must go and the fastest stay: '$got'"
ok "the 60-character budget drops the slowest and ends +N ($got)"

# 6b. Lane, reviewer and QA cells carry their own brief headers; each names its label.
rm -f "$subs"/agent-*; unthrottle
fx agent g1 general-purpose "x" "" "WORKLOOP WORKER BRIEF — strip-return/lane-one"; fx reply g1 m1 20 200 10
fx agent g2 reviewer "x" "" "WORKLOOP REVIEWER BRIEF — strip-return/lane-two"; fx reply g2 m1 20 200 10
fx agent g3 qa-verifier "x" "" "WORKLOOP QA BRIEF — strip-return/lane-three"; fx reply g3 m1 20 200 10
run
expect "worker, reviewer and QA brief headers name the label" "tok/s lane-one 20 · lane-two 20 · lane-three 20"

# 6c. An API-error placeholder opens no reply: 100 tokens over 2 s stay 50 tok/s after an error
# record 30 s later (booked as a reply it would read 100 / 32 = 3).
rm -f "$subs"/agent-*; unthrottle
fx agent h1 reviewer "Errors"; fx reply h1 m1 60 100 58; fx error h1 20
run
expect "an API-error placeholder books no generation time" "tok/s errors 50"

# 6d. A reply split across two reads: the second read finds the reply's later block and the
# api-request start the first read took.
rm -f "$subs"/agent-*; unthrottle
fx agent i1 reviewer "Split"; fx reply i1 m1 30 200 28
run
expect "first read of a reply" "tok/s split 100"
fx reply i1 m1 - 200 24
unthrottle_keep
run
# 200 tokens over about 6 s (the two stamps are taken a moment apart): 31 to 33, where a lost start reads 100 or more.
got="$(strip)"
[[ "$got" =~ ^"tok/s split "(31|32|33)$ ]] || fail "a reply continued after the offset lost its start: '$got'"
ok "a reply continued after the offset keeps its start ($got)"

# 6e. A foreground agent's verdict is its Agent call's result in the session transcript.
rm -f "$subs"/agent-*; unthrottle
fx agent j1 reviewer "Foreground one" "" "do a thing" foreground; fx reply j1 m1 20 200 10
fx agent j2 reviewer "Foreground two" "" "do a thing" foreground; fx reply j2 m1 20 200 10
fx result j1 completed
run
expect "a foreground agent whose call returned is not running" "tok/s foreground-two 20"

# 6f. A resumed agent: a write after its verdict, or after its SubagentStop, brings it back.
python3 - "$subs/agent-j1.jsonl" <<'PY'
import os, sys, time
os.utime(sys.argv[1], (time.time() + 5, time.time() + 5))
PY
unthrottle
run
expect "a write after the verdict brings the agent back" "tok/s foreground-one 20 · foreground-two 20"
run SubagentStop j2
expect "SubagentStop drops the agent" "tok/s foreground-one 20"
python3 - "$subs/agent-j2.jsonl" <<'PY'
import os, sys, time
os.utime(sys.argv[1], (time.time() + 5, time.time() + 5))
PY
unthrottle_keep
run
expect "a write after its SubagentStop brings the agent back" "tok/s foreground-one 20 · foreground-two 20"

# 6g. Two hooks at once keep the SubagentStop drop: the stop is not undone by a batch's save.
touch "$subs/agent-j1.jsonl"
unthrottle_keep
( run PostToolBatch & run SubagentStop j1 & wait )
expect "concurrent hooks keep the drop" "tok/s foreground-two 20"

# 7. The switch: off, nothing is written.
rm -rf "$work/.agents/.readout"
printf '{"hooks":{"status_strip":{"enabled":false}}}' > "$work/.agents/config.json"
run
[[ ! -e "$work/.agents/.readout" ]] || fail "status_strip off still wrote a readout"
ok "hooks.status_strip.enabled=false writes nothing"
rm -f "$work/.agents/config.json"

# 8. A real reviewer transcript: 17 replies and 23,050 tokens, recomputed by jq.
real="$repo/.agents/test-data/agent-rates-reviewer.jsonl"
want="$(jq -s -r '
  def tm: (.[0:19] + "Z" | fromdate) + ((.[20:23] | tonumber) / 1000);
  [.[] | select(.type == "api-request" or .type == "assistant")] as $L
  | reduce range(0; $L | length) as $i ({api: null, reps: {}};
      $L[$i] as $r
      | if $r.type == "api-request" then .api = ($r.timestamp | tm)
        else $r.message.id as $id
          | if .reps[$id] == null then .reps[$id] = {start: .api, end: ($r.timestamp | tm), tok: $r.message.usage.output_tokens} | .api = null
            else .reps[$id].end = ($r.timestamp | tm) end end)
  | [.reps[]] | (map(.tok) | add) / (map(.end - .start) | add) | round' "$real")"
rm -f "$subs"/agent-*; unthrottle
fx agent r1 reviewer "Real one"
cp "$real" "$subs/agent-r1.jsonl"
run
expect "a real transcript matches the jq rate to the whole tok/s ($want)" "tok/s real-one $want"
[[ "$want" == 101 ]] || fail "the real transcript's jq rate is $want, not 101"
python3 - "$work/.agents/.readout/.agent-rates-$sess" <<'PY' || fail "the real transcript's replies or tokens are not 17 and 23,050"
import json, sys
a = json.load(open(sys.argv[1]))["agents"]["r1"]
assert (a["replies"], a["tokens"] + a["cur"]["tokens"]) == (17, 23050), a
PY
ok "the real transcript holds 17 replies and 23,050 tokens"

echo "all agent-rates checks passed"
