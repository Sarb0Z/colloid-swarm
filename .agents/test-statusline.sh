#!/usr/bin/env bash
# Firing tests for the status strip (.agents/claude/statusline.sh): every
# segment, colour and rule the golden captures pin; the join of identity and
# model on one row where the width fits; the readouts row and the agent-rates
# row; and the switch, which hands the line to the person's own status line.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# Seam: the strip's own output against every golden capture, at no width and at
# a wide one. Catches a changed segment, colour, join or badge rule; misses
# Claude Code's own placement of the strip under the prompt.
python3 "$repo/.agents/claude/statusline-golden/check.py" "$repo" || fail "the strip differs from its golden captures"
ok "the strip matches every golden capture with no COLUMNS, and joined at a wide terminal"

fixture="$scratch/repo"
mkdir -p "$fixture/.agents/claude" "$fixture/.agents/hooks/lib" "$scratch/home" "$scratch/own" "$scratch/work"
cp "$repo/.agents/claude/statusline.sh" "$repo/.agents/claude/statusline.py" "$fixture/.agents/claude/"
cp "$repo/.agents/hooks/lib/config.py" "$repo/.agents/hooks/lib/readout.py" "$fixture/.agents/hooks/lib/"
strip="$fixture/.agents/claude/statusline.sh"
own="$scratch/own"
calls="$scratch/calls"

# strip_run <json> [VAR=value ...]: runs the strip; sets out and err.
strip_run() {
  local json="$1"; shift
  out="$(printf '%s' "$json" | env -i HOME="$scratch/home" PATH="$PATH" CLAUDE_CONFIG_DIR="$own" LC_ALL=C \
    COLLOID_STATUSLINE_NOW=1764300000 "$@" bash "$strip" 2>"$scratch/err")"
  err="$(cat "$scratch/err")"
}
plain() { printf '%s' "$1" | sed -E $'s/\x1b\\[[0-9;]*m//g'; }

# --- width: identity and model share a row only where their width fits -------
# " plain" is 6 columns and "Fable 5.1" 9, so with four spaces between them the
# one-row form is 19 columns wide. Claude Code pads a row two columns on the left
# and truncates what passes COLUMNS minus 4 (probed on 2.1.325), so the row joins
# from COLUMNS=23.
payload="{\"workspace\":{\"current_dir\":\"$scratch/work/plain\"},\"model\":{\"display_name\":\"Fable 5.1\"}}"
mkdir -p "$scratch/work/plain"
strip_run "$payload" COLUMNS=23
[[ "$(plain "$out")" == " plain    Fable 5.1" ]] || fail "at exactly the joined width the rows were not joined: $(plain "$out")"
strip_run "$payload" COLUMNS=22
[[ "$(plain "$out")" == $' plain\nFable 5.1' ]] || fail "one column short of the joined width the rows were not split: $(plain "$out")"
strip_run "$payload"
[[ "$(plain "$out")" == $' plain\nFable 5.1' ]] || fail "with no COLUMNS the rows were not two: $(plain "$out")"
strip_run "$payload" COLUMNS=wide
[[ "$(plain "$out")" == $' plain\nFable 5.1' ]] || fail "a COLUMNS that is no number did not give two rows: $(plain "$out")"
ok "identity and model join with four spaces at exactly the joined width, and are two rows below it, without COLUMNS, or with a bad one"

# East Asian wide characters count 2: "日本" is 4 columns, so the joined row is 5 + 4 + 9 = 18 wide, joined from COLUMNS=22.
mkdir -p "$scratch/work/日本"
payload="{\"workspace\":{\"current_dir\":\"$scratch/work/日本\"},\"model\":{\"display_name\":\"Fable 5.1\"}}"
strip_run "$payload" COLUMNS=21
[[ "$(plain "$out")" == $' 日本\nFable 5.1' ]] || fail "a wide-character name was counted one column each: $(plain "$out")"
strip_run "$payload" COLUMNS=22
[[ "$(plain "$out")" == " 日本    Fable 5.1" ]] || fail "a wide-character name at its exact width was not joined: $(plain "$out")"
ok "East Asian wide characters count two columns in the width rule"

# --- the readouts row, then the agent-rates row ------------------------------
payload="{\"session_id\":\"sess-1\",\"workspace\":{\"current_dir\":\"$scratch/work/plain\"},\"model\":{\"display_name\":\"Fable 5.1\"}}"
python3 "$fixture/.agents/hooks/lib/readout.py" write owed --repo "$fixture" --session sess-1 --strip "2 replies owed"
python3 "$fixture/.agents/hooks/lib/readout.py" write agent-rates --repo "$fixture" --session sess-1 --strip "tok/s reviewer 61"
strip_run "$payload" COLUMNS=200
[[ "$(plain "$out")" == $' plain    Fable 5.1\n2 replies owed\ntok/s reviewer 61' ]] || fail "rows were not identity+model, readouts, agent-rates: $(plain "$out")"
python3 "$fixture/.agents/hooks/lib/readout.py" write agent-rates --repo "$fixture" --session sess-1 --strip ""
strip_run "$payload" COLUMNS=200
[[ "$(plain "$out")" == $' plain    Fable 5.1\n2 replies owed' ]] || fail "an emptied agent-rates readout still drew a row: $(plain "$out")"
rm "$fixture/.agents/.readout/owed--sess-1.json"
python3 "$fixture/.agents/hooks/lib/readout.py" write agent-rates --repo "$fixture" --session sess-1 --strip "tok/s reviewer 61"
strip_run "$payload" COLUMNS=200
[[ "$(plain "$out")" == $' plain    Fable 5.1\ntok/s reviewer 61' ]] || fail "agent-rates alone did not draw one row under the strip: $(plain "$out")"
ok "the readouts row follows identity and model, and agent-rates draws a row of its own only while it has text"

# --- no cost, no relay files ---------------------------------------------------
payload="{\"cost\":{\"total_cost_usd\":3.25,\"total_duration_ms\":4320000},\"workspace\":{\"current_dir\":\"$scratch/work/plain\"},\"model\":{\"display_name\":\"Fable 5.1\"}}"
mkdir -p "$scratch/tmp"
strip_run "$payload" TMPDIR="$scratch/tmp/" USER=tester
[[ "$out" != *'$'* && "$out" != *3.25* && "$out" != *turns* && "$out" != *Copy* ]] || fail "the strip drew a cost, turns or a Copy button: $out"
[[ -z "$(ls -A "$scratch/tmp")" ]] || fail "the strip wrote files in TMPDIR: $(ls -A "$scratch/tmp")"
ok "the strip draws no cost and writes no relay files"

# --- the switch ----------------------------------------------------------------
printf '{"statusLine": {"type": "command", "command": "cat >/dev/null; echo own >> %s; echo own-line"}}\n' "$calls" > "$own/settings.json"
printf '%s\n' '{"hooks": {"status_strip": {"enabled": false}}}' > "$fixture/.agents/config.json"
strip_run "$payload"
[[ "$out" == "own-line" && "$(grep -c own "$calls")" == 1 ]] || fail "switched off, the person's own line did not run once: $out"
rm "$calls"
ok "hooks.status_strip.enabled false hands the line to the person's own status line, once"

printf '%s\n' '{}' > "$own/settings.json"
strip_run "$payload"
[[ -z "$out" ]] || fail "switched off with no status line of the person's, it drew: $out"
ok "switched off with no status line of the person's, it draws nothing"

# A person's status line that is this script must not recurse; the alarm turns
# a loop into a failure instead of a hung test.
printf '{"statusLine": {"type": "command", "command": "bash %s"}}\n' "$strip" > "$own/settings.json"
out="$(printf '%s' "$payload" \
  | env -i HOME="$scratch/home" PATH="$PATH" CLAUDE_CONFIG_DIR="$own" perl -e 'alarm 10; exec @ARGV' bash "$strip")" \
  || fail "a status line that runs this script looped or failed"
[[ -z "$out" ]] || fail "a status line that runs this script drew: $out"
ok "a status line that runs this script stops on the second pass"

# A machine with no jq: the strip needs none.
nojq="$scratch/nojq"
mkdir -p "$nojq"
for tool in bash cat python3 git dirname; do ln -s "$(command -v "$tool")" "$nojq/$tool"; done
rm "$fixture/.agents/config.json"
out="$(printf '%s' "$payload" | env -i HOME="$scratch/home" PATH="$nojq" CLAUDE_CONFIG_DIR="$own" "$nojq/bash" "$strip")"
[[ "$(plain "$out")" == *"Fable 5.1"* ]] || fail "without jq the strip did not draw: $out"
ok "on a machine without jq the strip still draws"

printf '%s\n' '{"statusLine": ' > "$own/settings.json"
printf '%s\n' '{"hooks": {"status_strip": {"enabled": false}}}' > "$fixture/.agents/config.json"
strip_run "$payload"
[[ "$out" == "status strip: switched off, and $own/settings.json is unreadable" ]] || fail "a malformed user settings.json was not reported: $out"
[[ "$err" == *JSONDecodeError* ]] || fail "the parse error did not reach stderr: $err"
rm "$fixture/.agents/config.json"
ok "switched off, a malformed user settings.json is named on the line"

# The committed wiring, not just the script: the command string from
# settings.json finds the script through the launch folder (CLAUDE_PROJECT_DIR).
wired="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["statusLine"]["command"])' "$repo/.agents/claude/settings.json")"
out="$(printf '%s' "$payload" | env -i HOME="$scratch/home" PATH="$PATH" CLAUDE_CONFIG_DIR="$own" CLAUDE_PROJECT_DIR="$fixture" LC_ALL=C bash -c "$wired")"
[[ "$(plain "$out")" == *"Fable 5.1"* ]] || fail "the statusLine command in settings.json did not draw the strip: $out"
ok "the statusLine command committed in settings.json draws the strip"

# Claude Code reruns the status line only on events unless refreshInterval is
# set, so with the lead idle the agent-rates row would stop while agents run.
refresh="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["statusLine"].get("refreshInterval"))' "$repo/.agents/claude/settings.json")"
[[ "$refresh" =~ ^[0-9]+$ ]] && (( refresh >= 1 && refresh <= 10 )) || fail "statusLine.refreshInterval is $refresh, not 1-10 s: the agent-rates row stalls while the lead is idle"
ok "the status line reruns every $refresh s while the lead is idle"

printf 'PASS: status strip\n'
