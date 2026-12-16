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

# --- a file written while the merge runs ---------------------------------------------
# A cp stand-in runs the real cp, then, after the last hard-link copy (guest's
# sessions), writes a new conversation into personal/projects, as a session
# starting mid-run would.
fixture late
today=$(date +%Y%m%d)
mkdir -p "$T/shim"
cat >"$T/shim/cp" <<'SH'
#!/usr/bin/env bash
"$REAL_CP" "$@" || exit
if [[ ${*: -1} == */guest/sessions ]]; then
  mkdir -p "$(dirname "$LATE")" && printf 'late-marker\n' >"$LATE"
fi
SH
chmod +x "$T/shim/cp"
LATE=$H/.claude-personal/projects/p1/late-file.jsonl
real_cp=$(command -v cp)
out=$(PATH="$T/shim:$PATH" REAL_CP=$real_cp LATE=$LATE merge)
eq "a file written after the backup refuses the swap" 1 $?
has "the refusal names the late file" "personal/projects/p1/late-file.jsonl" "$out"
has "the refusal says nothing was linked" "nothing was linked" "$out"
for a in personal family guest; do
  for k in projects sessions; do
    [[ -d $H/.claude-$a/$k && ! -L $H/.claude-$a/$k ]] && ok "$a/$k is still a real folder" || bad "$a/$k is still a real folder"
  done
done
eq "the late file survives" late-marker "$(cat "$LATE")"
first=$(tree "$H/backups/claude-history-$today")
out=$(merge)
eq "a repeat run once the accounts are quiet exits 0" 0 $?
eq "the repeat run merges the late file" late-marker "$(cat "$H/.claude-work/projects/p1/late-file.jsonl")"
has "the repeat run takes a new backup" "backup: $H/backups/claude-history-$today-2" "$out"
eq "the repeat run leaves the first backup as it was" "$first" "$(tree "$H/backups/claude-history-$today")"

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
