#!/usr/bin/env bash
# Firing tests for suite.sh's isolation: the checks run in a copy of a fixture
# checkout under a temporary home, and a run whose checks escape it fails.
# Each row swaps the fixture's suite for a probe and puts the passing one back.
# Every suite.sh run here sweeps a TMPDIR private to this script, never the
# shared one, where a real run's scratch folder may live.
#
# Seams under test:
#   suite.sh's copy of the checkout: catches a check that writes relative to
#     its own script; misses an absolute path to the checkout.
#   suite.sh's temporary home: catches a write under `~`; misses a lookup that
#     skips HOME.
#   suite.sh's settings check: catches a check that rewrites the checkout's
#     core.* or extensions.* settings, directly or through an include; misses
#     every other absolute write.
#   suite.sh's check of the copy's tree: catches a check that writes a tracked
#     or untracked unignored file; misses one that writes only ignored files.
#   suite.sh's process handling: catches checks left running by an interrupt,
#     a SIGKILL to suite.sh's group or a read from the terminal, and a scratch
#     folder a killed run left; misses a check that leaves its session.
#   check-env.sh's github mode: catches a CI step left with the runner's home,
#     git identity, system settings or a token; misses a step placed before
#     it, which lint-suite.py fails (test-owed.sh).
#   run-checks.py, in the section at the end: catches a check left running by
#     an interrupt, a closed output or a SIGKILL, a process it did not start
#     killed, a table or a log wrong, a job count, limit or serial rule broken,
#     a HOME shared between checks; misses a descendant that left its session
#     before the stop and the real checks' own behaviour (check-all.sh runs them).
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
# exit-trap begin (a row below runs this block on its own)
# Every way out but `fail` and a normal end prints one FAIL line naming the
# command it stopped at and the last row that passed, so a stop is never silent.
# TERM and HUP set no trap here: they end the shell at once, even inside a
# foreground command, where a trap would wait for that command, past the
# runner's grace. INT ends it at once only when the foreground command dies of
# it too, as with a terminal's Ctrl-C, which reaches the whole group; sent to
# the shell alone, it is discarded while a foreground command survives it. The
# exit trap runs either way, with $? the status of the last command, often 0.
# So `finished` says the script reached its end, and a stop with neither
# `finished` nor `failed` set is reported whatever $? holds, and leaves the
# script with a non-zero status (1 when $? is 0), so a missing flag is a red run,
# not a FAIL line on a pass.
# The shell dies before its children, which may still write into the scratch
# folder, so the unfinished path prints first, stops the script's descendants,
# then removes the folder and names it if it stays; no step may end the trap
# before the FAIL line is out.
# The trap string passes $? and $BASH_COMMAND before anything else can change them.
failed=0
finished=0
last_ok="no row yet"
descendants() {  # the live pids below this shell (zombies are not), from one snapshot of the process table
  ps -A -o pid= -o ppid= -o stat= | awk -v root="$$" '
    { parent[$1] = $2; state[$1] = $3 }
    END {
      do {
        grew = 0
        for (p in parent) if (!(p in found) && (parent[p] == root || parent[p] in found)) { found[p] = 1; grew = 1 }
      } while (grew)
      for (p in found) if (state[p] !~ /^Z/) print p
    }'
}
stop_descendants() {  # repeats while a pass still finds a live one; the snapshot's own ps and awk are gone by then
  local pass pid killed
  for pass in 1 2 3 4 5 6 7 8; do
    killed=0
    for pid in $(descendants); do
      if kill -KILL "$pid" 2>/dev/null; then killed=1; fi
    done
    ((killed)) || return 0
  done
}
on_exit() {  # <status> <command the script stopped at>
  if ((finished || failed)); then
    rm -rf "$scratch"
    return
  fi
  printf 'FAIL: test-suite-runner.sh stopped at %s after: %s (the last command'"'"'s status: %s)\n' "'$2'" "$last_ok" "$1" >&2
  stop_descendants
  rm -rf "$scratch" || printf 'FAIL: test-suite-runner.sh left its scratch folder %s\n' "$scratch" >&2
  exit $(($1 != 0 ? $1 : 1))
}
trap 'on_exit $? "$BASH_COMMAND"' EXIT
# exit-trap end
mkdir "$scratch/tmp"
export TMPDIR="$scratch/tmp"
tmp="$(cd "$TMPDIR" && pwd -P)"
fail() { failed=1; printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { last_ok="$*"; printf 'ok    %s\n' "$*"; }

fx="$scratch/fx"
mkdir -p "$fx/.agents/hooks/lib"
cp "$repo"/.agents/hooks/lib/*.py "$fx/.agents/hooks/lib/"
cp "$repo/.agents/suite.sh" "$repo/.agents/check-env.sh" "$fx/.agents/"
printf '{"owed": {"suite": "bash .agents/fake-suite.sh"}}\n' > "$fx/.agents/policy.json"
cat > "$fx/.agents/fake-suite.sh" <<'SH'
#!/usr/bin/env bash
[[ -f "$(dirname "$0")/../suite-should-pass" ]]
SH
cp "$fx/.agents/fake-suite.sh" "$scratch/fake-suite.pass"
touch "$fx/suite-should-pass"
printf 'x\n' > "$fx/app.txt"
printf '.agents/.readout/\n.agents/.sources-ledger\n__pycache__/\n*.ign\n' > "$fx/.gitignore"
g() { git -C "$fx" -c user.name=t -c user.email=t@t "$@"; }
g init -q -b main
g add -A && g commit -qm base
pass="$fx/.agents/.readout/suite-pass"
suite() { (cd "$fx" && .agents/suite.sh) 2>&1; }
copy_of() { sed -n 's/^suite.sh: checks run in //p' <<<"$1"; }
probe_suite() { cat > "$fx/.agents/fake-suite.sh"; }
passing_suite() { cp "$scratch/fake-suite.pass" "$fx/.agents/fake-suite.sh"; }

out="$(suite)" || fail "suite.sh must pass on the fixture: $out"
[[ -s "$pass" ]] || fail "a passing run must record its tree"
ok "a passing run records its tree"

# ── a tree that passed is not run again ─────────────────────────────────────
out="$(suite)" || fail "suite.sh on a passed tree: $out"
[[ "$out" == *"passed (recorded)"* && "$out" != *"checks run in"* ]] || fail "a second run on the passed tree ran the suite: $out"
out="$(cd "$fx" && .agents/suite.sh --again 2>&1)" || fail "suite.sh --again: $out"
[[ "$out" == *"checks run in"* ]] || fail "--again did not run the suite: $out"
ok "a second run on a passed tree prints 'passed (recorded)' and runs nothing; --again runs it"

# The suite's verdict hangs on a file outside the tree, so the tree stays the
# one that passed while the suite turns red.
probe_suite <<SH
#!/usr/bin/env bash
[[ ! -e "$scratch/turn-red" ]]
SH
out="$(suite)" || fail "suite.sh with the outside switch off: $out"
touch "$scratch/turn-red"
out="$(cd "$fx" && .agents/suite.sh --again 2>&1)" && fail "--again passed with the suite red: $out"
out="$(suite)" && fail "a plain run after a failed --again reused the pass: $out"
[[ "$out" == *"checks run in"* ]] || fail "a plain run after a failed --again did not run the suite: $out"
rm -f "$scratch/turn-red"
passing_suite
ok "a failed --again drops the tree's pass, so the next plain run runs the suite"

out="$(cd "$fx/.agents" && ./suite.sh 2>&1)" || fail "suite.sh run from .agents by a relative path: $out"
ok "suite.sh runs when started by a relative path from a subfolder"

# The runner selects against this checkout's last passing tree; --again runs every check.
probe_suite <<SH
#!/usr/bin/env bash
printf '%s\n' "\${COLLOID_CHECK_SINCE-unset}" > "$scratch/since"
SH
recorded="$(sed -n 1p "$pass")"
out="$(suite)" || fail "suite.sh with the since probe: $out"
[[ "$(cat "$scratch/since")" == "$recorded" ]] || fail "COLLOID_CHECK_SINCE must be the last passing tree $recorded, got $(cat "$scratch/since")"
printf '\n' >> "$fx/.agents/fake-suite.sh"
out="$(cd "$fx" && .agents/suite.sh --again 2>&1)" || fail "suite.sh --again with the since probe: $out"
[[ "$(cat "$scratch/since")" == unset ]] || fail "--again must run every check, but COLLOID_CHECK_SINCE was $(cat "$scratch/since")"
# The checkout still names its last pass, but the shared list no longer holds
# it (a run on that tree failed elsewhere): it is no base.
rm "$(g rev-parse --path-format=absolute --git-common-dir)/colloid-suite-passes"
printf '\n' >> "$fx/.agents/fake-suite.sh"
out="$(suite)" || fail "suite.sh with the shared list gone: $out"
[[ "$(cat "$scratch/since")" == unset ]] || fail "a pass the shared list no longer holds must not be a base, but COLLOID_CHECK_SINCE was $(cat "$scratch/since")"
passing_suite
out="$(suite)" || fail "suite.sh recording the fixture's pass again: $out"
ok "suite.sh passes the checkout's last passing tree as COLLOID_CHECK_SINCE while the shared list holds its pass, and none with --again"

g worktree add -q "$scratch/wt" HEAD
rm -f "$pass"
out="$(cd "$scratch/wt" && .agents/suite.sh 2>&1)" || fail "suite.sh in a second worktree: $out"
[[ "$out" == *"passed (recorded)"*"in $(cd "$fx" && pwd -P)"* ]] || fail "the pass recorded in the checkout did not count in its worktree: $out"
out="$(suite)" || fail "suite.sh after the worktree's run: $out"
[[ "$out" == *"passed (recorded)"* && -s "$pass" ]] || fail "a reused pass must still record the checkout's tree: $out"
g worktree remove --force "$scratch/wt"
ok "a pass recorded in one checkout counts in another checkout of the repository with the same tree"

passes="$(g rev-parse --path-format=absolute --git-common-dir)/colloid-suite-passes"
yesterday="$(python3 -c 'import datetime; print(datetime.date.today() - datetime.timedelta(days=1))')"
awk -F'\t' -v OFS='\t' -v d="$yesterday" '{ $2 = d; print }' "$passes" > "$scratch/passes" && mv "$scratch/passes" "$passes"
out="$(suite)" || fail "suite.sh after the quarantine expired: $out"
[[ "$out" == *"checks run in"* ]] || fail "a pass that stood on an expired quarantine was reused: $out"
ok "a pass that stood on a quarantine now expired is not reused"

# ── one run at a time ───────────────────────────────────────────────────────
python3 -c 'import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT)
fcntl.flock(fd, fcntl.LOCK_EX)
os.ftruncate(fd, 0); os.write(fd, b"the test holder\n")
open(sys.argv[2], "w").close()
while not os.path.exists(sys.argv[3]): time.sleep(0.05)' "$tmp/colloid-suite.lock" "$scratch/held" "$scratch/release" &
holder=$!
for _ in $(seq 100); do [[ -e "$scratch/held" ]] && break; sleep 0.05; done
(cd "$fx" && .agents/suite.sh > "$scratch/second" 2>&1; echo "$?" > "$scratch/second.rc") &
for _ in $(seq 200); do grep -q "waiting for the suite run" "$scratch/second" 2>/dev/null && break; sleep 0.05; done
grep -q "waiting for the suite run that holds .*: the test holder" "$scratch/second" || fail "a second run did not wait on the lock and name its holder: $(cat "$scratch/second")"
[[ ! -e "$scratch/second.rc" ]] || fail "a second run finished while the lock was held: $(cat "$scratch/second")"
touch "$scratch/release"; wait "$holder"
for _ in $(seq 600); do [[ -e "$scratch/second.rc" ]] && break; sleep 0.05; done
[[ "$(cat "$scratch/second.rc" 2>/dev/null)" == 0 ]] && grep -q "passed (recorded)" "$scratch/second" || fail "the waiting run did not reuse the pass once the lock was free: $(cat "$scratch/second")"
ok "a second run waits on the lock, names its holder, then reuses the first run's pass"

probe_suite <<SH
#!/usr/bin/env bash
python3 -c 'import os, sys
lock = os.stat(sys.argv[1])
held = []
for fd in range(3, 256):
    try:
        if os.path.samestat(os.fstat(fd), lock):
            held.append(fd)
    except OSError:
        continue
print(held, os.environ.get("COLLOID_SUITE_LOCK_FD", "unset"))' "$tmp/colloid-suite.lock" > "$scratch/lock-in-check"
SH
out="$(suite)" || fail "suite.sh with the lock probe: $out"
[[ "$(cat "$scratch/lock-in-check")" == "[] unset" ]] || fail "a check holds the suite lock: $(cat "$scratch/lock-in-check")"
passing_suite
ok "no check holds the suite lock or its descriptor variable"

# ── the copy and the temporary home ─────────────────────────────────────────
probe="suite-probe-$$.ign"
probe_suite <<SH
#!/usr/bin/env bash
printf 'x\n' > .agents/.sources-ledger
printf 'x\n' > "\$HOME/$probe"
printf '%s\n' "\$(pwd -P)" "\$HOME" "\${CLAUDE_PROJECT_DIR-unset}" > "$scratch/where"
SH
out="$(cd "$fx" && CLAUDE_PROJECT_DIR="$fx" .agents/suite.sh 2>&1)" || fail "suite.sh with the probe suite: $out"
escaped=""
for f in "$fx/.agents/.sources-ledger" "$HOME/$probe"; do
  if [[ -e "$f" ]]; then escaped+=" $f"; rm -f "$f"; fi
done
[[ -z "$escaped" ]] || fail "probes written outside the copy and the temporary home:$escaped"
copy="$(copy_of "$out")"
{ read -r cwd; read -r home; read -r project; } < "$scratch/where"
[[ -n "$copy" && "$copy" != "$(cd "$fx" && pwd -P)" ]] || fail "suite.sh must print a copy's path: $out"
[[ "$cwd" == "$copy" ]] || fail "the checks ran in $cwd, not the copy $copy"
[[ "$project" == unset ]] || fail "an inherited CLAUDE_PROJECT_DIR must not reach a check: $project"
[[ "$home" != "$HOME" && "$(dirname "$home")" == "$(dirname "$copy")" ]] || fail "HOME $home is not a temporary home beside the copy $copy"
[[ ! -e "$(dirname "$copy")" ]] || fail "the scratch folder $(dirname "$copy") outlived the run"
ok "the checks run in the copy under a temporary home with no CLAUDE_PROJECT_DIR, and nothing they write reaches the checkout or the real home"
passing_suite

printf 'gone\n' > "$fx/gone.txt"
g add -- gone.txt && g commit -qm "a file to delete"
rm "$fx/gone.txt"
printf 'edit\n' >> "$fx/app.txt"
printf 'untracked\n' > "$fx/untracked.txt"
printf 'staged\n' > "$fx/staged.txt" && g add -- staged.txt
ln -s app.txt "$fx/link"
printf 'ignored\n' > "$fx/x.ign"
probe_suite <<SH
#!/usr/bin/env bash
cp app.txt "$scratch/copy-app.txt"
{
  [[ -f untracked.txt ]] && echo untracked
  [[ -e gone.txt ]] || echo deleted
  [[ -L link ]] && echo "link -> \$(readlink link)"
  [[ -f staged.txt ]] && echo staged
  [[ -e x.ign ]] || echo "no ignored file"
} > "$scratch/copy-files"
git status --porcelain > "$scratch/copy-status"
git remote > "$scratch/copy-remote"
SH
out="$(suite)" || fail "suite.sh with the copy probe: $out"
cmp -s "$fx/app.txt" "$scratch/copy-app.txt" || fail "the copy must carry the uncommitted edit of app.txt"
[[ "$(cat "$scratch/copy-files")" == $'untracked\ndeleted\nlink -> app.txt\nstaged\nno ignored file' ]] || fail "the copy's files: $(cat "$scratch/copy-files")"
[[ "$(g status --porcelain)" == "$(cat "$scratch/copy-status")" ]] || fail "git status in the copy: $(cat "$scratch/copy-status") against the fixture's $(g status --porcelain)"
[[ "$(cat "$scratch/copy-status")" == *"A  staged.txt"* && "$(cat "$scratch/copy-status")" == *" D gone.txt"* ]] || fail "the copy's index must be the fixture's: $(cat "$scratch/copy-status")"
[[ ! -s "$scratch/copy-remote" ]] || fail "the copy must have no remote: $(cat "$scratch/copy-remote")"
ok "the copy carries the uncommitted edit, untracked file, deletion, symlink and index, no ignored file, and no remote"
g rm -q --cached -- staged.txt
rm "$fx/untracked.txt" "$fx/staged.txt" "$fx/link" "$fx/x.ign"
g checkout -q -- gone.txt app.txt
passing_suite

# Another session commits and stages after suite.sh reads HEAD, the index and
# the tree, and before it clones: a git on PATH that does that on `clone`.
real_git="$(command -v git)"
mkdir "$scratch/shim"
cat > "$scratch/shim/git" <<SH
#!/usr/bin/env bash
if [[ "\$1" == clone && ! -e "$scratch/raced" ]]; then
  touch "$scratch/raced"
  printf 'raced\n' > "$fx/raced.txt"
  "$real_git" -C "$fx" add -- raced.txt
  "$real_git" -C "$fx" -c user.name=t -c user.email=t@t commit -qm "another session's commit"
  printf 'staged later\n' > "$fx/later.txt"
  "$real_git" -C "$fx" add -- later.txt
fi
exec "$real_git" "\$@"
SH
chmod +x "$scratch/shim/git"
probe_suite <<SH
#!/usr/bin/env bash
git rev-parse HEAD > "$scratch/copy-head"
git status --porcelain > "$scratch/copy-status"
SH
head_before="$(g rev-parse HEAD)"
status_before="$(g status --porcelain)"
out="$(cd "$fx" && PATH="$scratch/shim:$PATH" .agents/suite.sh 2>&1)" || fail "suite.sh with a commit landing before the clone: $out"
[[ -e "$scratch/raced" ]] || fail "the shim never ran: $out"
[[ "$(cat "$scratch/copy-head")" == "$head_before" ]] || fail "the copy's HEAD must be the commit read with the tree: $(cat "$scratch/copy-head"), not $head_before"
[[ "$(cat "$scratch/copy-status")" == "$status_before" ]] || fail "the copy's status must be the one read with the tree: $(cat "$scratch/copy-status")"
ok "a commit and a stage landing before the clone do not change the copy's HEAD or index"
g rm -q --cached -- later.txt && rm "$fx/later.txt"
passing_suite

printf 'excluded-only.txt\n' >> "$fx/.git/info/exclude"
probe_suite <<'SH'
#!/usr/bin/env bash
printf 'x\n' > excluded-only.txt
SH
out="$(suite)" || fail "a file only the checkout's info/exclude ignores must not fail the run: $out"
ok "the copy ignores what the checkout's info/exclude ignores"
passing_suite

# Every way a git setting reaches a check from outside the temporary home
# carries a credential helper here, and the global ones a second identity.
mkdir -p "$scratch/xdg/git"
printf '[credential]\n\thelper = from-system\n' > "$scratch/system.gitconfig"
printf '[credential]\n\thelper = from-global\n[user]\n\temail = global@example.invalid\n' > "$scratch/global.gitconfig"
printf '[credential]\n\thelper = from-xdg\n[user]\n\temail = xdg@example.invalid\n' > "$scratch/xdg/git/config"
probe_suite <<SH
#!/usr/bin/env bash
{
  git config user.email
  printf 'helper=%s\n' "\$(git config --get-all credential.helper)"
  printf 'GH_TOKEN=%s GITHUB_TOKEN=%s GIT_TERMINAL_PROMPT=%s\n' "\${GH_TOKEN-unset}" "\${GITHUB_TOKEN-unset}" "\${GIT_TERMINAL_PROMPT-unset}"
} > "$scratch/identity"
SH
out="$(cd "$fx" && GIT_CONFIG_SYSTEM="$scratch/system.gitconfig" GIT_CONFIG_GLOBAL="$scratch/global.gitconfig" \
  XDG_CONFIG_HOME="$scratch/xdg" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=from-env \
  GH_TOKEN=leak GITHUB_TOKEN=leak GIT_TERMINAL_PROMPT=1 .agents/suite.sh 2>&1)" || fail "suite.sh with the identity probe: $out"
[[ "$(cat "$scratch/identity")" == $'suite@colloid.invalid\nhelper=\nGH_TOKEN=unset GITHUB_TOKEN=unset GIT_TERMINAL_PROMPT=0' ]] || fail "a check's git identity, credential helper, tokens and prompt: $(cat "$scratch/identity")"
ok "a check sees the suite identity, no credential helper, no GitHub token, and git never prompts"

# CI gives its later steps the same environment through check-env.sh's github
# mode. A system file that marks every folder safe, as GitHub's Ubuntu image
# writes one, stands in for the runner's: under the mode's settings a step
# reads git's refusal of a checkout whose owner differs, and the suite identity.
# The mode runs from an empty home, so it has no Playwright browsers to copy.
mkdir "$scratch/runner-home"
clean=(env -u GH_TOKEN -u GITHUB_TOKEN -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_PARAMETERS
  -u GIT_CONFIG_COUNT -u CLAUDE_PROJECT_DIR -u PLAYWRIGHT_BROWSERS_PATH HOME="$scratch/runner-home")
runner=(env -u GIT_CONFIG_NOSYSTEM GIT_CONFIG_SYSTEM="$scratch/trusting.gitconfig" GIT_TEST_ASSUME_DIFFERENT_OWNER=1)
printf '[safe]\n\tdirectory = *\n' > "$scratch/trusting.gitconfig"
git init -q "$scratch/foreign"
"${runner[@]}" git -C "$scratch/foreign" status >/dev/null 2>&1 || fail "the stand-in runner's system file did not mark the checkout safe"
: > "$scratch/github.env"
out="$("${clean[@]}" GITHUB_ENV="$scratch/github.env" RUNNER_TEMP="$scratch/runner" "$fx/.agents/check-env.sh" github 2>&1)" \
  || fail "check-env.sh github: $out"
grep -qx "HOME=$(cd "$scratch" && pwd -P)/runner/check-home" "$scratch/github.env" \
  || fail "check-env.sh github did not give later steps the temporary home: $(cat "$scratch/github.env")"
step=()
while IFS= read -r line; do step+=("$line"); done < "$scratch/github.env"
out="$("${runner[@]}" "${step[@]}" git -C "$scratch/foreign" status 2>&1)" && fail "a step under check-env.sh github read a checkout git refuses: $out"
[[ "$out" == *"dubious ownership"* ]] || fail "a step's refusal was not git's ownership check: $out"
[[ "$("${runner[@]}" "${step[@]}" git -C "$scratch" config user.email)" == suite@colloid.invalid ]] || fail "a step's git identity is not the suite's"
out="$("${clean[@]}" GH_TOKEN=leak GITHUB_ENV="$scratch/github-token.env" RUNNER_TEMP="$scratch/runner" \
  "$fx/.agents/check-env.sh" github 2>&1)" && fail "check-env.sh github passed with GH_TOKEN set"
[[ "$out" == *"GH_TOKEN is set"* && ! -s "$scratch/github-token.env" ]] || fail "a set GH_TOKEN was not named, or settings were written anyway: $out"
ok "check-env.sh github gives CI's later steps the suite identity and no system git settings, and refuses a set token"

probe_suite <<SH
#!/usr/bin/env bash
python3 -c 'import signal; print(signal.getsignal(signal.SIGINT) is signal.SIG_IGN)' > "$scratch/sigint"
SH
out="$(suite)" || fail "suite.sh with the interrupt probe: $out"
[[ "$(cat "$scratch/sigint")" == False ]] || fail "a check must start with interrupts at their default, not ignored"
ok "a check starts with interrupts at their default, so a nested run can be interrupted"

# Playwright's browsers sit where a server that drops PLAYWRIGHT_ variables
# looks, under the temporary home, and a write there stays there.
case "$(uname -s)" in
  Darwin) browsers_default="Library/Caches/ms-playwright" ;;
  *) browsers_default=".cache/ms-playwright" ;;
esac
mkdir -p "$scratch/browsers/chromium-1"
printf 'bin\n' > "$scratch/browsers/chromium-1/chrome"
probe_suite <<SH
#!/usr/bin/env bash
{
  [[ -f "\$HOME/$browsers_default/chromium-1/chrome" ]] && echo "found at the default"
  [[ "\$PLAYWRIGHT_BROWSERS_PATH" == "\$HOME/$browsers_default" ]] && echo "variable at the default"
} > "$scratch/browsers-seen"
printf 'x\n' > "\$HOME/$browsers_default/written"
SH
out="$(cd "$fx" && PLAYWRIGHT_BROWSERS_PATH="$scratch/browsers" .agents/suite.sh 2>&1)" || fail "suite.sh with the browsers probe: $out"
[[ "$(cat "$scratch/browsers-seen")" == $'found at the default\nvariable at the default' ]] || fail "a check's browsers: $(cat "$scratch/browsers-seen")"
[[ ! -e "$scratch/browsers/written" ]] || fail "a write to the temporary home's browsers reached the real folder"
ok "Playwright's browsers are copied to their default place in the temporary home, and a write there stays there"
passing_suite

# ── the checkout's git settings ─────────────────────────────────────────────
escape_run() {  # <expected name>: the run fails, names it, and records no pass
  local status=0
  rm -f "$pass"
  out="$(suite)" || status=$?
  [[ "$status" == 1 && "$out" == *"$1"* ]] || { cleanup_settings; fail "a run whose check changed $1 must fail and name it (exit $status): $out"; }
  [[ ! -e "$pass" ]] || { cleanup_settings; fail "a run whose check changed $1 recorded a pass"; }
}
cleanup_settings() {
  for key in core.bare include.path extensions.colloidprobe extensions.worktreeconfig branch.main.vscode-merge-base; do
    g config --unset-all "$key" || true
  done
}
printf '#!/usr/bin/env bash\ngit -C "%s" config core.bare true\n' "$fx" | probe_suite
escape_run core.bare
cleanup_settings
printf '#!/usr/bin/env bash\ngit -C "%s" config branch.main.vscode-merge-base origin/main\n' "$fx" | probe_suite
rm -f "$pass"
out="$(suite)" || { cleanup_settings; fail "a branch setting written during the run must not fail it: $out"; }
cleanup_settings
[[ -s "$pass" ]] || fail "a run that changed only a branch setting must record a pass"
ok "a check that sets the checkout's core.bare fails the run and records no pass; a branch setting does not"

printf '[core]\n\tbare = true\n' > "$scratch/bare.gitconfig"
printf '#!/usr/bin/env bash\ngit -C "%s" config include.path "%s"\n' "$fx" "$scratch/bare.gitconfig" | probe_suite
escape_run core.bare
cleanup_settings
printf '#!/usr/bin/env bash\ngit -C "%s" config extensions.colloidprobe true\n' "$fx" | probe_suite
escape_run extensions.colloidprobe
cleanup_settings
ok "core.bare set through an included file, and a changed extensions setting, fail the run"

printf '#!/usr/bin/env bash\ngit -C "%s" config extensions.worktreeConfig true\n' "$fx" | probe_suite
rm -f "$pass"
out="$(suite)" || { cleanup_settings; fail "extensions.worktreeConfig turned on, as a sparse-cone lane does, must not fail the run: $out"; }
cleanup_settings
[[ -s "$pass" ]] || fail "a run that only turned extensions.worktreeConfig on must record a pass"
ok "extensions.worktreeConfig going from absent to true is not a check's escape"

# With extensions.worktreeConfig on before the run, a check's write to the
# worktree level counts too, and the setting is named with its scope.
cleanup_worktree_settings() {
  git -C "$fx" config --worktree --unset-all core.ignorecase || true
  g config --unset-all extensions.worktreeconfig || true
}
g config extensions.worktreeConfig true
printf '#!/usr/bin/env bash\ngit -C "%s" config --worktree core.ignorecase true\n' "$fx" | probe_suite
escape_run worktree:core.ignorecase
cleanup_worktree_settings
ok "a check that sets a worktree-level core setting fails the run when extensions.worktreeConfig is on, and names it with its scope"
passing_suite

# ── the copy's own tree ─────────────────────────────────────────────────────
rm -f "$pass"
probe_suite <<'SH'
#!/usr/bin/env bash
printf 'changed\n' >> app.txt
printf 'x\n' > made-in-copy.txt
SH
status=0; out="$(suite)" || status=$?
[[ "$status" == 1 && "$out" == *"app.txt"* && "$out" == *"made-in-copy.txt"* ]] || fail "a check that writes the copy's files must fail the run and name them (exit $status): $out"
[[ ! -e "$pass" && ! -e "$fx/made-in-copy.txt" ]] || fail "a run that changed the copy recorded a pass or wrote the checkout"
ok "a check that writes a tracked or untracked file of the copy fails the run, names the files and records no pass"

probe_suite <<'SH'
#!/usr/bin/env bash
here="$(cd "$(dirname "$0")/.." && pwd -P)"
[[ "$here" == */colloid-suite.*/copy ]] && rm -rf "$here"
SH
status=0; out="$(suite)" || status=$?
[[ "$status" == 1 && "$out" == *"was removed during the run; no pass recorded"* && "$out" != *Traceback* ]] || fail "a copy removed during the run must fail it in one line (exit $status): $out"
[[ ! -e "$pass" ]] || fail "a run whose copy was removed recorded a pass"
ok "a copy removed during the run fails it with one line and records no pass"
passing_suite

# ── processes ───────────────────────────────────────────────────────────────
# A suite whose check leaves a child running, started as its own job so it
# takes an interrupt the way a terminal sends one.
printf '#!/usr/bin/env bash\nsleep 300 &\necho "$!" > "%s/child"\nwait\n' "$scratch" | probe_suite
start_suite() {  # <log>: start suite.sh in the background, wait for its check's child
  rm -f "$scratch/child"
  set -m; (cd "$fx" && exec .agents/suite.sh) >"$1" 2>&1 & suite_pid=$!; set +m
  for _ in $(seq 600); do [[ -s "$scratch/child" ]] && break; sleep 0.1; done
  [[ -s "$scratch/child" ]] || fail "the check never started: $(cat "$1")"
  child="$(cat "$scratch/child")"
}
ended() {  # <pid> <tenths of a second>: true once the process is gone
  for _ in $(seq "$2"); do ps -p "$1" >/dev/null || return 0; sleep 0.1; done
  return 1
}
stop_leftovers() {  # what a run that failed a row left running
  kill -KILL -- "-$suite_pid" 2>/dev/null || true
  local group; group="$(ps -o pgid= -p "$child" | tr -d ' ')" || true
  [[ -n "$group" ]] && kill -KILL -- "-$group" 2>/dev/null || true
}
running() {  # <pid>: the process exists and is not a zombie
  local state
  state="$(ps -o stat= -p "$1")" || return 1
  [[ "$state" != Z* ]]
}
start_suite "$scratch/int.log"
kill -INT "$suite_pid" || fail "suite.sh had already exited before the INT: $(cat "$scratch/int.log")"
ended "$suite_pid" 300 || { stop_leftovers; fail "an interrupt must end suite.sh: $(cat "$scratch/int.log")"; }
# suite.sh stops the checks before it removes their copy, so none is left the
# moment it has exited.
if running "$child"; then stop_leftovers; fail "an interrupted suite.sh exited while its check's child still ran"; fi
wait "$suite_pid" 2>/dev/null && fail "an interrupted run must not exit 0"
left="$(dirname "$(copy_of "$(cat "$scratch/int.log")")")"
[[ "$left" != . && ! -e "$left" ]] || fail "an interrupted run left its scratch folder $left"
ok "an interrupt stops the checks' process group and removes the scratch folder"

# suite.sh's own exit statuses. A bash parent reads 130 both for `exit 130` and
# for a death by SIGINT, so these runs use a Python parent, which tells them
# apart: a trap gives 130, 143 or 129, no trap gives -2, -15 or -1. The parent
# sets the three signals to their default first, since one it ignored would stay
# ignored in suite.sh, where bash cannot trap it. suite.sh is in its `wait` for
# the check when the signal arrives.
signal_status() {  # <signal name> <expected exit status>
  python3 -I - "$fx" "$scratch" "$1" "$2" <<'PY' || fail "suite.sh must exit $2 after $1, with its scratch folder gone and no check left running (see above)"
import os, signal, subprocess, sys, time
fx, scratch, name, want = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
for default in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
    signal.signal(default, signal.SIG_DFL)
child_file, log_file = f"{scratch}/child", f"{scratch}/signal-status.log"
if os.path.exists(child_file):
    os.unlink(child_file)
with open(log_file, "w") as log:
    suite = subprocess.Popen([".agents/suite.sh"], cwd=fx, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
child = None
def stop_all(why):
    if child:
        try:
            os.kill(child, signal.SIGKILL)
        except ProcessLookupError:
            pass
    try:
        os.killpg(suite.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    raise SystemExit(f"{why}: {open(log_file).read()}")
for _ in range(600):
    if os.path.exists(child_file) and os.path.getsize(child_file):
        child = int(open(child_file).read())
        break
    time.sleep(0.1)
else:
    stop_all("the check never started")
suite.send_signal(getattr(signal, name))
try:
    status = suite.wait(timeout=30)
except subprocess.TimeoutExpired:
    stop_all(f"suite.sh did not end within 30 s of {name}")
if status != want:
    stop_all(f"suite.sh must exit {want} after {name}, not {status}")
copy = [l.split(" in ", 1)[1].strip() for l in open(log_file) if l.startswith("suite.sh: checks run in ")][0]
for _ in range(100):
    try:
        os.kill(child, 0)
    except ProcessLookupError:
        break
    time.sleep(0.1)
else:
    stop_all("a check was still running after suite.sh exited")
if os.path.exists(os.path.dirname(copy)):
    stop_all(f"the scratch folder {os.path.dirname(copy)} outlived suite.sh")
PY
}
for case in "SIGINT 130" "SIGTERM 143" "SIGHUP 129"; do
  read -r name want <<<"$case"
  signal_status "$name" "$want"
  ok "$name to suite.sh, seen by a parent that tells a trap from a death by the signal, exits $want, removes its scratch folder and leaves no check running"
done

# A verify timeout SIGKILLs the process group suite.sh runs in.
start_suite "$scratch/group-kill.log"
kill -KILL -- "-$suite_pid" || fail "suite.sh had already exited before the SIGKILL to its group: $(cat "$scratch/group-kill.log")"
wait "$suite_pid" 2>/dev/null || true
if ! ended "$child" 300; then stop_leftovers; fail "the checks must end within 30 s of a SIGKILL to suite.sh's group"; fi
left="$(dirname "$(copy_of "$(cat "$scratch/group-kill.log")")")"
passing_suite
out="$(suite)" || fail "suite.sh after a SIGKILLed run: $out"
[[ "$left" != . && ! -e "$left" ]] || fail "the next run must remove the scratch folder of a SIGKILLed run: $left"
ok "a SIGKILL to suite.sh's process group ends the checks, and the next run removes its scratch folder"

printf '#!/usr/bin/env bash\nsleep 300 &\necho "$!" > "%s/child"\nwait\n' "$scratch" | probe_suite
start_suite "$scratch/kill.log"
kill -KILL "$suite_pid" || fail "suite.sh had already exited before the SIGKILL: $(cat "$scratch/kill.log")"
wait "$suite_pid" 2>/dev/null || true
ended "$child" 300 || stop_leftovers
left="$(dirname "$(copy_of "$(cat "$scratch/kill.log")")")"
[[ "$left" != . && -d "$left" ]] || fail "a killed run must leave its scratch folder for this row to sweep: $left"
passing_suite
# A folder whose maker still runs (this script) or whose maker the kernel will
# not say is gone (pid 1 refuses a signal from this user) is another run's.
live="$(mktemp -d "$tmp/colloid-suite.$$.XXXXXX")"
refused="$(mktemp -d "$tmp/colloid-suite.1.XXXXXX")"
out="$(suite)" || fail "suite.sh after a killed run: $out"
kept=""
if [[ -d "$live" ]]; then kept+=" live"; fi
if [[ -d "$refused" ]]; then kept+=" refused"; fi
rm -rf "$live" "$refused"
[[ ! -e "$left" ]] || fail "the next run must sweep the scratch folder a killed run left: $left"
[[ "$kept" == " live refused" ]] || fail "the sweep must keep a folder whose maker runs or cannot be looked up, kept: '$kept'"
ok "the next run sweeps a scratch folder a killed run left, and keeps one whose maker runs or cannot be looked up"

# A check that reads the terminal, under a pseudo-terminal: it must fail, not
# stop the run in the background and hang it.
probe_suite <<SH
#!/usr/bin/env bash
echo "\$\$" > "$scratch/tty-check"
read -r line < /dev/tty
SH
if script --version 2>/dev/null | grep -q util-linux; then
  set -m; script -qec "cd '$fx' && .agents/suite.sh" /dev/null </dev/null >"$scratch/tty.log" 2>&1 & tty_pid=$!; set +m
else
  set -m; script -q /dev/null bash -c "cd '$fx' && .agents/suite.sh" </dev/null >"$scratch/tty.log" 2>&1 & tty_pid=$!; set +m
fi
if ! ended "$tty_pid" 150; then
  kill -KILL -- "-$tty_pid" 2>/dev/null || true
  if [[ -s "$scratch/tty-check" ]]; then
    tty_group="$(ps -o pgid= -p "$(cat "$scratch/tty-check")" | tr -d ' ')" || true
    [[ -n "$tty_group" ]] && kill -KILL -- "-$tty_group" 2>/dev/null || true
  fi
  fail "a check that reads /dev/tty hung the run: $(cat "$scratch/tty.log")"
fi
wait "$tty_pid" 2>/dev/null && fail "a check that cannot read the terminal must fail the run: $(cat "$scratch/tty.log")"
ok "a check that reads the terminal fails the run instead of hanging it"
passing_suite

# ── the exit trap ───────────────────────────────────────────────────────────
# This file's own exit-trap block, run alone with children that keep writing
# into its scratch folder, sent a TERM: it must print its one FAIL line before
# anything can end it, die of the TERM and leave no folder. A restored TERM
# trap, a trap that removes the folder before the FAIL line, or a child left
# writing each fail one of the three.
trapfx="$scratch/trap-fx"
mkdir "$trapfx"
{
  printf '#!/usr/bin/env bash\nset -euo pipefail\nscratch="$(mktemp -d)"\n'
  sed -n '/^# exit-trap begin/,/^# exit-trap end/p' "${BASH_SOURCE[0]}"
  cat <<'SH'
mkdir "$scratch/tmp"
printf '%s\n' "$scratch" > "$1"
for n in 1 2 3; do
  ( end=$((SECONDS + 20)); while ((SECONDS < end)); do mkdir -p "$scratch/w$n/d$((RANDOM % 40))"; : > "$scratch/w$n/f$RANDOM"; done ) &
done
last_ok="the writers started"
: > "$1.ready"
wait
SH
} > "$trapfx/probe.sh"
grep -q '^on_exit()' "$trapfx/probe.sh" || fail "the exit-trap markers must still bracket the block"
status="$(python3 -I - "$trapfx" <<'PY'
import os, signal, subprocess, sys, time
folder = sys.argv[1]
def default():
    signal.signal(signal.SIGTERM, signal.SIG_DFL)
with open(folder + "/stderr", "w") as err:
    p = subprocess.Popen(["bash", folder + "/probe.sh", folder + "/path"], stderr=err, preexec_fn=default)
    for _ in range(100):
        if os.path.exists(folder + "/path.ready"):
            break
        time.sleep(0.05)
    time.sleep(0.2)
    p.send_signal(signal.SIGTERM)
    try:
        print(p.wait(timeout=10))
    except subprocess.TimeoutExpired:
        p.kill()
        print("hung")
PY
)"
left="$(cat "$trapfx/path")"
[[ "$status" == -15 ]] || fail "the exit trap must leave the script dying of TERM (-15), not $status: $(cat "$trapfx/stderr")"
[[ "$(grep -c '^FAIL: test-suite-runner.sh stopped at' "$trapfx/stderr")" == 1 ]] || fail "a TERM must print one FAIL line: $(cat "$trapfx/stderr")"
[[ ! -e "$left" ]] || fail "the scratch folder $left outlived a TERM (its writers end within 20 s): $(cat "$trapfx/stderr")"
ok "a TERM to a script whose children keep writing into its scratch folder prints one FAIL line, dies of the TERM and removes the folder"

# ── run-checks.py: the parallel runner ──────────────────────────────────────
# Each fixture is a folder with the runner, check-env.sh, a check-all.sh holding
# the rows' own list, and checks that end within a second; a child that outlives
# its check ends by itself within 20 s. Playwright's browsers are not cloned
# into each check's home.
export PLAYWRIGHT_BROWSERS_PATH=0
rfx="$(cd "$scratch" && pwd -P)/rfx"
appeared() {  # <file>: true once the file has content
  for _ in $(seq 300); do [[ -s "$1" ]] && return 0; sleep 0.1; done
  return 1
}
child_gone() {  # <pid file>: the check's child is gone within 10 s, or never started
  [[ -s "$1" ]] || return 0
  local pid; pid="$(cat "$1")"
  for _ in $(seq 100); do running "$pid" || return 0; sleep 0.1; done
  kill -KILL "$pid" 2>/dev/null || true
  return 1
}
runner_libs() {  # <root>: the readers run-checks.py imports
  mkdir -p "$1/.agents/hooks/lib"
  cp "$repo/.agents/hooks/lib/quarantine.py" "$repo/.agents/hooks/lib/tests_policy.py" \
    "$repo/.agents/hooks/lib/owed.py" "$repo/.agents/hooks/lib/config.py" "$1/.agents/hooks/lib/"
}
newfx() {  # <name>: an empty runner fixture in $fxr
  fxr="$rfx/$1"; rm -rf "$fxr"; mkdir -p "$fxr/.agents"
  cp "$repo/.agents/run-checks.py" "$repo/.agents/check-env.sh" "$fxr/.agents/"
  runner_libs "$fxr"
}
setlist() {  # <check line>...: check-all.sh's own text with the fixture's list in its heredoc
  printf '%s\n' "$@" > "$scratch/list"
  awk -v list="$scratch/list" '/^LIST$/ { skip = 0; while ((getline line < list) > 0) print line } !skip { print } /cat <<.LIST.$/ { skip = 1 }' \
    "$repo/.agents/check-all.sh" > "$fxr/.agents/check-all.sh"
  chmod +x "$fxr/.agents/check-all.sh"
}
mkcheck() {  # <name> <body>: the check .agents/<name>.sh
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$fxr/.agents/$1.sh"
  chmod +x "$fxr/.agents/$1.sh"
}
runner() {  # <runner args>...: run the fixture's runner, output and status in $out and $status
  status=0
  out="$(cd "$fxr" && python3 .agents/run-checks.py .agents/check-all.sh "$@" 2>&1)" || status=$?
}
table_of() { sed -n 's/^table: //p' <<<"$1"; }
last_line() { tail -n 1 <<<"$1"; }

# row 4: INT to suite.sh running the real runner. The fixture check's child
# ignores TERM and records every 0.1 s whether the copy still exists; the
# suite is a recorder that starts check-all.sh and writes its wait status.
newfx stop
mkcheck hold 'copy="$PWD"
echo "$$" > "'"$scratch"'/hold-pid"
( trap "" TERM; end=$((SECONDS + 20)); while ((SECONDS < end)); do
    if [[ -d "$copy/.git" ]]; then echo exists; else echo gone; fi >> "'"$scratch"'/copy-records"; sleep 0.1; done ) &
echo "$!" > "'"$scratch"'/child"
wait'
setlist .agents/hold.sh
cp "$fxr/.agents/run-checks.py" "$fxr/.agents/check-all.sh" "$fxr/.agents/hold.sh" "$fx/.agents/"
runner_libs "$fx"
probe_suite <<SH
#!/usr/bin/env bash
trap ':' TERM
.agents/check-all.sh -j 2 &
runner_pid=\$!
wait "\$runner_pid"; status=\$?
while kill -0 "\$runner_pid" 2>/dev/null; do wait "\$runner_pid"; status=\$?; done
echo "\$status" > "$scratch/runner-status"
SH
rm -f "$scratch/copy-records" "$scratch/runner-status" "$scratch/hold-pid"
rm -rf "$fx/.agents/.readout/suite-times"
start_suite "$scratch/run-int.log"
kill -INT "$suite_pid" || fail "suite.sh had already exited before the INT: $(cat "$scratch/run-int.log")"
ended "$suite_pid" 300 || { stop_leftovers; fail "an interrupt must end suite.sh running the runner: $(cat "$scratch/run-int.log")"; }
status=0; wait "$suite_pid" 2>/dev/null || status=$?
if running "$child" || running "$(cat "$scratch/hold-pid")"; then stop_leftovers; fail "a check was alive when suite.sh exited"; fi
[[ "$status" == 130 ]] || fail "suite.sh must exit 130 after an INT, not $status: $(cat "$scratch/run-int.log")"
[[ "$(cat "$scratch/runner-status")" == 143 ]] || fail "the runner must die of the SIGTERM suite.sh sends, wait status 143, not $(cat "$scratch/runner-status")"
[[ "$(tail -n 1 "$scratch/copy-records")" == exists ]] || fail "the child's last record must say the copy still existed: $(tail -n 3 "$scratch/copy-records")"
[[ "$(find "$fx/.agents/.readout/suite-times" -name '*.tsv' | wc -l | tr -d ' ')" == 1 ]] || fail "an interrupted run must keep its table in the checkout: $(ls "$fx/.agents/.readout/suite-times" 2>&1)"
rm -f "$fx/.agents/run-checks.py" "$fx/.agents/check-all.sh" "$fx/.agents/hold.sh"
passing_suite
ok "an INT to suite.sh running the runner exits 130, ends the runner by SIGTERM and every check before the copy goes, and the table is kept"

# rows 5 and 6: signals to check-all.sh as its own job, and to its group
newfx signals
# The check records the runner's pid (its parent), a child that ignores TERM,
# and an orphan that ignores INT and belongs to no one but the group.
holdbody='echo "$PPID" > "'"$scratch"'/runner-pid"
( trap "" TERM; sleep 20 ) &
echo "$!" > "'"$scratch"'/sig-child"
( ( trap "" INT; exec sleep 20 ) & echo "$!" > "'"$scratch"'/orphan" )
wait'
mkcheck hold "$holdbody"
setlist .agents/hold.sh
sig_job() {  # <jobs>: start check-all.sh as its own job, once its check's child runs
  rm -f "$scratch/sig-child"
  set -m; (cd "$fxr" && exec .agents/check-all.sh -j "$1") >"$scratch/sig.log" 2>&1 & job=$!; set +m
  appeared "$scratch/sig-child" || { kill -KILL -- "-$job" 2>/dev/null || true; fail "the check never started: $(cat "$scratch/sig.log")"; }
  sig_child="$(cat "$scratch/sig-child")"
}
sig_leftovers() { kill -KILL -- "-$job" 2>/dev/null || true; kill -KILL "$sig_child" 2>/dev/null || true; }
for case in "INT 130" "TERM 143"; do
  read -r name want <<<"$case"
  sig_job 2
  kill -"$name" "$job" || fail "check-all.sh had already exited before the $name: $(cat "$scratch/sig.log")"
  ended "$job" 100 || { sig_leftovers; fail "$name must end check-all.sh: $(cat "$scratch/sig.log")"; }
  status=0; wait "$job" 2>/dev/null || status=$?
  [[ "$status" == "$want" ]] || { sig_leftovers; fail "check-all.sh must die of $name (status $want), not $status: $(cat "$scratch/sig.log")"; }
  if running "$sig_child"; then sig_leftovers; fail "the check's child outlived $name"; fi
done
ok "INT and TERM to check-all.sh started as its own job end the runner by that signal, statuses 130 and 143, and its checks"

kill_pipeline() { kill -KILL -- "-$recorder" 2>/dev/null || true; kill -KILL "$sibling" "$sig_child" "$orphan" 2>/dev/null || true; }
cat > "$scratch/pipeline.sh" <<SH
#!/usr/bin/env bash
trap ':' INT
( trap '' INT; exec sleep 20 ) &
echo "\$!" > "$scratch/sibling"
cd "$fxr" && .agents/check-all.sh -j 2 | cat
echo "\${PIPESTATUS[0]}" > "$scratch/runner-status"
SH
rm -f "$scratch/sibling" "$scratch/sig-child" "$scratch/orphan" "$scratch/runner-status" "$scratch/runner-pid"
set -m; bash "$scratch/pipeline.sh" >"$scratch/pipeline.log" 2>&1 & recorder=$!; set +m
sibling="" sig_child="" orphan=""
appeared "$scratch/sig-child" && appeared "$scratch/orphan" && appeared "$scratch/sibling" || { kill_pipeline; fail "the pipeline never started: $(cat "$scratch/pipeline.log")"; }
sig_child="$(cat "$scratch/sig-child")"; sibling="$(cat "$scratch/sibling")"; orphan="$(cat "$scratch/orphan")"
kill -INT "$(cat "$scratch/runner-pid")" || { kill_pipeline; fail "the runner had already exited before the INT: $(cat "$scratch/pipeline.log")"; }
ended "$recorder" 100 || { kill_pipeline; fail "an INT must end the pipeline: $(cat "$scratch/pipeline.log")"; }
[[ "$(cat "$scratch/runner-status")" == 130 ]] || { kill_pipeline; fail "the runner must die of SIGINT, wait status 130, not $(cat "$scratch/runner-status")"; }
for _ in $(seq 40); do running "$sig_child" || break; sleep 0.1; done
if running "$sig_child"; then kill_pipeline; fail "the check's child must be stopped by the interrupt"; fi
survived=""
running "$sibling" && survived+=" sibling"
running "$orphan" && survived+=" orphan"
kill_pipeline
[[ "$survived" == " sibling orphan" ]] || fail "a runner that does not lead its group must signal no process it did not start; alive afterwards:$survived"
ok "an INT to check-all.sh | cat ends the runner by SIGINT and its check's child, and leaves INT-ignoring members of the group, early or late, alive"

# A runner that leads its group, in a job-control pipeline, kills what is left
# of it but spares what was there when it started and its pipeline siblings.
cat > "$scratch/led.sh" <<SH
#!/usr/bin/env bash
set -m
cd "$fxr"
.agents/check-all.sh -j 2 | ( ( trap '' INT; echo "\$BASHPID" > "$scratch/deep"; exec sleep 20 ) & trap '' INT; echo "\$BASHPID" > "$scratch/sibling"; sleep 0.5; ( trap '' INT; echo "\$BASHPID" > "$scratch/later"; exec sleep 20 ) & wait )
echo "\${PIPESTATUS[0]}" > "$scratch/runner-status"
SH
rm -f "$scratch/sibling" "$scratch/deep" "$scratch/later" "$scratch/sig-child" "$scratch/orphan" "$scratch/runner-status" "$scratch/runner-pid"
set -m; bash "$scratch/led.sh" >"$scratch/led.log" 2>&1 & recorder=$!; set +m
sibling="" sig_child="" orphan="" deep="" later=""
appeared "$scratch/sig-child" && appeared "$scratch/orphan" && appeared "$scratch/sibling" && appeared "$scratch/deep" && appeared "$scratch/later" || { kill_pipeline; kill -KILL "$deep" "$(cat "$scratch/later" 2>/dev/null)" 2>/dev/null || true; fail "the led pipeline never started: $(cat "$scratch/led.log")"; }
sig_child="$(cat "$scratch/sig-child")"; sibling="$(cat "$scratch/sibling")"; orphan="$(cat "$scratch/orphan")"; deep="$(cat "$scratch/deep")"; later="$(cat "$scratch/later")"
led_group="$(cat "$scratch/runner-pid")"
[[ "$(ps -o pgid= -p "$led_group" | tr -d ' ')" == "$led_group" && "$(ps -o pgid= -p "$deep" | tr -d ' ')" == "$led_group" ]] || { kill_pipeline; kill -KILL "$deep" 2>/dev/null || true; fail "the job-control pipeline must put the runner and its late member in the runner's group"; }
kill -INT "$led_group" || { kill_pipeline; kill -KILL "$deep" 2>/dev/null || true; fail "the led runner had already exited before the INT: $(cat "$scratch/led.log")"; }
ended "$led_group" 100 || { kill_pipeline; kill -KILL "$deep" 2>/dev/null || true; fail "an INT must end the led runner: $(cat "$scratch/led.log")"; }
for _ in $(seq 40); do running "$sig_child" || break; sleep 0.1; done
if running "$sig_child"; then kill_pipeline; kill -KILL "$deep" 2>/dev/null || true; fail "the led runner's check child must be stopped by the interrupt"; fi
survived=""
running "$sibling" && survived+=" sibling"
running "$deep" && survived+=" deep"
running "$later" && survived+=" later"
running "$orphan" && survived+=" orphan"
kill_pipeline; kill -KILL "$deep" "$later" 2>/dev/null || true
[[ "$survived" == " sibling deep later" ]] || fail "a runner that leads its group must kill its late orphan and spare its pipeline sibling, the sibling's later child and the member present at its start; alive afterwards:$survived"
ok "an INT to a runner that leads a job-control pipeline kills the late orphan and spares the sibling, its later child and the member present at its start"

sig_job 8
kill -KILL -- "-$job" || { sig_leftovers; fail "check-all.sh -j 8 had already exited before the SIGKILL to its group: $(cat "$scratch/sig.log")"; }
wait "$job" 2>/dev/null || true
ended "$sig_child" 100 || { sig_leftovers; fail "a SIGKILL to the group running check-all.sh must leave no check alive within 10 s"; }
ok "a SIGKILL to the process group running check-all.sh -j 8 leaves no check process alive, though a child ignores TERM"

# A closed output counts as an interrupt by SIGPIPE: the checks stop, the table
# is written, the runner dies of SIGPIPE (wait status 141). The reader reads one
# line, goes on holding the pipe for 2 s, then closes it while a check runs.
newfx epipe
mkcheck hold "$holdbody"
mkcheck shortie 'sleep 1'
setlist .agents/hold.sh .agents/shortie.sh
cat > "$scratch/epipe.sh" <<SH
#!/usr/bin/env bash
cd "$fxr"
COLLOID_CHECK_TABLE="$scratch/epipe.tsv" .agents/check-all.sh -j 2 | { head -n 1 > /dev/null; sleep 2; }
echo "\${PIPESTATUS[0]}" > "$scratch/runner-status"
SH
rm -f "$scratch/sig-child" "$scratch/orphan" "$scratch/runner-status" "$scratch/epipe.tsv"
bash "$scratch/epipe.sh" >"$scratch/epipe.log" 2>&1 & recorder=$!
appeared "$scratch/sig-child" || { kill -KILL "$recorder" 2>/dev/null || true; fail "the check never started: $(cat "$scratch/epipe.log")"; }
sig_child="$(cat "$scratch/sig-child")"
ended "$recorder" 200 || { kill -KILL "$recorder" "$sig_child" 2>/dev/null || true; fail "a closed output must end the runner: $(cat "$scratch/epipe.log")"; }
for _ in $(seq 100); do running "$sig_child" || break; sleep 0.1; done
if running "$sig_child"; then kill -KILL "$sig_child" || true; fail "check-all.sh | head -n 1 left a check's child alive"; fi
kill -KILL "$(cat "$scratch/orphan")" 2>/dev/null || true
[[ "$(cat "$scratch/runner-status")" == 141 ]] || fail "the runner must die of SIGPIPE, wait status 141, not $(cat "$scratch/runner-status")"
grep -q $'^.agents/hold.sh\tstopped' "$scratch/epipe.tsv" || fail "the table must be written, with the stopped check: $(cat "$scratch/epipe.tsv")"
ok "check-all.sh | head -n 1 stops every check within seconds of the reader closing, writes the table and dies of SIGPIPE"

# A plain `| head -n 1`: the reader is gone while check-env.sh still runs, so
# the next line fails to write (EPIPE) before the loop's hang-up check runs.
newfx plain
mkcheck hold "sleep 19 & echo \$! > '$scratch/plain-child'; wait"
rm -f "$scratch/plain-child"
setlist .agents/hold.sh
cat > "$scratch/plain.sh" <<SH
#!/usr/bin/env bash
cd "$fxr"
COLLOID_CHECK_TABLE="$scratch/plain.tsv" .agents/check-all.sh -j 2 | head -n 1 > /dev/null
echo "\${PIPESTATUS[0]}" > "$scratch/runner-status"
SH
rm -f "$scratch/runner-status" "$scratch/plain.tsv"
bash "$scratch/plain.sh" >"$scratch/plain.log" 2>&1 & recorder=$!
ended "$recorder" 200 || { kill -KILL "$recorder" 2>/dev/null || true; fail "a closed output must end the runner: $(cat "$scratch/plain.log")"; }
child_gone "$scratch/plain-child" || fail "check-all.sh | head -n 1 left a check's child alive"
grep -q $'^.agents/hold.sh\tqueued' "$scratch/plain.tsv" || fail "the write fails before any check starts, so the check stays queued: $(cat "$scratch/plain.tsv")"
[[ "$(cat "$scratch/runner-status")" == 141 && -s "$scratch/plain.tsv" ]] || fail "the runner must die of SIGPIPE (141) with its table written, not $(cat "$scratch/runner-status"): $(cat "$scratch/plain.log")"
ok "a plain check-all.sh | head -n 1 dies of SIGPIPE with its table written and no check alive"

# A terminal that goes away. First the group is hung up and the master end
# closed: the HUP stops two checks whose children ignore HUP and TERM. Then the
# terminal is gone before the runner's first line, so that write fails with EIO.
newfx pty
for n in 1 2; do
  mkcheck "hold$n" "( trap '' HUP TERM; echo \"\$BASHPID\" > '$scratch/pty-child-$n'; exec sleep 20 ) &
wait"
done
setlist .agents/hold1.sh .agents/hold2.sh
rm -f "$scratch/pty-child-1" "$scratch/pty-child-2" "$scratch/pty.tsv"
python3 -I - "$fxr" "$scratch" <<'PY' || fail "a closed terminal must stop every check and end the runner by SIGHUP (see above)"
import os, pty, signal, subprocess, sys, time
fxr, scratch = sys.argv[1:3]
master, slave = pty.openpty()
env = dict(os.environ, COLLOID_CHECK_TABLE=scratch + "/pty.tsv")
runner = subprocess.Popen([".agents/check-all.sh", "-j", "2"], cwd=fxr, env=env, stdin=subprocess.DEVNULL,
                          stdout=slave, stderr=slave, start_new_session=True)
os.close(slave)

def wait_for(path):
    for _ in range(300):
        if os.path.exists(path) and os.path.getsize(path):
            return int(open(path).read())
        time.sleep(0.1)
    runner.kill()
    raise SystemExit("never started: " + path)

children = [wait_for(f"{scratch}/pty-child-{n}") for n in (1, 2)]
os.killpg(runner.pid, signal.SIGHUP)  # the terminal hangs up its group
os.close(master)                      # and its master end goes away
try:
    status = runner.wait(timeout=30)
except subprocess.TimeoutExpired:
    runner.kill()
    raise SystemExit("the runner did not end")
assert status == -signal.SIGHUP, f"the runner must die of SIGHUP, not {status}"
for _ in range(100):
    alive = []
    for pid in children:
        try:
            os.kill(pid, 0)
            alive.append(pid)
        except ProcessLookupError:
            pass
    if not alive:
        break
    time.sleep(0.1)
for pid in alive:
    os.kill(pid, signal.SIGKILL)
assert not alive, f"children still alive: {alive}"
table = open(scratch + "/pty.tsv").read()
assert table.count("\tstopped\t") == 2, table

# The terminal is gone before the runner's first line: the write itself fails with EIO.
os.unlink(scratch + "/pty.tsv")
master, slave = pty.openpty()
runner = subprocess.Popen([".agents/check-all.sh", "-j", "2"], cwd=fxr, env=env, stdin=subprocess.DEVNULL,
                          stdout=slave, stderr=slave, start_new_session=True)
os.close(slave)
os.close(master)
status = runner.wait(timeout=30)
assert status == -signal.SIGPIPE, f"a failed write must end the runner by SIGPIPE, not {status}"
assert os.path.exists(scratch + "/pty.tsv"), "the table must be written"
PY
ok "a closed terminal and a hung-up group stop every check, children that ignore HUP and TERM too, write the table and end the runner by SIGHUP; a terminal gone before the first line makes that write fail with EIO and ends the runner by SIGPIPE"

# An interrupt of the whole group, as Ctrl-C sends it, stops the checks: no
# phantom FAILED lines.
newfx stopped
for n in 1 2 3; do mkcheck "nap$n" 'sleep 20'; done
setlist .agents/nap1.sh .agents/nap2.sh .agents/nap3.sh
rm -f "$scratch/stopped.tsv"
set -m; (cd "$fxr" && COLLOID_CHECK_TABLE="$scratch/stopped.tsv" exec .agents/check-all.sh -j 3) >"$scratch/stopped.log" 2>&1 & job=$!; set +m
for _ in $(seq 100); do [[ "$(grep -c '^== ' "$scratch/stopped.log")" == 3 ]] && break; sleep 0.1; done
sleep 0.3
kill -INT -- "-$job" || { kill -KILL -- "-$job" 2>/dev/null || true; fail "check-all.sh had already exited before the INT to its group: $(cat "$scratch/stopped.log")"; }
ended "$job" 100 || { kill -KILL -- "-$job" 2>/dev/null || true; fail "an INT to the group must end the runner: $(cat "$scratch/stopped.log")"; }
status=0; wait "$job" 2>/dev/null || status=$?
[[ "$status" == 130 && "$(grep -c '^FAILED' "$scratch/stopped.log")" == 0 && "$(grep -c $'\tstopped\t' "$scratch/stopped.tsv")" == 3 ]] || fail "three sleeping checks interrupted with their group must be stopped, none failed (exit $status): $(cat "$scratch/stopped.log") $(cat "$scratch/stopped.tsv")"
ok "an INT to the group of three sleeping checks records them stopped and prints no FAILED line"

# A signal ignored when the runner starts (nohup, `&` from a script) stays
# ignored, and the checks still start with INT at its default.
newfx ignored
mkcheck probe 'echo "$PPID" > "'"$scratch"'/runner-pid"
python3 -c "import signal; print(signal.getsignal(signal.SIGINT) is signal.SIG_IGN)" > "'"$scratch"'/check-ignores-int"
sleep 1.5'
setlist .agents/probe.sh
rm -f "$scratch/runner-pid" "$scratch/check-ignores-int" "$scratch/ignored-status"
bash -c 'cd "$1" && .agents/check-all.sh -j 2 > "$2" 2>&1 & wait $!; echo $? > "$3"' _ "$fxr" "$scratch/ignored.log" "$scratch/ignored-status" &
recorder=$!
appeared "$scratch/runner-pid" || { kill -KILL "$recorder" 2>/dev/null || true; fail "the check never started: $(cat "$scratch/ignored.log")"; }
kill -INT "$(cat "$scratch/runner-pid")" || fail "the runner had already exited before the INT: $(cat "$scratch/ignored.log")"
wait "$recorder" || true
[[ "$(cat "$scratch/ignored-status")" == 0 && "$(tail -n 1 "$scratch/ignored.log")" == "all checks passed" ]] || fail "a runner started with INT ignored must go on after an INT (status $(cat "$scratch/ignored-status")): $(cat "$scratch/ignored.log")"
[[ "$(cat "$scratch/check-ignores-int")" == False ]] || fail "a check must start with INT at its default, not ignored"
ok "a runner started with INT ignored ignores it, and its checks start with INT at its default"

# An interrupt keeps the logs of checks that had already failed and names them.
newfx kept-logs
mkcheck bad 'echo oops-from-bad; exit 1'
mkcheck hold "$holdbody"
setlist .agents/hold.sh .agents/bad.sh
sig_job 2
for _ in $(seq 100); do [[ "$(cat "$scratch/sig.log")" == *"failed"* ]] && break; sleep 0.1; done
kill -INT "$job" || { sig_leftovers; fail "check-all.sh had already exited before the INT: $(cat "$scratch/sig.log")"; }
ended "$job" 100 || { sig_leftovers; fail "INT must end check-all.sh: $(cat "$scratch/sig.log")"; }
status=0; wait "$job" 2>/dev/null || status=$?
kept="$(sed -n 's/^logs kept in //p' "$scratch/sig.log")"
[[ "$status" == 130 && "$(tail -n 1 "$scratch/sig.log")" == "FAILED: .agents/bad.sh" ]] || fail "an interrupted run must end with the FAILED line of a check that had failed (exit $status): $(cat "$scratch/sig.log")"
[[ -d "$kept" ]] && grep -q oops-from-bad "$kept"/*.log || fail "an interrupted run must keep the failed check's log: '$kept'"
rm -rf "$kept"
kill -KILL "$(cat "$scratch/orphan")" 2>/dev/null || true
ok "an interrupt keeps the logs of checks that had failed and ends with their FAILED lines"

# check-env.sh runs once per run, and each check's HOME links the one clone of
# the Playwright browsers instead of cloning it again.
newfx shared
printf '#!/usr/bin/env bash\necho x >> "%s/env-calls"\nexec bash "%s/.agents/check-env.sh" "$@"\n' "$scratch" "$repo" > "$fxr/.agents/check-env.sh"
mkdir -p "$scratch/pw/chromium-1"; printf 'bin\n' > "$scratch/pw/chromium-1/chrome"
for name in one two; do
  mkcheck "$name" "{ printf '%s\n' \"\$HOME\" \"\$PLAYWRIGHT_BROWSERS_PATH\" \"\$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' \"\$PLAYWRIGHT_BROWSERS_PATH\")\"; cat \"\$PLAYWRIGHT_BROWSERS_PATH/chromium-1/chrome\"; } > '$scratch/pw-$name'; echo \"\$0\" > \"\$PLAYWRIGHT_BROWSERS_PATH/written-$name\"; sleep 0.3; ls \"\$PLAYWRIGHT_BROWSERS_PATH\" > '$scratch/pw-ls-$name'"
done
setlist .agents/one.sh .agents/two.sh
rm -f "$scratch/env-calls" "$scratch/pw-one" "$scratch/pw-two"
PLAYWRIGHT_BROWSERS_PATH="$scratch/pw" runner -j 2
[[ "$status" == 0 ]] || fail "the shared-browsers fixture (exit $status): $out"
[[ "$(wc -l < "$scratch/env-calls" | tr -d ' ')" == 1 ]] || fail "check-env.sh must run once per run, ran $(wc -l < "$scratch/env-calls") times"
python3 - "$scratch/pw-one" "$scratch/pw-two" "$scratch/pw" <<'PY' || fail "a check's Playwright folder (see above)"
import os, sys
one, two = (open(p).read().split("\n") for p in sys.argv[1:3])
original = os.path.realpath(sys.argv[3])
for lines in (one, two):
    home, browsers, real, content = lines[:4]
    assert browsers.startswith(home + "/"), lines
    assert content == "bin", lines
    assert real != original, "the run's clone is not the user's own folder"
assert one[0] != two[0] and one[2] == two[2], (one, two)
for name in ("one", "two"):
    listing = open(sys.argv[3] + "-ls-" + name).read().split()
    assert "written-one" in listing and "written-two" in listing, (name, listing)
PY
ok "check-env.sh runs once per run, and each check's HOME links the run's one clone of the Playwright browsers"

# row 7: the table, the printed lines, and the table's place
newfx table
mkcheck spin 'python3 -c "
import time
while time.process_time() < 0.6: pass"'
mkcheck quick 'echo quick'
setlist .agents/spin.sh .agents/quick.sh
for number in $(seq 55); do
  mkdir -p "$fxr/.agents/.readout/suite-times"
  : > "$fxr/.agents/.readout/suite-times/20200101T0000${number}Z-$number.tsv"
done
runner -j 2
[[ "$status" == 0 && "$(last_line "$out")" == "all checks passed" ]] || fail "a passing fixture run (exit $status): $out"
table="$(table_of "$out")"
[[ "$table" == "$fxr/.agents/.readout/suite-times/"*.tsv && -s "$table" ]] || fail "the table must be printed and written under .agents/.readout/suite-times: '$table'"
[[ "$(find "$fxr/.agents/.readout/suite-times" -name '*.tsv' | wc -l | tr -d ' ')" == 50 ]] || fail "the newest 50 tables must stay"
python3 - "$table" <<'PY' || fail "the table's spin row (see above)"
import csv, sys
rows = {r["check"]: r for r in csv.DictReader(open(sys.argv[1]), delimiter="\t")}
spin = rows[".agents/spin.sh"]
assert spin["outcome"] == "passed", spin
assert float(spin["cpu_s"]) >= 0.4, spin
assert float(spin["elapsed_s"]) >= 0.4, spin
assert float(spin["end_s"]) - float(spin["start_s"]) >= 0.4, spin
assert rows[".agents/quick.sh"]["outcome"] == "passed"
PY
for line in "== .agents/spin.sh" "== .agents/quick.sh" "   passed " "ten slowest:" "elapsed total:"; do
  [[ "$out" == *"$line"* ]] || fail "the run must print '$line': $out"
done
runner -j 2
[[ "$(find "$fxr/.agents/.readout/suite-times" -name '*.tsv' | wc -l | tr -d ' ')" == 50 ]] || fail "a second run must keep the newest 50 tables"
COLLOID_CHECK_LOADAVG=4 COLLOID_CHECK_TABLE="$scratch/named.tsv" runner -j 2
[[ "$(table_of "$out")" == "$scratch/named.tsv" && "$(sed 1d "$scratch/named.tsv" | cut -f7 | sort -u)" == 4 ]] || fail "COLLOID_CHECK_TABLE names the table and the load column reads 4: $(cat "$scratch/named.tsv")"
mkcheck quick 'echo broken; exit 3'
runner -j 2
[[ "$status" == 1 && "$(last_line "$out")" == "FAILED: .agents/quick.sh" ]] || fail "a failing run must end with one FAILED line (exit $status): $out"
[[ "$out" == *"broken"* ]] || fail "a failed check's log tail must be printed: $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "a run writes one table, keeps the newest 50, prints its path, each check's start and end, the ten slowest and the total, and ends with all checks passed or one FAILED line"

# row 7b: the CPU-time gate. The fixture's policy.json shrinks the floor to 0.5
# CPU-s so a 0.8 CPU-s spin stands in for a 30+ CPU-s check; earlier tables
# hold the baseline. The spin measures about 0.85 CPU-s.
newfx cpugate
mkcheck spin 'python3 -c "
import time
while time.process_time() < 0.8: pass"'
setlist .agents/spin.sh
history() {  # <cpu_s>...: one earlier table per value, each a passed spin row; clears the fixture's old tables
  rm -rf "$fxr/.agents/.readout"; mkdir -p "$fxr/.agents/.readout/suite-times"
  local n=0 cpu
  for cpu in "$@"; do
    n=$((n + 1))
    # The first table has the 6 columns of the oldest format, the rest the 7 before `rebaselined`.
    if ((n == 1)); then
      printf 'check\toutcome\tstart_s\tend_s\telapsed_s\tcpu_s\n.agents/spin.sh\tpassed\t0\t1\t1\t%s\n' "$cpu"
    else
      printf 'check\toutcome\tstart_s\tend_s\telapsed_s\tcpu_s\tload\n.agents/spin.sh\tpassed\t0\t1\t1\t%s\t1\n' "$cpu"
    fi > "$fxr/.agents/.readout/suite-times/20200101T00000${n}Z-$n.tsv"
  done
}
policy() {  # <floor>: the fixture's check_time key
  printf '{"check_time": {"warn_ratio": 1.5, "fail_ratio": 2.5, "floor_cpu_s": %s, "baseline_runs": 10, "min_rows": 3}}\n' "$1" \
    > "$fxr/.agents/policy.json"
}
policy 0.5
history 0.30 0.30 0.30
runner -j 1
[[ "$status" == 1 && "$out" == *"SLOW: .agents/spin.sh"*"baseline of 0.3 CPU-s"*"the limit is 2.5x"* \
  && "$(last_line "$out")" == "FAILED: .agents/spin.sh (slower than its baseline)" && "$out" != *"all checks passed"* ]] \
  || fail "a check at 2.6x or more of its baseline over the floor must fail the run, naming baseline and new time (exit $status): $out"
table="$(table_of "$out")"
[[ "$(sed -n 2p "$table" | cut -f2)" == slow ]] || fail "the table must record the gate's failure as slow: $(cat "$table")"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
runner -j 1
[[ "$status" == 1 && "$out" == *"SLOW: .agents/spin.sh"* ]] \
  || fail "a rerun after a slow run must still fail, the slow row staying out of the baseline (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
mkdir -p "$fxr/.agents/lib"; cp "$repo/.agents/lib/annotations.py" "$fxr/.agents/lib/"
runner -j 1 --annotations
[[ "$status" == 1 && "$out" == *"::error"*".agents/spin.sh"*"slow"* ]] || fail "a slow check must emit an --annotations error (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
history 0.53 0.53 0.53
runner -j 1
[[ "$status" == 0 && "$out" == *"slow (warning): .agents/spin.sh used "* && "$(last_line "$out")" == "all checks passed" ]] \
  || fail "a check 60% over its baseline must warn and pass (exit $status): $out"
policy 2
history 0.28 0.28 0.28
runner -j 1
[[ "$status" == 0 && "$out" != *"SLOW"* && "$out" != *"slow ("* && "$(last_line "$out")" == "all checks passed" ]] \
  || fail "a check 3x over its baseline but under the floor must pass silently (exit $status): $out"
policy 0.5
history 0.1 0.1
runner -j 1
[[ "$status" == 0 && "$out" != *"SLOW"* && "$out" != *"slow ("* ]] || fail "fewer than 3 baseline rows must pass silently (exit $status): $out"
history 0.30 0.30 0.30
printf '{"check_time": {"min_rows": 1.5}}\n' > "$fxr/.agents/policy.json"
runner -j 1
[[ "$status" == 2 && "$out" == *"check_time.min_rows must be a non-negative integer"* ]] || fail "a fractional min_rows must be refused (exit $status): $out"
policy 0.5
rm -f "$fxr/.agents/policy.json"
history 0.01 0.01 0.01
runner -j 1
[[ "$status" == 0 && "$out" != *"SLOW"* ]] || fail "with no check_time key the built-in 30 CPU-s floor must keep a 0.8 CPU-s check from being judged (exit $status): $out"
policy 0.5
history 0.30 0.30 0.30
runner -j 1
[[ "$status" == 1 && "$out" == *"If the cost increase is intended, commit check_time.rebaseline: {\".agents/spin.sh\": \"$(date -u +%Y-%m-%d)\"} in .agents/policy.json"* ]] \
  || fail "a SLOW line must name the rebaseline remedy (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
rebase() {  # <date>: the fixture's policy with a rebaseline entry for the spin check
  printf '{"check_time": {"floor_cpu_s": 0.5, "rebaseline": {".agents/spin.sh": "%s"}}}\n' "$1" > "$fxr/.agents/policy.json"
}
rebase "$(date -u +%Y-%m-%d)"
runner -j 1
[[ "$status" == 0 && "$out" != *"SLOW"* ]] || fail "a check rebaselined today with only older rows must not be judged (exit $status): $out"
rebase_history() {  # <rows>: three rows at 5.00 CPU-s written today with no entry, and that many at 0.30 written under today's entry
  rm -rf "$fxr/.agents/.readout"; mkdir -p "$fxr/.agents/.readout/suite-times"
  local n head='check\toutcome\tstart_s\tend_s\telapsed_s\tcpu_s\tload\trebaselined\n' day
  day="$(date -u +%Y%m%d)"
  for n in 1 2 3; do
    printf "${head}.agents/spin.sh\tpassed\t0\t1\t1\t5.00\t1\t-\n" > "$fxr/.agents/.readout/suite-times/${day}T00000${n}Z-$n.tsv"
  done
  for ((n = 1; n <= $1; n++)); do
    printf "${head}.agents/spin.sh\tpassed\t0\t1\t1\t0.30\t1\t$(date -u +%Y-%m-%d)\n" > "$fxr/.agents/.readout/suite-times/${day}T00010${n}Z-1$n.tsv"
  done
}
rebase_history 2
runner -j 1
[[ "$status" == 0 && "$out" != *"SLOW"* ]] || fail "a rebaselined check with fewer than min_rows new rows must not be judged (exit $status): $out"
rebase_history 3
runner -j 1
[[ "$status" == 1 && "$out" == *"SLOW: .agents/spin.sh"*"baseline of 0.3 CPU-s (median of 3 passed runs)"* ]] \
  || fail "a rebaselined check with min_rows rows written under its entry must be judged against them only, not against same-day rows written without it (exit $status): $out"
[[ "$(sed -n 2p "$(table_of "$out")" | cut -f8)" == "$(date -u +%Y-%m-%d)" ]] || fail "a row must end with the rebaselined column holding the entry's date: $(cat "$(table_of "$out")")"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
rebase 2999-01-01
runner -j 1
[[ "$status" == 2 && "$out" == *"after today"* ]] || fail "a rebaseline date in the future must be refused (exit $status): $out"
rebase 2026-13-45
runner -j 1
[[ "$status" == 2 && "$out" == *"must be a YYYY-MM-DD date"* ]] || fail "a bad rebaseline date must be refused (exit $status): $out"
printf '{"check_time": {"rebaseline": {".agents/nowhere.sh": "2020-01-01"}}}\n' > "$fxr/.agents/policy.json"
runner -j 1
[[ "$status" == 2 && "$out" == *"not in the check list"* ]] || fail "a rebaseline for a check not in the list must be refused (exit $status): $out"
policy 0.5
mkcheck spin 'python3 -c "
import time
while time.process_time() < 0.8: pass
raise SystemExit(1)"'
runner -j 1
[[ "$status" == 1 && "$out" == *"FAILED: .agents/spin.sh"* && "$out" != *"SLOW"* ]] || fail "a check that failed is not judged for time (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
# The gate through suite.sh from a linked worktree: the history is the main
# checkout's, and suite.sh's copy of the tree has none of its own.
mkcheck spin 'python3 -c "
import time
while time.process_time() < 0.8: pass"'
cp "$repo"/.agents/hooks/lib/*.py "$fxr/.agents/hooks/lib/"
cp "$repo/.agents/suite.sh" "$fxr/.agents/"
printf '{"owed": {"suite": "bash .agents/check-all.sh"}, "check_time": {"warn_ratio": 1.5, "fail_ratio": 2.5, "floor_cpu_s": 0.5, "baseline_runs": 10, "min_rows": 3}}\n' \
  > "$fxr/.agents/policy.json"
printf '.agents/.readout/\n__pycache__/\n' > "$fxr/.gitignore"
git -C "$fxr" init -q -b main && git -C "$fxr" add -A && git -C "$fxr" -c user.name=t -c user.email=t@t commit -qm base
git -C "$fxr" worktree add -q "$scratch/cpugate-wt"
history 0.30 0.30 0.30
status=0
out="$(cd "$scratch/cpugate-wt" && .agents/suite.sh 2>&1)" || status=$?
[[ "$status" != 0 && "$out" == *"SLOW: .agents/spin.sh"*"baseline of 0.3 CPU-s"* ]] \
  || fail "suite.sh run from a worktree must fail a check past 2.5x the main checkout's baseline (exit $status): $out"
grep -q $'^.agents/spin.sh\tslow' "$fxr"/.agents/.readout/suite-times/*.tsv || fail "suite.sh must keep its table in the main checkout's history"
[[ ! -e "$scratch/cpugate-wt/.agents/.readout/suite-times" ]] || fail "suite.sh run from a worktree must not write a history of its own"
empty="$(mktemp -d "$scratch/emptyhistory.XXXXXX")"
history 0.30 0.30 0.30
status=0
out="$(cd "$scratch/cpugate-wt" && COLLOID_CHECK_HISTORY="$empty" .agents/suite.sh --again 2>&1)" || status=$?
[[ "$status" != 0 && "$out" == *"SLOW: .agents/spin.sh"* ]] \
  || fail "an inherited COLLOID_CHECK_HISTORY must not give suite.sh an empty history (exit $status): $out"
[[ -z "$(ls -A "$empty")" ]] || fail "suite.sh must not keep its table in an inherited history folder"
rm -rf "$fxr/.agents/.readout"
runner -j 1
[[ "$out" == *"CPU-time gate: no timing tables in "* && "$status" == 0 ]] || fail "a missing history folder must say the gate had no history (exit $status): $out"
ok "the CPU-time gate fails a check past 2.5x its baseline over the floor, warns past +50%, and stays silent under the floor, with fewer than 3 baseline rows, when the check failed; a rebaselined check is judged against its new rows only"

# row 8: a check over its limit is stopped with its child
newfx limit
mkcheck slow "sleep 20 & echo \$! > '$scratch/limit-child'; wait"
mkcheck quick 'echo quick'
setlist .agents/slow.sh .agents/quick.sh
COLLOID_CHECK_LIMIT=2 runner -j 2
[[ "$status" == 1 && "$out" == *"timed out"* && "$out" == *"FAILED: .agents/slow.sh (timed out)"* ]] || fail "a check over its limit must be marked timed out and named (exit $status): $out"
[[ "$out" == *"passed"*".agents/quick.sh"* ]] || fail "the other check must finish: $out"
if running "$(cat "$scratch/limit-child")"; then fail "the timed out check's child still runs"; fi
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "a check over COLLOID_CHECK_LIMIT is stopped with its child, marked timed out and named, and the others finish"

# row 8a: fail-fast, which suite.sh sets, ends the run at the first failure
newfx failfast
# bad fails only once slow's child exists, so the stop always finds a child to end.
mkcheck bad "until [[ -s '$scratch/failfast-child' ]]; do sleep 0.05; done; echo broken; exit 3"
mkcheck slow "echo \"\${COLLOID_CHECK_FAIL_FAST-unset}\" > '$scratch/failfast-seen'
sleep 20 & echo \$! > '$scratch/failfast-child'; wait"
mkcheck later 'echo later'
setlist .agents/bad.sh .agents/slow.sh .agents/later.sh
rm -f "$scratch/failfast-child" "$scratch/failfast-seen"
started=$SECONDS
COLLOID_CHECK_FAIL_FAST=1 runner -j 2
(( SECONDS - started < 15 )) || fail "fail-fast must not wait for the 20 s check: $((SECONDS - started)) s"
[[ "$status" == 1 && "$(last_line "$out")" == "FAILED: .agents/bad.sh" ]] || fail "fail-fast must end with the first failure's FAILED line (exit $status): $out"
[[ "$out" == *"fail-fast: .agents/bad.sh failed; stopping 1 running check(s), 1 not started"* ]] || fail "fail-fast must say what it stopped: $out"
[[ "$out" != *"== .agents/later.sh"* ]] || fail "fail-fast must start no check after the failure: $out"
child_gone "$scratch/failfast-child" || fail "the stopped check's child still runs"
[[ "$(cat "$scratch/failfast-seen")" == unset ]] || fail "COLLOID_CHECK_FAIL_FAST must not reach a check: $(cat "$scratch/failfast-seen")"
[[ "$(awk -F'\t' '$1 == ".agents/later.sh" { print $2 }' "$(table_of "$out")")" == queued ]] || fail "a check never started stays queued in the table: $(cat "$(table_of "$out")")"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
# In the carrier a listed but missing script is a failure found before any check starts.
touch "$fxr/.agents/export-scaffold.py"
setlist .agents/gone.sh .agents/later.sh
COLLOID_CHECK_FAIL_FAST=1 runner -j 2
[[ "$status" == 1 && "$out" == *"fail-fast: .agents/gone.sh missing; stopping 0 running check(s), 1 not started"* && "$out" != *"== .agents/later.sh"* ]] || fail "a missing script must stop a fail-fast run before any check (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
rm "$fxr/.agents/export-scaffold.py"
setlist .agents/bad.sh .agents/slow.sh .agents/later.sh
mkcheck bad 'echo broken; exit 3'
mkcheck slow 'sleep 1'
runner -j 2
[[ "$status" == 1 && "$out" == *"passed"*".agents/later.sh"* && "$out" != *"fail-fast"* ]] || fail "without COLLOID_CHECK_FAIL_FAST every check runs after a failure (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
COLLOID_CHECK_FAIL_FAST=yes runner
[[ "$status" == 2 && "$out" == *"COLLOID_CHECK_FAIL_FAST must be 1 or 0"* && "$out" != *"== "* ]] || fail "a bad COLLOID_CHECK_FAIL_FAST must be refused before any check (exit $status): $out"
printf '#!/usr/bin/env bash\necho "suite fail-fast: ${COLLOID_CHECK_FAIL_FAST-unset}"\n' | probe_suite
out="$(suite)" || fail "the probing suite must pass: $out"
[[ "$out" == *"suite fail-fast: 1"* ]] || fail "suite.sh must start its suite with COLLOID_CHECK_FAIL_FAST=1: $out"
passing_suite
ok "COLLOID_CHECK_FAIL_FAST=1, which suite.sh sets, stops the running checks and their children at the first failure or missing script, starts no more, names it, and stays out of each check; unset, every check runs; a bad value is refused"

# row 9: the job count
newfx jobs
mkcheck quick 'true'
setlist .agents/quick.sh
jobs_of() { sed -n 's/^jobs: \([0-9]*\) .*/\1/p' <<<"$out"; }
for case in "4 8 8" "8 8 8" "9 8 7" "70 8 4"; do
  read -r load cpus want <<<"$case"
  COLLOID_CHECK_LOADAVG=$load COLLOID_CHECK_CPUS=$cpus runner
  [[ "$(jobs_of)" == "$want" ]] || fail "load $load on $cpus cpus must pick $want jobs: $out"
done
COLLOID_CHECK_LOADAVG=70 COLLOID_CHECK_CPUS=8 COLLOID_CHECK_JOBS=6 runner
[[ "$(jobs_of)" == 6 ]] || fail "COLLOID_CHECK_JOBS must override the rule: $out"
COLLOID_CHECK_LOADAVG=70 COLLOID_CHECK_CPUS=8 COLLOID_CHECK_JOBS=6 runner -j 2
[[ "$(jobs_of)" == 2 ]] || fail "-j must override COLLOID_CHECK_JOBS: $out"
refused() {  # <label> <setting>: a --jobs option or an environment assignment is refused, naming the label, before any check
  local label="$1" setting="$2"
  if [[ "$setting" == --jobs=* ]]; then
    runner "$setting"
  else
    export "$setting"; runner; unset "${setting%%=*}"
  fi
  [[ "$status" != 0 && "$out" == *"$label"* && "$out" != *"== "* && "$out" != *Traceback* ]] || fail "$setting must be refused naming $label, with no check run (exit $status): $out"
}
for bad in 0 -1 2.5 x; do
  refused -j "--jobs=$bad"
  refused COLLOID_CHECK_JOBS "COLLOID_CHECK_JOBS=$bad"
  refused COLLOID_CHECK_CPUS "COLLOID_CHECK_CPUS=$bad"
done
for bad in 0 -1 x; do
  refused COLLOID_CHECK_LOADAVG "COLLOID_CHECK_LOADAVG=$bad"
  refused COLLOID_CHECK_LIMIT "COLLOID_CHECK_LIMIT=$bad"
done
ok "the job rule picks 8, 8, 7 and 4 jobs at loads 4, 8, 9 and 70 on 8 cpus; COLLOID_CHECK_JOBS and -j override it in that order; bad counts, loads and limits are refused"

# row 10: serial checks, the schedule file, a name the list does not carry
newfx serial
mkcheck before 'sleep 0.6'
mkcheck alone 'sleep 0.4'
mkcheck after 'sleep 0.6'
setlist .agents/before.sh .agents/alone.sh .agents/after.sh
printf '{"serial": [".agents/alone.sh"]}\n' > "$fxr/.agents/check-schedule.json"
runner -j 3
[[ "$status" == 0 ]] || fail "the serial fixture run (exit $status): $out"
python3 - "$(table_of "$out")" <<'PY' || fail "the serial check overlapped another (see above)"
import csv, sys
rows = {r["check"]: r for r in csv.DictReader(open(sys.argv[1]), delimiter="\t")}
alone = rows[".agents/alone.sh"]
for name, row in rows.items():
    if name == ".agents/alone.sh":
        continue
    assert float(row["end_s"]) <= float(alone["start_s"]) + 0.001 or float(row["start_s"]) >= float(alone["end_s"]) - 0.001, (name, row, alone)
assert float(alone["start_s"]) >= max(float(rows[n]["end_s"]) for n in rows if n != ".agents/alone.sh") - 0.001, "the serial check runs after the rest"
PY
rm "$fxr/.agents/check-schedule.json"
runner -j 3
[[ "$status" == 0 && "$out" == *"no check-schedule.json: no check runs alone"* ]] || fail "an absent schedule must say so and run nothing alone (exit $status): $out"
printf '{"serial": ' > "$fxr/.agents/check-schedule.json"
runner -j 3
[[ "$status" != 0 && "$out" == *"check-schedule.json"* && "$out" != *"== "* ]] || fail "a schedule that does not parse must fail the run before any check (exit $status): $out"
printf '{"serial": [".agents/not-listed.sh"]}\n' > "$fxr/.agents/check-schedule.json"
runner -j 3
[[ "$status" == 0 && "$out" != *"not-listed"* ]] || fail "a name the list does not carry is ignored in a satellite (exit $status): $out"
touch "$fxr/.agents/export-scaffold.py"
runner -j 3
[[ "$status" != 0 && "$out" == *"not-listed.sh"* && "$out" != *"== "* ]] || fail "a name the list does not carry must fail the run in the carrier (exit $status): $out"
ok "a serial check runs alone and after the rest; an absent schedule is said so; a schedule that does not parse fails the run; an unlisted name fails the carrier and is ignored in a satellite"

# row 10b: COLLOID_CHECK_SINCE runs only the checks the schedule's depends map
# to a changed path, every unmapped check, and every check when the runner's
# own files changed or the base cannot be read
newfx select
mkdir -p "$fxr/src/a" "$fxr/src/b"
printf 'a\n' > "$fxr/src/a/x"; printf 'b\n' > "$fxr/src/b/y"
for name in a b always; do mkcheck "$name" "echo ran >> '$scratch/select-$name'"; done
setlist .agents/a.sh .agents/b.sh .agents/always.sh
printf '{"serial": [], "groups": {"bsrc": ["src/b/**"]}, "depends": {".agents/a.sh": ["src/a/**"], ".agents/b.sh": ["@bsrc"]}}\n' \
  > "$fxr/.agents/check-schedule.json"
printf '.agents/.readout/\n__pycache__/\n' > "$fxr/.gitignore"
git -C "$fxr" init -q -b main && git -C "$fxr" add -A && git -C "$fxr" -c user.name=t -c user.email=t@t commit -qm base
base="$(git -C "$fxr" rev-parse HEAD)"
ran() { local name list=""; for name in a b always; do [[ -e "$scratch/select-$name" ]] && list+="$name "; rm -f "$scratch/select-$name"; done; printf '%s' "${list% }"; }
printf 'a2\n' >> "$fxr/src/a/x"
COLLOID_CHECK_SINCE="$base" runner -j 3
[[ "$status" == 0 && "$(ran)" == "a always" && "$out" == *"selection: 2 of 3 checks for 1 changed path(s) since ${base:0:12}; 1 skipped"* ]] \
  || fail "a change under src/a must run a.sh and the unmapped check only (exit $status): $out"
printf 'new\n' > "$fxr/src/b/new"
COLLOID_CHECK_SINCE="$base" runner -j 3
[[ "$status" == 0 && "$(ran)" == "a b always" ]] || fail "an untracked file under src/b must select b.sh through its group: $out"
rm "$fxr/src/b/new"; git -C "$fxr" checkout -q -- src
printf '\n' >> "$fxr/.agents/check-schedule.json"
COLLOID_CHECK_SINCE="$base" runner -j 3
[[ "$status" == 0 && "$(ran)" == "a b always" ]] || fail "a change to check-schedule.json must run every check: $out"
git -C "$fxr" checkout -q -- .agents/check-schedule.json
COLLOID_CHECK_SINCE="$base" runner -j 3
[[ "$status" == 0 && "$(ran)" == "always" && "$out" == *"selection: 1 of 3 checks for 0 changed path(s)"* ]] || fail "no change must run only the unmapped check: $out"
runner -j 3
[[ "$status" == 0 && "$(ran)" == "a b always" && "$out" != *"selection:"* ]] || fail "with no COLLOID_CHECK_SINCE every check must run: $out"
COLLOID_CHECK_SINCE=0000000000000000000000000000000000000000 runner -j 3
[[ "$status" == 0 && "$(ran)" == "a b always" && "$out" == *"git cannot resolve COLLOID_CHECK_SINCE"* ]] || fail "an unreadable base must run every check and say so: $out"
printf '{"serial": [], "depends": {".agents/a.sh": ["src/a/**"], ".agents/b.sh": ["src/b/**"], ".agents/always.sh": ["src/c/**"]}}\n' > "$fxr/.agents/check-schedule.json"
git -C "$fxr" add -A && git -C "$fxr" -c user.name=t -c user.email=t@t commit -qm 'every check mapped'
COLLOID_CHECK_SINCE="$(git -C "$fxr" rev-parse HEAD)" runner -j 3
[[ "$status" == 0 && "$(ran)" == "a b always" && "$out" == *"selection: no check matches the 0 changed path(s)"*"every check runs"* ]] \
  || fail "a selection that picks no check must run every check: $out"
printf '{"serial": [], "depends": {".agents/a.sh": ["@nogroup"]}}\n' > "$fxr/.agents/check-schedule.json"
runner -j 3
[[ "$status" != 0 && "$out" == *"@nogroup"* && "$out" != *"== "* ]] || fail "a depends entry naming an undefined group must fail the run before any check (exit $status): $out"
ran >/dev/null
ok "COLLOID_CHECK_SINCE runs the checks whose depends match a changed or untracked path and every unmapped one, every check on a change to the schedule, with no base, an unreadable one or a selection of none; an undefined group is refused"

# row 16 (runner half): a listed script that is missing
newfx missing
mkcheck quick 'true'
setlist .agents/quick.sh .agents/gone.sh
runner -j 2
[[ "$status" == 0 && "$out" == *"== .agents/gone.sh (absent here, skipped)"* && "$(last_line "$out")" == "all checks passed" ]] || fail "a satellite must skip a missing script and name it (exit $status): $out"
touch "$fxr/.agents/export-scaffold.py"
runner -j 2
[[ "$status" == 1 && "$out" == *"== .agents/gone.sh (listed but missing)"* && "$(last_line "$out")" == "FAILED: .agents/gone.sh (listed but missing)" ]] || fail "the carrier must fail a missing script and name it (exit $status): $out"
ok "a missing script is skipped as absent in a satellite and failed as missing in the carrier"

# row 11: logs hold only their own check's lines
newfx logs
for name in alpha beta; do
  mkcheck "$name" "for i in \$(seq 200); do echo \"$name line \$i\"; done; exit 1"
done
setlist .agents/alpha.sh .agents/beta.sh
runner -j 2
kept="$(sed -n 's/^logs kept in //p' <<<"$out")"
[[ "$status" == 1 && -d "$kept" ]] || fail "two failing checks must keep their logs (exit $status): $out"
case "$kept" in "$fxr"/*) fail "the logs must be outside the tree being checked: $kept" ;; esac
[[ -z "$(find "$fxr" -name '*.log')" ]] || fail "a per-check log landed inside the tree: $(find "$fxr" -name '*.log')"
python3 - "$kept" "$out" <<'PY' || fail "a log or a printed tail held another check's lines (see above)"
import pathlib, sys
kept, out = pathlib.Path(sys.argv[1]), sys.argv[2]
logs = {p.read_text().split()[0]: p.read_text().splitlines() for p in sorted(kept.glob("*.log"))}
assert set(logs) == {"alpha", "beta"}, logs.keys()
for name, lines in logs.items():
    assert len(lines) == 200 and all(l.startswith(name + " line ") for l in lines), name
blocks = out.split("   --- last 30 lines of ")[1:]
assert len(blocks) == 2, len(blocks)
for block in blocks:
    name = block.split(".sh:")[0].split("/")[-1]
    tail = [l for l in block.splitlines()[1:] if l.startswith("   | ")]
    assert len(tail) == 30 and all(l.startswith("   | " + name + " line ") for l in tail), (name, tail[:3])
PY
rm -rf "$kept"
ok "each check's log and printed tail hold only its own 200 lines, and no log lands in the tree"

# row 12: each check's own home, outside and inside suite.sh
newfx homes
for name in one two; do
  mkcheck "$name" "{ printf '%s\n' \"\$HOME\" \"\$CLAUDE_CONFIG_DIR\" \"\$CODEX_HOME\"; env | grep -c '^COLLOID_CHECK_' || true; } > '$scratch/home-$name'; sleep 0.3"
done
setlist .agents/one.sh .agents/two.sh
homes_hold() {  # <starter's HOME> <what ran>
  python3 - "$scratch/home-one" "$scratch/home-two" "$1" <<'PY' || fail "$2: the checks' homes (see above)"
import os, sys
one, two = (open(p).read().split("\n") for p in sys.argv[1:3])
starter = sys.argv[3]
for lines in (one, two):
    home, claude, codex, control = lines[:4]
    assert home != starter and claude != starter + "/.claude" and claude.startswith(home), lines
    assert codex.startswith(home) and control == "0", lines
    assert not os.path.exists(home), ("the folder outlived the run", home)
assert one[0] != two[0] and one[1] != two[1], (one, two)
PY
}
rm -f "$scratch"/home-one "$scratch"/home-two
COLLOID_CHECK_JOBS=2 COLLOID_CHECK_LIMIT=100 COLLOID_CHECK_LOADAVG=1 COLLOID_CHECK_CPUS=8 COLLOID_CHECK_TABLE="$scratch/homes.tsv" runner
[[ "$status" == 0 ]] || fail "the homes fixture outside suite.sh (exit $status): $out"
homes_hold "$HOME" "outside suite.sh"
cp "$fxr/.agents/run-checks.py" "$fxr/.agents/check-env.sh" "$fxr/.agents/check-all.sh" "$fxr/.agents/one.sh" "$fxr/.agents/two.sh" "$fx/.agents/"
runner_libs "$fx"
probe_suite <<SH
#!/usr/bin/env bash
export COLLOID_CHECK_JOBS=2 COLLOID_CHECK_LIMIT=100 COLLOID_CHECK_LOADAVG=1 COLLOID_CHECK_CPUS=8
printf '%s\n' "\$HOME" > "$scratch/home-starter"
python3 .agents/run-checks.py .agents/check-all.sh
SH
rm -f "$scratch"/home-one "$scratch"/home-two
out="$(suite)" || fail "the homes fixture inside suite.sh: $out"
homes_hold "$(cat "$scratch/home-starter")" "inside suite.sh"
rm -f "$fx/.agents/run-checks.py" "$fx/.agents/check-all.sh" "$fx/.agents/one.sh" "$fx/.agents/two.sh"
passing_suite
ok "each check gets its own HOME, CLAUDE_CONFIG_DIR and CODEX_HOME, never the starter's, removed after the run, with none of the runner's control variables, outside suite.sh and inside it"

# row 13: a check that traps TERM and exits at once is reaped
newfx trap
# One child dies of the TERM, one ignores it and needs the KILL that follows.
mkcheck prompt "trap 'exit 0' TERM; sleep 20 & echo \$! > '$scratch/trap-child'; (trap '' TERM; sleep 20) & echo \$! > '$scratch/trap-ignorer'; wait"
setlist .agents/prompt.sh
COLLOID_CHECK_LIMIT=1 runner
[[ "$status" == 1 && "$out" == *"timed out"* && "$out" != *Traceback* && "$out" != *Error* ]] || fail "stopping a check that exits at once on TERM must finish with no error (exit $status): $out"
for child in trap-child trap-ignorer; do
  if running "$(cat "$scratch/$child")"; then fail "the stopped check's $child still runs"; fi
done
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "a check that traps TERM and exits at once is reaped, and the stop finishes with no error"

# row 7, under suite.sh: a passing and a failing run each keep their table in
# the checkout (the interrupted run's is row 4's).
newfx kept
mkcheck quick 'true'
setlist .agents/quick.sh
cp "$fxr/.agents/run-checks.py" "$fxr/.agents/check-all.sh" "$fxr/.agents/quick.sh" "$fx/.agents/"
runner_libs "$fx"
probe_suite <<'SH'
#!/usr/bin/env bash
.agents/check-all.sh -j 2
SH
tables() { find "$fx/.agents/.readout/suite-times" -name '*.tsv' 2>/dev/null | wc -l | tr -d ' '; }
rm -rf "$fx/.agents/.readout/suite-times"
out="$(suite)" || fail "suite.sh running the runner on a passing check: $out"
[[ "$(tables)" == 1 && "$out" == *"all checks passed"* ]] || fail "a passing run must keep one table in the checkout: $(tables) in $out"
printf '#!/usr/bin/env bash\nexit 1\n' > "$fx/.agents/quick.sh"
status=0; out="$(suite)" || status=$?
[[ "$status" == 1 && "$(tables)" == 2 && "$out" == *"FAILED: .agents/quick.sh"* ]] || fail "a failing run must keep its table too, tables $(tables), exit $status: $out"
rm -f "$fx/.agents/run-checks.py" "$fx/.agents/check-all.sh" "$fx/.agents/quick.sh"
passing_suite
ok "a passing and a failing run under suite.sh each keep their table in .agents/.readout/suite-times"

# A failing check's tail holds a character the output's encoding lacks: printing
# it must not end the runner while another check holds a child.
newfx ascii
mkcheck bad "printf 'caf\\303\\251\\n'; exit 1"
mkcheck hold "sleep 5 & echo \$! > '$scratch/ascii-child'; wait"
rm -f "$scratch/ascii-child"
setlist .agents/bad.sh .agents/hold.sh
PYTHONIOENCODING=ascii runner -j 2
[[ "$status" == 1 && "$out" == *'caf\xe9'* && "$out" != *Traceback* && "$(last_line "$out")" == "FAILED: .agents/bad.sh" ]] || fail "a non-ASCII tail on an ASCII output must print escaped and end the run normally (exit $status): $out"
[[ -s "$scratch/ascii-child" ]] || fail "the held check never started"
child_gone "$scratch/ascii-child" || fail "a check's child outlived the run"
[[ -s "$(table_of "$out")" ]] || fail "the table must exist: $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "a failing tail with a character the output's encoding lacks prints escaped, and the run ends normally with its table"

# Whatever exception escapes the run, no check outlives it and the table is
# written. A copy of the runner raises in finish() for the check named boom.
newfx boom
python3 -I - "$fxr/.agents/run-checks.py" <<'PY'
import sys
path = sys.argv[1]
source = open(path).read()
anchor = "    def finish(self, check: Check, outcome: str) -> None:\n"
assert anchor in source
open(path, "w").write(source.replace(anchor, anchor + '        if "boom" in check.line:\n            raise RuntimeError("probe")\n', 1))
PY
mkcheck boom "for _ in \$(seq 100); do [ -s '$scratch/boom-child' ] && break; sleep 0.1; done; exit 1"
mkcheck hold "sleep 19 & echo \$! > '$scratch/boom-child'; wait"
rm -f "$scratch/boom-child"
setlist .agents/hold.sh .agents/boom.sh
COLLOID_CHECK_TABLE="$scratch/boom.tsv" runner -j 2
[[ "$status" != 0 && "$out" == *"RuntimeError: probe"* ]] || fail "the exception must reach the caller (exit $status): $out"
[[ -s "$scratch/boom-child" ]] || fail "the held check never started"
child_gone "$scratch/boom-child" || fail "an exception left a check's child running"
grep -q $'^.agents/hold.sh\tstopped' "$scratch/boom.tsv" || fail "the table must be written with the stopped check: $(cat "$scratch/boom.tsv")"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "an exception that escapes the run stops every check and writes the table before it reaches the caller"

# A check that exited unpolled when the exception came keeps its real outcome.
# A copy of the runner sleeps 0.5 s at the top of poll() so both checks have
# exited, then raises in finish() after boom's first line; bad is still running.
newfx abort
python3 -I - "$fxr/.agents/run-checks.py" <<'PY'
import sys
path = sys.argv[1]
source = open(path).read()
anchor = "        say(f\"   {outcome} {check.end - check.start:.1f}s {check.line}\")\n"
poll = "    def poll(self, limits: bool = True) -> None:\n"
assert anchor in source and poll in source
source = source.replace(anchor, anchor + '        if "boom" in check.line:\n            raise RuntimeError("probe")\n', 1)
open(path, "w").write(source.replace(poll, poll + "        time.sleep(0.5)\n", 1))
PY
mkcheck boom 'exit 1'
mkcheck bad 'exit 1'
setlist .agents/boom.sh .agents/bad.sh
COLLOID_CHECK_TABLE="$scratch/abort.tsv" runner -j 2
[[ "$status" != 0 && "$out" == *"RuntimeError: probe"* ]] || fail "the exception must reach the caller (exit $status): $out"
grep -q $'^.agents/bad.sh\tfailed' "$scratch/abort.tsv" || fail "a check that exited before the abort must be recorded failed: $(cat "$scratch/abort.tsv")"
[[ "$out" == *"FAILED: .agents/bad.sh"* && "$out" == *"logs kept in "* ]] || fail "the abort must print the FAILED line and the kept logs: $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "an exception after a check exited unpolled records that check's real outcome, prints its FAILED line and keeps its logs"

# A runner whose parent is init, leading its group: a late member that is also
# an orphan of init is killed, since descent from init would otherwise spare it.
newfx initparent
mkcheck hold "$holdbody"
setlist .agents/hold.sh
rm -f "$scratch/runner-pid" "$scratch/sig-child" "$scratch/orphan"
set -m; bash -c 'cd "$1" || exit 1; set -m; .agents/check-all.sh -j 2 > "$2" 2>&1 &' _ "$fxr" "$scratch/init.log"; set +m
orphan=""
appeared "$scratch/sig-child" && appeared "$scratch/orphan" || fail "the runner never started: $(cat "$scratch/init.log")"
sig_child="$(cat "$scratch/sig-child")"; orphan="$(cat "$scratch/orphan")"; init_runner="$(cat "$scratch/runner-pid")"
[[ "$(ps -o ppid= -p "$init_runner" | tr -d ' ')" == 1 && "$(ps -o pgid= -p "$init_runner" | tr -d ' ')" == "$init_runner" ]] || { kill -KILL -- "-$init_runner" "$orphan" 2>/dev/null || true; fail "the runner must lead its group and have init as its parent"; }
kill -INT "$init_runner" || { kill -KILL -- "-$init_runner" "$orphan" 2>/dev/null || true; fail "the runner had already exited before the INT: $(cat "$scratch/init.log")"; }
ended "$init_runner" 100 || { kill -KILL -- "-$init_runner" "$orphan" 2>/dev/null || true; fail "an INT must end the runner: $(cat "$scratch/init.log")"; }
for _ in $(seq 40); do running "$orphan" || break; sleep 0.1; done
if running "$orphan"; then kill -KILL "$orphan" "$sig_child" 2>/dev/null || true; fail "a runner whose parent is init must kill a late orphan, not spare it"; fi
kill -KILL "$sig_child" 2>/dev/null || true
ok "a runner whose parent is init, leading its group, kills a late orphan instead of sparing it by descent"

# A table that cannot be written is one line on stderr, then the FAILED lines and the real exit.
newfx notable
mkcheck bad 'exit 1'
setlist .agents/bad.sh
COLLOID_CHECK_TABLE=/dev/null/table.tsv runner -j 1
[[ "$status" == 1 && "$out" == *"cannot write the table /dev/null/table.tsv"* && "$out" != *Traceback* && "$(last_line "$out")" == "FAILED: .agents/bad.sh" ]] || fail "an unwritable table must be one stderr line, then the FAILED lines and exit 1 (exit $status): $out"
rm -rf "$(sed -n 's/^logs kept in //p' <<<"$out")"
ok "a table that cannot be written is one line on stderr, then the FAILED lines and the real exit status"

# An output that is non-blocking with a slow reader is not a closed output: a
# write that finds the pipe full waits for the reader and goes on. The reader
# sleeps 4 s, longer than hold runs, while big's tail alone fills the pipe.
newfx slowreader
mkcheck big "for _ in 1 2 3; do head -c 30000 /dev/zero | tr '\\0' x; echo; done; exit 1"
mkcheck hold 'sleep 3; echo done-ok'
setlist .agents/big.sh .agents/hold.sh
python3 -I - "$fxr" "$scratch/slow.tsv" <<'PY' || fail "a slow reader of a non-blocking output must not stop the run (see above)"
import fcntl, os, subprocess, sys, time
fxr, table = sys.argv[1:3]
read_end, write_end = os.pipe()
fcntl.fcntl(write_end, fcntl.F_SETFL, fcntl.fcntl(write_end, fcntl.F_GETFL) | os.O_NONBLOCK)
env = dict(os.environ, COLLOID_CHECK_TABLE=table)
runner = subprocess.Popen([".agents/check-all.sh", "-j", "2"], cwd=fxr, env=env, stdin=subprocess.DEVNULL,
                          stdout=write_end, stderr=subprocess.DEVNULL)
os.close(write_end)
time.sleep(4)
chunks = []
while chunk := os.read(read_end, 65536):
    chunks.append(chunk)
status = runner.wait(timeout=60)
text = b"".join(chunks).decode()
assert status == 1, f"the run must end normally with a failed check, not {status}"
assert "FAILED: .agents/big.sh" in text and "FAILED: .agents/hold.sh" not in text, text[-500:]
rows = dict(line.split("\t")[:2] for line in open(table).read().splitlines()[1:])
assert rows == {".agents/big.sh": "failed", ".agents/hold.sh": "passed"}, rows
PY
ok "a non-blocking output with a reader that sleeps 4 s does not stop the run: the failing check fails, the slow one passes"

# A check that exits 129 or more after the output closes is still failed. A
# copy of the runner waits at the top of watch_output() until the check has
# written its marker on the way out, then a moment more, so the reader closes
# and the check exits before the closed output is seen. A fixed sleep lost
# this race under heavy load, when starting the check alone took over 1 s.
newfx exit130
python3 -I - "$fxr/.agents/run-checks.py" "$scratch/exit130.marker" <<'PY'
import sys
path, marker = sys.argv[1], sys.argv[2]
source = open(path).read()
anchor = "def watch_output() -> None:\n"
assert anchor in source
wait = (
    f"    _deadline = time.monotonic() + 60\n"
    f"    while not os.path.exists({marker!r}) and time.monotonic() < _deadline:\n"
    f"        time.sleep(0.05)\n"
    f"    time.sleep(0.3)\n"
)
open(path, "w").write(source.replace(anchor, anchor + wait, 1))
PY
rm -f "$scratch/exit130.marker"
mkcheck bad "trap 'touch \"$scratch/exit130.marker\"' EXIT; exit 130"
setlist .agents/bad.sh
cat > "$scratch/exit130.sh" <<SH2
#!/usr/bin/env bash
cd "$fxr"
COLLOID_CHECK_TABLE="$scratch/exit130.tsv" .agents/check-all.sh -j 2 | { head -n 2 > /dev/null; sleep 0.3; }
echo "\${PIPESTATUS[0]}" > "$scratch/runner-status"
SH2
rm -f "$scratch/runner-status" "$scratch/exit130.tsv"
bash "$scratch/exit130.sh" >"$scratch/exit130.log" 2>&1 & recorder=$!
ended "$recorder" 200 || { kill -KILL "$recorder" 2>/dev/null || true; fail "a closed output must end the runner: $(cat "$scratch/exit130.log")"; }
[[ "$(cat "$scratch/runner-status")" == 141 ]] || fail "the runner must die of SIGPIPE (141), not $(cat "$scratch/runner-status"): $(cat "$scratch/exit130.log")"
grep -q $'^.agents/bad.sh\tfailed' "$scratch/exit130.tsv" || fail "a check that exited 130 after the output closed must stay failed: $(cat "$scratch/exit130.tsv")"
ok "a check that exits 130 after the output closed stays failed in the table"

# A failure pruning old tables, after the table was written, is its own stderr
# line; the table is still reported. A broken link in the folder makes it fail.
newfx prune
mkcheck fine 'exit 0'
setlist .agents/fine.sh
mkdir -p "$fxr/.agents/.readout/suite-times"
ln -s "$scratch/no-such-table" "$fxr/.agents/.readout/suite-times/broken.tsv"
status=0
out="$(cd "$fxr" && env -u COLLOID_CHECK_TABLE python3 .agents/run-checks.py .agents/check-all.sh -j 1 2>&1)" || status=$?
table="$(table_of "$out")"
[[ "$status" == 0 && -s "$table" && "$out" == *"old tables were not pruned"* && "$out" != *"cannot write the table"* && "$out" != *Traceback* ]] || fail "a pruning failure must be its own line with the table reported and exit 0 (exit $status): $out"
ok "a failure pruning old tables leaves the table: line, prints its own stderr line and keeps the exit status"
finished=1
