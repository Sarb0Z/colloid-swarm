#!/usr/bin/env bash
# Seams under test, each fired through Claude's real adapter and normalizer:
# - Default `/var/colloid-vault` and `colloid-vault` CLI -> catches Read, Grep,
#   and Bash attempts while allowing repo searches and git commits naming it.
# - Repo-declared `tests.heldout_paths` in `.agents/policy.json` -> catches
#   relative-from-cwd, symlinked, and content-Grep/rg ancestor reads while
#   allowing repo-root/non-content searches and failing open on invalid shape.
# - Sentinel and toggle off -> catches leaks and a non-disableable guard.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

home="$scratch/home"
dir="$home/proj"
sentinel="SENTINEL-heldout-case-9f31"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" \
  "$dir/sub/dir" "$dir/tests/fixtures/heldout" "$home/heldout-store/myproj"
cp "$repo/.agents/hooks/policy/heldout-data-guard.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,write_targets,proxy-file-guard,heldout-data-guard}.py \
  "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"

printf '{"secret": "%s"}\n' "$sentinel" > "$dir/tests/fixtures/heldout/gold.json"
printf '{"secret": "%s"}\n' "$sentinel" > "$home/heldout-store/myproj/gold.json"
ln -s "$dir/tests/fixtures/heldout/gold.json" "$dir/sub/link.json"

config="$dir/.agents/config.json"
policy="$dir/.agents/policy.json"

rc=0; out=""; err=""
fire() {
  local adapter="$dir/.agents/claude/adapter.sh"
  set +e
  out="$(printf '%s' "$1" | HOME="$home" CLAUDE_PROJECT_DIR="$dir" bash "$adapter" heldout-data-guard.sh 2>"$scratch/err")"
  rc=$?
  set -e
  err="$(cat "$scratch/err")"
  if [[ "$out$err" == *"$sentinel"* ]]; then fail "the sentinel reached the output"; fi
}

tool() {  # <tool> <input json> [cwd]
  local cwd="${3:-$dir}"
  printf '{"hook_event_name":"PreToolUse","cwd":"%s","session_id":"s1","tool_name":"%s","tool_input":%s}' "$cwd" "$1" "$2"
}
shell() {  # <tool> <command text> [cwd]
  tool "$1" "$(jq -nc --arg c "$2" '{command:$c}')" "${3:-$dir}"
}

denied() {  # <label> <payload>
  fire "$2"
  [[ $rc -eq 2 ]] || fail "$1: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == heldout-data-guard:* && "$err" == *HELDOUT_TEST_DATA_DIR* ]] \
    || fail "$1: denial does not name heldout-data-guard and HELDOUT_TEST_DATA_DIR: $err"
  ok "$1 denied"
}
allowed() {  # <label> <payload>
  fire "$2"
  [[ $rc -eq 0 && -z "$out" && -z "$err" ]] || fail "$1: expected silent allow, got rc=$rc out=$out err=$err"
  ok "$1 allowed"
}

# 1. Default vault (/var/colloid-vault, colloid-vault CLI) and no self-lockout
denied "Read /var/colloid-vault" "$(tool Read '{"file_path":"/var/colloid-vault/app/cases.json"}')"
denied "Grep path /var/colloid-vault" "$(tool Grep '{"pattern":"foo","path":"/var/colloid-vault/app"}')"
denied "Bash cat /var/colloid-vault" "$(shell Bash 'cat /var/colloid-vault/app/cases.json')"
denied "Bash rg targeting /var/colloid-vault" "$(shell Bash 'rg secret /var/colloid-vault/app')"
denied "Bash colloid-vault CLI" "$(shell Bash 'colloid-vault ls app')"

allowed "Grep pattern colloid-vault over repo" "$(tool Grep '{"pattern":"colloid-vault","path":".","output_mode":"content"}')"
allowed "Bash rg /var/colloid-vault over .agents/" "$(shell Bash 'rg /var/colloid-vault .agents/')"
allowed "Bash git commit mentioning colloid-vault" "$(shell Bash 'git commit -m "docs: document colloid-vault and /var/colloid-vault"')"
allowed "Normal Read fast-exit" "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"

# 2. Repo-configured tests.heldout_paths in .agents/policy.json
cat > "$policy" <<'JSON'
{
  "tests": {
    "heldout_paths": [
      "tests/fixtures/heldout",
      "~/heldout-store/myproj"
    ]
  }
}
JSON

denied "Configured Read relative from subdir cwd" "$(tool Read '{"file_path":"../../tests/fixtures/heldout/gold.json"}' "$dir/sub/dir")"
denied "Configured Read symlink into heldout" "$(tool Read "{\"file_path\":\"$dir/sub/link.json\"}")"
denied "Configured Grep content over strict ancestor below repo" "$(tool Grep '{"pattern":"secret","path":"tests/fixtures","output_mode":"content"}')"
denied "Configured Bash rg over ancestor" "$(shell Bash 'rg -e secret ~/heldout-store')"

allowed "Configured Grep content at repo root" "$(tool Grep "{\"pattern\":\"foo\",\"path\":\"$dir\",\"output_mode\":\"content\"}")"
allowed "Configured Grep files_with_matches over ancestor" "$(tool Grep '{"pattern":"secret","path":"tests/fixtures","output_mode":"files_with_matches"}')"
allowed "Configured Read normal file" "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"

# 3. Invalid tests.heldout_paths shape fails open; toggle disables guard
printf '{"tests":{"heldout_paths":"/"}}\n' > "$policy"
fire "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"
[[ $rc -eq 0 && "$err" == *"must be a list of non-empty strings"* ]] \
  || fail "bare string heldout_paths: expected fail-open with warning, got rc=$rc err=$err"
ok "invalid bare-string heldout_paths failed open with warning"
rm -f "$policy"

printf '{"hooks":{"heldout_data_guard":{"enabled":false}}}\n' > "$config"
allowed "the switch off" "$(tool Read '{"file_path":"/var/colloid-vault/app/cases.json"}')"

printf 'PASS: heldout-data-guard policy\n'
