#!/usr/bin/env bash
# Firing tests for the status strip's `tests` and `callers` readouts: which Bash
# commands count as test runs (hooks/lib/test_runs.py), and what the
# task-readouts policy writes for each hook event.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# ── which commands are test runs ──
python3 - "$repo/.agents/hooks/lib" <<'PY' || fail "test_runs.py judges a command differently from the cases"
import sys
sys.path.insert(0, sys.argv[1])
from test_runs import is_code, is_test_run

COUNT = [
    "pytest -q", "pytest 2>&1", "FORCE_COLOR=0 pytest tests/", "uv run pytest tests/ -q",
    "python -m pytest", "python3 -m pytest -x", "npx vitest run", "pnpm exec jest", "npm test",
    "npm run test", "go test ./...", "cd app && pytest", "pytest && echo ok", "time pytest",
    "time -p pytest", "env CI=1 FOO=bar pytest", "timeout 600 pytest", "timeout -s KILL 10m pytest",
    "nice pytest", "nice -n 10 pytest", "command pytest", "(cd app && pytest)", "pytest;",
    "pytest\n", "pytest -q  # all of it", 'FOO="a b" pytest', "FOO='a b' pytest",
    "uv run --with x pytest", "uv run --frozen --python 3.14 pytest -q", "npm run test:unit",
    "pnpm test -- --watch=false", "npm run test.unit", "yarn test-ci", "cd app && \\\n  pytest -q",
    "uv run \\\npytest",
    ".agents/suite.sh", "/Users/me/repo/.agents/suite.sh", ".agents/check-all.sh",
    "bash .agents/test-owed.sh", ".agents/test-statusline.sh", "python3 .agents/test-lsp.py",
    "claude plugin test .agents/claude/mods/status-band",
    "command claude plugin test .agents/claude/mods/status-band",
    "cd app  # don't skip\npytest",
]
NOT = [
    "pytest -q 2>&1 | tail -20", "pytest | tee log", "pytest &", "pytest; echo done",
    "pytest || true", "pytest\necho done",
    "uv pip install pytest", "rg jest", 'echo "pytest"', 'git commit -m "run pytest | tail"',
    "cat .agents/test-owed.sh", "command -v pytest", "npm run testdata:seed", "yarn testing", "ls",
    "pytest -q  # confirm it's green\ngit status", "git status  # then pytest", "# pytest\nls",
    "pytest -q -k 'login", 'pytest -m "slow',
]
for command in COUNT:
    assert is_test_run(command), ("should count", command)
for command in NOT:
    assert not is_test_run(command), ("should not count", command)
for name in ("a.py", "x/y.tsx", "m.mjs", "c.cjs", "m.go", "m.rs", "m.rb", "a.jsx", "a.ts", "a.js"):
    assert is_code(name), name
for name in ("a.md", "a.json", "a.sh", "a.pyc", "Makefile"):
    assert not is_code(name), name
PY
ok "test_runs.py: every command and file case"

# ── the policy ──
fixture="$scratch/fixture"
mkdir -p "$fixture/.agents/hooks/policy" "$fixture/.agents/hooks/lib" "$fixture/.agents/claude"
cp "$repo/.agents/hooks/policy/task-readouts.sh" "$fixture/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,readout,test_runs,task_readouts,removed-callers,write_targets}.py "$fixture/.agents/hooks/lib/"
cp "$repo/.agents/claude/normalize-hook.py" "$fixture/.agents/claude/"
policy="$fixture/.agents/hooks/policy/task-readouts.sh"
readouts="$fixture/.agents/.readout"
session="s1"

jsonq() { python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }

# fire <hook payload JSON> -> runs it through the real normalizer, then the policy
fire() {
  printf '%s' "$1" | python3 "$fixture/.agents/claude/normalize-hook.py" task-readouts.sh "$fixture" \
    | bash "$policy" 2>"$scratch/stderr"
}
bash_ok() {  # <command> [extra response keys, as JSON fragment]
  fire "{\"hook_event_name\":\"PostToolUse\",\"session_id\":\"$session\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":$(printf '%s' "$1" | jsonq)},\"tool_response\":{\"stdout\":\"\",\"stderr\":\"\",\"interrupted\":false${2:-}}}"
}
bash_failed() {  # <command>
  fire "{\"hook_event_name\":\"PostToolUseFailure\",\"session_id\":\"$session\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":$(printf '%s' "$1" | jsonq)},\"error\":\"Exit code 1\",\"is_interrupt\":false}"
}
edited() {  # <file> [tool]
  fire "{\"hook_event_name\":\"PostToolUse\",\"session_id\":\"$session\",\"tool_name\":\"${2:-Edit}\",\"tool_input\":{\"file_path\":\"$1\"},\"tool_response\":{}}"
}
strip_of() {  # <readout name> -> its strip, or MISSING
  python3 - "$readouts/$1--$session.json" <<'PY'
import json, sys
try:
    print(json.load(open(sys.argv[1]))["strip"])
except FileNotFoundError:
    print("MISSING")
PY
}
expect() {  # <readout> <expected strip> <what>
  local got; got="$(strip_of "$1")"
  [[ "$got" == "$2" ]] || fail "$3: $1 is '$got', expected '$2'"
  ok "$3"
}

expect tests MISSING "no readout before any test run"
edited "$fixture/a.py"; expect tests MISSING "a code edit before any test run writes nothing"
bash_ok "ls"; expect tests MISSING "a command that is no test run writes nothing"
bash_ok "pytest | tail"; expect tests MISSING "a piped runner writes nothing"
bash_ok "pytest -q"; expect tests "tests pass" "a passing test run"
bash_failed "pytest -q"; expect tests "tests fail" "a failing test run"
bash_ok "cd app && pytest"; expect tests "tests pass" "a later passing run replaces the failure"
bash_ok "pytest | tail"; expect tests "tests pass" "a piped runner leaves pass alone"
bash_ok "pytest &"; expect tests "tests pass" "a runner sent to the background leaves pass alone"
bash_failed "pytest &"; expect tests "tests pass" "a failure of a backgrounded runner leaves pass alone"
bash_ok "uv run pytest" ',"backgroundTaskId":"bjf0t61ji"'; expect tests "tests pass" "a response with a background task id writes nothing"
bash_failed "pytest | tail"; expect tests "tests pass" "a failing pipe leaves pass alone"
edited "$fixture/notes.md"; expect tests "tests pass" "a non-code edit leaves pass alone"
edited "$fixture/a.py" Write; expect tests "tests stale" "a code edit after a test run makes it stale"
edited "$fixture/b.ts" MultiEdit; expect tests "tests stale" "a second edit keeps it stale"
bash_failed "npm test"; expect tests "tests fail" "a failure after stale"
edited "$fixture/a.go"; expect tests "tests stale" "a go edit stales a failure"

# A cell's own call writes nothing.
bash_ok "pytest" >/dev/null; expect tests "tests pass" "reset to pass"
printf '%s' '{"hook_event_name":"PostToolUseFailure","session_id":"s1","agent_id":"a1","agent_type":"x","tool_name":"Bash","tool_input":{"command":"pytest"},"error":"Exit code 1"}' \
  | python3 "$fixture/.agents/claude/normalize-hook.py" task-readouts.sh "$fixture" | bash "$policy"
expect tests "tests pass" "a call carrying agent_id writes nothing"

# A run with no result leaves the readout alone; a real non-zero exit does not.
fire "{\"hook_event_name\":\"PostToolUseFailure\",\"session_id\":\"$session\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"pytest\"},\"error\":\"Exit code 130\",\"is_interrupt\":true}"
expect tests "tests pass" "an interrupted run writes nothing"
fire "{\"hook_event_name\":\"PostToolUseFailure\",\"session_id\":\"$session\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"pytest\"},\"error\":\"Exit code 143\\nCommand timed out after 1s\",\"is_interrupt\":false}"
expect tests "tests pass" "a run that timed out writes nothing"
bash_ok "pytest" ',"interrupted":true'; expect tests "tests pass" "a response flagged interrupted writes nothing"
bash_failed "pytest"; expect tests "tests fail" "a real non-zero exit still writes tests fail"
bash_ok "pytest"; expect tests "tests pass" "back to pass"

# An edit by any agent in this checkout makes it stale; one elsewhere does not.
sub_edit() {  # <file> -> an Edit by a subagent
  fire "{\"hook_event_name\":\"PostToolUse\",\"session_id\":\"$session\",\"agent_id\":\"a1\",\"agent_type\":\"x\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$1\"},\"tool_response\":{}}"
}
sub_edit /nowhere/else.py; expect tests "tests pass" "an edit outside the repository changes nothing"
sub_edit "$fixture/.agents/worktrees/r/l/a.py"; expect tests "tests pass" "an edit in another worktree changes nothing"
sub_edit "$fixture/pkg/a.py"; expect tests "tests stale" "a subagent's code edit in the checkout makes it stale"
bash_ok "pytest"; expect tests "tests pass" "back to pass"
sub_edit "pkg/relative.py"; expect tests "tests stale" "a relative path is read from the checkout"

# Another session is untouched.
[[ ! -e "$readouts/tests--s2.json" ]] || fail "a session's call wrote another session's readout"
ok "readouts are session-scoped"

# The switch.
bash_ok "pytest"; expect tests "tests pass" "reset to pass"
printf '{"hooks":{"status_strip":{"enabled":false}}}' >"$fixture/.agents/config.json"
bash_failed "pytest"; expect tests "tests pass" "status_strip off: a failing run writes nothing"
edited "$fixture/a.py"; expect tests "tests pass" "status_strip off: an edit writes nothing"
rm "$fixture/.agents/config.json"

# A payload that is no JSON stops at the bash check; one that passes it and
# breaks the Python handler is reported on stderr, writes nothing, exits 0.
printf 'not json' | bash "$policy" && ok "garbage on stdin exits 0"
printf '%s' '{"event": "PostToolUseFailure", "session_id": "s1", "agent_id": "", "tool_name": "Bash", "command": "pytest", "run_in_background"' \
  | bash "$policy" 2>"$scratch/stderr" || fail "a truncated payload made the hook fail"
grep -q "no readout written" "$scratch/stderr" || fail "a truncated payload was not reported on stderr"
expect tests "tests pass" "a truncated payload writes nothing and is reported"

# ── callers at Stop ──
git -C "$fixture" init -q
git -C "$fixture" config user.email t@example.com
git -C "$fixture" config user.name t
mkdir -p "$fixture/pkg"
printf 'def helper():\n    return 1\n\n\ndef keep():\n    return 2\n' >"$fixture/pkg/lib.py"
printf 'from pkg.lib import helper\n\n\ndef a():\n    return helper()\n\n\ndef b():\n    return helper()\n' >"$fixture/pkg/use.py"
git -C "$fixture" add pkg && git -C "$fixture" commit -qm base
key="$(printf '%s' "$session" | cksum | tr -d ' ')"
ledger="$fixture/.agents/.wrap-edits-$key"
stop() { fire "{\"hook_event_name\":\"Stop\",\"session_id\":\"$session\",\"stop_hook_active\":false}"; }

stop; expect callers MISSING "Stop without an edit ledger writes nothing"
printf '1\tpkg/use.py\n' >"$ledger"
stop; expect callers "" "Stop with an edited file that removed nothing clears callers"
printf 'def keep():\n    return 2\n' >"$fixture/pkg/lib.py"
printf '1\tpkg/lib.py\n' >>"$ledger"
stop; expect callers "3 callers open" "a removed definition: one import and two calls"
printf '1\t.agents/worktrees/r/l/pkg/lib.py\n' >"$ledger"
stop; expect callers "3 callers open" "a path under another tree is dropped, the earlier result stands"
printf '1\tREADME.md\n' >"$ledger"
stop; expect callers "3 callers open" "a ledger with no .py file writes nothing"
printf '1\tpkg/lib.py\n' >"$ledger"
printf 'from pkg.lib import helper\n\n\ndef a():\n    return helper()\n' >"$fixture/pkg/use.py"
printf '{"hooks":{"status_strip":{"enabled":false}}}' >"$fixture/.agents/config.json"
stop; expect callers "3 callers open" "status_strip off: Stop writes nothing"
rm "$fixture/.agents/config.json"
stop; expect callers "2 callers open" "one import and one call left after a call goes"
git -C "$fixture" checkout -q pkg/lib.py pkg/use.py
stop; expect callers "" "the definition restored: callers cleared"

# The ledger is edit-record.sh's own: an edit it records is the one the Stop
# reads, so a drift between its key and this policy's fails here.
cp "$repo/.agents/hooks/policy/edit-record.sh" "$fixture/.agents/hooks/policy/"
cp "$repo/.agents/hooks/lib/payload.py" "$fixture/.agents/hooks/lib/"
rm -f "$ledger"
printf 'def keep():\n    return 2\n' >"$fixture/pkg/lib.py"
printf '%s' "{\"hook_event_name\":\"PostToolUse\",\"session_id\":\"$session\",\"cwd\":\"$fixture\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$fixture/pkg/lib.py\"},\"tool_response\":{}}" \
  | CLAUDE_PROJECT_DIR="$fixture" python3 "$fixture/.agents/claude/normalize-hook.py" edit-record.sh "$fixture" \
  | bash "$fixture/.agents/hooks/policy/edit-record.sh" 2>"$scratch/stderr"
[[ -f "$ledger" ]] || fail "edit-record.sh wrote no ledger at the key this policy reads"
stop; expect callers "3 callers open" "an edit recorded by edit-record.sh reaches the Stop"
printf 'def keep():\n    return 2\n' >"$fixture/pkg/lib.py"
rm -rf "$fixture/.git"
stop; expect callers "callers ?" "a failing check writes callers ?"
grep -q "removed-callers.py failed" "$scratch/stderr" || fail "the failed check was not reported on stderr"
ok "the failed check is reported on stderr"
