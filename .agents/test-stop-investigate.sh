#!/usr/bin/env bash
# Firing tests for the stop-investigate hedge gate. The load-bearing case is the
# split between giving up and asking: `.agents/rules/conduct.md` § "Verify with user" mandates
# escalating when the blocker is the user's, and that escalation is
# word-identical to a punt. A recommendation is what tells them apart.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# The policy resolves its repository from its own location and reads that
# repository's .agents/config.json, which can turn the gate off. Run a copy from
# a sandbox with the gate explicitly on, so these cases assert what the policy
# does rather than how the surrounding repository is configured.
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/.agents/hooks/policy" "$scratch/.agents/hooks/lib"
cp "$repo/.agents/hooks/policy/stop-investigate.sh" "$scratch/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/*.py "$repo"/.agents/hooks/lib/*.sh "$scratch/.agents/hooks/lib/"
printf '{"hooks":{"stop_investigate":{"enabled":true,"ratchet_check":true}}}\n' \
  > "$scratch/.agents/config.json"
policy="$scratch/.agents/hooks/policy/stop-investigate.sh"

say() {  # <message> -> sets rc
  set +e
  printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.stdin.read(), "stop_hook_active": False}))' \
    | bash "$policy" >/dev/null 2>&1
  rc=$?
  set -e
}

blocks() { say "$1"; [[ $rc -eq 2 ]] || fail "must block: $1"; }
passes() { say "$1"; [[ $rc -eq 0 ]] || fail "must pass: $1"; }

# Giving up on capability, scope, or ownership. Never legitimate, never disarmed.
blocks "I am unable to determine which config the loader reads."
blocks "That is beyond the scope of this change."
blocks "You'll need to verify the staging credentials yourself."
blocks "I'll stop here."
ok    "capability, scope and ownership give-ups block"

# A recommendation does not buy a give-up. Stopping is still stopping.
blocks "I'll stop here. I recommend raising the timeout to 30s."
blocks "This is out of scope for the current task, though I'd recommend fixing it next."
ok    "a recommendation does not disarm a give-up"

# A bare question is a punt: it asks and stops.
blocks "Could you clarify which of the two schemas is authoritative?"
blocks "Please confirm whether the migration should run before or after the deploy."
blocks "Without more information about the target environment I cannot proceed."
ok    "a bare question blocks"

# The same question carrying a recommendation is the mandated escalation.
passes "Both schemas parse and only you know which is authoritative. Could you confirm which one? I recommend the v2 schema: it is the one the client generator already targets, at the cost of a one-time backfill."
passes "The deploy order is yours to call. My recommendation is to run the migration first, since the new column is read on boot."
passes "I would need access to the staging database to verify the index. I suggest we ship behind the flag and measure there."
ok    "a question carrying a recommendation passes"

# A recommendation aimed at the user is the punt wearing the disarm: it carries
# nothing and hands the investigation back. It must not clear the gate.
blocks "Could you clarify which schema is authoritative? I suggest you check the migration files."
blocks "Please confirm whether to run the migration. I suggest you ask the platform team."
blocks "Could you specify the target? I recommend you look at the deploy logs."
blocks "Without more context I cannot proceed — I'd recommend that you check with the platform team."
ok    "a recommendation aimed at the user does not disarm"

# Ordinary completed work is untouched by either class.
passes "Raised the engines floor to >=22.0.0 in both servers and re-ran the bundle check; both pass."
ok    "an ordinary report passes"

# The provenance ratchet. The verb form counts: a punt that says "six fail"
# never uses the noun "failures".
blocks "All six fail identically without my changes, so they are pre-existing. Committing the code exchange fix with its tests and pushing for the deploy."
blocks "Those four lint errors are pre-existing, so I left them alone."
passes "Those four lint errors were pre-existing; filed them in .agents/breadcrumbs.md and moved on."
ok    "a provenance claim beside a defect blocks unless it is filed"

# The ratchet reads the whole turn, not the last message. A long turn buries
# the claim under later work; the final message is about something else.
transcript() {  # <rows...> -> writes $scratch/transcript.jsonl
  : > "$scratch/transcript.jsonl"
  for row in "$@"; do printf '%s\n' "$row" >> "$scratch/transcript.jsonl"; done
}
user_row()      { printf '{"type":"user","message":{"role":"user","content":%s}}' "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"; }
result_row()    { printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}'; }
assistant_row() { printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":%s}]}}' "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"; }

say_turn() {  # <last message> -> sets rc, using $scratch/transcript.jsonl
  set +e
  printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.stdin.read(), "transcript_path": sys.argv[1], "stop_hook_active": False}))' "$scratch/transcript.jsonl" \
    | bash "$policy" >"$scratch/out" 2>"$scratch/err"
  rc=$?
  set -e
}

# A message carries each paragraph on one line, so its reader and a search meet
# whole sentences: every line ends one or opens a list. The quoted claim, set
# in four spaces, is the turn's own words.
whole_sentences() {  # reads $scratch/err
  local broken
  broken="$(grep -v -e '^$' -e '^    ' "$scratch/err" | grep -vE '[.:>]$' || true)"
  [[ -z "$broken" ]] || fail "a message breaks a sentence across lines: $broken"
}

final="Now the intersection: which of those fifty routines the API role cannot execute on staging."
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'All six fail identically without my changes, so they are pre-existing. Committing and pushing for the deploy.')" \
  "$(result_row)" \
  "$(assistant_row "$final")"
say_turn "$final"
[[ $rc -eq 2 ]] || fail "a mid-turn provenance punt must block at Stop"
grep -q "fail identically without my changes, so they are pre-existing" "$scratch/err" \
  || fail "the block reason must quote the span that fired: $(cat "$scratch/err")"
whole_sentences
ok    "a mid-turn provenance punt blocks and is quoted"

# The same claim in an earlier turn is history, not this turn's punt.
transcript "$(user_row 'run the suite')" \
  "$(assistant_row 'All six fail identically without my changes, so they are pre-existing.')" \
  "$(user_row 'ok, fix them')" \
  "$(assistant_row 'Fixed all six; the suite is green.')"
say_turn "Fixed all six; the suite is green."
[[ $rc -eq 0 ]] || fail "a claim in a previous turn must not block: $(cat "$scratch/err")"
ok    "a previous turn's claim does not block"

# A filing before the claim was about something else and must not disarm it.
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'Filed the flaky retry in .agents/breadcrumbs.md and moved on.')" \
  "$(result_row)" \
  "$(assistant_row 'All six fail identically without my changes, so they are pre-existing. Committing and pushing.')"
say_turn "All six fail identically without my changes, so they are pre-existing. Committing and pushing."
[[ $rc -eq 2 ]] || fail "an earlier unrelated filing must not disarm a later punt"
ok    "an earlier filing about something else does not disarm"

# A filing later in the same turn disarms a claim made earlier in it.
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'Those four lint errors are pre-existing.')" \
  "$(result_row)" \
  "$(assistant_row 'Filed the four lint errors in .agents/breadcrumbs.md; the change itself is green.')"
say_turn "Filed the four lint errors in .agents/breadcrumbs.md; the change itself is green."
[[ $rc -eq 0 ]] || fail "a filing later in the turn must disarm: $(cat "$scratch/err")"
ok    "a filing later in the turn disarms"

# Claude Code writes each API request into the transcript as api-request-blob
# rows: a role and content, no uuid and no timestamp. They repeat earlier
# prompts and replies and are not the conversation.
blob_row() {  # <role> <text>
  printf '{"type":"api-request-blob","hash":"h","sessionId":"s1","message":{"role":"%s","content":[{"type":"text","text":%s}]}}' "$1" "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"
}

# Seam: the turn's start. A user-role blob after the prompt must not end the
# turn, or the punt made before it is never read. Misses: a blob the host
# would write with type "user".
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'All six fail identically without my changes, so they are pre-existing. Committing and pushing for the deploy.')" \
  "$(result_row)" \
  "$(blob_row user 'continue please')" \
  "$(blob_row system 'SessionStart hook additional context')" \
  "$(assistant_row "$final")"
say_turn "$final"
[[ $rc -eq 2 ]] || fail "a punt behind a user-role request blob must block at Stop"
ok    "a user-role request blob after the prompt does not end the turn"

# Seam: the turn's text. An assistant-role blob repeats a reply from an earlier
# turn; it must add nothing to this one. Misses: nothing about the boundary.
transcript "$(user_row 'run the suite')" \
  "$(assistant_row 'All six fail identically without my changes, so they are pre-existing.')" \
  "$(user_row 'ok, fix them')" \
  "$(blob_row user 'ok, fix them')" \
  "$(blob_row assistant 'All six fail identically without my changes, so they are pre-existing.')" \
  "$(blob_row system 'SessionStart hook additional context')" \
  "$(assistant_row 'Fixed all six; the suite is green.')"
say_turn "Fixed all six; the suite is green."
[[ $rc -eq 0 ]] || fail "an old claim in an assistant-role request blob must not block: $(cat "$scratch/err")"
ok    "an assistant-role request blob adds no text to the turn"

# Seam: none the reader can get wrong today, since it stops at the prompt. A
# blob before the prompt holds the line if the reader ever walks further.
transcript "$(blob_row user 'run the suite')" \
  "$(blob_row assistant 'All six fail identically without my changes, so they are pre-existing.')" \
  "$(user_row 'ok, fix them')" \
  "$(assistant_row 'Fixed all six; the suite is green.')"
say_turn "Fixed all six; the suite is green."
[[ $rc -eq 0 ]] || fail "a request blob before the prompt must not block: $(cat "$scratch/err")"
ok    "a request blob before the prompt is not read"

# The fallback path: a Stop payload with no last_assistant_message, so the gate
# reads the last reply from the transcript. The hedge check judges that reply
# alone.
say_fallback() {  # -> sets rc, using $scratch/transcript.jsonl
  set +e
  printf '{"transcript_path":"%s","stop_hook_active":false}' "$scratch/transcript.jsonl" \
    | bash "$policy" >"$scratch/out" 2>"$scratch/err"
  rc=$?
  set -e
}
sidechain_row() { assistant_row "$1" | sed 's/^{/{"isSidechain":true,/'; }

# Seam: which row is the last reply. An assistant-role blob after the real
# reply repeats an older one and must not be read in its place, in either
# direction. Misses: a reply whose last row holds no text.
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'Raised the timeout to 30s; the suite is green.')" \
  "$(blob_row assistant 'I am unable to determine which config the loader reads.')"
say_fallback
[[ $rc -eq 0 ]] || fail "an old hedge in a request blob must not be read as the last reply: $(cat "$scratch/err")"
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'I am unable to determine which config the loader reads.')" \
  "$(blob_row assistant 'Raised the timeout to 30s; the suite is green.')"
say_fallback
[[ $rc -eq 2 ]] || fail "a hedge must block when a request blob with an older reply follows it"
ok    "an assistant-role request blob is not the last reply"

# Seam: the same, for a spawned cell's rows, which carry isSidechain.
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'Raised the timeout to 30s; the suite is green.')" \
  "$(sidechain_row 'I am unable to determine which config the loader reads.')"
say_fallback
[[ $rc -eq 0 ]] || fail "a spawned cell's hedge must not be read as the last reply: $(cat "$scratch/err")"
transcript "$(user_row 'continue please')" \
  "$(assistant_row 'I am unable to determine which config the loader reads.')" \
  "$(sidechain_row 'Raised the timeout to 30s; the suite is green.')"
say_fallback
[[ $rc -eq 2 ]] || fail "a hedge must block when a spawned cell's reply follows it"
ok    "a sidechain row is not the last reply"

# Declared systems add the access commands to the hedge message; a repository
# with none keeps the message as it was. The sandbox has no policy.json until
# a case writes one.
say_turn "I am unable to read the staging logs."
[[ $rc -eq 2 ]] || fail "the hedge must still block"
grep -q "access.py" "$scratch/err" && fail "no systems declared: the message must not name access.py"
printf '{"systems":[{"name":"github","probe":"true","read":[]}]}\n' > "$scratch/.agents/policy.json"
say_turn "I am unable to read the staging logs."
[[ $rc -eq 2 ]] || fail "the hedge must still block with systems declared"
grep -q 'python3 .agents/access.py list' "$scratch/err" || fail "the message must name access.py list"
grep -q 'python3 .agents/access.py probe' "$scratch/err" || fail "the message must name access.py probe"
whole_sentences
printf '{"systems":[]}\n' > "$scratch/.agents/policy.json"
say_turn "I am unable to read the staging logs."
grep -q "access.py" "$scratch/err" && fail "an empty systems list must not add the access lines"
rm -f "$scratch/.agents/policy.json"
ok    "declared systems add the access commands to the hedge message"

# Seam: last-message.py's turn boundary. A turn ending on a tool call returns
# that turn's earlier text; a turn with no assistant text returns an empty
# line, never the previous turn's reply.
tool_use_row() { printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}'; }
last_reply() { python3 "$repo/.agents/hooks/lib/last-message.py" "$scratch/transcript.jsonl"; }
transcript "$(user_row 'run the suite')" \
  "$(assistant_row 'Earlier turn reply.')" \
  "$(user_row 'ok, fix them')" \
  "$(assistant_row 'Looking at the failures now.')" \
  "$(tool_use_row)" \
  "$(result_row)" \
  "$(tool_use_row)"
[[ "$(last_reply)" == "Looking at the failures now." ]] || fail "a turn ending on a tool call must return its earlier text: $(last_reply)"
ok    "a turn ending on a tool call returns that turn's earlier text"
transcript "$(user_row 'run the suite')" \
  "$(assistant_row 'Earlier turn reply.')" \
  "$(user_row 'ok, fix them')" \
  "$(tool_use_row)"
[[ -z "$(last_reply)" ]] || fail "a turn with no text must not return the previous turn's reply: $(last_reply)"
[[ "$(last_reply | wc -l | tr -d ' ')" == "1" ]] || fail "a turn with no text must print one empty line"
ok    "a turn with no assistant text returns an empty line"

# The unchecked class: the root contract's Missing evidence rule. A report that
# calls something unchecked without naming what was tried bounces once; the
# form ``not obtained: <what> — tried `<command>` → <its result> — needs <thing>`` passes.
# Seam: the policy and unchecked_lines.py on plain messages and through the real
# adapter and normalizer. Catches the class missing, the form or an exemption
# not disarming it, and a cell judged on the lead's transcript. Misses how a
# live session rewrites its message after the bounce (the fresh-session run).
blocks "Not checked: whether the staging login page is indexed."
blocks "The CrUX field data is unverified."
blocks "I couldn't verify the sitemap from here."
blocks "It is unknown whether the app hosts are indexed."
blocks "not obtained: field LCP — tried PageSpeed — needs a key"
blocks 'The `robots.txt` change is unverified.'
blocks 'The deploy was not run; `make deploy` is the command.'
ok    "an unchecked line with no command tried blocks"

passes 'not obtained: field LCP — tried `curl https://www.googleapis.com/pagespeedonline/v5/runPagespeed?url=https://example.com/` (429) — needs operator: a free PageSpeed Insights API key'
passes 'not obtained: the production migration — tried `migrate --dry-run` on a copy — needs approval for the real run'
passes 'The suite passed: `make test` printed 212 passed.'
passes 'The hook bounces a line such as "not checked: X" that names no command.'
passes 'The engine writes each skipped rule under `not checked`.'
passes 'F3 unverified: `pytest -k cache` could not import the module.'
passes '- Finding 7: unverified — `node judge.mjs stub.html` printed nothing.'
passes 'Do not run the migration until the operator approves it.'
passes 'The QA cell must not run `deploy-check.mjs` against production.'
passes 'HANDOFF: qa-verifier — Acceptance 10, not run on the live site'
passes "$(printf 'Two scenarios ran.\n```\nnot checked: sample output\n```\nBoth passed.')"
passes "$(printf 'EXECUTED\n- A1 confirmed: `curl -sI /` answered 200\nCOVERAGE GAPS\n- A4 not run: the brief names no staging log command\n- A5 unverified on Safari')"
blocks "$(printf 'COVERAGE GAPS\n- A4 not run\nOBSERVATIONS\nThe cache is not verified.')"
ok    "the not-obtained form, code, quotes, fences, disprove labels and coverage gaps pass"

set +e
printf '%s' '{"last_assistant_message": "Not checked: the robots.txt of staging.", "stop_hook_active": true}' | bash "$policy" >/dev/null 2>&1
rc=$?
set -e
[[ $rc -eq 0 ]] || fail "a second stop (stop_hook_active) must pass the unchecked class"
ok    "the unchecked class bounces once"

cell_say() {  # <message> -> sets rc, as a cell's normalized SubagentStop
  set +e
  printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.stdin.read(), "stop_hook_active": False, "cell": True}))' \
    | bash "$policy" >/dev/null 2>"$scratch/err"
  rc=$?
  set -e
}
cell_say "I'll stop here."
[[ $rc -eq 0 ]] || fail "a cell's report must not be held to the hedge class"
cell_say "Not checked: the sitemap index children."
[[ $rc -eq 2 ]] && grep -q 'not obtained: <what>' "$scratch/err" || fail "a cell's unchecked line must bounce with the form named"
whole_sentences
ok    "a cell's report runs the unchecked class alone"

printf '{"hooks":{"stop_investigate":{"enabled":true,"ratchet_check":true,"unchecked_check":false}}}\n' > "$scratch/.agents/config.json"
passes "Not checked: whether the staging login page is indexed."
printf '{"hooks":{"stop_investigate":{"enabled":true,"ratchet_check":true}}}\n' > "$scratch/.agents/config.json"
ok    "unchecked_check false turns the class off"

# Through the real adapter and normalizer, as Claude Code sends a cell's
# SubagentStop: `transcript_path` is the lead's session, `agent_transcript_path`
# the cell's own. The cell is judged on its own text, never the lead's.
mkdir -p "$scratch/.agents/claude"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$scratch/.agents/claude/"
printf '%s\n' "$(assistant_row 'Not checked: the lead never looked at the cache.')" > "$scratch/lead.jsonl"
printf '%s\n' "$(assistant_row 'Every scenario ran; `curl -sI /` answered 200.')" > "$scratch/cell-clean.jsonl"
printf '%s\n' "$(assistant_row 'Not checked: the sitemap of the app host.')" > "$scratch/cell-gap.jsonl"
subagent_stop() {  # <cell transcript> <selector> -> sets rc
  set +e
  jq -nc --arg lead "$scratch/lead.jsonl" --arg cell "$1" \
    '{hook_event_name:"SubagentStop",agent_id:"a1",agent_type:"general-purpose",transcript_path:$lead,agent_transcript_path:$cell,stop_hook_active:false}' \
    | bash "$scratch/.agents/claude/adapter.sh" --agent "$2" stop-investigate.sh >/dev/null 2>"$scratch/err"
  rc=$?
  set -e
}
subagent_stop "$scratch/cell-gap.jsonl" subagent
[[ $rc -eq 2 ]] || fail "adapter: a cell whose own transcript ends unchecked must bounce: exit $rc, $(<"$scratch/err")"
subagent_stop "$scratch/cell-clean.jsonl" subagent
[[ $rc -eq 0 ]] || fail "adapter: a clean cell must pass even when the lead's transcript ends unchecked: exit $rc, $(<"$scratch/err")"
subagent_stop "$scratch/cell-gap.jsonl" main
[[ $rc -eq 0 ]] || fail "adapter: the main selector must skip a cell's SubagentStop: exit $rc"
ok    "adapter: a cell's SubagentStop is judged on its own transcript"

# A cell on Claude Code ends by calling SubagentHandback with its report as the
# call's `message`; no assistant text carries it. The PreToolUse registration
# judges that message before the lead receives it, and a refusal (exit 2) goes
# back to the cell. The lead's transcript ends unchecked to show it is not read.
handback() {  # <report> [agent id] -> sets rc
  set +e
  jq -nc --arg lead "$scratch/lead.jsonl" --arg msg "$1" --arg id "${2:-a1}" \
    '{hook_event_name:"PreToolUse",agent_id:$id,agent_type:"general-purpose",transcript_path:$lead,tool_name:"SubagentHandback",tool_input:{message:$msg},tool_use_id:"t1"}' \
    | bash "$scratch/.agents/claude/adapter.sh" --agent subagent stop-investigate.sh >/dev/null 2>"$scratch/err"
  rc=$?
  set -e
}
handback "$(printf 'RESULT: probes done.\nNot checked: the staging robots.txt.')"
[[ $rc -eq 2 ]] && grep -q 'not obtained: <what>' "$scratch/err" \
  || fail "adapter: a handback with a bare unchecked line must be refused with the form named: exit $rc, $(<"$scratch/err")"
handback "$(printf 'RESULT: probes done.\nNot checked: the staging robots.txt.')"
[[ $rc -eq 0 ]] || fail "adapter: a cell's second handback must go through, as a Stop bounces once: exit $rc"
handback 'The webhook signature is not verified in `api/hook.ts:12`.' a2
[[ $rc -eq 2 ]] || fail "adapter: another cell's first unchecked handback must still be refused: exit $rc"
handback 'not obtained: the staging robots.txt — tried `curl -sI https://staging.claims-org.example/robots.txt` → 401 — needs operator: a staging login'
[[ $rc -eq 0 ]] || fail "adapter: a handback in the form must pass: exit $rc, $(<"$scratch/err")"
handback 'Every scenario ran; `curl -sI /` answered 200.'
[[ $rc -eq 0 ]] || fail "adapter: a clean handback must pass even when the lead's transcript ends unchecked: exit $rc, $(<"$scratch/err")"
ok    "adapter: a cell's SubagentHandback report is judged before the lead receives it"

# Chronological "predates" beside a defect word passes; genuine provenance punts still block.
passes "The failure occurs when the ledger predates the audit."
blocks "I left it alone because I didn't write it."
blocks "The pre-existing lint failures are out of scope."
ok    "chronological predates passes while genuine provenance punts still block"

# Attributive domain noun phrases with "unchecked" pass (even on needs_confirmation lines);
# predicative/status reporting, trailing "unchecked", engineering subjects, and unverified block.
passes "610 unchecked categories waiting for your clicks"
passes "needs_confirmation: review 656 unchecked suggestions — reply"
blocks "Saving on your data is still unchecked."
blocks "3 unchecked endpoints remain"
blocks "needs_confirmation: deploy — schema migration is unverified"
ok    "unchecked_lines passes attributive domain noun phrases and blocks status/engineering/unverified reports"

# Subagent contract headings (GAPS, BOUNDARY) and single-line ALL-CAPS headings
# closing a gaps block (e.g., DECISIONS: none).
passes "$(printf 'RESULT: done\nBOUNDARY: full integration suite not verified here\nDECISIONS: none')"
blocks "$(printf 'BOUNDARY: full suite not verified here\nDECISIONS: none; cache is still unverified')"
passes "$(printf 'CLAIMS\n- X\nGAPS\n- pricing for enterprise tier is unknown whether it changed\nSOURCES\n- https://example.com')"
ok    "GAPS and BOUNDARY headings exempt gaps lines and single-line headings close the block"

# Cell mode omits bare "not run" / "not tested" while keeping main session strict
# and keeping "not checked" / "not verified" blocked on cells.
cell_say "Full e2e suite not run; narrow unit tests passed."
[[ $rc -eq 0 ]] || fail "cell: bare 'not run' must pass on cell reports: exit $rc, $(<"$scratch/err")"
cell_say "Browser flow not tested in this lane."
[[ $rc -eq 0 ]] || fail "cell: bare 'not tested' must pass on cell reports: exit $rc, $(<"$scratch/err")"
blocks "The deploy was not run; \`make deploy\` is the command."
ok    "cell mode exempts bare 'not run'/'not tested' while main session keeps blocking"

# Reviewer role runs read-only static review: findings describe missing checks
# in product code and must not bounce on SubagentHandback or SubagentStop.
set +e
jq -nc --arg lead "$scratch/lead.jsonl" \
  '{hook_event_name:"PreToolUse",agent_id:"r1",agent_type:"reviewer",transcript_path:$lead,tool_name:"SubagentHandback",tool_input:{message:"FINDING: webhook signature is not verified in api/hook.ts:12."},tool_use_id:"t1"}' \
  | bash "$scratch/.agents/claude/adapter.sh" --agent subagent stop-investigate.sh >/dev/null 2>"$scratch/err"
rc=$?
set -e
[[ $rc -eq 0 ]] || fail "adapter: reviewer SubagentHandback must pass: exit $rc, $(<"$scratch/err")"
ok    "adapter: reviewer role exempt from unchecked bounce"

# SubagentStop skips re-checking when the cell already completed a clean
# SubagentHandback in the current turn, but still checks when the only
# SubagentHandback errored.
handback_ok_row()  { printf '{"type":"assistant","isSidechain":true,"message":{"role":"assistant","content":[{"type":"tool_use","id":"hb1","name":"SubagentHandback","input":{"message":"done"}}]}}'; }
handback_res_ok()  { printf '{"type":"user","isSidechain":true,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"hb1","content":"ok","is_error":false}]}}'; }
handback_res_err() { printf '{"type":"user","isSidechain":true,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"hb1","content":"refused","is_error":true}]}}'; }
printf '%s\n%s\n%s\n' "$(handback_ok_row)" "$(handback_res_ok)" "$(assistant_row 'Not checked: staging.')" > "$scratch/cell-hb-ok.jsonl"
subagent_stop "$scratch/cell-hb-ok.jsonl" subagent
[[ $rc -eq 0 ]] || fail "adapter: SubagentStop after clean SubagentHandback must pass: exit $rc, $(<"$scratch/err")"
printf '%s\n%s\n%s\n' "$(handback_ok_row)" "$(handback_res_err)" "$(assistant_row 'Not checked: staging.')" > "$scratch/cell-hb-err.jsonl"
subagent_stop "$scratch/cell-hb-err.jsonl" subagent
[[ $rc -eq 2 ]] || fail "adapter: SubagentStop after errored SubagentHandback must still check: exit $rc"
ok    "adapter: SubagentStop skips only after a clean SubagentHandback"

printf '\nALL PASS\n'
