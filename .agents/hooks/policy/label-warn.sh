#!/usr/bin/env bash
# Engine-agnostic policy: when the operator next writes, tell the session which
# bare labels its previous reply used ("lane H", "5a", "R9") — coded names that
# say nothing to a reader. A UserPromptSubmit *context* policy, never a gate:
# additionalContext lands before the model answers and blocks nothing.
#
# The previous reply is read from the session transcript (Claude Code only;
# Codex transcripts are not read). The operator's own prompt exempts labels it
# uses itself.
#
# Input  (stdin JSON): {"project_dir": "...", "prompt": "...", "transcript_path": "..."}
# Output (STDOUT): a JSON object carrying hookSpecificOutput.additionalContext,
#   or nothing. Always exit 0; a failure is reported on stderr.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"
enabled="$(python3 "$lib/config.py" "$repo/.agents/config.json" hooks.label_warn.enabled=true)"
[[ "$enabled" == "no" ]] && exit 0

scratch="$(mktemp -d)" || { echo "label-warn.sh: cannot make a scratch folder" >&2; exit 0; }
trap 'rm -rf "$scratch"' EXIT

# The last field keeps its newlines, so the prompt goes last.
parsed="$(python3 "$lib/payload.py" transcript_path prompt)"
transcript="$(printf '%s\n' "$parsed" | sed -n '1p')"
printf '%s\n' "$parsed" | tail -n +2 > "$scratch/prompt"
[[ -n "$transcript" && -f "$transcript" ]] || exit 0
# A background task's notification arrives as a prompt the operator did not write.
[[ "$(head -c 19 "$scratch/prompt")" == "<task-notification>" ]] && exit 0

# The host may already have written the new prompt's row; the reply judged is
# the one before it, and the prompt that reply answered is the operator's too.
if ! python3 "$lib/last-message.py" "$transcript" --skip-prompt-file "$scratch/prompt" \
    --opening-prompt-file "$scratch/opening" > "$scratch/reply" 2>"$scratch/err"; then
  echo "label-warn.sh: last-message.py failed: $(cat "$scratch/err")" >&2
  exit 0
fi
cat "$scratch/prompt" "$scratch/opening" > "$scratch/prompts"
if ! python3 "$lib/bare-labels.py" --prompt-file "$scratch/prompts" < "$scratch/reply" > "$scratch/labels" 2>"$scratch/err"; then
  echo "label-warn.sh: bare-labels.py failed: $(cat "$scratch/err")" >&2
  exit 0
fi
[[ -s "$scratch/labels" ]] || exit 0

names="$(head -n 8 "$scratch/labels" | paste -sd ',' - | sed 's/,/, /g')"
extra=$(( $(wc -l < "$scratch/labels") - 8 ))
(( extra > 0 )) && names="$names and $extra more"
printf 'Your previous reply used these labels without saying what they are: %s. Name each thing in plain words, with any label in brackets after it.' "$names" \
  | python3 "$lib/emit-context.py" UserPromptSubmit
exit 0
