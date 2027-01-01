#!/usr/bin/env bash
# Firing tests for the parallel-writers gate: a second writer dispatched to the
# checkout while another works in it is denied; a cell placed outside it (a
# workloop lane, a WORKSPACE line) passes uncounted; readers and sequential
# writers pass. A cell dispatched READ-ONLY, NOTES-ONLY or outside is held to
# that when it writes.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

dir="$scratch/fixture"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib"
cp "$repo/.agents/hooks/policy/parallel-writers-gate.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{agent_records,config,product_folder,cell_markers,write_targets,writers-payload}.py "$dir/.agents/hooks/lib/"
printf '{"hooks":{"parallel_writers":{"enabled":true}}}\n' > "$dir/.agents/config.json"
gate="$dir/.agents/hooks/policy/parallel-writers-gate.sh"

dispatch() {  # <prompt_id> <subagent_type> [prompt] -> stdout
  printf '{"project_dir":"%s","event":"PreToolUse","session_id":"s1","prompt_id":"%s","tool_name":"Agent","tool_use_id":"tu-%s","tool_input":{"subagent_type":"%s","prompt":%s}}' \
    "$dir" "$1" "$RANDOM$RANDOM" "$2" "$(printf '%s' "${3:-do the thing}" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" | bash "$gate"
}
edit() {  # <prompt_id> -> stdout (the lead editing the main tree)
  printf '{"project_dir":"%s","event":"PreToolUse","session_id":"s1","prompt_id":"%s","tool_name":"Edit","tool_input":{"file_path":"src/x.py"}}' "$dir" "$1" | bash "$gate"
}
start() {  # <agent_id> <agent_type> <prompt_id>
  printf '{"project_dir":"%s","event":"SubagentStart","session_id":"s1","prompt_id":"%s","agent_id":"%s","agent_type":"%s"}' "$dir" "$3" "$1" "$2" | bash "$gate"
}
stop() {  # <agent_id> <agent_type>; these cells carry no metadata, which the stop reports on stderr
  printf '{"project_dir":"%s","event":"SubagentStop","session_id":"s1","agent_id":"%s","agent_type":"%s"}' "$dir" "$1" "$2" | bash "$gate" 2>"$scratch/derr"
}
denied() { [[ "$1" == *'"permissionDecision":"deny"'* ]]; }

# one writer per turn passes; the second in the same turn is denied
[[ -z "$(dispatch p1 implementer)" ]] || fail "the first writer of a turn was refused"
out="$(dispatch p1 mechanic)"
denied "$out" || fail "a second writer in the same turn passed"
[[ "$out" == *"workloop.py init"* && "$out" == *"add-lane"* && "$out" == *"brief"* ]] || fail "denial does not name the three commands"
ok "a second writer in one turn is denied with the workloop commands"

# readers never count and never block
[[ -z "$(dispatch p1 explorer)" && -z "$(dispatch p1 reviewer)" && -z "$(dispatch p1 qa-verifier)" && -z "$(dispatch p1 Explore)" ]] || fail "a reader was refused"
ok "read-only cells pass while a writer is pending"

# a brief header exempts only a lane the controller holds, in a worktree outside the checkout
lane_state() {  # <workspace for lane "lane">
  printf '{"runs":{"run":{"lanes":{"lane":{"workspace":"%s"},"a":{"workspace":"%s/wt-a"},"b":{"workspace":"%s/wt-b"}}}}}' \
    "$1" "$scratch" "$scratch" > "$dir/.agents/.workloop-state.json"
}
forged='WORKLOOP WORKER BRIEF — run/lane
Objective: x'
rm -f "$dir/.agents/.workloop-state.json"
[[ -z "$(dispatch p0 implementer)" ]] || fail "first writer refused"
denied "$(dispatch p0 mechanic "$forged")" || fail "a brief header with no workloop state exempted a writer"
lane_state "$dir/inside"
: > "$dir/.agents/.writers-turn-s1"; [[ -z "$(dispatch p0 implementer)" ]] || fail "first writer refused"
denied "$(dispatch p0 mechanic "$forged")" || fail "a lane whose worktree is inside the checkout exempted a writer"
lane_state "$scratch/wt-lane"
denied "$(dispatch p0 mechanic 'WORKLOOP WORKER BRIEF — run/ghost')" || fail "a lane the controller does not hold exempted a writer"
[[ -z "$(dispatch p0 mechanic "$forged")" ]] || fail "a real lane outside the checkout was refused"
ok "a brief header exempts a dispatch only for a lane the controller holds outside the checkout"

# a workloop brief passes regardless, and is not counted: the lane works outside the checkout
[[ -z "$(dispatch p1 implementer 'WORKLOOP WORKER BRIEF — run/lane
Objective: x')" ]] || fail "a briefed writer was refused"
ok "a writer carrying a workloop brief passes"
: > "$dir/.agents/.writers-turn-s1"
[[ -z "$(dispatch p9 implementer 'WORKLOOP WORKER BRIEF — run/a')" && -z "$(dispatch p9 mechanic 'WORKLOOP WORKER BRIEF — run/b')" ]] || fail "briefed lanes were refused"
[[ -z "$(dispatch p9 implementer)" ]] || fail "a plain writer was refused beside lanes in their own worktrees"
denied "$(dispatch p9 mechanic)" || fail "a second plain writer passed beside the first"
ok "lanes work outside the checkout, so one plain writer beside them passes and a second is denied"

# a main lane (a one-writer run's sole lane, `place` main) works in the checkout itself:
# its worker brief is a plain writer, and its reviewer or QA brief opens READ-ONLY
printf '{"version":1,"runs":{"ow":{"lanes":{"solo":{"place":"main","workspace":"%s","branch":null,"state":"active"}}}}}' "$dir" > "$dir/.agents/.workloop-state.json"
: > "$dir/.agents/.writers-turn-s1"
main_brief='WORKLOOP WORKER BRIEF — ow/solo
Read the full brief at /x/.agents/worktrees/ow/.workloop/solo.md before anything else'
[[ -z "$(dispatch p10 implementer "$main_brief")" ]] || fail "the main lane's worker was refused with nothing live"
denied "$(dispatch p10 mechanic)" || fail "a second writer passed beside the main lane's worker"
denied "$(dispatch p10 mechanic "$main_brief")" || fail "the main lane's brief exempted a second dispatch as a lane"
[[ -z "$(dispatch p10 general-purpose 'READ-ONLY — this lane works in the checkout itself; read it and write nothing.
WORKLOOP REVIEWER BRIEF — ow/solo
Read the full brief at /x/.agents/worktrees/ow/.workloop/solo-reviewer.md before anything else')" ]] || fail "the main lane's READ-ONLY reviewer brief was refused"
[[ -z "$(dispatch p10 general-purpose 'READ-ONLY — this lane works in the checkout itself; read it and write nothing.
WORKLOOP QA BRIEF — ow/solo')" ]] || fail "the main lane's READ-ONLY QA brief was refused"
start a10 implementer p10
denied "$(edit p10)" || fail "the lead edited the checkout while the main lane's cell was live"
stop a10 implementer
[[ -z "$(edit p10)" ]] || fail "the lead's edit was refused after the main lane's cell stopped"
rm "$dir/.agents/.workloop-state.json"
ok "a main lane's worker brief is one plain writer in the checkout, its reviewer and QA briefs pass as read-only, and the lead's edit waits for the cell"

# a prompt that declares itself read-only passes
: > "$dir/.agents/.writers-turn-s1"
[[ -z "$(dispatch p1 implementer)" ]] || fail "first writer refused"
[[ -z "$(dispatch p1 general-purpose 'READ-ONLY: compare the two modules and report')" ]] || fail "a READ-ONLY general-purpose cell was refused"
denied "$(dispatch p1 general-purpose 'compare the two modules; the word READ-ONLY appears later')" || fail "a marker not on the first line exempted a writer"
ok "a general-purpose cell whose prompt starts READ-ONLY passes; the marker must lead"

# Dispatches outside any run are not counted for the lead's digest: read-only
# cells record themselves (test-fanout-record.sh), and the gate writes no
# .outside-runs ledger
: > "$dir/.agents/.writers-turn-s1"; lane_state "$scratch/wt-lane"
[[ -z "$(dispatch p30 implementer)" ]] || fail "first writer refused"
[[ -z "$(dispatch p30 explorer)" && -z "$(dispatch p30 general-purpose 'READ-ONLY: look around')" ]] || fail "a reader was refused"
[[ -z "$(dispatch p30 statusline-setup)" && -z "$(dispatch p30 claude-code-guide)" ]] || fail "a helper was refused"
[[ -z "$(dispatch p30 implementer "$forged")" ]] || fail "a briefed lane was refused"
[[ ! -e "$dir/.agents/.outside-runs-s1" ]] || fail "the gate still notes dispatches outside any run"
rm -f "$dir/.agents/.workloop-state.json"
ok "readers, helpers and briefed lanes pass, and no ledger of dispatches outside a run is written"
# the rows below continue turn p1 with its one writer pending
: > "$dir/.agents/.writers-turn-s1"
[[ -z "$(dispatch p1 implementer)" ]] || fail "first writer refused"

# a persona that writes is never a reader, whatever its name suggests
denied "$(dispatch p1 learning-reporter)" || fail "learning-reporter passed beside a live writer"
ok "learning-reporter counts as a writer"

# an unknown persona is a writer
denied "$(dispatch p1 some-new-cell)" || fail "an unknown persona was treated as a reader"
ok "an unknown persona counts as a writer"

# sequential writers in one turn pass: the first starts and stops before the second
start a1 implementer p1
denied "$(dispatch p1 mechanic)" || fail "a writer passed while another was live"
stop a1 implementer
[[ -z "$(dispatch p1 mechanic)" ]] || fail "a sequential writer was refused after the previous one stopped"
ok "a writer dispatched after the previous one stopped passes"

# a background writer still live blocks the next turn's writer
start a2 mechanic p1
denied "$(dispatch p2 implementer)" || fail "a live background writer did not block the next turn"
stop a2 mechanic
[[ -z "$(dispatch p2 implementer)" ]] || fail "a new turn's writer was refused with nothing live"
ok "a live background writer blocks a later turn until it stops"

# two dispatches racing in one message: exactly one passes
: > "$scratch/race"
for i in 1 2 3 4; do (dispatch p3 implementer >> "$scratch/race") & done; wait
[[ "$(grep -c deny "$scratch/race")" -eq 3 ]] || fail "racing dispatches: expected 3 denials, got $(grep -c deny "$scratch/race")"
ok "of four racing writer dispatches exactly one passes"

# the lead's own edit while a writer is live in the checkout is denied, whatever
# workloop run is active: a lane works elsewhere and is never a live writer here
: > "$dir/.agents/.writers-turn-s1"
[[ -z "$(edit p5)" ]] || fail "an edit with nothing live was refused"
start a5 implementer p5
denied "$(edit p5)" || fail "the lead edited beside a live writer"
printf '{"version":1,"runs":{"r":{"lanes":{"l":{"state":"active"}}}}}' > "$dir/.agents/.workloop-state.json"
denied "$(edit p5)" || fail "an active workloop run freed the lead beside a plain writer"
rm "$dir/.agents/.workloop-state.json"; stop a5 implementer
[[ -z "$(edit p5)" ]] || fail "an edit after the writer stopped was refused"
ok "the lead's edit is denied beside a live writer, whatever workloop run is active"

# a WORKSPACE line that is not plainly elsewhere is refused, and the denial says why
rm -f "$dir/.agents/.writers-"* "$dir/.agents/.cell-markers-"*
git init -q "$dir"; git -C "$dir" -c user.name=t -c user.email=t@t commit -q --allow-empty -m root
git clone -q "$dir" "$scratch/clone"
git -C "$dir" worktree add -q "$scratch/wt-own" 2>/dev/null
mkdir -p "$dir/sub" "$scratch/copy-a" "$scratch/copy-b"
for ws in "$dir/sub" "$scratch" "/" "$scratch/missing" "relative/path" "~" "$scratch/clone" "$scratch/wt-own"; do
  : > "$dir/.agents/.writers-turn-s1"
  [[ -z "$(dispatch p12 implementer)" ]] || fail "first writer refused"
  out="$(dispatch p12 mechanic "WORKSPACE: $ws")"
  denied "$out" && [[ "$out" == *"WORKSPACE line was not accepted"* ]] || fail "WORKSPACE $ws was accepted ($out)"
done
: > "$dir/.agents/.writers-turn-s1"
[[ -z "$(dispatch p12 implementer)" ]] || fail "first writer refused"
denied "$(dispatch p12 mechanic "WORKSPACE: $scratch/copy-a
WORKSPACE: $scratch/copy-b")" || fail "two WORKSPACE lines were accepted"
[[ -z "$(dispatch p12 mechanic "build it
WORKSPACE: $scratch/copy-a")" ]] || fail "a WORKSPACE in an unrelated directory was refused beside a writer"
[[ -z "$(GIT_DIR="$dir/.git" dispatch p12 mechanic "WORKSPACE: $scratch/copy-b")" ]] || fail "an inherited GIT_DIR made an unrelated WORKSPACE read as this repository"
git -C "$dir" worktree remove --force "$scratch/wt-own"; rm -rf "$dir/.git" "$dir/sub" "$dir/.agents/.writers-"* "$dir/.agents/.cell-markers-"*
ok "a WORKSPACE inside, above, missing, relative, unexpanded, doubled, or a clone or worktree of this repository is refused; an unrelated one passes, whatever GIT_DIR the session inherited"

# a READ-ONLY generic cell that starts never registers, so the lead edits beside it
rm -f "$dir/.agents/.writers-"*
[[ -z "$(dispatch p7 general-purpose 'READ-ONLY: mine the logs')" ]] || fail "READ-ONLY dispatch refused"
start r7 general-purpose p7
[[ -z "$(edit p7)" ]] || fail "a started READ-ONLY cell blocked the lead's edit"
stop r7 general-purpose
ok "a started READ-ONLY generic cell does not register as a writer"

# a writer and a READ-ONLY cell of one type in one turn: both register, in
# either start order, so the writer stays live after the reader stops
for order in reader-first writer-first; do
  rm -f "$dir/.agents/.writers-"*
  [[ -z "$(dispatch p8 general-purpose 'READ-ONLY: look around')" ]] || fail "READ-ONLY dispatch refused"
  [[ -z "$(dispatch p8 general-purpose 'change the module')" ]] || fail "first writer refused"
  if [[ "$order" == reader-first ]]; then start r8 general-purpose p8; start w8 general-purpose p8
  else start w8 general-purpose p8; start r8 general-purpose p8; fi
  stop r8 general-purpose
  denied "$(edit p8)" || fail "$order: the writer went unregistered once the reader stopped"
  stop w8 general-purpose
  [[ -z "$(edit p8)" ]] || fail "$order: edit refused after both stopped"
done
ok "a mixed reader and writer turn keeps the writer registered in either start order"

# a start whose turn was never recorded registers: an unknown start is a writer
rm -f "$dir/.agents/.writers-"*
start u1 general-purpose p-unknown
denied "$(edit p-unknown)" || fail "a start with no recorded dispatch did not register"
stop u1 general-purpose
ok "a start whose dispatch was never recorded counts as a writer"

# an edit whose every target lies outside the checkout passes beside a live writer
[[ -z "$(dispatch p10 implementer)" ]] || fail "writer refused"
start w10 implementer p10
outside_edit() {
  printf '{"project_dir":"%s","event":"PreToolUse","session_id":"s1","prompt_id":"p10","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$dir" "$1" | bash "$gate"
}
[[ -z "$(outside_edit "$scratch/plan.md")" ]] || fail "an edit outside the checkout was refused"
denied "$(outside_edit "$dir/src/y.py")" || fail "an absolute path inside the checkout passed"
denied "$(outside_edit "../fixture/src/y.py")" || fail "a relative path back into the checkout passed"
stop w10 implementer
ok "an edit outside the checkout passes; one inside is still denied"

# a broken toggle keeps the gate on; a malformed payload does not crash it
printf 'not json' > "$dir/.agents/config.json"
: > "$dir/.agents/.writers-turn-s1"
[[ -z "$(dispatch p6 implementer)" ]] || fail "first writer refused under a broken config"
denied "$(dispatch p6 mechanic)" || fail "a broken config turned the gate off"
printf '{"hooks":{"parallel_writers":{"enabled":true}}}\n' > "$dir/.agents/config.json"
[[ -z "$(printf 'not json' | bash "$gate")" ]] || fail "a malformed payload produced output"
ok "a broken toggle keeps the gate on and a malformed payload is ignored"

# a reader stop never edits the live file; a stop for an unknown id is harmless
stop zzz implementer; stop zzz explorer
ok "stray stops are ignored"

# --- READ-ONLY and NOTES-ONLY cells ------------------------------------------
# A checkout inside a product folder under a scratch HOME, with the switch on.
home="$(cd "$scratch" && pwd -P)/home"
pf="$home/product"
nf="$pf/repo"
mkdir -p "$nf/.git" "$nf/.agents/hooks/policy" "$nf/.agents/hooks/lib" "$nf/src" "$pf/notes" "$pf/.vercel" "$pf/sibling/.git" "$pf/sibling/src"
cp "$repo/.agents/hooks/policy/parallel-writers-gate.sh" "$nf/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{agent_records,config,product_folder,cell_markers,write_targets,writers-payload}.py "$nf/.agents/hooks/lib/"
printf '{"hooks":{"product_folder":{"enabled":true}}}\n' > "$nf/.agents/config.json"
ngate="$nf/.agents/hooks/policy/parallel-writers-gate.sh"
transcripts="$scratch/transcripts"
subagents="$transcripts/s2/subagents"
nlive="$nf/.agents/.writers-live"

# nfire key=value ... -> stdout; stderr lands in $scratch/gerr
nfire() {
  local args=(--arg project_dir "$nf" --arg session_id s2 --arg transcript_path "$transcripts/main.jsonl") pair
  for pair in "$@"; do args+=(--arg "${pair%%=*}" "${pair#*=}"); done
  jq -nc "${args[@]}" '$ARGS.named
    | .tool_input = ({subagent_type, prompt, file_path, task_id} | with_entries(select(.value != null)))
    | del(.subagent_type, .prompt, .file_path, .task_id)' | env HOME="$home" bash "$ngate" 2>"$scratch/gerr"
}
ndispatch() { nfire event=PreToolUse tool_name=Agent prompt_id="$1" subagent_type="$2" prompt="$3" tool_use_id="$4"; }
nstart() { nfire event=SubagentStart prompt_id="$3" agent_id="$1" agent_type="$2" >/dev/null; }
nstop() { nfire event=SubagentStop agent_id="$1" agent_type="$2" >/dev/null; }
nwrite() { nfire event=PreToolUse tool_name=Write agent_id="$1" agent_type="$2" file_path="$3"; }
nlead() { nfire event=PreToolUse tool_name=Edit prompt_id="$1" file_path="$2"; }
meta() {  # <agent_id> <tool_use_id>: Claude Code's record of a running cell
  mkdir -p "$subagents"
  printf '{"agentType":"general-purpose","description":"d","toolUseId":"%s","spawnDepth":1}\n' "$2" > "$subagents/agent-$1.meta.json"
}
reset() { rm -rf "$nf/.agents/".writers-* "$nf/.agents/".cell-markers-* "$transcripts"; }
# The live file also remembers cells that left, on lines carrying a gone column.
# Each line is led by its session; these read session s2's.
live_lines() { if [[ -f "$nlive" ]]; then grep '^s2	' "$nlive" | grep -v '	gone	' | grep -c . || true; else echo 0; fi; }
live_has() { [[ -f "$nlive" ]] && grep "^s2	$1	" "$nlive" | grep -vq '	gone	'; }

# dispatch: the marker passes beside a live writer, and a second plain writer is refused
reset
[[ -z "$(ndispatch p1 general-purpose 'change the module' tu1)" ]] || fail "the first writer was refused"
nstart w1 general-purpose p1
[[ -z "$(ndispatch p2 general-purpose 'NOTES-ONLY: inventory the vendors' tu2)" ]] || fail "a NOTES-ONLY dispatch was refused beside a live writer"
[[ -z "$(ndispatch p2 general-purpose 'READ-ONLY: read the logs' tu3)" ]] || fail "a READ-ONLY dispatch was refused beside a live writer"
out="$(ndispatch p2 general-purpose 'change another module' tu4)"
denied "$out" || fail "a plain writer passed beside a live writer and two marked cells"
[[ "$out" == *NOTES-ONLY* && "$out" == *READ-ONLY* ]] || fail "the second-writer denial does not name both markers"
grep -q $'^tu2\tNOTES-ONLY$' "$nf/.agents/.cell-markers-s2" && grep -q $'^tu3\tREAD-ONLY$' "$nf/.agents/.cell-markers-s2" \
  || fail "the markers were not recorded: $(cat "$nf/.agents/.cell-markers-s2")"
! grep -q tu4 "$nf/.agents/.cell-markers-s2" || fail "a plain writer's dispatch was recorded as marked"
ok "NOTES-ONLY and READ-ONLY dispatches pass beside a live writer and are recorded; the denial names both"

# where the repository has no product folder, NOTES-ONLY is refused, even with nothing live
rm -f "$dir/.agents/.writers-"*
out="$(dispatch p20 general-purpose 'NOTES-ONLY: inventory the vendors')"
denied "$out" && [[ "$out" == *"no product folder"* ]] || fail "a NOTES-ONLY dispatch passed where the switch is off"
denied "$(dispatch p20 reviewer 'NOTES-ONLY: inventory the vendors')" || fail "a reader persona's NOTES-ONLY dispatch passed where the switch is off"
ok "a NOTES-ONLY dispatch is refused where the switch is off"

# a marked cell's own writes, against the checkout, the product folder, a sibling repository and /tmp
for marker in READ-ONLY NOTES-ONLY; do
  reset
  [[ -z "$(ndispatch p3 general-purpose "$marker: do the thing" tu-$marker)" ]] || fail "$marker dispatch refused"
  meta c3 "tu-$marker"; nstart c3 general-purpose p3
  for target in "$nf/src/x.md" "$pf/sibling/src/x.md" "/tmp/gate-test-x.md" "$pf/.vercel/x" "$pf/notes/.env" "$pf/notes/AGENTS.md" \
                "$pf/tools/x.md" "$pf/notes/run.sh" "$pf/notes/x.md"; do
    out="$(nwrite c3 general-purpose "$target")"
    if [[ "$marker" == NOTES-ONLY && "$target" == "$pf/notes/x.md" ]]; then
      [[ -z "$out" ]] || fail "NOTES-ONLY: a write in the product folder was refused ($out)"
    else
      denied "$out" || fail "$marker: a write to $target passed"
    fi
  done
done
ok "READ-ONLY writes nowhere; NOTES-ONLY writes only in the product folder, not in a checkout, hidden folder, instruction file or risky part"

# a marked cell registered as a live writer (same turn, same type) leaves the live set at its first write
for marker in READ-ONLY NOTES-ONLY; do
  reset
  [[ -z "$(ndispatch p4 general-purpose 'change the module' tuw)" ]] || fail "writer refused"
  [[ -z "$(ndispatch p4 general-purpose "$marker: write up" tum)" ]] || fail "$marker dispatch refused"
  # Claude Code writes a cell's metadata after SubagentStart returns (probe P6).
  nstart w4 general-purpose p4; nstart m4 general-purpose p4
  meta w4 tuw; meta m4 tum
  [[ "$(live_lines)" -eq 2 ]] || fail "$marker: expected both cells registered at start, got $(live_lines)"
  nwrite m4 general-purpose "$pf/notes/x.md" >/dev/null
  [[ "$(live_lines)" -eq 1 ]] && live_has w4 || fail "$marker: the marked cell stayed a live writer after its first write"
  denied "$(nlead p4 "$nf/src/x.py")" || fail "$marker: the lead edited beside the live writer"
  nstop w4 general-purpose
  [[ -z "$(nlead p4 "$nf/src/x.py")" ]] || fail "$marker: the demoted cell still blocked the lead"
done
ok "a marked cell registered at start is removed from the live writers at its first write"

# unknown metadata: a registered writer is left alone, any other cell is refused
reset
[[ -z "$(ndispatch p5 general-purpose 'change the module' tuw5)" ]] || fail "writer refused"
[[ -z "$(ndispatch p5 general-purpose 'READ-ONLY: look' tur5)" ]] || fail "READ-ONLY dispatch refused"
nstart w5 general-purpose p5
[[ -z "$(nwrite w5 general-purpose "$nf/src/x.py")" ]] || fail "a registered writer with unreadable metadata was refused"
[[ -s "$scratch/gerr" ]] || fail "a registered writer with unreadable metadata passed silently"
nstop w5 general-purpose
reset
[[ -z "$(ndispatch p6 general-purpose 'READ-ONLY: look' tu6)" ]] || fail "READ-ONLY dispatch refused"
nstart u6 general-purpose p6
[[ "$(live_lines)" -eq 0 ]] || fail "a marked cell registered although its type was never counted"
out="$(nwrite u6 general-purpose "$pf/notes/x.md")"
denied "$out" && [[ "$out" == *"agent-u6.meta.json"* ]] || fail "an unregistered cell with no metadata was not refused with the metadata path ($out)"
mkdir -p "$subagents"; printf 'not json' > "$subagents/agent-u6.meta.json"
denied "$(nwrite u6 general-purpose "$pf/notes/x.md")" || fail "an unregistered cell with unparseable metadata was not refused"
printf '{"agentType":"x"}' > "$subagents/agent-u6.meta.json"
denied "$(nwrite u6 general-purpose "$pf/notes/x.md")" || fail "an unregistered cell whose metadata lacks toolUseId was not refused"
ok "unreadable metadata: a registered writer passes with a notice; any other cell is denied naming the metadata path"

# an unmarked writer is untouched; so is a reader persona, whatever the record says
reset
[[ -z "$(ndispatch p7 general-purpose 'change the module' tuw7)" ]] || fail "writer refused"
meta w7 tuw7; nstart w7 general-purpose p7
[[ -z "$(nwrite w7 general-purpose "$nf/src/x.py")" ]] || fail "an unmarked writer was refused (no ledger yet)"
[[ -z "$(ndispatch p7b general-purpose 'READ-ONLY: look' tu7)" ]] || fail "READ-ONLY dispatch refused"
[[ -z "$(nwrite w7 general-purpose "$nf/src/x.py")" ]] || fail "an unmarked writer was refused beside a marked cell's record"
[[ "$(live_lines)" -eq 1 ]] || fail "an unmarked writer left the live writers"
meta e7 tu7; nstart e7 explorer p7b
[[ -z "$(nwrite e7 explorer "$nf/src/x.py")" ]] || fail "a reader persona was decided by a marker"
ok "an unmarked writer and a reader persona keep today's behavior"

# a dispatch whose marker cannot be recorded is refused, not run as a writer
reset
mkdir -p "$nf/.agents/.cell-markers-s2"
out="$(ndispatch p8 general-purpose 'READ-ONLY: look' tu8)"
denied "$out" && [[ "$out" == *"could not record"* ]] || fail "an unrecordable marker did not refuse the dispatch ($out)"
rm -rf "$nf/.agents/.cell-markers-s2"
ok "a marker that cannot be recorded refuses the dispatch"

# a marked dispatch with no id to record it under is refused, as is one whose
# .agents cannot be written; either way the gate answers with an envelope
reset
for id in "" '!!' ; do
  out="$(ndispatch p9 general-purpose 'READ-ONLY: look' "$id")"
  denied "$out" && [[ "$out" == *"could not record"* ]] || fail "a READ-ONLY dispatch with the id '$id' was not refused ($out)"
done
[[ ! -s "$nf/.agents/.cell-markers-s2" ]] || fail "an empty id was recorded: $(cat "$nf/.agents/.cell-markers-s2")"
chmod a-w "$nf/.agents"
out="$(ndispatch p9 general-purpose 'NOTES-ONLY: inventory' tu9)" || { chmod u+w "$nf/.agents"; fail "the gate exited non-zero on an unwritable .agents"; }
chmod u+w "$nf/.agents"
denied "$out" && [[ "$out" == *"could not take its lock"* && "$out" == *"cannot be written"* ]] || fail "a NOTES-ONLY dispatch passed with .agents unwritable, or the denial does not say why ($out)"
ok "a marked dispatch with an empty id, or an unwritable .agents, is refused with an envelope"

# with no marked dispatch recorded this session, a cell's write is a writer's and reads nothing
reset
[[ -z "$(nwrite u10 general-purpose "$nf/src/x.md")" ]] || fail "a cell with no metadata was refused although no marked dispatch was recorded"
ok "no marker record: a cell's write passes before any metadata read"

# a NOTES-ONLY dispatch where the switch is on but the folder is refused quotes why
wt="$pf/repo-wt"
mkdir -p "$wt/.agents/hooks/policy" "$wt/.agents/hooks/lib"
printf 'gitdir: %s/.git/worktrees/wt\n' "$nf" > "$wt/.git"
cp "$ngate" "$wt/.agents/hooks/policy/"; cp "$nf/.agents/hooks/lib/"*.py "$wt/.agents/hooks/lib/"; cp "$nf/.agents/config.json" "$wt/.agents/"
out="$(jq -nc --arg d "$wt" '{project_dir:$d,event:"PreToolUse",session_id:"s3",prompt_id:"p1",tool_name:"Agent",tool_use_id:"tu1",tool_input:{subagent_type:"general-purpose",prompt:"NOTES-ONLY: inventory"}}' |
  env HOME="$home" bash "$wt/.agents/hooks/policy/parallel-writers-gate.sh")"
denied "$out" && [[ "$out" == *"enables the product folder, but the folder is refused"* && "$out" == *"linked worktree"* ]] \
  || fail "a refused product folder was not quoted in the NOTES-ONLY denial ($out)"
printf 'not json' > "$wt/.agents/config.json"
out="$(jq -nc --arg d "$wt" '{project_dir:$d,event:"PreToolUse",session_id:"s3",prompt_id:"p2",tool_name:"Agent",tool_use_id:"tu2",tool_input:{subagent_type:"general-purpose",prompt:"NOTES-ONLY: inventory"}}' |
  env HOME="$home" bash "$wt/.agents/hooks/policy/parallel-writers-gate.sh" 2>/dev/null)"
denied "$out" && [[ "$out" == *"no product folder enabled"* && "$out" == *"unreadable"* ]] || fail "a malformed config.json was not reported as the switch off ($out)"
ok "a NOTES-ONLY denial says whether the switch is off or the folder is refused, and why"

# a demotion makes the turn's writer pending again only while that writer has not started
reset
[[ -z "$(ndispatch p13 general-purpose 'change the module' tuw13)" ]] || fail "writer refused"
[[ -z "$(ndispatch p13 general-purpose 'READ-ONLY: look' tum13)" ]] || fail "READ-ONLY dispatch refused"
meta m13 tum13; nstart m13 general-purpose p13
denied "$(nwrite m13 general-purpose "$pf/notes/x.md")" || fail "a READ-ONLY write passed"
[[ "$(live_lines)" -eq 0 ]] || fail "the marked cell was not demoted"
denied "$(ndispatch p13 general-purpose 'change another module' tuw13b)" || fail "the marked cell's demotion lost the dispatched writer that had not started"
nstart w13 general-purpose p13
denied "$(nlead p13 "$nf/src/x.md")" || fail "the writer that started after the demotion did not register"
reset
[[ -z "$(ndispatch p14 general-purpose 'change the module' tuw14)" ]] || fail "writer refused"
[[ -z "$(ndispatch p14 general-purpose 'READ-ONLY: look' tum14)" ]] || fail "READ-ONLY dispatch refused"
meta m14 tum14; nstart w14 general-purpose p14; nstart m14 general-purpose p14
denied "$(nwrite m14 general-purpose "$pf/notes/x.md")" || fail "a READ-ONLY write passed"
nstop w14 general-purpose
[[ -z "$(ndispatch p14 general-purpose 'change another module' tuw14b)" ]] || fail "a demotion counted a writer pending after it had started and stopped"
ok "a demoted cell leaves its turn's writer pending until it starts, and never after"

# a marked cell that starts first beside its turn's writer: whether the writer
# is live at the marked cell's first write, has already stopped, or the marked
# cell stops without writing, the writer is pending exactly until it starts and
# the turn is clear once both stopped
for order in writer-live writer-stopped never-writes; do
  reset
  [[ -z "$(ndispatch p17 general-purpose 'change the module' tuw17)" ]] || fail "$order: writer refused"
  [[ -z "$(ndispatch p17 general-purpose 'READ-ONLY: look' tum17)" ]] || fail "$order: READ-ONLY dispatch refused"
  meta m17 tum17; meta w17 tuw17
  nstart m17 general-purpose p17
  case "$order" in
    writer-live)
      nstart w17 general-purpose p17
      denied "$(nwrite m17 general-purpose "$pf/notes/x.md")" || fail "$order: a READ-ONLY write passed"
      denied "$(ndispatch p17 general-purpose 'change another module' tuw17b)" || fail "$order: a second writer passed beside the live writer"
      nstop m17 general-purpose; nstop w17 general-purpose ;;
    writer-stopped)
      nstart w17 general-purpose p17; nstop w17 general-purpose
      denied "$(nwrite m17 general-purpose "$pf/notes/x.md")" || fail "$order: a READ-ONLY write passed"
      nstop m17 general-purpose ;;
    never-writes)
      nstop m17 general-purpose
      denied "$(ndispatch p17 general-purpose 'change another module' tuw17b)" || fail "$order: a writer passed while its turn's first writer had not started"
      nstart w17 general-purpose p17; nstop w17 general-purpose ;;
  esac
  [[ -z "$(ndispatch p17 general-purpose 'change another module' tuw17c)" ]] || fail "$order: a writer was refused after every cell of its turn stopped"
done
ok "a marked cell that starts before its turn's writer leaves the writer pending exactly until it starts, in every order"

# --- dead cells stop counting ---------------------------------------------------
# Claude Code 2.1.299 fires SubagentStop only on a normal finish. A cell's API
# error or usage limit fires StopFailure with its agent_id; a TaskStop fires
# PostToolUse in the caller; the user's Esc on a foreground cell fires nothing
# and leaves an interruption as the last record of the cell's transcript.
cell_log() {  # <agent_id> <last record kind: interrupted|api-error|working>
  mkdir -p "$subagents"
  {
    printf '{"type":"user","agentId":"%s","message":{"role":"user","content":"change the module"}}\n' "$1"
    printf '{"type":"assistant","agentId":"%s","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"make"}}]}}\n' "$1"
    case "$2" in
      interrupted) printf '{"type":"user","agentId":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"rejected"}]}}\n' "$1"
                   printf '{"type":"attachment","agentId":"%s","attachment":{"type":"prompt_snapshot"}}\n' "$1"
                   printf '{"type":"user","agentId":"%s","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}\n' "$1" ;;
      api-error) printf '{"type":"assistant","agentId":"%s","isApiErrorMessage":true,"error":"rate_limit","message":{"role":"assistant","content":[{"type":"text","text":"API Error: Rate limit reached"}]}}\n' "$1" ;;
      working) printf '{"type":"attachment","agentId":"%s","attachment":{"type":"todo"}}\n' "$1" ;;
    esac
  } > "$subagents/agent-$1.jsonl"
}
for death in StopFailure TaskStop interrupted; do
  reset
  [[ -z "$(ndispatch p40 general-purpose 'change the module' tuw40)" ]] || fail "$death: the writer was refused"
  meta w40 tuw40; nstart w40 general-purpose p40; cell_log w40 working
  case "$death" in
    StopFailure) nfire event=StopFailure agent_id=w40 agent_type=general-purpose error=rate_limit >/dev/null ;;
    TaskStop) nfire event=PostToolUse tool_name=TaskStop prompt_id=p40 task_id=w40 >/dev/null ;;
    *) cell_log w40 "$death" ;;
  esac
  [[ -z "$(nlead p41 "$nf/src/x.py")" ]] || fail "$death: a dead writer still held the lead's edit"
  [[ -z "$(ndispatch p41 general-purpose 'change another module' tuw41)" ]] || fail "$death: a dead writer still blocked the next writer"
done
ok "a writer that dies of an API error or usage limit (StopFailure), is stopped by TaskStop, or is interrupted by the user stops counting"

reset
[[ -z "$(ndispatch p42 implementer 'change the module' tuw42)" ]] || fail "the writer was refused"
meta w42 tuw42; nstart w42 implementer p42; cell_log w42 working
nfire event=StopFailure agent_type=main error=rate_limit >/dev/null
nfire event=PostToolUse tool_name=TaskStop prompt_id=p42 task_id=bash-task-9 >/dev/null
out="$(ndispatch p43 mechanic 'change another module' tuw43)"
denied "$out" && [[ "$out" == *"still live: w42 (implementer)"* && "$out" == *"TaskStop"* ]] \
  || fail "a working writer stopped counting, or the denial does not say what was checked and who is live ($out)"
denied "$(nlead p43 "$nf/src/x.py")" || fail "a working writer stopped holding the lead's edit"
ok "a working writer, the lead's own StopFailure and a TaskStop of another task leave the writer live; the denial names it and what was checked"

# --- resumed and recovering cells ---------------------------------------------
# A cell resumed after it finished or died starts again under its own id, in
# its turn or a later one, and must register whatever the turn's counts say.
resume_row() {  # <SubagentStop|StopFailure>
  reset
  [[ -z "$(ndispatch p50 general-purpose 'change the module' tuw50)" ]] || fail "$1: the writer was refused"
  meta w50 tuw50; nstart w50 general-purpose p50; cell_log w50 working
  if [[ "$1" == SubagentStop ]]; then nstop w50 general-purpose
  else nfire event=StopFailure agent_id=w50 agent_type=general-purpose error=overloaded >/dev/null; fi
  [[ -z "$(nlead p50 "$nf/src/x.py")" ]] || fail "$1: the writer still held the lead after it left"
  nstart w50 general-purpose p50
  denied "$(nlead p50 "$nf/src/x.py")" || fail "$1: a writer resumed in its own turn did not register again"
  [[ -z "$(cut -f3 "$nf/.agents/.writers-kinds-s2" | tr -d ' ')" ]] \
    || fail "$1: the resumed writer left its finish counted: '$(cat "$nf/.agents/.writers-kinds-s2")'"
}
resume_row SubagentStop
ok "a writer resumed in its own turn after SubagentStop registers again and takes back its finish"
resume_row StopFailure
ok "a writer resumed in its own turn after StopFailure registers again and takes back its finish"

reset
[[ -z "$(ndispatch p52 general-purpose 'change the module' tuw52)" ]] || fail "the writer was refused"
meta w52 tuw52; nstart w52 general-purpose p52; nstop w52 general-purpose
[[ -z "$(ndispatch p53 general-purpose 'READ-ONLY: look' tur53)" ]] || fail "the READ-ONLY dispatch was refused"
nstart w52 general-purpose p53
denied "$(nlead p53 "$nf/src/x.py")" || fail "a writer resumed in a later turn that recorded only a READ-ONLY dispatch did not register"
ok "a writer resumed in a later turn that recorded only a READ-ONLY dispatch registers again"

reset
[[ -z "$(ndispatch p54 general-purpose 'change the module' tuw54)" ]] || fail "the writer was refused"
[[ -z "$(ndispatch p54 general-purpose 'READ-ONLY: look' tum54)" ]] || fail "the READ-ONLY dispatch was refused"
meta w54 tuw54; meta m54 tum54
nstart m54 general-purpose p54; nstart w54 general-purpose p54; nstop w54 general-purpose
[[ -z "$(nlead p54 "$nf/src/x.py")" ]] || fail "the marked cell held the lead"
nstart m54 general-purpose p54
[[ "$(live_lines)" -eq 0 ]] || fail "a marked cell resumed and registered as a writer"
ok "a resumed marked cell does not register"

# An API-error record is no death: the cell may recover and keep working. A
# cell dropped by StopFailure or by the sweep comes back when its transcript
# shows new work; an API error or interruption appended alone does not.
reset
[[ -z "$(ndispatch p56 general-purpose 'change the module' tuw56)" ]] || fail "the writer was refused"
meta w56 tuw56; nstart w56 general-purpose p56; cell_log w56 api-error
denied "$(nlead p56 "$nf/src/x.py")" || fail "a writer whose transcript ends in an API-error record stopped counting"
ok "a writer whose transcript ends in an API-error record stays live"

restore_row() {  # <StopFailure|interrupted>
  reset
  [[ -z "$(ndispatch p57 general-purpose 'change the module' tuw57)" ]] || fail "$1: the writer was refused"
  meta w57 tuw57; nstart w57 general-purpose p57; cell_log w57 working
  if [[ "$1" == StopFailure ]]; then nfire event=StopFailure agent_id=w57 agent_type=general-purpose error=server_error >/dev/null
  else cell_log w57 interrupted; fi
  [[ -z "$(nlead p57 "$nf/src/x.py")" ]] || fail "$1: the dropped writer still held the lead"
  printf '{"type":"assistant","agentId":"w57","isApiErrorMessage":true,"message":{"role":"assistant","content":[{"type":"text","text":"API Error"}]}}\n' >> "$subagents/agent-w57.jsonl"
  [[ -z "$(nlead p57 "$nf/src/x.py")" ]] || fail "$1: an API-error record appended alone brought the writer back"
  # The cell writes another tool call.
  printf '{"type":"assistant","agentId":"w57","message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Edit","input":{}}]}}\n' >> "$subagents/agent-w57.jsonl"
  out="$(nlead p57 "$nf/src/x.py")"
  denied "$out" && [[ "$out" == *"w57 (general-purpose)"* ]] || fail "$1: a writer that kept working after it was dropped did not come back ($out)"
  denied "$(ndispatch p58 mechanic 'change another module' tuw58)" || fail "$1: a second writer passed beside the recovered one"
}
restore_row StopFailure
ok "a writer dropped by StopFailure comes back when its transcript shows new work, and not for an appended API error"
restore_row interrupted
ok "a writer swept for an interruption comes back when its transcript shows new work, and not for an appended API error"

# --- fail-closed paths ----------------------------------------------------------
# Unreadable metadata at a stop changes no counts, so later starts of the type
# keep registering.
reset
[[ -z "$(ndispatch p60 general-purpose 'READ-ONLY: look' tur60)" ]] || fail "the READ-ONLY dispatch was refused"
[[ -z "$(ndispatch p60 general-purpose 'change the module' tuw60)" ]] || fail "the writer was refused"
nstart w60 general-purpose p60
before_kinds="$(cat "$nf/.agents/.writers-kinds-s2")"; before_turn="$(cat "$nf/.agents/.writers-turn-s2")"
nstop w60 general-purpose
[[ "$(cat "$nf/.agents/.writers-kinds-s2")" == "$before_kinds" && "$(cat "$nf/.agents/.writers-turn-s2")" == "$before_turn" ]] \
  || fail "a stop whose metadata could not be read changed the turn's counts"
grep -q 'no dispatch marker could be read for w60' "$scratch/gerr" || fail "an unreadable marker at a stop passed silently"
nstart w61 general-purpose p60
live_has w61 || fail "a start after an unreadable stop did not register"
ok "an unreadable marker at a stop changes no counts, says so, and later starts of the type still register"

# The sweep keeps a writer it cannot read as ended: an unreadable transcript,
# one ending in a partial line, and a just-started cell with no files at all.
for state in unreadable partial bare; do
  reset
  [[ -z "$(ndispatch p62 general-purpose 'READ-ONLY: look' tur62)" ]] || fail "$state: the READ-ONLY dispatch was refused"
  [[ -z "$(ndispatch p62 general-purpose 'change the module' tuw62)" ]] || fail "$state: the writer was refused"
  nstart w62 general-purpose p62
  case "$state" in
    unreadable) meta w62 tuw62; cell_log w62 interrupted; chmod 000 "$subagents/agent-w62.jsonl" ;;
    partial) meta w62 tuw62; cell_log w62 interrupted; printf '{"type":"assistant","agentId":"w62","mess' >> "$subagents/agent-w62.jsonl" ;;
    bare) ;;
  esac
  denied "$(nlead p62 "$nf/src/x.py")" || fail "$state: the sweep dropped a writer it could not read as ended"
  denied "$(ndispatch p63 mechanic 'change another module' tuw63)" || fail "$state: a second writer passed"
  [[ "$state" != unreadable ]] || { chmod 644 "$subagents/agent-w62.jsonl"; grep -q 'cannot be read' "$scratch/gerr" || fail "unreadable: the sweep kept the writer silently"; }
done
ok "the sweep keeps a writer whose transcript is unreadable or ends in a partial line, and a just-started one with no transcript or metadata"

# --- a marked cell working only through its shell -------------------------------
for marker in READ-ONLY 'WORKSPACE:'; do
  reset
  mkdir -p "$scratch/copy-a"
  prompt="$marker look around"; [[ "$marker" == WORKSPACE: ]] && prompt="build it
WORKSPACE: $scratch/copy-a"
  [[ -z "$(ndispatch p44 general-purpose 'change the module' tuw44)" ]] || fail "$marker: the writer was refused"
  [[ -z "$(ndispatch p44 general-purpose "$prompt" tum44)" ]] || fail "$marker: the marked dispatch was refused"
  nstart m44 general-purpose p44; nstart w44 general-purpose p44
  meta w44 tuw44; meta m44 tum44
  [[ "$(live_lines)" -eq 2 ]] || fail "$marker: expected both cells registered at start, got $(live_lines)"
  nstop w44 general-purpose
  [[ -z "$(nlead p45 "$nf/src/x.py")" ]] || fail "$marker: a marked cell that never wrote held the lead's edit after the writer stopped"
  [[ "$(live_lines)" -eq 0 ]] || fail "$marker: the marked cell stayed a live writer"
  [[ -z "$(ndispatch p45 general-purpose 'change another module' tuw45)" ]] || fail "$marker: a marked cell that never wrote blocked the next writer"
done
ok "a marked cell that never writes leaves the live writers once its metadata names its marker"

# --- long turns ---------------------------------------------------------------
# One turn runs two writers of a type one after the other; a WORKSPACE cell of
# that type dispatched after both stopped never registers, while a third writer
# of the type still does.
reset
mkdir -p "$scratch/copy-a"
for n in 1 2; do
  [[ -z "$(ndispatch p46 general-purpose 'change the module' "tuw46-$n")" ]] || fail "sequential writer $n was refused"
  meta "w46-$n" "tuw46-$n"; nstart "w46-$n" general-purpose p46; nstop "w46-$n" general-purpose
done
[[ -z "$(ndispatch p46 general-purpose "benchmark it
WORKSPACE: $scratch/copy-a" tuo46)" ]] || fail "the WORKSPACE cell was refused"
nstart o46 general-purpose p46
[[ "$(live_lines)" -eq 0 ]] || fail "a WORKSPACE cell registered as a writer because earlier writers of its type ran in its turn"
[[ -z "$(ndispatch p46 general-purpose 'change a third module' tuw46-3)" ]] || fail "the third sequential writer was refused"
nstart w46-3 general-purpose p46
live_has w46-3 || fail "the third writer of the turn did not register"
ok "a long turn's finished writers grant no registration to a later marked cell of their type; a later writer still registers"

# demotion happens only under the lock: with the lock busy the write is still denied and the cell stays live
reset
[[ -z "$(ndispatch p15 general-purpose 'READ-ONLY: look' tum15)" ]] || fail "READ-ONLY dispatch refused"
nstart m15 general-purpose p-unrecorded; meta m15 tum15
mkdir "$nf/.agents/.writers-lock"
# dated an hour ahead, so a write slowed past the reap age under load still finds the lock busy
python3 -c 'import os,sys,time; t=time.time()+3600; os.utime(sys.argv[1], (t, t))' "$nf/.agents/.writers-lock"
out="$(nwrite m15 general-purpose "$pf/notes/x.md")"
rmdir "$nf/.agents/.writers-lock"
denied "$out" || fail "a READ-ONLY write passed while the lock was busy"
live_has m15 && grep -q 'lock is busy' "$scratch/gerr" || fail "a demotion ran without the lock, or skipped it silently"
ok "with the lock busy a marked cell's write is denied and its demotion is skipped aloud"

# many concurrent marked writes beside live writers: every one denied, the writers kept
reset
nstart w16a implementer p-a; nstart w16b mechanic p-b
[[ -z "$(ndispatch p16 general-purpose 'READ-ONLY: look' tum16)" ]] || fail "READ-ONLY dispatch refused"
meta m16 tum16; nstart m16 general-purpose p-c
for i in $(seq 1 24); do (nwrite m16 general-purpose "$pf/notes/x.md" > "$scratch/c16-$i" 2>/dev/null) & done; wait
for i in $(seq 1 24); do denied "$(<"$scratch/c16-$i")" || fail "concurrent READ-ONLY write $i was not denied ('$(<"$scratch/c16-$i")')"; done
live_has w16a && live_has w16b || fail "concurrent demotions lost a live writer: '$(cat "$nlive")'"
! live_has m16 || fail "the marked cell stayed live after 24 writes"
ok "24 concurrent READ-ONLY writes are all denied and both live writers stay registered"

# OUTSIDE cells: two in one message pass beside a writer, write their own
# directories, are denied the checkout, and never hold the lead
reset
mkdir -p "$scratch/copy-a" "$scratch/copy-b"
[[ -z "$(ndispatch p20 general-purpose 'change the module' tuw20)" ]] || fail "the writer was refused"
[[ -z "$(ndispatch p20 general-purpose "WORKSPACE: $scratch/copy-a" tuo20a)" ]] || fail "the first outside cell was refused"
[[ -z "$(ndispatch p20 implementer "build the model
WORKSPACE: $scratch/copy-b" tuo20b)" ]] || fail "the second outside cell was refused"
grep -q $'^tuo20a\tOUTSIDE$' "$nf/.agents/.cell-markers-s2" && grep -q $'^tuo20b\tOUTSIDE$' "$nf/.agents/.cell-markers-s2" \
  || fail "the outside dispatches were not recorded: $(cat "$nf/.agents/.cell-markers-s2")"
meta w20 tuw20; meta o20a tuo20a; meta o20b tuo20b
nstart w20 general-purpose p20; nstart o20a general-purpose p20; nstart o20b implementer p20
! live_has o20b || fail "an outside cell of a type no writer shares registered as a writer"
[[ -z "$(nwrite o20a general-purpose "$scratch/copy-a/finance.py")" ]] || fail "an outside cell was refused its own directory"
! live_has o20a || fail "an outside cell that shared a writer's type stayed live after its first write"
out="$(nwrite o20b implementer "$nf/src/x.py")"
denied "$out" && [[ "$out" == *"dispatched to work outside this checkout"* ]] || fail "an outside cell wrote in the checkout ($out)"
denied "$(nwrite o20a general-purpose "src/y.py")" || fail "an outside cell wrote in the checkout through a relative path"
[[ -z "$(nwrite w20 general-purpose "$nf/src/x.py")" ]] || fail "the one writer was refused the checkout"
denied "$(ndispatch p20 mechanic 'change another module' tuw20b)" || fail "a second writer passed beside the first"
nstop w20 general-purpose
[[ -z "$(nlead p20 "$nf/src/x.py")" ]] || fail "outside cells held the lead's edit"
ok "outside cells pass beside a writer, keep to their directories, and leave the main tree to the lead"

# a lane cell is held to its worktree the same way
reset
printf '{"runs":{"run":{"lanes":{"ui":{"workspace":"%s"}}}}}' "$scratch/copy-a" > "$nf/.agents/.workloop-state.json"
[[ -z "$(ndispatch p21 general-purpose 'WORKLOOP WORKER BRIEF — run/ui' tul21)" ]] || fail "the lane was refused"
meta l21 tul21; nstart l21 general-purpose p21
denied "$(nwrite l21 general-purpose "$nf/src/x.py")" || fail "a lane cell wrote in the checkout"
[[ -z "$(nwrite l21 general-purpose "$scratch/copy-a/x.py")" ]] || fail "a lane cell was refused its worktree"
rm -f "$nf/.agents/.workloop-state.json"
ok "a lane cell writes its worktree and is denied the checkout"

# an explicit READ-ONLY outranks a lane brief: the cell writes nothing, not even in the lane's worktree
reset
printf '{"runs":{"run":{"lanes":{"ui":{"workspace":"%s"}}}}}' "$scratch/lane-ui" > "$nf/.agents/.workloop-state.json"
[[ -z "$(ndispatch p22 general-purpose 'READ-ONLY: review the lane
WORKLOOP REVIEWER BRIEF — run/ui' tur22)" ]] || fail "a READ-ONLY lane review was refused"
meta r22 tur22; nstart r22 general-purpose p22
denied "$(nwrite r22 general-purpose "$scratch/lane-ui/x.py")" || fail "a READ-ONLY prompt carrying a lane brief wrote in the lane's worktree"
rm -f "$nf/.agents/.workloop-state.json"
ok "a READ-ONLY prompt carrying a lane brief writes nothing"

# --- lane worktrees nested in the checkout -------------------------------------
# A real repository with a workloop lane at .agents/worktrees/r/l and a real
# submodule at src/vendor: the nearest Git working tree decides what is the
# checkout's, and a submodule stays the checkout's.
gr="$(cd "$scratch" && pwd -P)/nested"
glane="$gr/.agents/worktrees/r/l"
gtx="$scratch/transcripts4"
mkdir -p "$gr/.agents" "$gr/src"
git init -q "$gr"; printf '.agents/worktrees/\n' > "$gr/.gitignore"
git -C "$gr" add .gitignore; git -C "$gr" -c user.name=t -c user.email=t@t commit -qm root
git -C "$gr" worktree add -q -b r/l "$glane"
git init -q "$scratch/subsrc"; git -C "$scratch/subsrc" -c user.name=t -c user.email=t@t commit -q --allow-empty -m sub
git -C "$gr" -c protocol.file.allow=always submodule add -q "$scratch/subsrc" src/vendor 2>/dev/null
[[ "$(git -C "$gr/src/vendor" rev-parse --show-superproject-working-tree)" == "$gr" ]] || fail "the submodule fixture is not a submodule of $gr"
mkdir -p "$gr/src/fake"; printf 'gitdir: %s/missing\n' "$scratch" > "$gr/src/fake/.git"
git init -q "$gr/.agents/worktrees/foreign"
# A `git init` over a folder the checkout tracks must not let a second writer in.
mkdir -p "$gr/src/tracked"; printf 'x\n' > "$gr/src/tracked/a.py"
git -C "$gr" add src/tracked/a.py; git -C "$gr" -c user.name=t -c user.email=t@t commit -qm tracked
git init -q "$gr/src/tracked"
gfire() {  # key=value ... -> stdout
  local args=(--arg project_dir "$gr" --arg session_id s4 --arg transcript_path "$gtx/main.jsonl") pair
  for pair in "$@"; do args+=(--arg "${pair%%=*}" "${pair#*=}"); done
  jq -nc "${args[@]}" '$ARGS.named
    | .tool_input = ({subagent_type, prompt, file_path} | with_entries(select(.value != null)))
    | del(.subagent_type, .prompt, .file_path)' | bash "$gate" 2>"$scratch/gerr"
}
gdispatch() { gfire event=PreToolUse tool_name=Agent prompt_id="$1" subagent_type="$2" prompt="$3" tool_use_id="$4"; }
gstart() { gfire event=SubagentStart prompt_id="$3" agent_id="$1" agent_type="$2" >/dev/null; }
gwrite() { gfire event=PreToolUse tool_name=Write agent_id="$1" agent_type="$2" file_path="$3"; }
glead() { gfire event=PreToolUse tool_name=Edit prompt_id="$1" file_path="$2"; }
gmeta() { mkdir -p "$gtx/s4/subagents"; printf '{"toolUseId":"%s"}\n' "$2" > "$gtx/s4/subagents/agent-$1.meta.json"; }

[[ -z "$(gdispatch p30 general-purpose 'change the module' tuw30)" ]] || fail "the writer was refused"
gstart w30 general-purpose p30
for target in "$glane/src/x.py" "$glane/new/deep/x.py" "$glane"; do
  [[ -z "$(glead p30 "$target")" ]] || fail "the lead was refused $target, in a nested lane worktree, beside a writer in the checkout"
done
for target in "$gr/src/x.py" "$gr/.agents/worktrees/r/x.py" "$gr/.agents/worktrees/r/l2/x.py" "$gr/src/vendor/x.py" "$gr/src/fake/x.py" "src/vendor/x.py" \
              "$gr/.agents/worktrees/foreign/x.py" "$gr/src/tracked/a.py"; do
  denied "$(glead p30 "$target")" || fail "the lead edited $target beside a writer in the checkout"
done
ok "the lead edits a nested lane freely beside a writer; the checkout, its run folder, a submodule, an unreadable .git and any other nested repository stay the checkout's"

[[ -z "$(gdispatch p30 general-purpose "WORKSPACE: $scratch/copy-a" tuo30)" ]] || fail "the outside cell was refused"
gmeta o30 tuo30; gstart o30 general-purpose p30
[[ -z "$(gwrite o30 general-purpose "$glane/src/x.py")" ]] || fail "an outside cell was refused a nested lane worktree"
for target in "$gr/src/x.py" "$gr/src/vendor/x.py" "$gr/.agents/worktrees/r/x.py" "$gr/src/tracked/a.py"; do
  denied "$(gwrite o30 general-purpose "$target")" || fail "an outside cell wrote $target, in the checkout"
done
ok "an OUTSIDE cell writes into a nested lane worktree and is denied the checkout proper and its submodule"

printf '{"runs":{"r":{"lanes":{"l":{"workspace":"%s"},"gone":{"workspace":"%s/.agents/worktrees/r/gone"}}}}}' "$glane" "$gr" > "$gr/.agents/.workloop-state.json"
[[ -z "$(gdispatch p30 implementer 'WORKLOOP WORKER BRIEF — r/l' tul30)" ]] || fail "a brief for a nested lane was refused beside a writer"
grep -q $'^tul30\tOUTSIDE$' "$gr/.agents/.cell-markers-s4" || fail "the nested lane's dispatch was not recorded OUTSIDE"
gmeta l30 tul30; gstart l30 implementer p30
[[ -z "$(gwrite l30 implementer "$glane/src/x.py")" ]] || fail "a nested lane cell was refused its worktree"
denied "$(gwrite l30 implementer "$gr/src/x.py")" || fail "a nested lane cell wrote in the checkout"
denied "$(gdispatch p30 mechanic 'WORKLOOP WORKER BRIEF — r/gone' tug30)" || fail "a brief for a lane whose worktree is missing under the checkout exempted a writer"
rm -f "$gr/.agents/.workloop-state.json"
ok "a brief for a lane nested in the checkout passes as OUTSIDE; the cell writes its worktree and is denied the checkout"
# a main lane is a plain writer of this checkout wherever its run's checkout is: a worktree of
# this repository (`init --repo <worktree> --lane`) shares its tree with whoever works there
printf '{"runs":{"r":{"lanes":{"solo":{"place":"main","workspace":"%s","branch":null}}}}}' "$glane" > "$gr/.agents/.workloop-state.json"
denied "$(gdispatch p30 mechanic 'WORKLOOP WORKER BRIEF — r/solo' tus30)" || fail "a main lane whose checkout is a worktree of this repository exempted a second writer"
rm -f "$gr/.agents/.workloop-state.json"
ok "a main lane whose run checkout is a linked worktree is still a plain writer here"

for ws in "$glane" "$glane/src" "$gr/src/vendor" "$gr/src/tracked"; do
  mkdir -p "$ws"
  out="$(gdispatch p30 mechanic "WORKSPACE: $ws" tuws30)"
  denied "$out" && [[ "$out" == *"WORKSPACE line was not accepted"* ]] || fail "WORKSPACE $ws was accepted ($out)"
done
[[ "$(gdispatch p30 mechanic "WORKSPACE: $glane" tuws30b)" == *"worktree or clone of this repository"* ]] || fail "a nested worktree WORKSPACE was not refused as this repository's worktree"
[[ "$(gdispatch p30 mechanic "WORKSPACE: $gr/src/vendor" tuws30c)" == *"lies inside this checkout"* ]] || fail "a submodule WORKSPACE was not refused as inside the checkout"
ok "a WORKSPACE naming a nested worktree of this repository, or a submodule, is refused"

# --- two sessions in one checkout (spec Unit 3.1, ruling R7) --------------------
# Seam: the gate's events for two session ids against one fixture checkout; it
# catches a gate that keys its live writers on the session, a foreign row that
# never clears, and a lead edit refused rather than warned, and misses whether
# Claude Code shows the warning to the person.
sfire() {  # <session> key=value ... -> stdout; stderr lands in $scratch/gerr
  local args=(--arg project_dir "$nf" --arg session_id "$1" --arg transcript_path "$transcripts/$1.jsonl") pair
  shift
  for pair in "$@"; do args+=(--arg "${pair%%=*}" "${pair#*=}"); done
  jq -nc "${args[@]}" '$ARGS.named
    | .tool_input = ({subagent_type, prompt, file_path, task_id} | with_entries(select(.value != null)))
    | del(.subagent_type, .prompt, .file_path, .task_id)' | env HOME="$home" bash "$ngate" 2>"$scratch/gerr"
}
warned() { [[ "$1" == *'"additionalContext"'* && "$1" != *'"permissionDecision"'* ]]; }
reset
[[ -z "$(sfire sa event=PreToolUse tool_name=Agent prompt_id=pa subagent_type=implementer prompt='change the module' tool_use_id=tua)" ]] \
  || fail "R7: session A's first writer was refused"
sfire sa event=SubagentStart prompt_id=pa agent_id=wa agent_type=implementer >/dev/null
grep -q $'^sa\twa\timplementer\tpa$' "$nlive" || fail "R7: A's writer is not one line of the checkout's live file: $(cat "$nlive")"
out="$(ndispatch pb general-purpose 'change another module' tub)"
denied "$out" && [[ "$out" == *"wa (implementer) of session sa"* && "$out" == *"workloop lane"* && "$out" == *"WORKSPACE:"* && "$out" != *EnterWorktree* ]] \
  || fail "row 11: session B's writer passed, or its refusal does not name A's session and cell ($out)"
[[ -z "$(ndispatch pb general-purpose 'READ-ONLY: look around' tubr)" ]] || fail "R7: B's READ-ONLY cell was refused beside A's writer"
out="$(nlead pb "$nf/src/x.py")"
warned "$out" && [[ "$out" == *"session sa"* && "$out" == *"wa (implementer)"* ]] \
  || fail "row 11: B's own edit was refused, or allowed without a warning naming A ($out)"
out="$(sfire sa event=PreToolUse tool_name=Edit prompt_id=pa file_path="$nf/src/x.py")"
denied "$out" || fail "R7: A's lead edited beside its own live writer"
sfire sa event=SubagentStop agent_id=wa agent_type=implementer >/dev/null
[[ -z "$(ndispatch pb general-purpose 'change another module' tub2)" ]] || fail "row 11: B's writer was refused after A's writer returned"
[[ -z "$(sfire sa event=PreToolUse tool_name=Edit prompt_id=pa2 file_path="$nf/src/x.py")" ]] || fail "R7: B's pending writer refused A's lead edit"
ok "row 11: B's writer is refused naming A's session and cell, B's own edit passes with a warning naming A, and B's writer passes once A's returns"

# Another session's writer that ended without a SubagentStop is swept from its
# transcripts: an interruption, a final answer, or both transcripts quiet 30 min.
foreign_row() {  # <how the cell's transcript ends: interrupted|answer|quiet|waiting|working>
  reset
  sfire sa event=PreToolUse tool_name=Agent prompt_id=pa subagent_type=implementer prompt='change it' tool_use_id=tua >/dev/null
  sfire sa event=SubagentStart prompt_id=pa agent_id=wa agent_type=implementer >/dev/null
  mkdir -p "$transcripts/sa/subagents"
  local log="$transcripts/sa/subagents/agent-wa.jsonl" at='"timestamp":"2026-11-24T10:00:00.000Z","cwd":"/x"'
  printf '{"type":"user",%s,"message":{"role":"user","content":"change it"}}\n' "$at" > "$log"
  case "$1" in
    interrupted) printf '{"type":"user",%s,"message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}\n' "$at" >> "$log" ;;
    answer) printf '{"type":"assistant",%s,"message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"done"}]}}\n' "$at" >> "$log" ;;
    waiting) printf '{"type":"assistant",%s,"message":{"role":"assistant","content":[{"type":"tool_use","id":"b1","name":"Bash","input":{"command":"make test","run_in_background":true}}]}}\n{"type":"user",%s,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"b1","content":"started"}]},"toolUseResult":{"backgroundTaskId":"bg1"}}\n{"type":"assistant",%s,"message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"waiting on the tests"}]}}\n' "$at" "$at" "$at" >> "$log" ;;
    quiet|working) printf '{"type":"assistant",%s,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"make"}}]}}\n' "$at" >> "$log" ;;
  esac
  : > "$transcripts/sa.jsonl"
  if [[ "$1" == quiet || "$1" == waiting ]]; then
    touch -t 202611240800 "$log" "$transcripts/sa.jsonl"
  fi
}
for end in interrupted answer quiet; do
  foreign_row "$end"
  [[ -z "$(ndispatch pb general-purpose 'change another module' tub)" ]] || fail "a foreign writer whose transcript shows it $end still refused B's writer"
  ! grep -q $'^sa\twa\t' "$nlive" || fail "a foreign writer that $end stayed in the live file"
done
for end in working waiting; do
  foreign_row "$end"
  out="$(ndispatch pb general-purpose 'change another module' tub)"
  denied "$out" && [[ "$out" == *"of session sa"* ]] || fail "a foreign writer still $end was swept ($out)"
done
ok "another session's writer leaves once its transcript ends in an interruption or a final answer, or both transcripts stay quiet 30 min; a working one, or one waiting on its own background command, stays"

# --- a resumed session's READ-ONLY cell (spec acceptance row 10, the gate's part) ---
# The session restarts with /resume: session-start drops this session's live
# lines and keeps its marker ledger (Unit 1.8). The lead messages the cell,
# which starts again with its metadata already written.
reset
sfire sa event=PreToolUse tool_name=Agent prompt_id=pa subagent_type=implementer prompt='change it' tool_use_id=tua >/dev/null
sfire sa event=SubagentStart prompt_id=pa agent_id=wa agent_type=implementer >/dev/null
[[ -z "$(ndispatch p70 general-purpose 'READ-ONLY: read the logs' tur70)" ]] || fail "row 10: the READ-ONLY dispatch was refused"
nstart r70 general-purpose p70; meta r70 tur70
python3 "$nf/.agents/hooks/lib/cell_markers.py" drop-session "$nf" s2 "$transcripts/s2.jsonl" || fail "row 10: drop-session failed"
! grep -q '^s2	' "$nlive" || fail "row 10: drop-session left this session's lines: $(cat "$nlive")"
grep -q $'^sa\twa\t' "$nlive" || fail "row 10: drop-session dropped another live session's line"
nstart r70 general-purpose p71
[[ "$(live_lines)" -eq 0 ]] || fail "row 10: the resumed READ-ONLY cell registered as a writer"
warned "$(nlead p71 "$nf/src/x.py")" || fail "row 10: the lead's write beside its resumed READ-ONLY cell was refused"
ok "row 10: after a resume, a READ-ONLY cell brought back does not register, and the lead's write passes"

reset
printf 's2\tw1\timplementer\tp1\nsold\two\timplementer\tp0\nsnew\twn\timplementer\tp0\n' > "$nlive"
mkdir -p "$transcripts"; : > "$transcripts/snew.jsonl"; : > "$transcripts/sold.jsonl"; touch -t 202611200000 "$transcripts/sold.jsonl"
python3 "$nf/.agents/hooks/lib/cell_markers.py" drop-session "$nf" s2 "$transcripts/s2.jsonl"
[[ "$(cat "$nlive")" == $'snew\twn\timplementer\tp0' ]] || fail "drop-session kept the wrong lines: $(cat "$nlive")"
ok "a start drops its own lines and those of a session whose transcript has not changed in a day"

# --- briefs whose run lives elsewhere (spec Unit 3.2, acceptance row 23) ------
other="$(cd "$scratch" && pwd -P)/other-repo"
git init -q "$other"; git -C "$other" -c user.name=t -c user.email=t@t commit -q --allow-empty -m root
mkdir -p "$other/.agents/worktrees/run/lane/.workloop" "$other/.agents/worktrees/run/.workloop/cells"
printf '{"runs":{"run":{"repo":"%s","lanes":{"lane":{"workspace":"%s/.agents/worktrees/run/lane"},"solo":{"place":"main","workspace":"%s"}},"cells":{"scout":{"role":"research"},"checker":{"role":"qa"}}}}}' \
  "$other" "$other" "$other" > "$other/.agents/.workloop-state.json"
reset
[[ -z "$(ndispatch p80 general-purpose 'change the module' tuw80)" ]] || fail "row 23: the first writer was refused"
for lane in lane solo; do
  out="$(ndispatch p80 implementer "WORKLOOP WORKER BRIEF — run/$lane
Read the full brief at $other/.agents/worktrees/run/lane/.workloop/BRIEF.md before anything else" "tul80$lane")"
  [[ -z "$out" ]] || fail "row 23: a brief for lane $lane of another repository's run was refused beside a writer ($out)"
  grep -q "^tul80$lane	OUTSIDE$" "$nf/.agents/.cell-markers-s2" || fail "row 23: lane $lane of another repository was not recorded OUTSIDE"
done
for cell in scout checker; do
  [[ -z "$(ndispatch p80 general-purpose "WORKLOOP CELL BRIEF — run/$cell
Read the full brief at $other/.agents/worktrees/run/.workloop/cells/$cell.md before anything else" "tuc80$cell")" ]] \
    || fail "3.2: a $cell cell brief with no READ-ONLY line was refused beside a writer"
  grep -q "^tuc80$cell	READ-ONLY$" "$nf/.agents/.cell-markers-s2" || fail "3.2: the $cell cell was not recorded READ-ONLY"
done
denied "$(ndispatch p80 general-purpose "WORKLOOP CELL BRIEF — run/ghost
Read the full brief at $other/.agents/worktrees/run/.workloop/cells/ghost.md" tuc80g)" || fail "3.2: a cell the run does not record passed as read-only"
denied "$(ndispatch p80 implementer 'WORKLOOP WORKER BRIEF — run/lane' tul80n)" || fail "3.2: a header with no brief path read another repository's run"
# A run whose state file lives anywhere (a custom --state, or a lead in one
# repository running --repo another): the brief file names it on its State line.
mkdir -p "$scratch/custom" "$scratch/cust-lane/.workloop"
printf '{"runs":{"cust":{"repo":"%s","lanes":{"l":{"workspace":"%s/cust-lane"}}}}}' "$other" "$scratch" > "$scratch/custom/state.json"
printf 'WORKLOOP WORKER BRIEF — cust/l\nState: .agents/workloop.py --state %s/custom/state.json status cust\n' "$scratch" > "$scratch/cust-lane/.workloop/BRIEF.md"
[[ -z "$(ndispatch p80 implementer "WORKLOOP WORKER BRIEF — cust/l
Read the full brief at $scratch/cust-lane/.workloop/BRIEF.md before anything else" tul80c)" ]] \
  || fail "3.2: a lane whose run state the brief file names (--state) was refused beside a writer"
grep -q "^tul80c	OUTSIDE$" "$nf/.agents/.cell-markers-s2" || fail "3.2: the --state lane was not recorded OUTSIDE"
ok "row 23: a lane of a run recorded in another repository is OUTSIDE and passes beside a writer; a run's research or QA cell is read-only with no marker line; a header naming nothing recorded is a writer"

# --- the first edit hears of another session (spec Unit 5.2) ------------------
# A peer that committed here 2 minutes ago is named at this session's first
# edit, with EnterWorktree, and not again at the next.
reset
rm -f "$nf/.agents/".writers-told-*
mkdir -p "$transcripts"; : > "$transcripts/s2.jsonl"; : > "$transcripts/peer-1.jsonl"
peer_ledger="$nf/.agents/.wrap-commits-$(printf '%s' peer-1 | cksum | tr -d ' ')"
: > "$peer_ledger"; python3 -c 'import os,sys,time; t=time.time()-120; os.utime(sys.argv[1], (t, t))' "$peer_ledger"
nfire_first() { nfire event=PreToolUse tool_name=Edit prompt_id=p90 file_path="$nf/src/x.py" transcript_path="$transcripts/s2.jsonl"; }
out="$(nfire_first)"
warned "$out" && [[ "$out" == *"session peer-1 committed here 2 min ago"* && "$out" == *"git worktree add"* ]] \
  || fail "5.2: the first edit did not name the peer that committed 2 minutes ago ($out)"
[[ -z "$(nfire_first)" ]] || fail "5.2: the peer was named again at the second edit"
rm -f "$peer_ledger" "$nf/.agents/".writers-told-*
ok "a session's first edit names another session that committed here in the last 10 minutes, with a worktree remedy, and later edits do not"

# disabled
printf '{"hooks":{"parallel_writers":{"enabled":false}}}\n' > "$dir/.agents/config.json"
[[ -z "$(dispatch p4 implementer)" && -z "$(dispatch p4 mechanic)" ]] || fail "the toggle did not disable the gate"
ok "the config toggle turns the gate off"

printf '\nall parallel-writers tests passed\n'
