#!/usr/bin/env bash
# Engine-agnostic policy: block end-of-turn when the last assistant
# message hedges, declares the task out of scope, reports something unchecked
# without naming what was tried, or disclaims ownership of code it touched.
#
# Input  (stdin JSON): {"last_assistant_message": "...", "transcript_path": "...", "stop_hook_active": bool, "cell": bool}
# Output: exit 2 + stderr reason on a match; exit 0 otherwise.
#
# Three pattern classes share one hook because their reasons must not interleave
# on stderr. They are otherwise distinct: hedging is about capability
# ("I can't"), an unchecked report is about evidence ("not verified"),
# disclaiming is about ownership ("not mine"). Hedges are checked first — a
# give-up is the harder failure — so a turn doing two shows only the first
# reason. A cell's report runs the unchecked class alone: at its SubagentHandback
# call (PreToolUse, where a refusal returns to the cell) or, for a cell that ends
# in plain text, at its SubagentStop.
#
# They read different text. A hedge is a way of ending, so it is judged on the
# last message alone: a mid-turn question the model then answered itself is
# not a punt. When the host sends no last message, `last-message.py` supplies
# the turn's last assistant text, which is an earlier message when the turn
# ended on a tool call. A provenance claim is a way of moving on, so it is judged on the
# whole turn: "those six are pre-existing" lands in the middle of a long turn,
# the model pushes and carries on, and the final message is about something
# else entirely. Read from the transcript when the host names one; fall back
# to the host-provided last message otherwise.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"
cfg_path="$repo/.agents/config.json"
toggles="$(python3 "$lib/config.py" "$cfg_path" \
  hooks.stop_investigate.enabled=true hooks.stop_investigate.ratchet_check=true \
  hooks.stop_investigate.unchecked_check=true)"
enabled="$(printf '%s\n' "$toggles" | sed -n '1p')"
ratchet="$(printf '%s\n' "$toggles" | sed -n '2p')"
unchecked="$(printf '%s\n' "$toggles" | sed -n '3p')"
[[ "$enabled" == "no" ]] && exit 0

# One interpreter for every field. The message goes last because it is the one
# field that may span lines. `cell` is set when the payload is a spawned cell's
# SubagentStop, whose transcript the normalizer has already swapped in.
parsed="$(python3 "$lib/payload.py" stop_hook_active=false cell=false handback=false agent_id agent_type transcript_path last_assistant_message)"
stop_active="$(printf '%s\n' "$parsed" | sed -n '1p')"
cell="$(printf '%s\n' "$parsed" | sed -n '2p')"
handback="$(printf '%s\n' "$parsed" | sed -n '3p')"
agent_id="$(printf '%s\n' "$parsed" | sed -n '4p')"
agent_type="$(printf '%s\n' "$parsed" | sed -n '5p')"
transcript="$(printf '%s\n' "$parsed" | sed -n '6p')"
last_msg="$(printf '%s\n' "$parsed" | tail -n +7)"

[[ "$stop_active" == "yes" ]] && exit 0
# The reviewer role runs read-only static review; its findings often describe
# missing checks in product code ("signature is not verified"), not skipped
# verification by the reviewer.
if [[ "$cell" == "yes" && "$agent_type" == "reviewer" ]]; then
  exit 0
fi
# A handback is refused once per cell, as a Stop bounces once: the marker plays
# the part stop_hook_active plays there, so a resent report goes through.
refused=""
if [[ "$handback" == "yes" ]]; then
  refused="$repo/.agents/.handback-refused-${agent_id//[^A-Za-z0-9_-]/}"
  [[ -f "$refused" ]] && exit 0
elif [[ "$cell" == "yes" && -n "$transcript" && -f "$transcript" ]]; then
  # When a cell already completed a clean SubagentHandback in this turn, its
  # report was judged at PreToolUse; skip re-judging its SubagentStop summary.
  if [[ "$(python3 "$lib/turn-text.py" --handback-done "$transcript")" == "yes" ]]; then
    exit 0
  fi
fi
if [[ -z "$last_msg" && -n "$transcript" && -f "$transcript" ]]; then
  last_msg="$(python3 "$lib/last-message.py" "$transcript")"
fi

[[ -z "$last_msg" ]] && exit 0

# The unchecked class: a report that calls something not checked, unverified or
# unknown without naming what was tried. The root contract's Missing evidence
# rule asks for the item to be obtained first and, when it cannot be, reported as
# ``not obtained: <what> — tried `<command>` → <its result> — needs <thing>``. It is the only
# class a cell's report is held to: the hedge and ratchet classes judge the
# lead's own ending.
unchecked_gate() {
  [[ "$unchecked" == "no" ]] && return 0
  local lines
  local -a args=()
  [[ "$cell" == "yes" ]] && args=(--cell)
  lines="$(printf '%s' "$last_msg" | python3 "$lib/unchecked_lines.py" "${args[@]}")"
  [[ -z "$lines" ]] && return 0
  cat >&2 <<'EOF'
Your last message reports something as unchecked without saying what was tried. Obtain it the cheapest way that works first: a tool in the session or on the machine, a public page in the browser, a short script, a package. Report what is still missing as one line, with every command or tool tried inside backticks:
  not obtained: <what> — tried `<command or tool>` → <its result> — needs <thing>
where <thing> is what only the operator holds (a login, a key, a payment, an approval), money, a vantage point this machine lacks, or a restart. The lines:
EOF
  printf '%s\n' "$lines" | sed 's/^/  /' >&2
  [[ -n "$refused" ]] && : > "$refused"
  exit 2
}

if [[ "$cell" == "yes" ]]; then
  unchecked_gate
  exit 0
fi

# Two hedge classes, because only one of them can be legitimate. Giving up on
# capability, scope, or ownership never is. Asking the user a question is
# MANDATED by `.agents/rules/conduct.md` § "Verify with user" when the blocker is genuinely
# theirs — and a mandated escalation is word-identical to a punt, so blocking
# every question-shaped sentence bans the behavior the rules require and leaves
# AskUserQuestion as the only legal way to ask.
gives_up='(\b(I.?m|I am) unable to\b|\bcannot determine (without|whether|if)\b|\bunable to (verify|determine|confirm) without\b|\b(don.?t|do not) have (enough|sufficient) (context|information)\b|\b(I.?ll|I will) stop here\b|\bbeyond the scope of\b|\bout of scope for (this|the current)\b|\bleaving (this|that) (for|to) you\b|\byou.?ll need to (check|verify|investigate|determine|decide)\b)'
asks='(\bwould need (more )?(information|context|access) (to|from)\b|\bcould you (clarify|confirm|provide|specify|tell me)\b|\bplease (let me know|clarify|confirm|specify) (which|what|whether|if)\b|\bwithout more (information|context|details)\b)'
# The disarm, on the same principle as the ratchet disarm below: a deliberate,
# legible act clears the gate. AGENTS.md requires an escalation to carry "your
# recommendation with its trade-offs", so a recommendation is exactly what a
# punt lacks — it asks and stops where an escalation asks and says what it would
# do. Nothing disarms `gives_up`: a recommendation attached to "I'll stop here"
# is still stopping.
escalation='(\b(I|we) recommend\b|\bI.?d recommend\b|\bmy recommendation\b|\brecommend(ed|ation):|\bI suggest\b)'
# `handback` takes the disarm back, the way `unfiled` does for the ratchet: a
# recommendation aimed AT the user is the punt wearing the disarm. "I suggest you
# check the logs" carries nothing and returns the investigation, where "I suggest
# we take v2" commits to an answer. ERE has no lookahead, so the exclusion is its
# own pattern rather than a negated group.
handback='\b(recommend|suggest)(s|ing|ed)? (that )?you\b'

escalated="no"
if printf '%s' "$last_msg" | grep -Eqi "$escalation" \
   && ! printf '%s' "$last_msg" | grep -Eqi "$handback"; then
  escalated="yes"
fi

if printf '%s' "$last_msg" | grep -Eqi "$gives_up" \
   || { [[ "$escalated" == "no" ]] && printf '%s' "$last_msg" | grep -Eqi "$asks"; }; then
  cat >&2 <<'EOF'
Your last message hedged, handed investigation to the user, or declared the task out of scope. Re-read the principles: investigate, then act. Read the referenced files, trace the code path, run the read-only commands within reach, and reach a defensible conclusion. Escalate to the user only a decision that needs information or authority they alone hold. Continue the work now.

If this is that escalation, it lacks what makes it one: carry what you found, the options, and your recommendation with its trade-offs, so the user can decide in one reply instead of asking what you would do.
EOF
  # A repository that declares systems in policy.json has told the agent what
  # it can read; "I have no access" is checked against that declaration.
  if python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1])).get("systems") else 1)' \
       "$repo/.agents/policy.json" 2>/dev/null; then
    cat >&2 <<'EOF'

This repository declares systems you can read. Before saying you lack access, run `python3 .agents/access.py list` to see each system's read and log commands, and `python3 .agents/access.py probe` to see which answer now.
EOF
  fi
  exit 2
fi

unchecked_gate

[[ "$ratchet" == "no" ]] && exit 0

turn_msg="$last_msg"
if [[ -n "$transcript" && -f "$transcript" ]]; then
  turn_msg="$(python3 "$lib/turn-text.py" "$transcript")"
  [[ -n "$turn_msg" ]] || turn_msg="$last_msg"
fi

# The rule and the reason live in ../lib/ratchet-claim.sh and
# ../lib/ratchet-reason.sh, shared with the PreToolUse gate that catches the
# same claim before the next tool call. This is the second layer: a claim made
# after the last tool call, or one the model was already told about and shipped
# anyway, still blocks the turn from ending.
claim="$(printf '%s' "$turn_msg" | bash "$lib/ratchet-claim.sh" | head -n 1)"
if [[ -n "$claim" ]]; then
  bash "$lib/ratchet-reason.sh" "$claim" >&2
  exit 2
fi

exit 0
