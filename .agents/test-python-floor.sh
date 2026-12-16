#!/usr/bin/env bash
# Firing tests for the Python 3.14+ floor across host adapters.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# Locate a real Python >= 3.14 interpreter on the test machine.
real_py=""
for candidate in "$(command -v python3 2>/dev/null || true)" /opt/homebrew/bin/python3; do
  [[ -n "$candidate" && -x "$candidate" ]] || continue
  ver="$("$candidate" -V 2>&1 || true)"
  if [[ "$ver" =~ ^Python\ ([0-9]+)\.([0-9]+) ]]; then
    maj="${BASH_REMATCH[1]}"
    min="${BASH_REMATCH[2]}"
    if (( 10#$maj > 3 || (10#$maj == 3 && 10#$min >= 14) )); then
      real_py="$candidate"
      break
    fi
  fi
done
[[ -n "$real_py" ]] || fail "test machine has no Python 3.14+ interpreter"

# Minimal POSIX bin dir with NO python3 for strict PATH tests.
posix_bin="$scratch/posix-bin"
mkdir -p "$posix_bin"
for tool in bash sh env dirname basename cat sed grep tail find rm mkdir tr head; do
  tool_path="$(command -v "$tool" 2>/dev/null || true)"
  [[ -n "$tool_path" ]] || fail "required POSIX tool missing from host PATH: $tool"
  ln -s "$tool_path" "$posix_bin/$tool"
done

fake_bin="$scratch/fake-bin"
mkdir -p "$fake_bin"
cat >"$fake_bin/python3" <<'SH'
#!/usr/bin/env bash
echo "Python 3.9.6"
exit 0
SH
chmod +x "$fake_bin/python3"

real_bin="$scratch/real-bin"
mkdir -p "$real_bin"
ln -s "$real_py" "$real_bin/python3"

versioned_bin="$scratch/versioned-bin"
mkdir -p "$versioned_bin"
ln -s "$real_py" "$versioned_bin/python3.14"

old_probe_bin="$scratch/old-probe-bin"
mkdir -p "$old_probe_bin"
cat >"$old_probe_bin/python3" <<'SH'
#!/usr/bin/env bash
echo "Python 3.13.4"
exit 0
SH
chmod +x "$old_probe_bin/python3"

make_fixture() {
  local dir="$1"
  local include_floor="${2:-yes}"
  mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" "$dir/.agents/codex" "$dir/.codex/hooks"
  cp "$repo/.agents/hooks/lib/write_targets.py" "$dir/.agents/hooks/lib/"
  [[ "$include_floor" == yes ]] && cp "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
  cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"
  cp "$repo/.agents/codex/normalize-hook.py" "$dir/.agents/codex/"
  cp "$repo/.codex/hooks/adapter.sh" "$dir/.codex/hooks/"
  if [[ -f "$repo/.kimi/hooks/adapter.sh" ]]; then
    mkdir -p "$dir/.kimi/hooks"
    cp "$repo/.kimi/hooks/adapter.sh" "$repo/.kimi/hooks/normalize-hook.py" "$dir/.kimi/hooks/"
  fi
  cat >"$dir/.agents/hooks/policy/dummy.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
cat >/dev/null
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
python3 -V >"$dir/.dummy-ran" 2>&1
SH
  chmod +x "$dir/.agents/hooks/policy/dummy.sh"
}

dir="$scratch/fx"
make_fixture "$dir" yes

hosts=(claude codex)
[[ -f "$repo/.kimi/hooks/adapter.sh" ]] && hosts+=(kimi)

adapter_for() {
  case "$1" in
    claude) printf '%s' "$2/.agents/claude/adapter.sh" ;;
    codex) printf '%s' "$2/.codex/hooks/adapter.sh" ;;
    kimi) printf '%s' "$2/.kimi/hooks/adapter.sh" ;;
  esac
}

run_case() {
  local target_dir="$1" host="$2" test_path="$3"
  local adapter payload
  adapter="$(adapter_for "$host" "$target_dir")"
  payload="{\"hook_event_name\":\"PreToolUse\",\"cwd\":\"$target_dir\",\"session_id\":\"s1\"}"
  rm -f "$target_dir/.dummy-ran"
  set +e
  if [[ "$#" -lt 4 ]]; then
    out="$(printf '%s' "$payload" | env -u COLLOID_PYTHON_PROBE PATH="$test_path" CLAUDE_PROJECT_DIR="$target_dir" bash "$adapter" dummy.sh 2>"$scratch/err")"
    rc=$?
  else
    out="$(printf '%s' "$payload" | env PATH="$test_path" COLLOID_PYTHON_PROBE="$4" CLAUDE_PROJECT_DIR="$target_dir" bash "$adapter" dummy.sh 2>"$scratch/err")"
    rc=$?
  fi
  set -e
  err="$(<"$scratch/err")"
}

# Case 1: Fake python3 (3.9.6) on PATH, probe disabled -> exit 2, policy never runs.
for host in "${hosts[@]}"; do
  run_case "$dir" "$host" "$fake_bin:$posix_bin" ""
  [[ "$rc" -eq 2 ]] || fail "$host case 1: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == *"Python 3.14+ required"* && "$err" == *"3.9.6"* ]] || fail "$host case 1: unexpected stderr: $err"
  [[ ! -e "$dir/.dummy-ran" ]] || fail "$host case 1: dummy policy must not run on < 3.14"
done
ok "case 1: < 3.14 python3 with probe disabled fails closed (exit 2) across ${hosts[*]}"

# Case 2a: Fake python3 (3.9.6) on PATH, probe pointing to real >= 3.14 python3 -> succeeds and policy sees >= 3.14.
for host in "${hosts[@]}"; do
  run_case "$dir" "$host" "$fake_bin:$posix_bin" "$real_bin/python3"
  [[ "$rc" -eq 0 ]] || fail "$host case 2a: expected exit 0, got $rc (stderr: $err)"
  [[ -f "$dir/.dummy-ran" ]] || fail "$host case 2a: dummy policy did not run"
  seen_ver="$(<"$dir/.dummy-ran")"
  [[ "$seen_ver" =~ ^Python\ 3\.(1[4-9]|[2-9][0-9])|^Python\ [4-9]\. ]] || fail "$host case 2a: policy saw wrong python3: $seen_ver"
done
ok "case 2a: probe prepends >= 3.14 python3 onto PATH for policy and normalizer across ${hosts[*]}"

# Case 2b: Fake python3 (3.9.6) on PATH, probe pointing to versioned binary in dir with NO python3 -> fails closed.
for host in "${hosts[@]}"; do
  run_case "$dir" "$host" "$fake_bin:$posix_bin" "$versioned_bin/python3.14"
  [[ "$rc" -eq 2 ]] || fail "$host case 2b: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == *"Python 3.14+ required"* && "$err" == *"3.9.6"* ]] || fail "$host case 2b: unexpected stderr: $err"
  [[ ! -e "$dir/.dummy-ran" ]] || fail "$host case 2b: dummy policy must not run when probed dir lacks >= 3.14 python3"
done
ok "case 2b: probe dir without bare >= 3.14 python3 fails closed (exit 2) across ${hosts[*]}"

# Case 2c: Relative probe path is rejected; < 3.14 probe reports probed version too.
old_pwd="$PWD"
for host in "${hosts[@]}"; do
  cd "$real_bin"
  run_case "$dir" "$host" "$fake_bin:$posix_bin" "./python3"
  cd "$old_pwd"
  [[ "$rc" -eq 2 ]] || fail "$host case 2c-rel: expected exit 2 for relative probe, got $rc (stderr: $err)"
  [[ ! -e "$dir/.dummy-ran" ]] || fail "$host case 2c-rel: dummy policy must not run on relative probe"
  run_case "$dir" "$host" "$fake_bin:$posix_bin" "$old_probe_bin/python3"
  [[ "$rc" -eq 2 ]] || fail "$host case 2c-old: expected exit 2 for 3.13 probe, got $rc (stderr: $err)"
  [[ "$err" == *"3.9.6"* && "$err" == *"3.13.4"* ]] || fail "$host case 2c-old: expected both 3.9.6 and 3.13.4 in stderr: $err"
done
ok "case 2c: relative probe rejected and < 3.14 probed version reported across ${hosts[*]}"

# Case 3: Real >= 3.14 python3 on PATH -> passes straight through with exit 0 and zero stderr.
for host in "${hosts[@]}"; do
  run_case "$dir" "$host" "$real_bin:$posix_bin" ""
  [[ "$rc" -eq 0 ]] || fail "$host case 3: expected exit 0, got $rc (stderr: $err)"
  [[ -z "$err" ]] || fail "$host case 3: expected zero stderr, got: $err"
  [[ -f "$dir/.dummy-ran" ]] || fail "$host case 3: dummy policy did not run"
done
ok "case 3: >= 3.14 python3 passes through with exit 0 and zero stderr across ${hosts[*]}"

# Case 4: Missing python-floor.sh -> exits 2 with stderr naming missing.
missing_dir="$scratch/missing"
make_fixture "$missing_dir" no
for host in "${hosts[@]}"; do
  run_case "$missing_dir" "$host" "$real_bin:$posix_bin"
  [[ "$rc" -eq 2 ]] || fail "$host case 4: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == *"missing"* ]] || fail "$host case 4: expected stderr naming missing, got: $err"
  [[ ! -e "$missing_dir/.dummy-ran" ]] || fail "$host case 4: dummy policy must not run when python-floor.sh is missing"
done
ok "case 4: missing python-floor.sh fails closed (exit 2) across ${hosts[*]}"

# Case 5: python3 completely absent from PATH, probe disabled -> exits 2 (never 127) naming none.
if PATH="$posix_bin" command -v python3 >/dev/null 2>&1; then
  fail "case 5 setup: posix_bin unexpectedly has python3"
fi
for host in "${hosts[@]}"; do
  run_case "$dir" "$host" "$posix_bin" ""
  [[ "$rc" -eq 2 ]] || fail "$host case 5: expected exit 2, got $rc (stderr: $err)"
  [[ "$err" == *"Python 3.14+ required"* && "$err" == *"none"* ]] || fail "$host case 5: unexpected stderr: $err"
  [[ ! -e "$dir/.dummy-ran" ]] || fail "$host case 5: dummy policy must not run when python3 is absent"
done
ok "case 5: absent python3 fails closed (exit 2, found none) across ${hosts[*]}"
