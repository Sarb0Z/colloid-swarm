#!/usr/bin/env bash
# Bring one checkout's dependencies to the state its lockfiles describe.
#
#   .agents/provision.sh <dir>          install, or confirm current
#   .agents/provision.sh --hash <dir>   print the lockfile hash and stop
#   .agents/provision.sh --unshare <dir>
#                                       remove every node_modules linked from
#                                       another checkout, and the memo, so the
#                                       next run installs
#
# A linked worktree is a fresh checkout with no node_modules, .venv, or
# vendor tree, so a writer isolated in one cannot run its tests until
# something installs. This is that something, and it is the only thing
# in the scaffold that installs: the SubagentStart hook calls it for a
# subagent that starts inside a worktree, and workloop.py calls it for
# each lane and for the integration tree.
#
# THE RULES, each chosen because a harness that ships them was read:
#   * Install only from a lockfile, and only in its frozen form. An
#     unlocked manifest is named and skipped; the environment must be
#     what the branch declares, never what a resolver picks today. A
#     requirements.txt counts as a lockfile only when every requirement
#     is `==`-pinned; it installs into the directory's own .venv, built
#     with the interpreter `.python-version` names.
#   * Hash the lockfiles and remember the hash inside the checkout's own
#     git dir. Same hash next time → nothing runs. A branch that only
#     changes source pays nothing; one that changes a lockfile reinstalls.
#   * A JS lockfile's `.nvmrc` must match the active node's major version;
#     a mismatch fails by name before any install, and an alias such as
#     `lts/*` is skipped with a note.
#   * Lifecycle scripts stay off unless PROVISION_ALLOW_SCRIPTS=1. This
#     script runs from a hook and from the controller, neither of which
#     passes a PreToolUse guard, so an install here executes whatever a
#     lockfile names with no prompt. Native modules that need a build
#     step are the tradeoff, and the config key that flips it says so.
#   * A failed or expired install leaves no memo, so the next caller
#     tries again rather than trusting a half-built tree, and the block
#     it prints says what kind of failure this is. Agents read a red test
#     as a code defect; a missing module is not one.
#   * Each lockfile that installs is remembered under the aggregate hash
#     until every install has succeeded, so a rerun after a deadline or a
#     failure resumes at the lockfile that did not finish.
#   * One install per checkout at a time. Two isolated subagents starting
#     in the same worktree would otherwise race inside node_modules.
#
# Environment:
#   PROVISION_ALLOW_SCRIPTS=1   run package lifecycle scripts
#   PROVISION_DEADLINE=<secs>   kill an install past this (default 540,
#                               under the host's 600 s hook budget, so the
#                               failure is ours to report, not the host's
#                               to discard)
#   PROVISION_SHARE_FROM=<dir>  a checkout whose node_modules may be linked
#                               instead of installed when its lockfile
#                               matches this one's byte for byte
#
# Exit 0 with a `provision:` line on success or when nothing was needed;
# exit 1 with the reason on stderr otherwise. Bash 3.2 (stock macOS) and
# python3, which takes the checkout lock.

set -uo pipefail

FAILURE_SENTENCE='This is an environment failure, not a code failure. Do not edit source to satisfy it.'

usage() { echo "usage: provision.sh [--hash|--unshare] <dir>" >&2; exit 1; }
hash_only=0
unshare_only=0
if [[ "${1:-}" == "--hash" ]]; then hash_only=1; shift; fi
if [[ "${1:-}" == "--unshare" ]]; then unshare_only=1; shift; fi
[[ $# -eq 1 ]] || usage
[[ -d "$1" ]] || { echo "provision: not a directory: $1" >&2; exit 1; }
dir="$(cd "$1" && pwd -P)"

deadline="${PROVISION_DEADLINE:-540}"
allow_scripts="${PROVISION_ALLOW_SCRIPTS:-0}"
export CI=1

# Resolve the memo location inside the target, never the caller's cwd:
# `rev-parse --git-dir` prints a path relative to -C, so a caller elsewhere
# would otherwise land every checkout's memo in its own repository.
gitdir="$(git -C "$dir" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || {
  echo "provision: not a git checkout: $dir" >&2; exit 1; }
case "$gitdir" in
  /*) ;;
  *) echo "provision: git dir did not resolve to an absolute path: $gitdir" >&2; exit 1 ;;
esac
memo="$gitdir/colloid-provisioned"
lockfile="$gitdir/colloid-provision.flock"

# The marker is this script's own, so removing what it marks is its job: a
# command that installs into the tree (a rebuild) would otherwise write
# through the links into the checkout the tree was shared from. The memo goes
# with them, since it vouches for an install that is no longer there.
if [[ $unshare_only -eq 1 ]]; then
  removed=0
  while IFS= read -r nm; do
    [[ -f "$nm/.colloid-shared" ]] || continue
    rm -rf "$nm"
    removed=$((removed + 1))
  done < <(find "$dir" -name node_modules -type d -prune 2>/dev/null)
  rm -rf "$memo" "$memo.parts"
  echo "provision: unshared $removed node_modules in $dir"
  exit 0
fi

sha256_stdin() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64; else sha256sum | cut -c1-64; fi
}

# --- discover lockfiles -----------------------------------------------------
# One line per lockfile: "<manager>\t<path>". Per ecosystem, a lockfile at
# the root wins and nested ones are ignored (a workspace root installs its
# packages); with no root lockfile, every nested one runs.
js_root=""
for name in pnpm-lock.yaml bun.lock bun.lockb yarn.lock package-lock.json; do
  [[ -f "$dir/$name" ]] && { js_root="$name"; break; }
done

is_js() { case "$1" in npm|pnpm|bun|yarn) return 0 ;; *) return 1 ;; esac; }

manager_for() {
  case "$1" in
    pnpm-lock.yaml) echo pnpm ;;
    bun.lock|bun.lockb) echo bun ;;
    yarn.lock) echo yarn ;;
    package-lock.json) echo npm ;;
    uv.lock) echo uv ;;
    poetry.lock) echo poetry ;;
    requirements.txt) echo pip ;;
    Gemfile.lock) echo bundle ;;
    Cargo.lock) echo cargo ;;
    go.sum) echo go ;;
  esac
}

# A requirements.txt is a lockfile only when every requirement in it is
# pinned with `==`; `-r`, `-c` and other option lines are allowed. Anything
# looser is a manifest, and installing it would resolve to whatever the index
# holds today — the drift a frozen install exists to prevent. Direct pins are
# not a transitive closure; debt: provision-pip-no-closure.
pinned_requirements() {  # <file>
  local line target
  [[ -f "$1" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"; line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" ]] && continue
    case "$line" in
      -r\ *|-c\ *|--requirement\ *|--constraint\ *)
        # An include carries requirements too; the file is pinned only if
        # every file it pulls in is.
        target="${line#* }"; target="${target#"${target%%[![:space:]]*}"}"
        [[ "$target" == /* ]] || target="$(dirname "$1")/$target"
        pinned_requirements "$target" || return 1 ;;
      -*) ;;
      *) [[ "$line" == *"=="* ]] || return 1 ;;
    esac
  done <"$1"
}

# The interpreter that builds a .venv: `.python-version` (walked up from the
# requirements file to the checkout root) names one when the runtime matters —
# a wheel pinned for 3.12 may not exist for the machine's default python — and
# a version it names but the machine lacks is an environment failure, not a
# reason to fall back to the wrong one silently.
python_for() {  # <dir> -> interpreter path on stdout, or exit 1 with a reason on stderr
  local probe="$1" want minor
  while :; do
    if [[ -f "$probe/.python-version" ]]; then
      want="$(head -n1 "$probe/.python-version" | tr -d '[:space:]')"
      minor="${want%.*}"; [[ "$minor" == *.* ]] || minor="$want"
      if command -v "python$minor" >/dev/null 2>&1; then command -v "python$minor"; return 0; fi
      echo "provision: .python-version asks for $want and python$minor is not on PATH" >&2
      return 1
    fi
    [[ "$probe" == "$dir" || "$probe" == "/" ]] && break
    probe="$(dirname "$probe")"
  done
  command -v python3
}

# Dependency and VCS folders are pruned, not filtered afterwards: descending
# into a populated node_modules costs seconds on every lane, and this runs
# again after each install to hash the lockfiles. A folder find cannot enter
# fails provisioning by name: skipping it would drop its lockfile unseen.
# Callers run it as `found="$(nested …)" || exit 1`; an exit inside the
# substitution would end only the substitution.
nested() {  # <file name>
  local err rc
  err="$(mktemp "${TMPDIR:-/tmp}/provision-find.XXXXXX")"
  # Nested worktrees (workloop lanes, EnterWorktree sessions) carry their own
  # installs; walking into them would provision every lane from the main tree.
  # LC_ALL=C: under a UTF-8 locale GNU find quotes a path as ‘…’, which the
  # error rewrite below would leave in place; BSD find prints it unquoted.
  LC_ALL=C find "$dir" -mindepth 1 -type d \( -name node_modules -o -name .git -o -name vendor -o -name .venv -o -name target \
    -o -path "$dir/.agents/worktrees" -o -path "$dir/.claude/worktrees" \) -prune \
    -o -type f -name "$1" -print 2>"$err" | LC_ALL=C sort
  rc="${PIPESTATUS[0]}"
  if (( rc != 0 )); then
    if [[ -s "$err" ]]; then
      sed -E "s/^find: '?(.*[^'])'?: ([^:]+)\$/provision: cannot search \\1: \\2/" "$err" >&2
    else
      echo "provision: cannot search $dir (find exit $rc)" >&2
    fi
    rm -f "$err"
    return 1
  fi
  rm -f "$err"
}

lockfiles=""
add() { lockfiles="${lockfiles}${lockfiles:+
}$1	$2"; }

# Add every nested lockfile called <name>, or exit when the search fails.
add_nested() {  # <name> <manager>
  local found path
  found="$(nested "$1")" || exit 1
  while IFS= read -r path; do
    [[ -n "$path" ]] && add "$2" "$path"
  done <<<"$found"
  return 0
}

if [[ -n "$js_root" ]]; then
  add "$(manager_for "$js_root")" "$dir/$js_root"
else
  for name in pnpm-lock.yaml bun.lock bun.lockb yarn.lock package-lock.json; do
    add_nested "$name" "$(manager_for "$name")"
  done
fi
for name in uv.lock poetry.lock Gemfile.lock Cargo.lock go.sum; do
  if [[ -f "$dir/$name" ]]; then
    add "$(manager_for "$name")" "$dir/$name"
  else
    add_nested "$name" "$(manager_for "$name")"
  fi
done
# A pinned requirements.txt counts, unless uv or poetry already owns that
# directory's environment.
add_requirements() {  # <path>
  local here; here="$(dirname "$1")"
  [[ -f "$here/uv.lock" || -f "$here/poetry.lock" ]] && return 0
  # The dev sibling is installed with it, so it must be pinned too.
  if pinned_requirements "$1" && { [[ ! -f "$here/requirements-dev.txt" ]] || pinned_requirements "$here/requirements-dev.txt"; }; then
    add pip "$1"
  fi
  return 0
}
if [[ -f "$dir/requirements.txt" ]]; then
  add_requirements "$dir/requirements.txt"
else
  found="$(nested requirements.txt)" || exit 1
  while IFS= read -r path; do
    [[ -n "$path" ]] && add_requirements "$path"
  done <<<"$found"
fi

if [[ -z "$lockfiles" ]]; then
  if (( hash_only )); then echo none; exit 0; fi
  unlocked=""
  for name in package.json pyproject.toml requirements.txt Gemfile Cargo.toml go.mod; do
    [[ -f "$dir/$name" ]] && unlocked="${unlocked}${unlocked:+, }$name"
  done
  if [[ -n "$unlocked" ]]; then
    echo "provision: no lockfile in $dir; skipped unlocked manifests: $unlocked"
  else
    echo "provision: nothing to install in $dir"
  fi
  exit 0
fi

# --- hash and memo ----------------------------------------------------------
# A requirements-dev.txt beside a pinned requirements.txt is installed with
# it, so it is part of what the hash must notice.
dev_requirements() {  # <requirements.txt path> -> sibling dev file, if any
  local dev; dev="$(dirname "$1")/requirements-dev.txt"
  [[ -f "$dev" ]] && printf '%s\n' "$dev"
  return 0
}

hash_lockfiles() {
  local paths manager path
  paths=""
  while IFS=$'\t' read -r manager path; do
    [[ -n "$manager" ]] || continue
    paths="${paths}${paths:+
}$path"
    if [[ "$manager" == pip ]]; then
      local dev; dev="$(dev_requirements "$path")"
      [[ -n "$dev" ]] && paths="${paths}
$dev"
    fi
  done <<<"$lockfiles"
  printf '%s\n' "$paths" | tr '\n' '\0' | xargs -0 cat | sha256_stdin
}
hash="$(hash_lockfiles)"
if (( hash_only )); then echo "$hash"; exit 0; fi

# --- the Node pin ------------------------------------------------------------
# A lane whose branch bumps `.nvmrc` must not install under the main checkout's
# runtime. A major-version match is enough; aliases such as `lts/*` name no
# version and are skipped with a note.
check_node_pin() {  # <js lockfile dir>
  local probe="$1" pin want have
  while :; do
    if [[ -f "$probe/.nvmrc" ]]; then
      pin="$(head -n1 "$probe/.nvmrc" | tr -d '[:space:]')"
      want="${pin#v}"; want="${want%%.*}"
      if [[ ! "$want" =~ ^[0-9]+$ ]]; then
        echo "provision: $probe/.nvmrc says '$pin', not a version; node check skipped" >&2
        return 0
      fi
      have="$(node --version 2>/dev/null)" || have=""
      if [[ -z "$have" || "${have#v}" != "$want" && "${have#v}" != "$want".* ]]; then
        echo "provision: $probe/.nvmrc asks for node $pin and the active node is ${have:-missing}" >&2
        echo "$FAILURE_SENTENCE" >&2
        return 1
      fi
      return 0
    fi
    [[ "$probe" == "$dir" || "$probe" == "/" ]] && break
    probe="$(dirname "$probe")"
  done
}
while IFS=$'\t' read -r manager path; do
  is_js "$manager" || continue
  check_node_pin "$(dirname "$path")" || exit 1
done <<<"$lockfiles"

current() { [[ -f "$memo" ]] && [[ "$(cat "$memo")" == "$hash" ]]; }
if current; then
  echo "provision: current $hash"
  exit 0
fi

# --- one install at a time per checkout -------------------------------------
# flock(2) on fd 9, taken through Python's fcntl because stock macOS ships no
# flock(1). The lock belongs to the open file, which this shell keeps open, so
# it outlives the Python call and ends when this script exits or is killed: no
# lock is ever left behind, so none is taken over. The file is never deleted;
# deleting it would let a waiter lock a file no one else opens.
started=$(date +%s)
exec 9>>"$lockfile" || { echo "provision: cannot open the lock file $lockfile" >&2; exit 1; }
# Exit 75 means another process holds the lock; any other failure (no python3,
# an unusable descriptor) is not contention and stops the run at once.
try_lock() {
  python3 -c 'import fcntl, sys
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(75)'
}
while :; do
  try_lock && break
  rc=$?
  if (( rc != 75 )); then
    echo "provision: cannot take the lock on $lockfile (exit $rc)" >&2
    exit 1
  fi
  if (( $(date +%s) - started >= deadline )); then
    echo "provision: another install has held $lockfile for ${deadline}s; giving up" >&2
    exit 1
  fi
  sleep 1
done
trap 'exit 130' INT TERM HUP
if current; then
  echo "provision: current $hash"
  exit 0
fi
rm -f "$memo"

# Per-lockfile memo, kept under the aggregate hash: a repository whose installs
# together outrun the deadline resumes at the lockfile that failed instead of
# starting over. A different aggregate hash discards the old parts.
parts="$memo.parts"
for old_parts in "$parts"/*; do
  [[ -d "$old_parts" && "$old_parts" != "$parts/$hash" ]] && rm -rf "$old_parts"
done
mkdir -p "$parts/$hash"
part_key() {  # <manager> <cwd>
  printf '%s %s' "$1" "$2" | sha256_stdin
}

# --- run each install under the deadline ------------------------------------
run_with_deadline() {
  # $1 = working dir, $2 = log path, rest = command. Returns the command's
  # exit code, or 124 when the deadline killed it.
  local cwd="$1" log="$2"; shift 2
  # The install does not inherit the lock: a daemon it leaves running must not
  # hold the checkout's lock after this script ends.
  ( exec 9>&-; cd "$cwd" && exec "$@" ) >"$log" 2>&1 &
  local pid=$!
  local budget=$(( deadline - ($(date +%s) - started) ))
  (( budget < 1 )) && budget=1
  local waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if (( waited >= budget )); then
      kill "$pid" 2>/dev/null; sleep 1; kill -9 "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep 1; waited=$((waited + 1))
  done
  wait "$pid"
}

yarn_is_classic() {
  local v
  v="$(yarn --version 2>/dev/null)" || return 1
  [[ "$v" == 1.* ]]
}

# Emits one argv per line for the manager, honoring the scripts switch.
install_argv() {
  local manager="$1" cwd="$2"
  case "$manager" in
    npm)    printf '%s\n' npm ci; (( allow_scripts )) || printf '%s\n' --ignore-scripts ;;
    pnpm)   printf '%s\n' pnpm install --frozen-lockfile; (( allow_scripts )) || printf '%s\n' --ignore-scripts ;;
    bun)    printf '%s\n' bun install --frozen-lockfile; (( allow_scripts )) || printf '%s\n' --ignore-scripts ;;
    yarn)   if ( cd "$cwd" && yarn_is_classic ); then
              printf '%s\n' yarn install --frozen-lockfile; (( allow_scripts )) || printf '%s\n' --ignore-scripts
            else
              printf '%s\n' yarn install --immutable; (( allow_scripts )) || printf '%s\n' --mode=skip-build
            fi ;;
    uv)     printf '%s\n' uv sync --frozen ;;
    poetry) printf '%s\n' poetry install ;;
    bundle) printf '%s\n' bundle install ;;
    cargo)  printf '%s\n' cargo fetch ;;
    go)     printf '%s\n' go mod download ;;
  esac
}

report_failure() {
  # $1 = manager, $2 = command text, $3 = log, $4 = exit code
  {
    if [[ "$4" == 124 ]]; then
      echo "provision: $1 did not finish within ${deadline}s: $2"
    elif [[ "$4" == 127 ]]; then
      echo "provision: $1 is not installed on this machine: $2"
    else
      echo "provision: $1 failed (exit $4): $2"
    fi
    [[ -s "$3" ]] && { echo "--- last 20 lines ---"; tail -n 20 "$3"; }
    echo "$FAILURE_SENTENCE"
  } >&2
}

# --- share a JS install from another checkout when the lockfile matches -----
# A lane that does not touch dependencies has the same lockfile as the
# checkout it branched from, and that checkout already carries the install.
# A symlink to it costs nothing where an install costs minutes and hundreds
# of megabytes per lane. Frozen installs with scripts off never write into
# node_modules, so the shared tree stays what its owner built; a lane whose
# lockfile changes gets its own tree, and the symlink is removed before any
# real install so the manager can never rebuild the shared tree by mistake.
share_from="${PROVISION_SHARE_FROM:-}"
[[ -n "$share_from" && -d "$share_from" ]] && share_from="$(cd "$share_from" && pwd -P)" || share_from=""
[[ "$share_from" == "$dir" ]] && share_from=""

file_hash() {
  sha256_stdin <"$1"
}


# A workspace install links node_modules/<pkg> relatively into the source
# checkout's packages/, so a lane sharing it would test the source's copy of
# every workspace package instead of its own edits, and pass. Never share one.
declares_workspaces() {  # <dir>
  [[ -f "$1/pnpm-workspace.yaml" ]] && return 0
  [[ -f "$1/package.json" ]] && grep -q '"workspaces"' "$1/package.json"
}

try_share() {  # <manager> <lockfile path> <cwd> -> 0 when shared
  local manager="$1" path="$2" cwd="$3" rel source
  is_js "$manager" || return 1
  [[ -n "$share_from" ]] || return 1
  rel="${cwd#"$dir"}"; rel="${rel#/}"
  source="$share_from${rel:+/$rel}"
  [[ -d "$source/node_modules" && -f "$source/$(basename "$path")" ]] || return 1
  declares_workspaces "$source" && return 1
  [[ "$(file_hash "$source/$(basename "$path")")" == "$(file_hash "$path")" ]] || return 1
  # A real directory of links, not one link: git's `node_modules/` ignore
  # pattern matches directories only, so a bare link would surface as an
  # untracked path and be swept into a commit by `git add -A`.
  rm -rf "$cwd/node_modules"
  mkdir "$cwd/node_modules"
  local entry
  for entry in "$source/node_modules"/* "$source/node_modules"/.[!.]*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    ln -s "$entry" "$cwd/node_modules/$(basename "$entry")"
  done
  printf '%s\n' "$source/node_modules" >"$cwd/node_modules/.colloid-shared"
}

shared_dir() { [[ -f "$1/node_modules/.colloid-shared" ]]; }

installed=""
while IFS=$'\t' read -r manager path; do
  [[ -n "$manager" ]] || continue
  cwd="$(dirname "$path")"
  part="$parts/$hash/$(part_key "$manager" "$cwd")"
  if [[ -f "$part" ]]; then
    rel="${cwd#"$dir"}"; rel="${rel#/}"
    installed="${installed}${installed:+, }$manager:${rel:-.} (already installed)"
    continue
  fi
  if try_share "$manager" "$path" "$cwd"; then
    rel="${cwd#"$dir"}"; rel="${rel#/}"
    installed="${installed}${installed:+, }$manager:${rel:-.} (shared from $share_from)"
    : >"$part"
    continue
  fi
  # Never let a JS manager run over links into another checkout's tree.
  # Another ecosystem's install in the same directory leaves them alone.
  if is_js "$manager" && shared_dir "$cwd"; then rm -rf "$cwd/node_modules"; fi
  log="$(mktemp "${TMPDIR:-/tmp}/provision-log.XXXXXX")"
  if [[ "$manager" == pip ]]; then
    # pip installs into the directory's own .venv, created with the interpreter
    # .python-version names; the pinned dev file rides along when present.
    python="$(python_for "$cwd")" || { report_failure pip "python (for $cwd)" /dev/null 127; exit 1; }
    # A venv built by hand with another interpreter is rebuilt: the wheel
    # failures it produces would read as code defects.
    if [[ -x "$cwd/.venv/bin/python" ]]; then
      want="$("$python" -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
      have="$("$cwd/.venv/bin/python" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || echo none)"
      if [[ "$want" != "$have" ]]; then
        echo "provision: rebuilding $cwd/.venv (python $have) with python $want"
        rm -rf "$cwd/.venv"
      fi
    fi
    if [[ ! -x "$cwd/.venv/bin/pip" ]]; then
      run_with_deadline "$cwd" "$log" "$python" -m venv .venv; rc=$?
      if [[ $rc -ne 0 ]]; then
        report_failure pip "$python -m venv .venv (in $cwd)" "$log" "$rc"; rm -f "$log"; exit 1
      fi
    fi
    argv=("$cwd/.venv/bin/pip" install --disable-pip-version-check -r "$path")
    dev="$(dev_requirements "$path")"; [[ -n "$dev" ]] && argv+=(-r "$dev")
  else
    command -v "$manager" >/dev/null 2>&1 || {
      report_failure "$manager" "$manager (not on PATH)" /dev/null 127; exit 1; }
    argv=()
    while IFS= read -r word; do argv+=("$word"); done <<<"$(install_argv "$manager" "$cwd")"
  fi
  run_with_deadline "$cwd" "$log" "${argv[@]}"; rc=$?
  if [[ $rc -ne 0 ]]; then
    report_failure "$manager" "${argv[*]} (in $cwd)" "$log" "$rc"
    rm -f "$log"
    exit 1
  fi
  rm -f "$log"
  : >"$part"
  rel="${cwd#"$dir"}"; rel="${rel#/}"
  installed="${installed}${installed:+, }$manager:${rel:-.}"
done <<<"$lockfiles"

printf '%s' "$hash" >"$memo"
rm -rf "$parts"
echo "provision: installed $installed ($hash)"
