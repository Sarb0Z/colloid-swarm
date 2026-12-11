#!/usr/bin/env bash
# Firing tests for quarantine: run-checks.py honours a `tests.quarantine` entry
# only for a sanctioned check, through its expiry date inclusive; owed.py
# records the earliest active expiry beside the suite pass; quarantine.py
# reports the entries session start must name.
#
# Seams under test:
#   run-checks.py over a fixture check-all.sh with a passing and a failing
#     check: catches an entry honoured for an unsanctioned check, an expiry
#     off by one day, and a quarantined failure that still fails the suite;
#     misses the real suite's checks.
#   owed.py record-pass: catches a pass that forgets the expiry; the stale
#     reading of that line is test-owed.sh's, the session-start report is
#     test-session-start.sh's.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }
# The runner keeps a failed run's logs under TMPDIR; on CI the caller's is
# runner.temp, whose colloid-checks.* folders the workflow uploads, so the
# fixture runs keep theirs here.
export TMPDIR="$scratch/tmp"
mkdir "$TMPDIR"
tmp="$(cd "$TMPDIR" && pwd -P)"

fx="$scratch/fx"
mkdir -p "$fx/.agents/hooks/lib" "$fx/.agents/fx"
cp "$repo/.agents/run-checks.py" "$fx/.agents/"
cp "$repo"/.agents/hooks/lib/{config,tests_policy,quarantine,owed,cell_markers}.py "$fx/.agents/hooks/lib/"
printf '#!/usr/bin/env bash\necho failing\nexit 1\n' > "$fx/.agents/fx/test-bad.sh"
printf '#!/usr/bin/env bash\necho passing\n' > "$fx/.agents/fx/test-good.sh"
cat > "$fx/.agents/check-all.sh" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
checks() {
  cat <<'LIST'
.agents/fx/test-good.sh
.agents/fx/test-bad.sh
LIST
}
exec python3 "$PWD/.agents/run-checks.py" "$PWD/.agents/check-all.sh" "$@"
SH
chmod +x "$fx/.agents/check-all.sh" "$fx/.agents/fx/"*.sh

day() {  # <offset in days> -> local YYYY-MM-DD
  python3 -c 'import datetime,sys;print(datetime.date.today()+datetime.timedelta(days=int(sys.argv[1])))' "$1"
}
policy() {  # <sanctioned tests globs JSON> <quarantine entries JSON>
  printf '{"owed":{"suite":".agents/check-all.sh"},"tests":{"files":["**/test-*.sh"],"sanctioned":[{"tests":%s,"depends_on":[]}],"quarantine":%s}}\n' \
    "$1" "$2" > "$fx/.agents/policy.json"
}
entry() { printf '[{"path":".agents/fx/test-bad.sh","expires":"%s","why":"flaky"}]' "$1"; }
suite() {  # -> output; exit code to $scratch/rc
  set +e
  (cd "$fx" && COLLOID_CHECK_TABLE="$scratch/table.tsv" COLLOID_CHECK_JOBS=2 .agents/check-all.sh) 2>&1
  printf '%s' "$?" > "$scratch/rc"
  set -e
}
rc() { cat "$scratch/rc"; }
sanctioned_bad='[".agents/fx/*.sh"]'

policy '[]' '[]'
out="$(suite)"
[[ "$(rc)" -ne 0 ]] || fail "with no entry the failing check must fail the suite: $out"
[[ "$out" != *quarantine* ]] || fail "with no entry nothing is said about quarantine: $out"
[[ "$out" == *"logs kept in $tmp/colloid-checks."* ]] || fail "the failed run must keep its logs in the private TMPDIR: $out"
ok "a failing check fails the suite when nothing is quarantined, its logs kept in the private TMPDIR"

today="$(day 0)"
policy "$sanctioned_bad" "$(entry "$today")"
out="$(suite)"
[[ "$(rc)" -eq 0 ]] || fail "a quarantine expiring today must let the suite pass: $out"
[[ "$out" == *"quarantined .agents/fx/test-bad.sh (until $today): fail"* ]] || fail "the quarantined failure must be printed: $out"
[[ "$out" == *"all checks passed"* ]] || fail "the run must say it passed: $out"
ok "a quarantined failing check expiring today: exit 0 and the failure printed"

yesterday="$(day -1)"
policy "$sanctioned_bad" "$(entry "$yesterday")"
out="$(suite)"
[[ "$(rc)" -ne 0 ]] || fail "a quarantine that expired yesterday must not let the suite pass: $out"
[[ "$out" == *"FAILED: .agents/fx/test-bad.sh"* && "$out" != *"quarantined .agents"* ]] || fail "the check must gate as usual: $out"
ok "an entry that expired yesterday gates as usual"

policy '[".agents/fx/test-good.sh"]' "$(entry "$(day 5)")"
out="$(suite)"
[[ "$(rc)" -ne 0 ]] || fail "an entry no sanctioned glob matches must not green the suite: $out"
[[ "$out" == *"quarantine ignored: .agents/fx/test-bad.sh is not sanctioned"* ]] || fail "the ignored entry must be named: $out"
ok "an entry for a check no sanctioned glob matches is ignored and the suite fails"

policy "$sanctioned_bad" '[{"path":".agents/fx/test-good.sh","expires":"'"$(day 5)"'","why":"x"},{"path":".agents/fx/test-bad.sh","expires":"'"$(day 5)"'","why":"y"}]'
out="$(suite)"
[[ "$(rc)" -eq 0 && "$out" == *"quarantined .agents/fx/test-good.sh (until $(day 5)): pass"* ]] || fail "a quarantined passing check prints pass: $out"
ok "a quarantined passing check prints pass and is counted"

printf 'not json\n' > "$fx/.agents/policy.json"
out="$(suite)"
[[ "$(rc)" -ne 0 && "$out" == *"quarantine is not applied"* ]] || fail "an unreadable policy.json must apply no quarantine and say so: $out"
ok "an unreadable policy.json applies no quarantine"

# --- owed.py record-pass: the earliest active expiry is the pass's second line
git -C "$fx" init -q
policy "$sanctioned_bad" '[{"path":".agents/fx/test-bad.sh","expires":"'"$(day 9)"'","why":"a"},{"path":".agents/fx/test-good.sh","expires":"'"$(day 3)"'","why":"b"},{"path":"elsewhere/test-x.sh","expires":"'"$(day 1)"'","why":"c"},{"path":".agents/fx/test-bad.sh","expires":"'"$(day -2)"'","why":"d"}]'
python3 "$fx/.agents/hooks/lib/owed.py" record-pass deadbeef --repo "$fx"
pass="$fx/.agents/.readout/suite-pass"
[[ "$(sed -n 1p "$pass")" == deadbeef && "$(sed -n 2p "$pass")" == "$(day 3)" ]] || fail "suite-pass must carry the earliest active expiry: $(cat "$pass")"
ok "suite-pass gains the earliest expiry among active quarantines"

policy "$sanctioned_bad" '[]'
python3 "$fx/.agents/hooks/lib/owed.py" record-pass deadbeef --repo "$fx"
[[ "$(wc -l < "$pass" | tr -d ' ')" == 1 ]] || fail "with no active quarantine the pass stays one line: $(cat "$pass")"
ok "a pass with no active quarantine keeps one line"
