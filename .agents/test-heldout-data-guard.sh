#!/usr/bin/env bash
# Seams under test, each fired through Claude's real adapter and normalizer:
# - Default `/var/colloid-vault`, `/private/var/colloid-vault`, and `colloid-vault`
#   CLI in command/wrapper position -> catches Read, Grep path, Glob path/pattern,
#   and Bash/Monitor calls while allowing repo searches and git commits.
# - Repo-configured `tests.heldout_paths` in `.agents/policy.json` (main checkout
#   and lane worktree) -> catches relative-from-cwd, symlinked, omitted-path Grep/rg,
#   `-f`/`--file`/`-e`/`--files`/value-flag `rg`, Glob, and ancestor searches.
# - Broad/invalid `heldout_paths`, toggle off, and malformed JSON -> catches
#   self-lockouts and fail-closed crashes without leaking sentinel bytes.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

home="$scratch/home"
dir="$home/proj"
wt="$dir/.agents/worktrees/run1/lane1"
sentinel="SENTINEL-heldout-case-9f31"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" \
  "$dir/sub/dir" "$dir/tests/fixtures/heldout" "$home/heldout-store/myproj" \
  "$wt/.agents" "$wt/tests/fixtures/heldout"
cp "$repo/.agents/hooks/policy/heldout-data-guard.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,write_targets,proxy-file-guard,heldout-data-guard}.py \
  "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"

printf '{"secret": "%s"}\n' "$sentinel" > "$dir/tests/fixtures/heldout/gold.json"
printf '{"secret": "%s"}\n' "$sentinel" > "$home/heldout-store/myproj/gold.json"
printf '{"secret": "%s"}\n' "$sentinel" > "$wt/tests/fixtures/heldout/gold.json"
printf 'gitdir: %s/.git/worktrees/lane1\n' "$dir" > "$wt/.git"
ln -s "$dir/tests/fixtures/heldout/gold.json" "$dir/sub/link.json"

config="$dir/.agents/config.json"
policy="$dir/.agents/policy.json"

rc=0; out=""; err=""
fire() {
  local adapter="$dir/.agents/claude/adapter.sh"
  local launch="${2:-$dir}"
  set +e
  out="$(printf '%s' "$1" | HOME="$home" CLAUDE_PROJECT_DIR="$dir" COLLOID_HOOK_LAUNCH="$launch" bash "$adapter" heldout-data-guard.sh 2>"$scratch/err")"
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

denied() {  # <label> <payload> [launch]
  fire "$2" "${3:-$dir}"
  [[ $rc -eq 2 ]] || fail "$1: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == heldout-data-guard:* && "$err" == *HELDOUT_TEST_DATA_DIR* ]] \
    || fail "$1: denial does not name heldout-data-guard and HELDOUT_TEST_DATA_DIR: $err"
  ok "$1 denied"
}
allowed() {  # <label> <payload> [launch]
  fire "$2" "${3:-$dir}"
  [[ $rc -eq 0 && -z "$out" && -z "$err" ]] || fail "$1: expected silent allow, got rc=$rc out=$out err=$err"
  ok "$1 allowed"
}

# 1. Default vault (/var/colloid-vault, /private/var/colloid-vault, colloid-vault CLI + wrappers)
denied "Read /var/colloid-vault" "$(tool Read '{"file_path":"/var/colloid-vault/app/cases.json"}')"
denied "Read /private/var/colloid-vault" "$(tool Read '{"file_path":"/private/var/colloid-vault/app/cases.json"}')"
denied "Grep path /var/colloid-vault" "$(tool Grep '{"pattern":"foo","path":"/var/colloid-vault/app"}')"
denied "Glob path /var/colloid-vault" "$(tool Glob '{"pattern":"**/*","path":"/var/colloid-vault"}')"
denied "Glob pattern /var/colloid-vault" "$(tool Glob '{"pattern":"/var/colloid-vault/**/*"}')"
denied "Bash cat /var/colloid-vault" "$(shell Bash 'cat /var/colloid-vault/app/cases.json')"
denied "Bash rg targeting /var/colloid-vault" "$(shell Bash 'rg secret /var/colloid-vault/app')"
denied "Bash grep -r targeting /var/colloid-vault" "$(shell Bash 'grep -r secret /var/colloid-vault/app')"
denied "Bash rg -f /var/colloid-vault" "$(shell Bash 'rg -f /var/colloid-vault/app/cases.json foo .')"
denied "Bash rg --files /var/colloid-vault" "$(shell Bash 'rg --files /var/colloid-vault/app')"
denied "Bash colloid-vault CLI" "$(shell Bash 'colloid-vault ls app')"
denied "Bash sudo colloid-vault CLI" "$(shell Bash 'sudo -u _colloidvault colloid-vault run app -- pytest')"
denied "Monitor tail /var/colloid-vault" "$(shell Monitor 'tail -f /var/colloid-vault/app/log')"

# No self-lockout on repo searches or git commits mentioning colloid-vault
allowed "Grep pattern colloid-vault over repo" "$(tool Grep '{"pattern":"colloid-vault","path":".","output_mode":"content"}')"
allowed "Bash rg /var/colloid-vault over .agents/" "$(shell Bash 'rg /var/colloid-vault .agents/')"
allowed "Bash rg -j 4 /var/colloid-vault over .agents/" "$(shell Bash 'rg -j 4 /var/colloid-vault .agents/')"
allowed "Bash git commit mentioning colloid-vault" "$(shell Bash 'git commit -m "docs: document colloid-vault and /var/colloid-vault"')"
allowed "Normal Read fast-exit" "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"

# 2. Repo-configured tests.heldout_paths (main checkout + worktree)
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
denied "Configured Read relative inside lane worktree" "$(tool Read '{"file_path":"tests/fixtures/heldout/gold.json"}' "$wt")" "$wt"
denied "Configured Read symlink into heldout" "$(tool Read "{\"file_path\":\"$dir/sub/link.json\"}")"
denied "Configured Grep content over strict ancestor" "$(tool Grep '{"pattern":"secret","path":"tests/fixtures","output_mode":"content"}')"
denied "Configured Grep omitted path inside ancestor cwd" "$(tool Grep '{"pattern":"secret","output_mode":"content"}' "$dir/tests/fixtures")"
denied "Configured Glob omitted path inside ancestor cwd" "$(tool Glob '{"pattern":"**/*.json"}' "$dir/tests/fixtures")"
denied "Configured Glob pattern into heldout" "$(tool Glob '{"pattern":"tests/fixtures/heldout/**/*.json"}')"
denied "Configured Bash rg -e over ancestor" "$(shell Bash 'rg -e secret ~/heldout-store')"
denied "Configured Bash rg attached -e over heldout" "$(shell Bash 'rg -esecret tests/fixtures/heldout')"
denied "Configured Bash grep -r over heldout" "$(shell Bash 'grep -r secret tests/fixtures/heldout')"
denied "Configured Bash grep -E over heldout" "$(shell Bash "grep -E 'a|b' tests/fixtures/heldout")"
denied "Configured Bash rg omitted path inside heldout cwd" "$(shell Bash 'rg secret' "$dir/tests/fixtures/heldout")"
denied "Configured Bash grep --file=heldout" "$(shell Bash 'grep --file=tests/fixtures/heldout/gold.json foo .')"

allowed "Configured Grep content at repo root" "$(tool Grep "{\"pattern\":\"foo\",\"path\":\"$dir\",\"output_mode\":\"content\"}")"
allowed "Configured Grep files_with_matches over ancestor" "$(tool Grep '{"pattern":"secret","path":"tests/fixtures","output_mode":"files_with_matches"}')"
allowed "Configured Read normal file" "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"

# Worktree-only policy.json (main checkout has no policy.json)
mv "$policy" "$wt/.agents/policy.json"
denied "Worktree-only policy.json blocks Read in lane" "$(tool Read '{"file_path":"tests/fixtures/heldout/gold.json"}' "$wt")" "$wt"
rm -f "$wt/.agents/policy.json"

# 3. Invalid / broad heldout_paths fail open with warning (no self-lockout)
printf '{"tests":{"heldout_paths":"/"}}\n' > "$policy"
fire "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"
[[ $rc -eq 0 && "$err" == *"must be a list of non-empty strings"* ]] \
  || fail "bare string heldout_paths: expected fail-open with warning, got rc=$rc err=$err"
ok "invalid bare-string heldout_paths failed open with warning"

printf '{"tests":{"heldout_paths":["/","$HOME","."]}}\n' > "$policy"
fire "$(tool Read "{\"file_path\":\"$dir/sub/dir/app.py\"}")"
[[ $rc -eq 0 && "$err" == *"too broad"* ]] \
  || fail "broad heldout_paths: expected fail-open with warning, got rc=$rc err=$err"
ok "overly broad heldout_paths failed open with warning"
rm -f "$policy"

# 4. Toggle off and malformed JSON fail open
printf '{"hooks":{"heldout_data_guard":{"enabled":false}}}\n' > "$config"
allowed "the switch off" "$(tool Read '{"file_path":"/var/colloid-vault/app/cases.json"}')"
rm -f "$config"

set +e
err="$(printf '{not-json' | HOME="$home" python3 "$dir/.agents/hooks/lib/heldout-data-guard.py" "$dir" 2>&1)"
rc=$?
set -e
[[ $rc -eq 0 && "$err" == *"not JSON"* ]] || fail "malformed JSON: expected fail-open, got rc=$rc err=$err"
ok "malformed JSON failed open with one stderr line"

printf 'PASS: heldout-data-guard policy\n'
