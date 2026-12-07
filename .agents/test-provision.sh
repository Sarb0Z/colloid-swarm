#!/usr/bin/env bash
# Firing tests for provision.sh: install-once-per-lockfile-hash, scripts off by
# default, one install per checkout at a time, and a failure that never leaves
# a stale memo behind.
set -euo pipefail
# A caller such as `git rebase -x` exports these; the git calls below must
# reach only their own temporary repositories.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prov="$repo/.agents/provision.sh"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
# Canonicalize once: provision.sh resolves its target with `pwd -P`, and a
# comparison against a path built from an un-resolved mktemp root (e.g. macOS's
# /var -> /private/var) would otherwise flag a match as a stray file.
scratch="$(cd "$scratch" && pwd -P)"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# --- a fake npm on PATH, controllable through files in $scratch -------------
mkdir -p "$scratch/bin"
cat > "$scratch/bin/npm" <<'FAKE'
#!/usr/bin/env bash
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
printf '%s\n' "$*" >> "$dir/npm.log"
pwd >> "$dir/npm.pwd.log"
: > "$dir/npm.ran"
[[ -f "$dir/npm.sleep" ]] && sleep "$(cat "$dir/npm.sleep")"
[[ -f "$dir/npm.fail.$(basename "$PWD")" ]] && exit 1
rc=0
[[ -f "$dir/npm.rc" ]] && rc="$(cat "$dir/npm.rc")"
exit "$rc"
FAKE
chmod +x "$scratch/bin/npm"
export PATH="$scratch/bin:$PATH"

# --- the checkout lock, from outside provision.sh ----------------------------
# hold_lock <lock> <marker> <secs>: a background holder of the lock that creates
# <marker> once it holds it; the caller reads its PID from $!.
hold_lock() {
  python3 -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(int(sys.argv[3]))' "$1" "$2" "$3" &
}
wait_held() { for _ in $(seq 100); do [[ -f "$1" ]] && return 0; sleep 0.1; done; fail "the holder never took the lock"; }
lock_free() { python3 -c 'import fcntl, sys; fcntl.flock(open(sys.argv[1], "a"), fcntl.LOCK_EX | fcntl.LOCK_NB)' "$1" 2>/dev/null; }

# --- the main fixture repo ---------------------------------------------------
dir="$scratch/fixture"
mkdir -p "$dir"
git -C "$dir" init -q
git -C "$dir" config user.email t@t
git -C "$dir" config user.name t
printf '{"name":"x","lockfileVersion":3}\n' > "$dir/package-lock.json"
git -C "$dir" add -A
git -C "$dir" commit -q -m first

gitdir() { git -C "$1" rev-parse --path-format=absolute --git-dir; }
memo="$(gitdir "$dir")/colloid-provisioned"

# 1. first run, from inside the fixture dir
out="$(cd "$dir" && "$prov" .)"
[[ "$out" == provision:\ installed\ npm:* ]] || fail "first run stdout: $out"
[[ "$(wc -l < "$scratch/npm.log" | tr -d ' ')" == 1 ]] || fail "npm.log line count after first run: $(cat "$scratch/npm.log")"
[[ "$(cat "$scratch/npm.log")" == "ci --ignore-scripts" ]] || fail "first argv: $(cat "$scratch/npm.log")"
[[ -f "$memo" ]] || fail "memo missing after first install"
first_hash="$(cat "$memo")"
[[ "$first_hash" =~ ^[0-9a-f]{64}$ ]] || fail "memo is not 64 hex chars: $first_hash"
ok "a first run installs with scripts off and writes a 64-hex memo"

# 2. second run: unchanged lockfile, no reinstall
out="$(cd "$dir" && "$prov" .)"
[[ "$out" == provision:\ current\ * ]] || fail "second run stdout: $out"
[[ "$(wc -l < "$scratch/npm.log" | tr -d ' ')" == 1 ]] || fail "npm.log grew on an unchanged lockfile"
ok "an unchanged lockfile reinstalls nothing"

# 3. edited lockfile reinstalls
printf '{"name":"x","lockfileVersion":3,"v":3}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit3
out="$(cd "$dir" && "$prov" .)"
[[ "$out" == *installed* ]] || fail "third run stdout: $out"
[[ "$(wc -l < "$scratch/npm.log" | tr -d ' ')" == 2 ]] || fail "npm.log after edited lockfile: $(cat "$scratch/npm.log")"
[[ "$(cat "$memo")" != "$first_hash" ]] || fail "memo did not change after editing the lockfile"
ok "an edited lockfile changes the hash and reinstalls"

# 4. PROVISION_ALLOW_SCRIPTS=1 drops --ignore-scripts
printf '{"name":"x","lockfileVersion":3,"v":4}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit4
out="$(cd "$dir" && PROVISION_ALLOW_SCRIPTS=1 "$prov" .)"
[[ "$out" == *installed* ]] || fail "allow-scripts run stdout: $out"
last_argv="$(tail -n1 "$scratch/npm.log")"
[[ "$last_argv" == "ci" ]] || fail "allow-scripts argv: $last_argv"
ok "PROVISION_ALLOW_SCRIPTS=1 runs the install without --ignore-scripts"

# 5. a failing install leaves no memo and names the failure as environmental
printf '1' > "$scratch/npm.rc"
printf '{"name":"x","lockfileVersion":3,"v":5}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit5
set +e
err="$(cd "$dir" && "$prov" . 2>&1 >/dev/null)"
rc=$?
set -e
[[ $rc -eq 1 ]] || fail "failing install exit code: $rc"
[[ ! -f "$memo" ]] || fail "memo survived a failed install"
[[ "$err" == *"provision: npm failed (exit 1)"* ]] || fail "failure line missing: $err"
[[ "$err" == *"This is an environment failure, not a code failure. Do not edit source to satisfy it."* ]] \
  || fail "environment-failure sentence missing: $err"
printf '0' > "$scratch/npm.rc"
ok "a failing install leaves no memo and names itself an environment failure"

# 6. no lockfile: unlocked manifests are named, and nothing is nothing
dir2="$scratch/unlocked"
mkdir -p "$dir2"
git -C "$dir2" init -q
git -C "$dir2" config user.email t@t
git -C "$dir2" config user.name t
printf '{"name":"x"}\n' > "$dir2/package.json"
git -C "$dir2" add -A && git -C "$dir2" commit -q -m first
out="$(cd "$dir2" && "$prov" .)"
[[ $? -eq 0 ]] || true
[[ "$out" == *"skipped unlocked manifests: package.json"* ]] || fail "unlocked-manifest message: $out"
ok "an unlocked manifest is named and skipped"

dir3="$scratch/empty"
mkdir -p "$dir3"
git -C "$dir3" init -q
git -C "$dir3" config user.email t@t
git -C "$dir3" config user.name t
git -C "$dir3" commit -q -m first --allow-empty
out="$("$prov" "$dir3")"
[[ "$out" == *"nothing to install"* ]] || fail "empty-repo message: $out"
ok "a repo with nothing to install says so"

# 7. caller cwd never decides where the memo lands
before="$(cat "$memo" 2>/dev/null || true)"
out="$(cd "$scratch" && "$prov" "$dir")"
rc=$?
[[ $rc -eq 0 ]] || fail "caller-cwd run failed: $out"
[[ -f "$memo" ]] || fail "memo missing after a run from a different cwd"
stray="$(find "$scratch" -name colloid-provisioned | grep -v -F "$memo" || true)"
[[ -z "$stray" ]] || fail "a colloid-provisioned file landed outside the fixture's git dir: $stray"
ok "the memo lands in the target's git dir regardless of the caller's cwd"

# 8. a linked worktree gets its own memo, in its own git dir
git -C "$dir" worktree add "$scratch/wt" -b wt -q
wt="$scratch/wt"
wt_gitdir="$(gitdir "$wt")"
case "$wt_gitdir" in
  "$dir"/.git/worktrees/*) ;;
  *) fail "worktree git dir not under fixture/.git/worktrees: $wt_gitdir" ;;
esac
fixture_memo_before="$(cat "$memo")"
out="$("$prov" "$wt")"
[[ "$out" == *installed* || "$out" == *current* ]] || fail "worktree run stdout: $out"
wt_memo="$wt_gitdir/colloid-provisioned"
[[ -f "$wt_memo" ]] || fail "worktree memo missing at $wt_memo"
[[ "$(cat "$memo")" == "$fixture_memo_before" ]] || fail "the fixture's own memo changed from a worktree run"
ok "a linked worktree provisions into its own git dir, leaving the main checkout's memo alone"

# 9. concurrent runs against the same checkout install at most once
: > "$scratch/npm.log"
printf '2' > "$scratch/npm.sleep"
printf '{"name":"x","lockfileVersion":3,"v":9}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit9
( cd "$dir" && "$prov" . >"$scratch/out1" 2>&1; echo $? >"$scratch/rc1" ) &
( cd "$dir" && "$prov" . >"$scratch/out2" 2>&1; echo $? >"$scratch/rc2" ) &
wait
rm -f "$scratch/npm.sleep"
[[ "$(cat "$scratch/rc1")" == 0 && "$(cat "$scratch/rc2")" == 0 ]] \
  || fail "concurrent runs did not both exit 0: $(cat "$scratch/rc1") $(cat "$scratch/rc2")"
[[ "$(wc -l < "$scratch/npm.log" | tr -d ' ')" == 1 ]] || fail "concurrent runs produced more than one install: $(cat "$scratch/npm.log")"
out1="$(cat "$scratch/out1")"; out2="$(cat "$scratch/out2")"
[[ "$out1" == *current* || "$out2" == *current* ]] || fail "neither concurrent run reported current: $out1 / $out2"
ok "two concurrent runs against one checkout install exactly once"

# 10. a deadline kills a stuck install and leaves nothing behind
printf '30' > "$scratch/npm.sleep"
printf '{"name":"x","lockfileVersion":3,"v":10}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit10
start=$(date +%s)
set +e
err="$(cd "$dir" && PROVISION_DEADLINE=3 "$prov" . 2>&1 >/dev/null)"
rc=$?
set -e
elapsed=$(( $(date +%s) - start ))
rm -f "$scratch/npm.sleep"
[[ $rc -eq 1 ]] || fail "deadline run exit code: $rc"
# The stand-in sleeps 30 s, so a missing deadline ends at 30 s; the bound is 15 s
# for a run that takes about 4 s, 11 s of slack for a loaded machine.
[[ $elapsed -le 15 ]] || fail "deadline run took ${elapsed}s, expected ~4s"
[[ "$err" == *"did not finish within 3s"* ]] || fail "deadline message missing: $err"
[[ ! -f "$memo" ]] || fail "memo survived a deadline kill"
# The stand-in npm's `sleep 30` outlives the kill; the lock must not live in it.
lock="$(gitdir "$dir")/colloid-provision.flock"
lock_free "$lock" || fail "the lock is still held after a deadline kill"
ok "a stuck install is killed at its deadline and leaves no memo or lock"

# 10b. a provision.sh killed mid-install leaves the lock free at once, though the
# install it started runs on; a live holder's lock is honoured
printf '30' > "$scratch/npm.sleep"; rm -f "$scratch/npm.ran"
printf '{"name":"x","lockfileVersion":3,"v":11}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit11
(cd "$dir" && exec "$prov" . >/dev/null 2>&1) & victim=$!
for _ in $(seq 100); do [[ -f "$scratch/npm.ran" ]] && break; sleep 0.1; done
[[ -f "$scratch/npm.ran" ]] || fail "the install to be interrupted never started"
kill -9 "$victim"; wait "$victim" 2>/dev/null || true
# The killed script's `sleep 1` may hold the descriptor for up to a second; the
# install it started sleeps 30 s, so 3 s tells the two apart.
for _ in $(seq 30); do lock_free "$lock" && break; sleep 0.1; done
lock_free "$lock" || fail "the lock is still held 3 s after its holder was killed mid-install"
pkill -f "$scratch/bin/npm" 2>/dev/null || true; rm -f "$scratch/npm.sleep"
hold_lock "$lock" "$scratch/held10b" 30; holder=$!
wait_held "$scratch/held10b"
printf '{"name":"x","lockfileVersion":3,"v":12}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit12
set +e
err="$(cd "$dir" && PROVISION_DEADLINE=3 "$prov" . 2>&1 >/dev/null)"; rc=$?
set -e
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null || true
[[ $rc -eq 1 && "$err" == *"another install has held"* ]] || fail "a live holder's lock was not honoured: rc=$rc $err"
ok "a holder killed mid-install leaves no lock; a live holder's lock is honoured"

# 10c. with PROVISION_DEADLINE unset the wait for a live holder's lock is 540 s.
# A stand-in `date +%s` returns a frozen clock plus an offset file, so the row
# moves the clock to 539 s (still waiting), then to 540 s (gives up, naming 540s)
# without waiting for it.
mkdir -p "$scratch/frozen"
printf '0' > "$scratch/frozen/offset"
cat > "$scratch/frozen/date" <<EOF
#!/usr/bin/env bash
[[ "\$*" == "+%s" ]] || exec /bin/date "\$@"
# The offset is read before the call is logged: the row moves the clock once it
# sees the log, which must not reach a call still reading its start time.
offset="\$(cat "$scratch/frozen/offset")"
echo called >>"$scratch/frozen/calls"
printf '%s\n' "\$(( $(date +%s) + offset ))"
EOF
chmod +x "$scratch/frozen/date"
hold_lock "$lock" "$scratch/held10c" 120; sleeper=$!
wait_held "$scratch/held10c"
printf '{"name":"x","lockfileVersion":3,"v":13}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit13
rm -f "$scratch/prov10c.rc"
( cd "$dir" && unset PROVISION_DEADLINE && PATH="$scratch/frozen:$PATH" "$prov" . >/dev/null 2>"$scratch/prov10c.err" && echo 0 >"$scratch/prov10c.rc" || echo $? >"$scratch/prov10c.rc" ) &
runner=$!
# The run reads its start time at offset 0 before the clock moves.
for _ in $(seq 300); do [[ -s "$scratch/frozen/calls" ]] && break; sleep 0.1; done
[[ -s "$scratch/frozen/calls" ]] || fail "the run never read the clock"
printf '539' > "$scratch/frozen/offset"
for _ in $(seq 40); do [[ -s "$scratch/prov10c.rc" ]] && break; sleep 0.1; done
still_waiting=1; [[ -s "$scratch/prov10c.rc" ]] && still_waiting=0
printf '540' > "$scratch/frozen/offset"
for _ in $(seq 600); do [[ -s "$scratch/prov10c.rc" ]] && break; sleep 0.1; done
kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null || true
wait "$runner" 2>/dev/null || true
[[ "$still_waiting" == 1 ]] || fail "the default deadline gave up before 540 s: $(cat "$scratch/prov10c.err")"
[[ "$(cat "$scratch/prov10c.rc" 2>/dev/null)" == 1 && "$(cat "$scratch/prov10c.err")" == *"held $lock for 540s; giving up"* ]] \
  || fail "the default deadline did not give up at 540 s: rc=$(cat "$scratch/prov10c.rc" 2>/dev/null) $(cat "$scratch/prov10c.err")"
ok "with PROVISION_DEADLINE unset a live holder's lock is waited on for 540 s"

# 10d. a lock file that cannot be opened stops the run at once, by name, instead
# of reading as another install's lock until the deadline
mv "$lock" "$lock.moved"; mkdir "$lock"
printf '{"name":"x","lockfileVersion":3,"v":14}\n' > "$dir/package-lock.json"
git -C "$dir" commit -aqm edit14
start=$(date +%s)
set +e
err="$(cd "$dir" && PROVISION_DEADLINE=20 "$prov" . 2>&1 >/dev/null)"; rc=$?
set -e
elapsed=$(( $(date +%s) - start ))
rmdir "$lock"; mv "$lock.moved" "$lock"
[[ $rc -eq 1 && "$err" == *"cannot open the lock file $lock"* ]] || fail "an unopenable lock file: rc=$rc $err"
[[ $elapsed -le 10 ]] || fail "an unopenable lock file was waited on for ${elapsed}s"
ok "a lock file that cannot be opened stops the run at once, by name"

# 11. a manager missing from PATH fails by name (prefer a manager absent from
# both this machine's real PATH root and the restricted PATH below)
manager=cargo; lockname=Cargo.lock
if [[ -x /usr/bin/cargo || -x /bin/cargo ]]; then
  manager=go; lockname=go.sum
  echo "note: real cargo found on the restricted PATH; using go/go.sum instead" >&2
fi
mgr_dir="$scratch/missing-manager"
mkdir -p "$mgr_dir"
git -C "$mgr_dir" init -q
git -C "$mgr_dir" config user.email t@t
git -C "$mgr_dir" config user.name t
printf 'lock\n' > "$mgr_dir/$lockname"
git -C "$mgr_dir" add -A && git -C "$mgr_dir" commit -q -m first
set +e
err="$(PATH="$scratch/bin:/usr/bin:/bin" "$prov" "$mgr_dir" 2>&1 >/dev/null)"
rc=$?
set -e
[[ $rc -eq 1 ]] || fail "missing-manager exit code: $rc"
[[ "$err" == *"$manager is not installed on this machine"* ]] || fail "missing-manager message: $err"
ok "a manager absent from PATH fails by name ($manager)"

# 12. a real manager, end to end
if command -v uv >/dev/null 2>&1; then
  uv_dir="$scratch/uv-real"
  mkdir -p "$uv_dir"
  git -C "$uv_dir" init -q
  git -C "$uv_dir" config user.email t@t
  git -C "$uv_dir" config user.name t
  cat > "$uv_dir/pyproject.toml" <<'PY'
[project]
name = "p"
version = "0"
requires-python = ">=3.9"
PY
  ( cd "$uv_dir" && uv lock ) >/dev/null 2>&1 || fail "uv lock failed to produce a fixture lockfile"
  git -C "$uv_dir" add -A && git -C "$uv_dir" commit -q -m first
  out="$("$prov" "$uv_dir")"
  [[ "$out" == *"installed uv:"* ]] || fail "real uv run stdout: $out"
  [[ -d "$uv_dir/.venv" ]] || fail "uv sync did not create .venv"
  ok "a real uv lockfile installs end to end"
else
  echo "SKIP: uv not on PATH"
fi

# --- a pinned requirements.txt is a lockfile; a loose one is a manifest -----
pip_dir="$scratch/pip-pinned"
mkdir -p "$pip_dir/svc"
git -C "$pip_dir" init -q
git -C "$pip_dir" config user.email t@t
git -C "$pip_dir" config user.name t
printf '%s\n' '# nothing to fetch: the venv itself is the proof' '-r constraints.txt' > "$pip_dir/svc/requirements.txt"
: > "$pip_dir/svc/constraints.txt"
printf '%s\n' '-r requirements.txt' > "$pip_dir/svc/requirements-dev.txt"
git -C "$pip_dir" add -A && git -C "$pip_dir" commit -q -m first
out="$("$prov" "$pip_dir")"
[[ "$out" == *"installed pip:svc"* ]] || fail "pinned requirements stdout: $out"
[[ -x "$pip_dir/svc/.venv/bin/pip" ]] || fail "pip provisioning created no .venv"
ok "a pinned requirements.txt builds a .venv and installs into it"
before="$("$prov" --hash "$pip_dir")"
printf 'pytest==9.1.1\n' >> "$pip_dir/svc/requirements-dev.txt"
[[ "$("$prov" --hash "$pip_dir")" != "$before" ]] || fail "requirements-dev.txt edit did not move the hash"
ok "the sibling requirements-dev.txt is part of the hash"

loose_dir="$scratch/pip-loose"
mkdir -p "$loose_dir"
git -C "$loose_dir" init -q
git -C "$loose_dir" config user.email t@t
git -C "$loose_dir" config user.name t
printf 'fastapi>=0.100\n' > "$loose_dir/requirements.txt"
git -C "$loose_dir" add -A && git -C "$loose_dir" commit -q -m first
out="$("$prov" "$loose_dir")"
[[ "$out" == *"skipped unlocked manifests: requirements.txt"* ]] || fail "loose requirements stdout: $out"
[[ ! -d "$loose_dir/.venv" ]] || fail "a loose requirements.txt built a venv"
ok "an unpinned requirements.txt is named and skipped"

pyver_dir="$scratch/pip-pyver"
mkdir -p "$pyver_dir"
git -C "$pyver_dir" init -q
git -C "$pyver_dir" config user.email t@t
git -C "$pyver_dir" config user.name t
: > "$pyver_dir/requirements.txt"
printf '2.4\n' > "$pyver_dir/.python-version"
git -C "$pyver_dir" add -A && git -C "$pyver_dir" commit -q -m first
if "$prov" "$pyver_dir" >/dev/null 2>"$scratch/pyver.err"; then fail "a missing interpreter was not an environment failure"; fi
grep -q "python2.4 is not on PATH" "$scratch/pyver.err" || fail "missing-interpreter stderr: $(cat "$scratch/pyver.err")"
grep -q "environment failure" "$scratch/pyver.err" || fail "missing-interpreter stderr lacks the sentence"
ok "a .python-version the machine cannot satisfy fails by name, not by falling back"

# An include is followed: a file that is nothing but `-r` of a loose file is
# a manifest, and so is a pinned file beside a loose requirements-dev.txt.
inc_dir="$scratch/pip-include"
mkdir -p "$inc_dir"
git -C "$inc_dir" init -q
git -C "$inc_dir" config user.email t@t
git -C "$inc_dir" config user.name t
printf '%s\n' '-r base.txt' > "$inc_dir/requirements.txt"
printf 'fastapi>=0.100\n' > "$inc_dir/base.txt"
git -C "$inc_dir" add -A && git -C "$inc_dir" commit -q -m first
out="$("$prov" "$inc_dir")"
[[ "$out" == *"skipped unlocked manifests: requirements.txt"* ]] || fail "loose include stdout: $out"
ok "a requirements.txt whose include is unpinned is a manifest"
printf 'fastapi==0.115.6\n' > "$inc_dir/base.txt"
printf 'pytest\n' > "$inc_dir/requirements-dev.txt"
git -C "$inc_dir" add -A && git -C "$inc_dir" commit -q -m second
out="$("$prov" "$inc_dir")"
[[ "$out" == *"skipped unlocked manifests: requirements.txt"* ]] || fail "loose dev sibling stdout: $out"
ok "a loose requirements-dev.txt beside a pinned requirements.txt is a manifest"

# A venv built by hand with the wrong interpreter is rebuilt with the right one.
if command -v python3.12 >/dev/null 2>&1 && [[ "$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')" != "3.12" ]]; then
  rb_dir="$scratch/pip-rebuild"
  mkdir -p "$rb_dir"
  git -C "$rb_dir" init -q
  git -C "$rb_dir" config user.email t@t
  git -C "$rb_dir" config user.name t
  : > "$rb_dir/requirements.txt"
  printf '3.12\n' > "$rb_dir/.python-version"
  git -C "$rb_dir" add -A && git -C "$rb_dir" commit -q -m first
  python3 -m venv "$rb_dir/.venv" >/dev/null 2>&1
  out="$("$prov" "$rb_dir")"
  [[ "$out" == *"rebuilding"* ]] || fail "wrong-interpreter venv was not rebuilt: $out"
  [[ "$("$rb_dir/.venv/bin/python" -c 'import sys; print("%d.%d" % sys.version_info[:2])')" == "3.12" ]] || fail "rebuilt venv is not 3.12"
  ok "a hand-built venv on the wrong interpreter is rebuilt from .python-version"
else
  echo "SKIP: needs python3.12 on PATH and a different default python3"
fi


# 13. a lockfile that matches another checkout's links its node_modules
# instead of installing; a changed lockfile drops the link and installs
share_main="$scratch/share-main"; mkdir -p "$share_main/node_modules/left-pad"
git -C "$share_main" init -q 2>/dev/null || { git init -q "$share_main"; }
printf '{"name":"s","lockfileVersion":3}\n' > "$share_main/package-lock.json"
share_lane="$scratch/share-lane"; git init -q "$share_lane"; git -C "$share_lane" config user.email t@t; git -C "$share_lane" config user.name t
cp "$share_main/package-lock.json" "$share_lane/"; git -C "$share_lane" add -A; git -C "$share_lane" commit -qm lock
rm -f "$scratch/npm.ran"
out="$(cd "$share_lane" && PROVISION_SHARE_FROM="$share_main" "$prov" .)" || fail "shared provision failed: $out"
[[ "$out" == *"(shared from"* ]] || fail "share not reported: $out"
[[ -d "$share_lane/node_modules" && ! -L "$share_lane/node_modules" && -L "$share_lane/node_modules/left-pad" && -d "$share_lane/node_modules/left-pad" && -f "$share_lane/node_modules/.colloid-shared" ]] || fail "node_modules is not a directory of links to the shared tree"
[[ -z "$(git -C "$share_lane" ls-files --others --exclude-standard | grep node_modules)" ]] || { printf 'node_modules/\n' > "$share_lane/.gitignore"; [[ -z "$(git -C "$share_lane" ls-files --others --exclude-standard | grep node_modules)" ]] || fail "a node_modules/ ignore rule did not cover the shared directory"; }
[[ ! -e "$scratch/npm.ran" ]] || fail "npm ran despite a matching shared tree"
[[ -f "$(gitdir "$share_lane")/colloid-provisioned" ]] || fail "shared provision wrote no memo"
ok "a matching lockfile links the shared node_modules and installs nothing"
printf '{"name":"s","lockfileVersion":3,"changed":1}\n' > "$share_lane/package-lock.json"
rm -f "$scratch/npm.ran"
out="$(cd "$share_lane" && PROVISION_SHARE_FROM="$share_main" "$prov" .)" || fail "unshared provision failed: $out"
[[ -e "$scratch/npm.ran" && ! -f "$share_lane/node_modules/.colloid-shared" ]] || fail "changed lockfile kept the shared directory or skipped the install"
[[ -d "$share_main/node_modules/left-pad" ]] || fail "the shared tree was disturbed"
ok "a changed lockfile drops the link before installing and leaves the shared tree alone"
out="$(cd "$share_lane" && PROVISION_SHARE_FROM="$share_lane" "$prov" . 2>&1 || true)"
[[ "$out" != *"(shared from"* ]] || fail "a checkout shared from itself"
ok "a checkout never shares from itself"

# 13b. --unshare removes the marked node_modules (and the memo) and nothing else
printf '{"name":"s","lockfileVersion":3}\n' > "$share_lane/package-lock.json"
(cd "$share_lane" && PROVISION_SHARE_FROM="$share_main" "$prov" . >/dev/null) || fail "re-share for unshare failed"
[[ -f "$share_lane/node_modules/.colloid-shared" ]] || fail "the row needs a shared tree to unshare"
mkdir -p "$share_lane/own/node_modules/pkg"
out="$("$prov" --unshare "$share_lane")" || fail "unshare failed: $out"
[[ ! -e "$share_lane/node_modules" ]] || fail "--unshare left the shared node_modules"
[[ -d "$share_lane/own/node_modules/pkg" ]] || fail "--unshare removed a node_modules it did not share"
[[ -d "$share_main/node_modules/left-pad" ]] || fail "--unshare disturbed the shared tree"
[[ ! -e "$(gitdir "$share_lane")/colloid-provisioned" ]] || fail "--unshare kept the memo of an install that is gone"
rm -f "$scratch/npm.ran"
(cd "$share_lane" && "$prov" . >/dev/null) || fail "provision after --unshare failed"
[[ -e "$scratch/npm.ran" ]] || fail "the provision after --unshare did not install"
rm -rf "$share_lane/own"
ok "--unshare removes only linked node_modules and the memo, so the next provision installs"


# 14. a source that declares workspaces is never shared; another ecosystem's
# lockfile in the same directory leaves the link alone
printf '{"name":"s","workspaces":["packages/*"]}\n' > "$share_main/package.json"
printf '{"name":"s","lockfileVersion":3,"ws":1}\n' > "$share_main/package-lock.json"; cp "$share_main/package-lock.json" "$share_lane/"; git -C "$share_lane" commit -qam ws
rm -f "$scratch/npm.ran"
out="$(cd "$share_lane" && PROVISION_SHARE_FROM="$share_main" "$prov" .)" || fail "workspace provision failed: $out"
[[ "$out" != *"(shared from"* && -e "$scratch/npm.ran" && ! -f "$share_lane/node_modules/.colloid-shared" ]] || fail "a workspace source was shared: $out"
ok "a source that declares workspaces is installed, never linked"
rm -f "$share_main/package.json"; printf '{"name":"s","lockfileVersion":3,"mixed":1}\n' > "$share_main/package-lock.json"; cp "$share_main/package-lock.json" "$share_lane/"
cat > "$scratch/bin/bundle" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$scratch/bin/bundle"
printf 'GEM\n' > "$share_lane/Gemfile.lock"; git -C "$share_lane" add -A; git -C "$share_lane" commit -qm mixed
out="$(cd "$share_lane" && PROVISION_SHARE_FROM="$share_main" "$prov" .)" || fail "mixed provision failed: $out"
[[ "$out" == *"(shared from"* && "$out" == *"bundle:"* && -f "$share_lane/node_modules/.colloid-shared" ]] || fail "a Gemfile.lock beside the lockfile removed the shared directory: $out"
ok "a non-JS lockfile in the same directory leaves the shared link in place"

# 15. a .nvmrc the active node does not satisfy fails by name, before any install
nvm_fix="$scratch/nvmrc"; git init -q "$nvm_fix"; git -C "$nvm_fix" config user.email t@t; git -C "$nvm_fix" config user.name t
printf '{"name":"n","lockfileVersion":3}\n' > "$nvm_fix/package-lock.json"
git -C "$nvm_fix" add -A; git -C "$nvm_fix" commit -qm lock
mkdir -p "$scratch/nodebin"
printf '#!/usr/bin/env bash\necho v22.11.0\n' > "$scratch/nodebin/node"; chmod +x "$scratch/nodebin/node"
rm -f "$scratch/npm.ran"
for pin in v22 22 22.11.0; do
  printf '%s\n' "$pin" > "$nvm_fix/.nvmrc"
  PATH="$scratch/nodebin:$PATH" "$prov" "$nvm_fix" >/dev/null 2>&1 || fail ".nvmrc '$pin' must accept node v22.11.0"
  rm -f "$(gitdir "$nvm_fix")/colloid-provisioned"
done
printf 'lts/*\n' > "$nvm_fix/.nvmrc"
out="$(PATH="$scratch/nodebin:$PATH" "$prov" "$nvm_fix" 2>&1)" || fail ".nvmrc lts/* must skip the check: $out"
[[ "$out" == *"not a version"* ]] || fail "the skipped .nvmrc check is not noted: $out"
rm -f "$(gitdir "$nvm_fix")/colloid-provisioned" "$scratch/npm.ran"
printf 'v24\n' > "$nvm_fix/.nvmrc"
set +e; err="$(PATH="$scratch/nodebin:$PATH" "$prov" "$nvm_fix" 2>&1 >/dev/null)"; rc=$?; set -e
[[ $rc -eq 1 && "$err" == *".nvmrc"* && "$err" == *"v24"* && "$err" == *"v22.11.0"* ]] || fail "a node major mismatch must fail naming .nvmrc and both versions (rc=$rc): $err"
[[ "$err" == *"environment failure"* ]] || fail "the mismatch lacks the environment-failure sentence: $err"
[[ ! -e "$scratch/npm.ran" ]] || fail "npm ran under the wrong node"
ok ".nvmrc is matched by major; lts/* is skipped with a note; a mismatch fails before installing"

# 16. a rerun after a partial failure skips the lockfiles that already installed
part="$scratch/partial"; mkdir -p "$part/a" "$part/b"; git init -q "$part"; git -C "$part" config user.email t@t; git -C "$part" config user.name t
printf '{"name":"a","lockfileVersion":3}\n' > "$part/a/package-lock.json"
printf '{"name":"b","lockfileVersion":3}\n' > "$part/b/package-lock.json"
git -C "$part" add -A; git -C "$part" commit -qm locks
: > "$scratch/npm.pwd.log"; : > "$scratch/npm.fail.b"
set +e; "$prov" "$part" >/dev/null 2>&1; rc=$?; set -e
[[ $rc -eq 1 ]] || fail "the failing second lockfile must fail the run (rc=$rc)"
[[ ! -f "$(gitdir "$part")/colloid-provisioned" ]] || fail "aggregate memo written after a partial failure"
rm -f "$scratch/npm.fail.b"; : > "$scratch/npm.pwd.log"
out="$("$prov" "$part")" || fail "rerun failed: $out"
[[ "$(grep -c '/a$' "$scratch/npm.pwd.log")" == 0 && "$(grep -c '/b$' "$scratch/npm.pwd.log")" == 1 ]] \
  || fail "the rerun must install only b: $(cat "$scratch/npm.pwd.log")"
[[ "$out" == *"npm:a (already installed)"* && "$out" == *"npm:b"* ]] || fail "the skipped lockfile is not reported: $out"
[[ -f "$(gitdir "$part")/colloid-provisioned" ]] || fail "aggregate memo missing after the rerun succeeded"
ok "a rerun skips the lockfile that installed and runs only the one that failed"

# 17. the lockfile walk prunes dependency and VCS folders: a lockfile inside
# one is ignored, a sibling beside it is still found
pr="$scratch/prune"; mkdir -p "$pr/keep"; git init -q "$pr"; git -C "$pr" config user.email t@t; git -C "$pr" config user.name t
printf '{"name":"keep","lockfileVersion":3}\n' > "$pr/keep/package-lock.json"
for pruned in node_modules .git vendor .venv target; do
  mkdir -p "$pr/keep/$pruned/inner"
  printf '{"name":"%s","lockfileVersion":3}\n' "$pruned" > "$pr/keep/$pruned/inner/package-lock.json"
done
# Nested worktrees carry their own installs, so the main tree never walks them.
for nest in .agents/worktrees/r/l .claude/worktrees/w; do
  mkdir -p "$pr/$nest"
  printf '{"name":"nest","lockfileVersion":3}\n' > "$pr/$nest/package-lock.json"
done
: > "$scratch/npm.pwd.log"
"$prov" "$pr" >/dev/null || fail "prune fixture failed to provision"
[[ "$(wc -l < "$scratch/npm.pwd.log" | tr -d ' ')" == 1 && "$(cat "$scratch/npm.pwd.log")" == "$pr/keep" ]] \
  || fail "only keep/ may install; a pruned folder's lockfile was walked: $(cat "$scratch/npm.pwd.log")"
ok "a lockfile inside node_modules, .git, vendor, .venv, target or a nested worktree is ignored and the one beside them installs"

# 18. only folders inside the checkout are pruned: a checkout whose own path
# sits under a vendor/ parent still finds its nested lockfile
vp="$scratch/vendor/target/co"; mkdir -p "$vp/keep"; git init -q "$vp"; git -C "$vp" config user.email t@t; git -C "$vp" config user.name t
printf '{"name":"keep","lockfileVersion":3}\n' > "$vp/keep/package-lock.json"
: > "$scratch/npm.pwd.log"
"$prov" "$vp" >/dev/null || fail "checkout under vendor/ failed to provision"
[[ "$(cat "$scratch/npm.pwd.log")" == "$vp/keep" ]] \
  || fail "a checkout under vendor/ must install its nested lockfile: $(cat "$scratch/npm.pwd.log")"
ok "a checkout whose parent folders are named vendor or target still installs its nested lockfile"

# 19. a folder find cannot enter fails provisioning by name: skipping it would
# drop a lockfile unseen
if [[ "$(id -u)" != 0 ]]; then
  un="$scratch/unreadable"; mkdir -p "$un/locked"; git init -q "$un"
  printf '{"name":"locked","lockfileVersion":3}\n' > "$un/locked/package-lock.json"
  chmod 000 "$un/locked"
  : > "$scratch/npm.pwd.log"
  set +e; out="$("$prov" "$un" 2>&1)"; rc=$?; set -e
  chmod 755 "$un/locked"
  [[ $rc -eq 1 ]] || fail "an unreadable folder must fail provisioning (rc=$rc): $out"
  [[ "$out" == *"cannot search $un/locked"* ]] || fail "the failure must name the folder: $out"
  [[ ! -s "$scratch/npm.pwd.log" ]] || fail "an install ran despite the failed search"
  ok "an unreadable folder fails provisioning and is named"
else
  ok "skipped: the unreadable-folder row cannot run as root"
fi

printf '\nall provision tests passed\n'
