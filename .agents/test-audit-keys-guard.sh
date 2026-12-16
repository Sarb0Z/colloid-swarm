#!/usr/bin/env bash
# Seams under test, each fired through a host's real adapter and normalizer (Claude for every row, Codex and Kimi for their own rows):
# - Read file_path, Grep path and the Bash, Monitor and PowerShell command -> catches each spelling of an audit's keys file `seo-audit/.env` (absolute, relative, ./, ~/, $HOME/, quoted, dot-dot, --opt=PATH, after an assignment) and a content Grep or an rg/grep over its folder; misses a path built any other way (a variable, a glob, a link, `cd seo-audit` and a bare `.env`) and a search from an ancestor folder.
# - Allowed calls (the run folder's files, collect.py, a listing of the folder, a file-list Grep, an `.env` elsewhere, `.env.example`) -> catches over-denial; misses a tool name this test does not fire.
# - The switch off and a missing decision script -> catches a guard that cannot be turned off or that blocks on its own failure; misses a config that loads but is wrong.
# - The sentinel in the keys file -> catches any output that quotes or opens the file; misses a leak through a channel this test does not capture.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

home="$scratch/home"
dir="$home/proj"
sentinel="SENTINEL-psi-key-4b2e"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" "$dir/.agents/codex" \
  "$dir/.codex/hooks" "$dir/seo-audit/runs/2026-12-07" "$dir/scripts"
cp "$repo/.agents/hooks/policy/audit-keys-guard.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,write_targets,proxy-file-guard,audit-keys-guard}.py "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"
cp "$repo/.agents/codex/normalize-hook.py" "$dir/.agents/codex/"
cp "$repo/.codex/hooks/adapter.sh" "$dir/.codex/hooks/"
# A repository that dropped Kimi has no Kimi host to probe.
hosts=(codex)
if [[ -d "$repo/.kimi" ]]; then
  mkdir -p "$dir/.kimi/hooks"
  cp "$repo/.kimi/hooks/adapter.sh" "$repo/.kimi/hooks/normalize-hook.py" "$dir/.kimi/hooks/"
  hosts+=(kimi)
fi

keys="$dir/seo-audit/.env"
printf 'PSI_API_KEY=%s\n' "$sentinel" > "$keys"
chmod 600 "$keys"
printf 'Coverage: 40 of 44 checks ran\n' > "$dir/seo-audit/coverage.txt"
printf 'PSI_API_KEY=\n' > "$dir/seo-audit/.env.example"
printf 'DATABASE_URL=local\n' > "$dir/.env"

config="$dir/.agents/config.json"

rc=0; out=""; err=""
host=claude
# <payload>: sets rc, out and err through $host's adapter; HOME is the fixture's so ~ and $HOME resolve inside it.
fire() {
  local adapter
  case "$host" in
    claude) adapter="$dir/.agents/claude/adapter.sh" ;;
    codex) adapter="$dir/.codex/hooks/adapter.sh" ;;
    kimi) adapter="$dir/.kimi/hooks/adapter.sh" ;;
  esac
  set +e
  out="$(printf '%s' "$1" | HOME="$home" CLAUDE_PROJECT_DIR="$dir" bash "$adapter" audit-keys-guard.sh 2>"$scratch/err")"
  rc=$?
  set -e
  err="$(cat "$scratch/err")"
  if [[ "$out$err" == *"$sentinel"* ]]; then fail "the sentinel reached the output"; fi
}

tool() {  # <tool> <input json>
  printf '{"hook_event_name":"PreToolUse","cwd":"%s","session_id":"s1","tool_name":"%s","tool_input":%s}' "$dir" "$1" "$2"
}
shell() {  # <tool> <command text>
  tool "$1" "$(jq -nc --arg c "$2" '{command:$c}')"
}

denied() {  # <label> <payload>
  fire "$2"
  [[ $rc -eq 2 ]] || fail "$1: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == audit-keys-guard:* && "$err" == *collect.py* && "$err" == *coverage.txt* ]] \
    || fail "$1: the denial does not point to collect.py and coverage.txt: $err"
  ok "$1 denied"
}
allowed() {  # <label> <payload>
  fire "$2"
  [[ $rc -eq 0 && -z "$out" && -z "$err" ]] || fail "$1: expected a silent allow, got rc=$rc out=$out err=$err"
  ok "$1 allowed"
}

for spelling in "$keys" 'seo-audit/.env' './seo-audit/.env' '~/proj/seo-audit/.env' '$HOME/proj/seo-audit/.env' "$dir/scripts/../seo-audit/.env"; do
  denied "Read $spelling" "$(tool Read "$(jq -nc --arg p "$spelling" '{file_path:$p}')")"
  denied "Bash cat $spelling" "$(shell Bash "cat $spelling | head")"
done
denied "Grep path of the file" "$(tool Grep "{\"pattern\":\"KEY\",\"path\":\"$keys\"}")"
denied "Grep content over the folder" "$(tool Grep "{\"pattern\":\"KEY\",\"path\":\"$dir/seo-audit\",\"output_mode\":\"content\"}")"
denied "Grep content over the folder, relative with a slash" "$(tool Grep '{"pattern":"KEY","path":"seo-audit/","output_mode":"content"}')"
denied "Bash source then env" "$(shell Bash 'source ./seo-audit/.env && env')"
denied "Bash dot-source after set -a" "$(shell Bash 'set -a; . seo-audit/.env; set +a; printenv')"
denied 'Bash cat with a quoted "$HOME"' "$(shell Bash 'cat "$HOME"/proj/seo-audit/.env')"
denied "Bash head of a quoted path" "$(shell Bash "head -n1 'seo-audit/.env'")"
denied "Bash an option value" "$(shell Bash 'node engine/seo-crawl.mjs --env-file=seo-audit/.env')"
denied "Bash grep -r over the folder" "$(shell Bash 'grep -r KEY seo-audit')"
denied "Bash rg over the folder after an assignment" "$(shell Bash 'X=1 rg KEY seo-audit/')"
denied "Monitor tail of the file" "$(shell Monitor 'tail -f seo-audit/.env')"
denied "PowerShell Get-Content of the file" "$(shell PowerShell 'Get-Content seo-audit/.env')"

allowed "Read of the coverage table" "$(tool Read "{\"file_path\":\"$dir/seo-audit/coverage.txt\"}")"
allowed "Read of a run file" "$(tool Read '{"file_path":"seo-audit/runs/2026-12-07/coverage.json"}')"
allowed "Read of the example keys file" "$(tool Read '{"file_path":"seo-audit/.env.example"}')"
allowed "Read of an .env outside the folder" "$(tool Read "{\"file_path\":\"$dir/.env\"}")"
allowed "Grep listing files over the folder" "$(tool Grep "{\"pattern\":\"KEY\",\"path\":\"$dir/seo-audit\",\"output_mode\":\"files_with_matches\"}")"
allowed "Grep over the folder in its default mode" "$(tool Grep '{"pattern":"KEY","path":"seo-audit"}')"
allowed "Bash collect.py" "$(shell Bash 'python3 scripts/collect.py --site https://claims-org.example --out seo-audit/runs/2026-12-07')"
allowed "Bash ls of the folder" "$(shell Bash 'ls -la seo-audit/')"
allowed "Bash cat of the coverage table" "$(shell Bash 'cat seo-audit/coverage.txt')"
allowed "Bash cat of an .env outside the folder" "$(shell Bash 'cat .env')"
allowed "a call that never names the folder" "$(tool Read "{\"file_path\":\"$dir/scripts/x.py\"}")"

# Codex reads files only through its shell; Kimi has Read, ReadFile and Grep as well.
for host in "${hosts[@]}"; do
  denied "$host shell cat of the file" "$(shell Bash 'cat seo-audit/.env')"
  denied "$host shell source then env" "$(shell Bash 'source ./seo-audit/.env && env')"
  allowed "$host shell cat of the coverage table" "$(shell Bash 'cat seo-audit/coverage.txt')"
done
host=claude
if [[ -d "$repo/.kimi" ]]; then
  host=kimi
  denied "kimi Read of the file" "$(tool Read "{\"file_path\":\"$keys\"}")"
  denied "kimi ReadFile of the file" "$(tool ReadFile '{"path":"seo-audit/.env"}')"
  allowed "kimi Read of a run file" "$(tool Read '{"file_path":"seo-audit/runs/2026-12-07/coverage.json"}')"
  host=claude
fi

printf '{"hooks":{"audit_keys_guard":{"enabled":false}}}\n' > "$config"
allowed "the switch off" "$(tool Read "{\"file_path\":\"$keys\"}")"
rm "$config"

# A hook that must not block on its own failure: one stderr line, exit 0.
rm "$dir/.agents/hooks/lib/audit-keys-guard.py"
fire "$(tool Read "{\"file_path\":\"$keys\"}")"
[[ $rc -eq 0 && -z "$out" && "$(grep -c . <<<"$err")" -eq 1 && "$err" == audit-keys-guard:*missing* ]] \
  || fail "a missing decision script: expected an allow with one stderr line, got rc=$rc out=$out err=$err"
ok "a missing decision script allowed with one stderr line"

printf 'PASS: audit-keys-guard policy\n'
