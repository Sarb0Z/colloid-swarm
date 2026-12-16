#!/usr/bin/env bash
# Tests for merge-claude-history over pretend homes in a temporary folder: the
# real script, the real ps, cp and libc swap call; nothing outside the folder.
# PYTHON picks the interpreter (default python3); /usr/bin/python3 on macOS is
# 3.9, the oldest the script supports.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
SCRIPT=$HERE/merge-claude-history
PY=${PYTHON:-python3}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() {
  printf 'FAIL %s\n' "$1" >&2
  fails=$((fails + 1))
}
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2] in: $3"; fi; }
mode() { ls -ld "$1" | cut -c1-10; }
bytes() { if printf '%s' "$2" | cmp -s - "$3"; then ok "$1"; else bad "$1: $3 does not hold [$2]"; fi; }
merge() { "$PY" "$SCRIPT" --home "$H" "$@" 2>&1; }
# Every path under a home with its type, mode, size, mtime, link target and content hash.
tree() {
  "$PY" - "$1" <<'PY'
import hashlib, os, sys
for d, dirs, files in sorted(os.walk(sys.argv[1])):
    for n in sorted(dirs + files):
        p = os.path.join(d, n); s = os.lstat(p)
        extra = os.readlink(p) if os.path.islink(p) else hashlib.sha256(open(p, "rb").read()).hexdigest() if os.path.isfile(p) else ""
        print(p, oct(s.st_mode), s.st_size, s.st_mtime_ns, extra)
PY
}
lstart() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1"; }
put() { # account relative-path content
  mkdir -p "$(dirname "$H/.claude-$1/projects/$2")"
  printf '%s' "$3" >"$H/.claude-$1/projects/$2"
}

# A home holding every case: s1 the same in all four; s2 with its tool-results
# and subagents only in personal; up.jsonl longer in personal than in work;
# down.jsonl shorter in personal than in work; div.jsonl diverged in family;
# w.jsonl only in work. personal carries a session file of a process that ended.
fixture() {
  H=$T/$1
  for a in work personal family guest; do mkdir -p "$H/.claude-$a/projects" "$H/.claude-$a/sessions"; done
  chmod 700 "$H/.claude-work/projects"
  chmod 755 "$H/.claude-personal/projects" "$H/.claude-family/projects" "$H/.claude-guest/projects"
  for a in work personal family guest; do put $a -p-a/s1.jsonl $'{"a":1}\n'; done
  put personal -p-a/s2.jsonl $'{"s2":1}\n'
  put personal -p-a/s2/tool-results/t1.txt 'tool output'
  put personal -p-a/s2/subagents/agent-1.jsonl $'{"sub":1}\n'
  put work -p-a/up.jsonl $'L1\n'
  put personal -p-a/up.jsonl $'L1\nL2\n'
  touch -t 202601020304.05 "$H/.claude-personal/projects/-p-a/up.jsonl"
  put work -p-a/down.jsonl $'L1\nL2\n'
  put personal -p-a/down.jsonl $'L1\n'
  put work -p-a/div.jsonl $'X\n'
  put family -p-a/div.jsonl $'Y\n'
  put work -p-b/w.jsonl $'W\n'
  sleep 30 &
  local pid=$! start
  start=$(lstart $pid)
  kill $pid
  wait $pid 2>/dev/null
  printf '{"pid":%d,"procStart":"%s"}\n' "$pid" "$start" >"$H/.claude-personal/sessions/$pid.json"
}

# --- --check, through stdin as the runbook runs it, changes nothing -------------
fixture check
before=$(tree "$H")
out=$("$PY" - --check --home "$H" <"$SCRIPT" 2>&1)
eq "--check exits 0" 0 $?
eq "--check changes nothing" "$before" "$(tree "$H")"
has "--check prints the python3 version" "python3 3." "$out"
has "--check prints cp's version line" "cp --version: " "$out"
for line in "union 8" "identical-in-all 1" "added-from-other-accounts 3 (personal 3)" "work-only 1" \
  $'prefix-upgrade 1\n  -p-a/up.jsonl' $'diverged 1\n  family/-p-a/div.jsonl' "backup would go to $H/backups/claude-history-"; do
  has "--check prints [${line%%$'\n'*}]" "$line" "$out"
done

# --- refusals ----------------------------------------------------------------------
fixture live
printf '{"pid":%d,"procStart":"%s"}\n' $$ "$(lstart $$)" >"$H/.claude-work/sessions/live.json"
before=$(tree "$H")
out=$(merge)
eq "a live session refuses the merge" 1 $?
has "the refusal names the live session file" "live Claude sessions ($H/.claude-work/sessions/live.json)" "$out"
eq "the refused run changes nothing" "$before" "$(tree "$H")"

fixture partial
rm -rf "$H/.claude-personal/projects"
ln -s "$H/.claude-work/projects" "$H/.claude-personal/projects"
before=$(tree "$H")
out=$(merge)
eq "a partial link state refuses the merge" 1 $?
has "the refusal says partial" "partial merge state detected" "$out"
eq "the partial refusal changes nothing" "$before" "$(tree "$H")"

fixture elsewhere
rm -rf "$H/.claude-family/sessions"
ln -s "$H/.claude-guest/sessions" "$H/.claude-family/sessions"
out=$(merge)
eq "a link pointing elsewhere refuses the merge" 1 $?
has "the refusal names the link" "$H/.claude-family/sessions links to" "$out"

fixture inner
ln -s /etc/hosts "$H/.claude-guest/projects/-p-a/hosts.jsonl"
before=$(tree "$H")
out=$(merge)
eq "a symlink inside an account's projects refuses the merge" 1 $?
has "the refusal names the symlink" "$H/.claude-guest/projects/-p-a/hosts.jsonl is a symlink" "$out"
eq "the symlink refusal changes nothing" "$before" "$(tree "$H")"

# --- writes racing the run ---------------------------------------------------------------
# Stand-ins run the real cp or ps, then a command once: cp runs $CP_AFTER after
# the last hard-link copy (guest's sessions), before the merge writes the
# union; ps runs $PS_AFTER on its second call, the re-check just before the
# first swap, after the re-check has read the trees. Each command is what a
# session starting mid-run would write.
mkdir -p "$T/shim"
cat >"$T/shim/cp" <<'SH'
#!/usr/bin/env bash
"$REAL_CP" "$@" || exit
if [[ ${*: -1} == */guest/sessions ]]; then bash -c "$CP_AFTER"; fi
SH
cat >"$T/shim/ps" <<'SH'
#!/usr/bin/env bash
"$REAL_PS" "$@" || exit
echo >>"$PS_CALLS"
if [[ $(wc -l <"$PS_CALLS") -eq 2 ]]; then bash -c "$PS_AFTER"; fi
SH
chmod +x "$T/shim/cp" "$T/shim/ps"
real_cp=$(command -v cp) real_ps=$(command -v ps)
raced() { # cp|ps, the command to run then, merge's arguments
  local when=$1 after=$2
  shift 2
  local cp_after=: ps_after=:
  if [[ $when == cp ]]; then cp_after=$after; else ps_after=$after; fi
  PATH="$T/shim:$PATH" REAL_CP=$real_cp REAL_PS=$real_ps PS_CALLS=$H/../ps-calls-${H##*/} \
    CP_AFTER=$cp_after PS_AFTER=$ps_after merge "$@"
}
unlinked() { # label
  local a k
  for a in personal family guest; do
    for k in projects sessions; do
      [[ -d $H/.claude-$a/$k && ! -L $H/.claude-$a/$k ]] || { bad "$1: $a/$k was linked"; return; }
    done
  done
  ok "$1"
}

today=$(date +%Y%m%d)
fixture late
LATE=$H/.claude-personal/projects/p1/late-file.jsonl
out=$(raced cp "mkdir -p '${LATE%/*}' && printf 'late-marker\n' >'$LATE'")
eq "a file written into personal after the backup refuses the swap" 1 $?
has "the refusal names the late file" "personal/projects/p1/late-file.jsonl" "$out"
has "the refusal says the union was written and nothing linked" "the union was written into $H/.claude-work/projects; nothing was linked" "$out"
unlinked "no account is linked after the late-file refusal"
eq "the late file survives" late-marker "$(cat "$LATE")"
first=$(tree "$H/backups/claude-history-$today")
out=$(merge)
eq "a repeat run once the accounts are quiet exits 0" 0 $?
eq "the repeat run merges the late file" late-marker "$(cat "$H/.claude-work/projects/p1/late-file.jsonl")"
has "the repeat run takes a new backup" "backup: $H/backups/claude-history-$today-2" "$out"
eq "the repeat run leaves the first backup as it was" "$first" "$(tree "$H/backups/claude-history-$today")"

# A line appended to work's copy of a file the merge upgrades (probe D2).
fixture append
out=$(raced cp "printf 'L3\n' >>'$H/.claude-work/projects/-p-a/up.jsonl'")
eq "an append to a work file the merge upgrades refuses the run" 1 $?
has "the refusal names the appended file" "$H/.claude-work/projects/-p-a/up.jsonl changed during the run" "$out"
unlinked "no account is linked after the append refusal"
bytes "the appended line stays in work's file" $'L1\nL3\n' "$H/.claude-work/projects/-p-a/up.jsonl"
eq "no merge temporary file is left beside it" "" "$(ls -A "$H/.claude-work/projects/-p-a" | grep merge-)"
B=$(ls -d "$H"/backups/claude-history-*)
has "the refusal names the kept merged copy" "the merged copy is at $B/refused/-p-a/up.jsonl" "$out"
bytes "the merged copy swapped back out is kept in the backup" $'L1\nL2\n' "$B/refused/-p-a/up.jsonl"

# The source of an upgrade turning unreadable after the backup, so stage fails partway (round 3, finding 5).
fixture unreadable
out=$(raced cp "chmod 000 '$H/.claude-personal/projects/-p-a/up.jsonl'")
eq "an OSError inside the merge fails the run" 1 $?
has "the failure says the union was written up to that file" "projects up to that file; nothing was linked" "$out"
eq "the failure prints no traceback" "" "$(grep Traceback <<<"$out")"
eq "no merge temporary file is left after the failed stage" "" "$(ls -A "$H/.claude-work/projects/-p-a" | grep merge-)"
unlinked "no account is linked after the failed stage"
chmod 600 "$H/.claude-personal/projects/-p-a/up.jsonl"

# A file created in work at a path the merge adds from personal (probe D2b).
fixture created
out=$(raced cp "printf 'created-marker\n' >'$H/.claude-work/projects/-p-a/s2.jsonl'")
eq "a file created at a path the merge adds refuses the run" 1 $?
has "the refusal names the created file" "$H/.claude-work/projects/-p-a/s2.jsonl was created during the run" "$out"
unlinked "no account is linked after the created-file refusal"
eq "the created file stays in work" created-marker "$(cat "$H/.claude-work/projects/-p-a/s2.jsonl")"

# A file written into personal after the re-check read the trees, before the swap (review R2).
fixture swapwindow
RACE=$H/.claude-personal/projects/p2/race.jsonl
out=$(raced ps "mkdir -p '${RACE%/*}' && printf 'race-marker\n' >'$RACE'")
eq "a file written between the re-check and the swap fails the run" 1 $?
B=$(ls -d "$H"/backups/claude-history-*)
has "the failure names the file in the swapped-out folder" "$B/personal/projects-swapped/p2/race.jsonl" "$out"
eq "the raced file is kept in the backup" race-marker "$(cat "$B/personal/projects-swapped/p2/race.jsonl")"
has "the failed audit still verifies the manifest" "verified 14 manifest rows" "$out"

# A write through a handle held on an upgraded file's old copy, which only the backup keeps (round 3, finding 6).
fixture oldcopy
out=$(raced ps "printf 'L3\n' >>$H/backups/claude-history-*/work/projects/-p-a/up.jsonl")
eq "a write to an upgraded file's old copy fails the run" 1 $?
B=$(ls -d "$H"/backups/claude-history-*)
has "the failure names the old copy" "$B/work/projects/-p-a/up.jsonl" "$out"
has "the failure names the verify command" "merge-claude-history --verify $B" "$out"

# The same write while ps reports the stale session as running, so the re-check refuses (round 3, finding 3).
fixture oldrefused
S=$(ls "$H/.claude-personal/sessions")
start=$(sed 's/.*"procStart":"\([^"]*\)".*/\1/' "$H/.claude-personal/sessions/$S")
out=$(raced ps "printf 'L3\n' >>$H/backups/claude-history-*/work/projects/-p-a/up.jsonl; echo '${S%.json} $start'")
eq "a session going live during the re-check refuses the run" 1 $?
B=$(ls -d "$H"/backups/claude-history-*)
has "the refusal names the changed old copy" "kept only at $B/work/projects/-p-a/up.jsonl" "$out"
unlinked "no account is linked after the re-check refusal"

# A backup folder on another filesystem than the accounts (review R3).
other=
for d in /dev/shm "${XDG_RUNTIME_DIR:-}"; do
  if [[ -n $d && -d $d && -w $d && $(stat -c %d "$d" 2>/dev/null) != $(stat -c %d "$T" 2>/dev/null) ]]; then
    other=$(mktemp -d "$d/merge-test.XXXXXX")
    break
  fi
done
if [[ -n $other ]]; then
  fixture farbackup
  ln -s "$other" "$H/backups"
  before=$(tree "$H")
  out=$(merge)
  eq "a backup folder on another filesystem refuses the run" 1 $?
  has "the refusal names the filesystems" "are on different filesystems" "$out"
  eq "the cross-filesystem refusal changes nothing" "$before" "$(tree "$H")"
  eq "the cross-filesystem refusal writes nothing to the backup folder" "" "$(ls -A "$other")"
  rm -rf "$other"
else
  echo "skip a backup folder on another filesystem: no writable /dev/shm or XDG_RUNTIME_DIR on another filesystem here"
fi

# --- the merge ---------------------------------------------------------------------
fixture merged
mkdir -p "$H/backups/claude-history-$today"
echo keep >"$H/backups/claude-history-$today/marker"
up_mtime=$(tree "$H" | awk -v p="$H/.claude-personal/projects/-p-a/up.jsonl" '$1 == p { print $4 }')
out=$(merge)
eq "the merge exits 0 past a stale session file" 0 $?
B=$H/backups/claude-history-$today-2
U=$H/.claude-work/projects
has "the merge reports its backup" "backup: $B" "$out"
eq "an existing same-day backup is left as it was" keep "$(cat "$H/backups/claude-history-$today/marker")"
for f in s2.jsonl s2/tool-results/t1.txt s2/subagents/agent-1.jsonl; do
  eq "personal-only $f joins the union" "$(cat "$H/backups/claude-history-$today-2/personal/projects/-p-a/$f")" "$(cat "$U/-p-a/$f")"
done
eq "a new union file is 0600" -rw------- "$(mode "$U/-p-a/s2.jsonl")"
bytes "the longer personal copy replaces work's" $'L1\nL2\n' "$U/-p-a/up.jsonl"
eq "the upgraded file keeps personal's mtime" "$up_mtime" "$(tree "$H" | awk -v p="$U/-p-a/up.jsonl" '$1 == p { print $4 }')"
bytes "the backup keeps work's shorter bytes" $'L1\n' "$B/work/projects/-p-a/up.jsonl"
bytes "work's longer copy stays when personal's is its prefix" $'L1\nL2\n' "$U/-p-a/down.jsonl"
eq "a diverged file keeps work's bytes" X "$(cat "$U/-p-a/div.jsonl")"
eq "the diverged copy goes to projects-diverged/family" Y "$(cat "$H/.claude-work/projects-diverged/family/-p-a/div.jsonl")"
has "the merge prints the diverged copy" "family's copy is at $H/.claude-work/projects-diverged/family/-p-a/div.jsonl" "$out"
eq "projects-diverged is 0700" drwx------ "$(mode "$H/.claude-work/projects-diverged")"
eq "the diverged copy is 0600" -rw------- "$(mode "$H/.claude-work/projects-diverged/family/-p-a/div.jsonl")"
eq "the backup is 0700" drwx------ "$(mode "$B")"
eq "a backed-up 0755 projects folder is 0700" drwx------ "$(mode "$B/personal/projects")"
eq "the manifest is 0600" -rw------- "$(mode "$B/sha256-manifest.txt")"
for a in work personal family guest; do
  [[ -d $B/$a/sessions && ! -L $B/$a/sessions ]] && ok "the backup holds $a's sessions" || bad "the backup holds $a's sessions"
done
[[ -e $B/personal/sessions/$(ls "$B/personal/sessions") ]] && ok "the stale session file is backed up" || bad "the stale session file is backed up"
eq "the manifest has one row per projects file" 14 "$(wc -l <"$B/sha256-manifest.txt" | tr -d ' ')"
for a in personal family guest; do
  for k in projects sessions; do
    eq "$a/$k links to work's" "$H/.claude-work/$k" "$(readlink "$H/.claude-$a/$k")"
    [[ -d $B/$a/$k-swapped && ! -L $B/$a/$k-swapped ]] && ok "$a's swapped-out $k folder is kept in the backup" ||
      bad "$a's swapped-out $k folder is kept in the backup"
  done
done
bytes "the swapped-out folder keeps its files" $'{"s2":1}\n' "$B/personal/projects-swapped/-p-a/s2.jsonl"
eq "no swapped-out folder is left beside the links" "" "$(ls -A "$H"/.claude-{personal,family,guest} | grep merge-)"
has "the merge verifies the manifest" "verified 14 manifest rows" "$out"
out=$(merge --verify "$B")
eq "--verify passes on the merged tree" 0 $?

# --- --verify fails on a lost or altered copy while the backup stays intact ---------
backup_before=$(tree "$B")
mv "$U/-p-a/s2/tool-results/t1.txt" "$T/t1.txt"
out=$(merge --verify "$B")
eq "--verify fails when a personal-only union file is gone" 1 $?
has "the failure names the lost file" "FAIL personal/projects/-p-a/s2/tool-results/t1.txt" "$out"
mv "$T/t1.txt" "$U/-p-a/s2/tool-results/t1.txt"

size=$(wc -c <"$U/-p-a/up.jsonl")
printf 'M' | dd of="$U/-p-a/up.jsonl" bs=1 seek=0 conv=notrunc 2>/dev/null
eq "the tamper kept the upgraded file's length" "$size" "$(wc -c <"$U/-p-a/up.jsonl")"
out=$(merge --verify "$B")
eq "--verify fails when a byte inside the recorded size changes" 1 $?
has "the failure names the work row" "FAIL work/projects/-p-a/up.jsonl" "$out"
has "the failure names the personal row" "FAIL personal/projects/-p-a/up.jsonl" "$out"
printf 'L' | dd of="$U/-p-a/up.jsonl" bs=1 seek=0 conv=notrunc 2>/dev/null

D=$H/.claude-work/projects-diverged/family/-p-a/div.jsonl
printf 'Z\n' >"$D"
out=$(merge --verify "$B")
eq "--verify fails when the diverged copy is altered" 1 $?
has "the failure names the diverged row" "FAIL family/projects/-p-a/div.jsonl" "$out"
mv "$D" "$T/div.jsonl"
out=$(merge --verify "$B")
eq "--verify fails when the diverged copy is gone" 1 $?
printf 'Y\n' >"$D"
eq "the tampering left the backup as it was" "$backup_before" "$(tree "$B")"
out=$(merge --verify "$B")
eq "--verify passes again once every copy is back" 0 $?

# A server session appends to a union file kept from work, whose inode the backup shares.
printf '{"b":2}\n' >>"$U/-p-a/s1.jsonl"
out=$(merge --verify "$B")
eq "--verify passes after a session appends to a union file" 0 $?
printf 'x' | dd of="$U/-p-a/s1.jsonl" bs=1 seek=1 conv=notrunc 2>/dev/null
out=$(merge --verify "$B")
eq "--verify fails when a byte inside the recorded size changes after an append" 1 $?
has "the failure names the appended file's row" "FAIL work/projects/-p-a/s1.jsonl" "$out"
printf '"' | dd of="$U/-p-a/s1.jsonl" bs=1 seek=1 conv=notrunc 2>/dev/null

# --- a second run is a no-op -----------------------------------------------------------
before=$(tree "$H")
out=$(merge)
eq "a second run exits 0" 0 $?
has "a second run says already merged" "already merged; nothing to change" "$out"
eq "a second run changes nothing" "$before" "$(tree "$H")"
has "a second --check says already merged" "already merged; nothing to change" "$(merge --check)"

if ((fails)); then
  printf '%d failed\n' "$fails" >&2
  exit 1
fi
echo "all passed"
