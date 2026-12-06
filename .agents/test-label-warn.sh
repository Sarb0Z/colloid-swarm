#!/usr/bin/env bash
# Firing tests for the label-warn UserPromptSubmit policy through the Claude
# adapter, and for the bare-label detector it runs.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

dir="$scratch/fixture"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude"
cp "$repo/.agents/hooks/policy/label-warn.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,payload,emit-context,write_targets,last-message,bare-labels,turn-text}.py "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"

json_string() { python3 -c 'import json,sys;print(json.dumps(sys.stdin.read()))'; }
transcript="$scratch/transcript.jsonl"
write_transcript() {  # <previous reply>
  printf '{"type":"user","message":{"role":"user","content":"start"}}\n{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":%s}]}}\n' \
    "$(printf '%s' "$1" | json_string)" > "$transcript"
}
user_row() { printf '{"type":"user","message":{"role":"user","content":%s}}\n' "$(printf '%s' "$1" | json_string)"; }
assistant_row() { printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":%s}]}}\n' "$(printf '%s' "$1" | json_string)"; }
fire() {  # <prompt> <transcript path> -> stdout; exit code to $scratch/rc
  set +e
  printf '{"hook_event_name":"UserPromptSubmit","cwd":"%s","session_id":"c","transcript_path":"%s","prompt":%s}' \
    "$dir" "$2" "$(printf '%s' "$1" | json_string)" \
    | CLAUDE_PROJECT_DIR="$dir" bash "$dir/.agents/claude/adapter.sh" --agent main label-warn.sh 2>"$scratch/err"
  printf '%s' "$?" > "$scratch/rc"
  set -e
}
context_of() {
  OUTPUT="$1" python3 -c 'import json,os
p=json.loads(os.environ["OUTPUT"])["hookSpecificOutput"]
assert p["hookEventName"]=="UserPromptSubmit"; print(p["additionalContext"])'
}

write_transcript "lane H is done"
out="$(fire "continue" "$transcript")"
[[ $(cat "$scratch/rc") -eq 0 ]] || fail "exit $(cat "$scratch/rc"): $(cat "$scratch/err")"
body="$(context_of "$out")"
[[ "$body" == *"lane H"* && "$body" == *"without saying what they are"* ]] || fail "context must name lane H: $out"
ok "a bare label in the previous reply is named in the context"

# The host may write the new prompt's row before it runs the hook.
{ user_row "start"; assistant_row "lane H is done"; user_row "continue"; } > "$transcript"
out="$(fire "continue" "$transcript")"
[[ "$(context_of "$out")" == *"lane H"* ]] || fail "the new prompt row after the reply must be skipped: $out"
ok "the warning fires when the new prompt is already the last row"

# The operator's own words stay exempt in the prompt the judged reply answered.
{ user_row "status of slice 5a?"; assistant_row "slice 5a is done"; } > "$transcript"
out="$(fire "thanks" "$transcript")"
[[ -z "$out" ]] || fail "a label from the answered prompt must be exempt: $out"
{ user_row "status of slice 5a?"; assistant_row "slice 5a is done"; user_row "thanks"; } > "$transcript"
out="$(fire "thanks" "$transcript")"
[[ -z "$out" ]] || fail "a label from the answered prompt must be exempt with the new row present: $out"
ok "a label from the prompt the reply answered is exempt"

write_transcript "lane H is done"
out="$(fire "<task-notification><task-id>x</task-id></task-notification>" "$transcript")"
[[ $(cat "$scratch/rc") -eq 0 && -z "$out" ]] || fail "a task notification must print nothing: $out"
ok "a background task notification prints nothing"

write_transcript "The approval gate (5b) is done."
out="$(fire "continue" "$transcript")"
[[ $(cat "$scratch/rc") -eq 0 && -z "$out" ]] || fail "a clean reply must print nothing (rc=$(cat "$scratch/rc")): $out"
ok "a clean reply prints nothing"

write_transcript "lane H is done"
out="$(fire "how is lane H?" "$transcript")"
[[ $(cat "$scratch/rc") -eq 0 && -z "$out" ]] || fail "a label in the operator's prompt must print nothing: $out"
ok "a label the operator wrote is exempt"

write_transcript "1a 1b 2a 2b 3a 3c 4a 4b 5a 5b"
out="$(fire "continue" "$transcript")"
[[ "$(context_of "$out")" == *"4b"* && "$(context_of "$out")" != *"5a"* && "$(context_of "$out")" == *"and 2 more"* ]] || fail "at most 8 labels, then a count: $out"
ok "the context names at most 8 labels and counts the rest"

write_transcript "lane H is done"
printf '{"hooks":{"label_warn":{"enabled":false}}}\n' > "$dir/.agents/config.json"
out="$(fire "continue" "$transcript")"
[[ $(cat "$scratch/rc") -eq 0 && -z "$out" ]] || fail "disabled policy must print nothing: $out"
rm "$dir/.agents/config.json"
ok "the config toggle turns the policy off"

out="$(fire "continue" "$scratch/missing.jsonl")"
[[ $(cat "$scratch/rc") -eq 0 && -z "$out" ]] || fail "a missing transcript must print nothing (rc=$(cat "$scratch/rc")): $out"
ok "a missing transcript prints nothing"

# Detector rows: each input and the labels it must report, one per line.
labels() {  # <reply> <prompt>
  printf '%s' "$1" > "$scratch/reply"
  printf '%s' "$2" > "$scratch/prompt"
  python3 "$dir/.agents/hooks/lib/bare-labels.py" --prompt-file "$scratch/prompt" < "$scratch/reply" | paste -sd '|' -
}
flags() {  # <reply> <expected, | separated> [prompt]
  local got
  got="$(labels "$1" "${3:-}")"
  [[ "$got" == "$2" ]] || fail "bare-labels on [$1]: expected [$2], got [$got]"
}
clean() { flags "$1" "" "${2:-}"; }

flags "Order: 5a drafting, then 5b the gate, then 5c form filling, then 5d the tracker." '5a|5b|5c|5d'
flags "cell 2A-9 is blocked; R9 waits" 'cell 2A-9|R9'
flags "lane H is done" 'lane H'
flags '`5a` merged' '5a'
ok "bare labels are reported"

clean "the approval gate (5b)"
clean "5b (the approval gate)"
clean "Decision 2 of 4"
# Steps, options and questions are never flagged: their words are not work nouns.
clean "Options: A keep, B drop. I recommend option B."
clean $'Steps:\n1. add the file\n2. run it\nStep 3 of the runbook is next.'
clean "question 8 is open"
clean "lane H is done" "lane H"
clean "the gate (5a, 5b)"
clean "**the approval gate** (5b)"
clean '"approval gate" (5b)'
flags "slice 3 and cell A" 'slice 3|cell A' "3 and A"
flags "5a (merged)" '5a'
flags "- 5a: done" '5a'
flags "5b. in review" '5b'
flags "**5c** — blocked" '5c'
flags "- lane H: done" 'lane H'
clean '`last-message.py` reads it'
clean $'Workflow: Build · Stakes: Standard\nneeds_confirmation: lane H — x — y'
clean "Python 3 is installed"
clean "an H1 heading"
clean "the S3 bucket"
clean $'```\nlane H\n```'
clean "see .agents/hooks/lib/x5a.py and https://example.com/lane5a"
clean "it took 30s, 5x faster, on a 4K screen"
ok "legitimate forms are not reported"

printf 'PASS: label-warn policy\n'
