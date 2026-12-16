#!/usr/bin/env bash
# Offline tests for connect/move-conversations and connect/conv_sync.py.
# Seam: a fake ssh that runs the remote half (and rsync's server) locally, real
# rsync onto a temp "host" home, and a stub dev-sessions printing fixed JSON.
# Catches: slugging, anchored cwd rewrite, prefix/diverged classification, live
# skipping, TOCTOU aborts, traversal refusal, the unmerged-host guard, 0700
# backups, --dry-run changing nothing, chunk-straddling roots.
# Misses: a real SSH master and its timeouts, the host's own Python and rsync.
set -uo pipefail

IT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
MC=$IT/connect/move-conversations
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
fails=0

ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: [$2] not in [$3]"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: unexpected [$2] in [$3]"; fi; }

export FAKE=$T/fake
LP=$T/mac/Projects
MACP=$T/mac/.claude/projects
SRV=$T/srv
SP=$SRV/Projects
SRVP=$SRV/.claude-work/projects
STATE=$T/mac/state
TODAY=$(date +%Y%m%d)
# Claude Code's folder rule, the test's own oracle: every non-alphanumeric byte becomes "-".
slug() { printf '%s' "$1" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g'; }

mkdir -p "$FAKE" "$T/bin"
cat >"$T/bin/ssh" <<'STUB'
#!/usr/bin/env bash
# Runs the "remote" command here. A file $FAKE/hook-<op> (op: discover, inventory,
# prefix, verify_to, rsync) runs once just before that step.
echo "$*" >>"$FAKE/ssh.log"
if [[ $1 == -O ]]; then [[ -e $FAKE/master ]] && exit 0 || exit 255; fi
while (($#)); do case $1 in -o) shift 2 ;; --) shift; break ;; -*) shift ;; *) break ;; esac; done
shift # the alias
[[ $1 == true ]] && exit 0
hook() { if [[ -f $FAKE/hook-$1 ]]; then bash "$FAKE/hook-$1"; rm -f "$FAKE/hook-$1"; fi; }
if [[ $1 == python3 && $2 == - ]]; then
  prog=$(mktemp "$FAKE/prog.XXXXXX")
  cat >"$prog"
  op=$(grep -o '"op": "[a-z_]*"' "$prog" | tail -1 | cut -d'"' -f4)
  hook "$op"
  # $FAKE/answer-<op> replaces the answer; $FAKE/hostile names a path to inject into the inventory.
  if [[ -f $FAKE/answer-$op ]]; then cat "$FAKE/answer-$op"; exit 0; fi
  if [[ $op == inventory && -e $FAKE/hostile ]]; then
    python3 "$prog" | python3 -c 'import json,sys; d=json.load(sys.stdin); next(iter(d.values()))[sys.argv[1]]=[1,"0"*64,0]; json.dump(d,sys.stdout)' "$(cat "$FAKE/hostile")"
    exit "${PIPESTATUS[0]}"
  fi
  exec python3 "$prog"
fi
hook rsync
exec sh -c "$*"
STUB
cat >"$T/bin/dev-sessions" <<'STUB'
#!/usr/bin/env bash
printf '%s DEV_SESSIONS_HOSTS=%s\n' "$*" "${DEV_SESSIONS_HOSTS:-}" >>"$FAKE/dev-sessions.log"
cat "$FAKE/dev-sessions.json"
STUB
chmod +x "$T/bin/ssh" "$T/bin/dev-sessions"

cat >"$T/hosts.json" <<JSON
[{"name": "contabo", "ssh": "contabo-ts", "home": "$SRV"},
 {"name": "second", "ssh": "second-ts", "home": "$T/srv2"}]
JSON
export MOVE_CONV_HOSTS=$T/hosts.json MOVE_CONV_DEV_SESSIONS=$T/bin/dev-sessions MOVE_CONV_SSH=$T/bin/ssh
export MOVE_CONV_LOCAL_PROJECTS=$LP MOVE_CONV_LOCAL_CLAUDE=$T/mac/.claude MOVE_CONV_LOCAL_STATE=$STATE
export MOVE_CONV_RSYNC=rsync

sessions_json() { # live session ids as host:id pairs
  local rows="" pair
  for pair in "$@"; do rows+="{\"host\": \"${pair%%:*}\", \"sessionId\": \"${pair#*:}\"},"; done
  printf '{"hosts": [{"name": "local", "status": "ok"}, {"name": "contabo", "status": "ok"}, {"name": "second", "status": "ok"}], "sessions": [%s]}\n' "${rows%,}" >"$FAKE/dev-sessions.json"
}

merged_host() { # $1 = host home: a merged layout with the work account's folders
  mkdir -p "$1/.claude-work/projects" "$1/.claude-work/sessions" "$1/.claude-personal" "$1/.claude-family"
  ln -s "$1/.claude-work/projects" "$1/.claude-personal/projects"
  ln -s "$1/.claude-work/projects" "$1/.claude-family/projects"
}

fresh() {
  rm -rf "$T/mac" "$SRV" "$T/srv2" "$FAKE"/*
  mkdir -p "$MACP" "$LP/my_app" "$LP/my_app-v2" "$LP/Clients/acme/.git" "$LP/Clients/acme/deep/er" "$LP/mac-only"
  mkdir -p "$SP/my_app" "$SP/my_app-v2" "$SP/Clients/acme/.git" "$SP/Clients/acme/deep/er" "$SP/colloid-swarm.pre-public-20261210"
  mkdir -p "$T/srv2/Projects/my_app"
  merged_host "$SRV"
  merged_host "$T/srv2"
  sessions_json
}

put() { mkdir -p "$(dirname "$1")"; printf '%b' "$2" >"$1"; }
mtime_of() { python3 -c 'import os,sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$1"; }
mode_of() { python3 -c 'import os,stat,sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode)))' "$1"; }
snap() { # every file on the Mac side and both hosts, with its bytes' hash, mtime and link target
  python3 - "$T/mac" "$SRV" "$T/srv2" <<'PY'
import hashlib, os, sys
for dirpath, dirs, files in sorted(w for top in sys.argv[1:] for w in os.walk(top)):
    for name in sorted(files + [d for d in dirs if os.path.islink(os.path.join(dirpath, d))]):
        p = os.path.join(dirpath, name)
        if os.path.islink(p):
            print(p, "->", os.readlink(p))
        else:
            print(p, hashlib.sha256(open(p, "rb").read()).hexdigest(), os.stat(p).st_mtime_ns)
PY
}

APP_M=$MACP/$(slug "$LP/my_app")
APP_S=$SRVP/$(slug "$SP/my_app")

# --- 1. --to: `_` slugging, subagents, mtime, anchored cwd -------------------
fresh
has "the host folder for my_app folds '_' to '-'" "-Projects-my-app" "$APP_S"
put "$APP_M/s1.jsonl" "{\"cwd\":\"$LP/my_app\",\"n\":1}\n{\"cwd\": \"$LP/my_app/sub\"}\n{\"cwd\":\"$LP/my_app-v2\"}\n{\"text\":\"see $LP/my_app\"}\n"
put "$APP_M/s1/subagents/agent-a.jsonl" "{\"cwd\":\"$LP/my_app\"}\n"
touch -t 202001020304.05 "$APP_M/s1.jsonl"
out=$("$MC" --to 2>&1); rc=$?
eq "--to exits 0" 0 "$rc"
expected=$(printf '%b' "{\"cwd\":\"$SP/my_app\",\"n\":1}\n{\"cwd\": \"$SP/my_app/sub\"}\n{\"cwd\":\"$LP/my_app-v2\"}\n{\"text\":\"see $LP/my_app\"}\n")
eq "--to rewrites only anchored cwd, leaving my_app-v2 and other text" "$expected" "$(cat "$APP_S/s1.jsonl" 2>&1)"
eq "--to copies the subagent transcript" "{\"cwd\":\"$SP/my_app\"}" "$(cat "$APP_S/s1/subagents/agent-a.jsonl" 2>&1)"
eq "--to keeps the sender's mtime" "$(mtime_of "$APP_M/s1.jsonl")" "$(mtime_of "$APP_S/s1.jsonl")"
has "--to reports the copy" "copied: my_app/s1.jsonl -> contabo" "$out"
has "dev-sessions is asked about the target host" "--host contabo --json DEV_SESSIONS_HOSTS=$T/hosts.json" "$(cat "$FAKE/dev-sessions.log")"
out=$("$MC" --both 2>&1)
has "a second --both moves nothing" "copied 0, upgraded 0, skipped-live 0, skipped-receiver-ahead 0, diverged 0" "$out"

# --- 1b. saved files beside a conversation move byte for byte, copy-only ----
fresh
put "$APP_M/s1.jsonl" "{\"cwd\":\"$LP/my_app\"}\n"
put "$APP_M/s1/tool-results/r1.txt" "{\"cwd\":\"$LP/my_app\"} output"
put "$APP_M/s1/subagents/a.meta.json" "{\"cwd\":\"$LP/my_app\"}"
touch -t 202001020304.05 "$APP_M/s1/tool-results/r1.txt"
put "$APP_S/h1/tool-results/r2.txt" "host result $SP/my_app"
put "$APP_S/h1/subagents/b.meta.json" "{\"cwd\":\"$SP/my_app\"}"
put "$APP_M/s2/tool-results/x.txt" "abc"
put "$APP_S/s2/tool-results/x.txt" "abcdef"
put "$APP_M/s3/subagents/c.meta.json" "abcdef"
put "$APP_S/s3/subagents/c.meta.json" "abc"
out=$("$MC" --to 2>&1); rc=$?
has "a saved file the sender's copy extends is diverged, never upgraded" "diverged: my_app/s3/subagents/c.meta.json" "$out"
eq "a saved file the sender's copy extends stays on the host" abc "$(cat "$APP_S/s3/subagents/c.meta.json")"
eq "--to with saved files exits 0" 0 "$rc"
eq "--to sends a tool result byte for byte" "{\"cwd\":\"$LP/my_app\"} output" "$(cat "$APP_S/s1/tool-results/r1.txt" 2>&1)"
eq "--to sends a subagent meta file byte for byte" "{\"cwd\":\"$LP/my_app\"}" "$(cat "$APP_S/s1/subagents/a.meta.json" 2>&1)"
eq "--to keeps a tool result's mtime" "$(mtime_of "$APP_M/s1/tool-results/r1.txt")" "$(mtime_of "$APP_S/s1/tool-results/r1.txt")"
has "a saved file whose bytes differ is listed as diverged" "diverged: my_app/s2/tool-results/x.txt" "$out"
out=$("$MC" --from 2>&1); rc=$?
eq "--from with saved files exits 0" 0 "$rc"
eq "--from brings a tool result byte for byte" "host result $SP/my_app" "$(cat "$APP_M/h1/tool-results/r2.txt" 2>&1)"
eq "--from brings a subagent meta file byte for byte" "{\"cwd\":\"$SP/my_app\"}" "$(cat "$APP_M/h1/subagents/b.meta.json" 2>&1)"
has "a saved file the receiver's copy extends is still diverged, never upgraded" "diverged: my_app/s2/tool-results/x.txt" "$out"
eq "a diverged saved file stays on the Mac" abc "$(cat "$APP_M/s2/tool-results/x.txt")"
eq "a diverged saved file stays on the host" abcdef "$(cat "$APP_S/s2/tool-results/x.txt")"
out=$("$MC" --both 2>&1)
has "a second --both moves no saved file" "copied 0, upgraded 0, skipped-live 0, skipped-receiver-ahead 0, diverged 2" "$out"

# A saved file is never written through a symlinked folder between the slug folder and it.
fresh
put "$APP_S/h1/tool-results/r.txt" "saved"
put "$APP_S/h2/tool-results/q.txt" "saved"
mkdir -p "$T/outside" "$APP_M/h2"
ln -s "$T/outside" "$APP_M/h1"
ln -s "$T/outside" "$APP_M/h2/tool-results"
out=$("$MC" --from 2>&1); rc=$?
eq "--from through a symlinked session folder exits 1" 1 "$rc"
has "--from names a file behind a symlinked session folder" "conflict: my_app/h1/tool-results/r.txt <- contabo: a folder on the way to it is a symlink" "$out"
has "--from names a file behind a symlinked tool-results folder" "conflict: my_app/h2/tool-results/q.txt <- contabo: a folder on the way to it is a symlink" "$out"
eq "--from writes nothing through a symlink" 0 "$(find "$T/outside" -type f | wc -l | tr -d ' ')"

# --- 2. a non-git parent folder is shared; a host-only folder is not --------
fresh
PARENT_M=$MACP/$(slug "$LP/Clients"); PARENT_S=$SRVP/$(slug "$SP/Clients")
put "$PARENT_M/i1.jsonl" "{\"cwd\":\"$LP/Clients\"}\n"
PRE_S=$SRVP/$(slug "$SP/colloid-swarm.pre-public-20261210")
put "$PRE_S/p1.jsonl" "{\"cwd\":\"$SP/colloid-swarm.pre-public-20261210\"}\n"
DEEP_S=$SRVP/$(slug "$SP/Clients/acme/deep")
put "$DEEP_S/d1.jsonl" "{}\n"
out=$("$MC" --both 2>&1); rc=$?
eq "--both with a parent folder exits 0" 0 "$rc"
eq "the non-git parent folder Clients has its transcript sent" "{\"cwd\":\"$SP/Clients\"}" "$(cat "$PARENT_S/i1.jsonl" 2>&1)"
eq "a host-only project folder is not pulled" 0 "$(ls "$MACP" | grep -c pre-public)"
eq "a folder inside a checkout is not a project" 0 "$(ls "$MACP" | grep -c deep)"

# --- 3. the 2026-11-27 corpus: server-path copy extended on the host --------
fresh
put "$APP_M/c1.jsonl" "{\"cwd\":\"$LP/my_app\",\"t\":\"read $LP/my_app/x\"}\n"
touch -t 202011270101.00 "$APP_M/c1.jsonl"
old=$(cat "$APP_M/c1.jsonl")
put "$APP_S/c1.jsonl" "{\"cwd\":\"$SP/my_app\",\"t\":\"read $SP/my_app/x\"}\n{\"cwd\":\"$SP/my_app\",\"t\":\"server turn\"}\n"
out=$("$MC" --from 2>&1); rc=$?
eq "--from upgrade exits 0" 0 "$rc"
has "--from reports an upgrade, not a divergence" "upgraded: my_app/c1.jsonl <- contabo" "$out"
has "--from lists no divergence" "diverged 0" "$out"
eq "--from keeps the server's turns and points cwd at the Mac" \
  "$(printf '%b' "{\"cwd\":\"$LP/my_app\",\"t\":\"read $SP/my_app/x\"}\n{\"cwd\":\"$LP/my_app\",\"t\":\"server turn\"}\n")" "$(cat "$APP_M/c1.jsonl")"
eq "--from backs up the Mac copy" "$old" "$(cat "$STATE/$TODAY/$(slug "$LP/my_app")/c1.jsonl" 2>&1)"
eq "the Mac backup root is 0700" 0o700 "$(mode_of "$STATE")"
eq "the Mac backup day folder is 0700" 0o700 "$(mode_of "$STATE/$TODAY")"
out=$("$MC" --both 2>&1); rc=$?
eq "--both after the round trip exits 0" 0 "$rc"
has "--both after the round trip is a no-op" "copied 0, upgraded 0, skipped-live 0, skipped-receiver-ahead 0, diverged 0" "$out"

# --- 4. --to upgrade backs up the host copy; --from alone leaves it ----------
fresh
put "$APP_S/u1.jsonl" "{\"cwd\":\"$SP/my_app\"}\n"
put "$APP_M/u1.jsonl" "{\"cwd\":\"$LP/my_app\"}\n{\"more\":1}\n"
out=$("$MC" --from 2>&1)
has "--from with the Mac ahead skips, naming the receiver ahead" "skipped-receiver-ahead: my_app/u1.jsonl" "$out"
eq "--from with the Mac ahead leaves the Mac file" 2 "$(wc -l <"$APP_M/u1.jsonl" | tr -d ' ')"
out=$("$MC" --to 2>&1); rc=$?
eq "--to upgrade exits 0" 0 "$rc"
eq "--to upgrade replaces the host copy" "$(printf '%b' "{\"cwd\":\"$SP/my_app\"}\n{\"more\":1}\n")" "$(cat "$APP_S/u1.jsonl")"
eq "--to upgrade backs up the host copy" "{\"cwd\":\"$SP/my_app\"}" "$(cat "$SRV/backups/move-conversations/$TODAY/$(slug "$SP/my_app")/u1.jsonl" 2>&1)"
eq "the host backup root is 0700" 0o700 "$(mode_of "$SRV/backups/move-conversations")"
put "$APP_M/u1.jsonl" "{\"cwd\":\"$LP/my_app\"}\n{\"more\":1}\n{\"more\":2}\n"
"$MC" --to >/dev/null 2>&1
eq "a second upgrade the same day backs up beside the first" "2" "$(wc -l <"$SRV/backups/move-conversations/$TODAY-2/$(slug "$SP/my_app")/u1.jsonl" | tr -d ' ')"

# --- 5. diverged: left on both sides and listed ------------------------------
fresh
put "$APP_M/d1.jsonl" "{\"cwd\":\"$LP/my_app\",\"a\":1}\n"
put "$APP_S/d1.jsonl" "{\"cwd\":\"$SP/my_app\",\"b\":2}\n"
before=$(snap)
out=$("$MC" --both 2>&1); rc=$?
eq "diverged exits 0" 0 "$rc"
has "diverged is listed" "diverged: my_app/d1.jsonl" "$out"
eq "diverged changes nothing on either side" "$before" "$(snap)"

# --- 6. live sessions on either side are skipped with their subagents --------
fresh
put "$APP_M/live1.jsonl" "{}\n"
put "$APP_M/live1/subagents/x.jsonl" "{}\n"
put "$APP_M/live1/tool-results/t.txt" "saved"
put "$APP_S/live2.jsonl" "{}\n"
put "$APP_S/live2/subagents/y.meta.json" "{}"
sessions_json local:live1 contabo:live2
before=$(snap)
out=$("$MC" --both 2>&1)
eq "live sessions change nothing" "$before" "$(snap)"
has "a Mac live session is named" "skipped-live: my_app/live1.jsonl" "$out"
has "a Mac live session's subagent is named" "skipped-live: my_app/live1/subagents/x.jsonl" "$out"
has "a Mac live session's tool result is named" "skipped-live: my_app/live1/tool-results/t.txt" "$out"
has "a host live session is named" "skipped-live: my_app/live2.jsonl" "$out"
has "a host live session's subagent meta file is named" "skipped-live: my_app/live2/subagents/y.meta.json" "$out"

# --- 7. refusals: unknown host status, unmerged host, hostile paths ----------
fresh
put "$APP_M/r1.jsonl" "{}\n"
before=$(snap)
printf '{"hosts": [{"name": "local", "status": "ok"}, {"name": "contabo", "status": "unknown"}], "sessions": []}\n' >"$FAKE/dev-sessions.json"
out=$("$MC" --to 2>&1); rc=$?
eq "unknown host status exits 1" 1 "$rc"
has "unknown host status is named" "contabo as unknown" "$out"
for field in '"host": "contabo", "sessionId": 7' '"host": null, "sessionId": "x"'; do
  printf '{"hosts": [{"name": "local", "status": "ok"}, {"name": "contabo", "status": "ok"}], "sessions": [{%s}]}\n' "$field" >"$FAKE/dev-sessions.json"
  out=$("$MC" --to 2>&1); rc=$?
  eq "a non-string dev-sessions field ($field) exits 1" 1 "$rc"
  has "a non-string dev-sessions field ($field) is a malformed answer" "bad answer from dev-sessions: expected hosts and sessions lists of string fields" "$out"
done
sessions_json
rm "$SRV/.claude-personal/projects"; mkdir "$SRV/.claude-personal/projects"
out=$("$MC" --to 2>&1); rc=$?
eq "an unmerged host (real folder) exits 1" 1 "$rc"
has "an unmerged host is named" "server history is not merged" "$out"
rmdir "$SRV/.claude-personal/projects"; ln -s "$T/elsewhere" "$SRV/.claude-personal/projects"
out=$("$MC" --to 2>&1); rc=$?
eq "an unmerged host (link elsewhere) exits 1" 1 "$rc"
rm "$SRV/.claude-personal/projects"; ln -s "$SRVP" "$SRV/.claude-personal/projects"
printf '../escape.jsonl' >"$FAKE/hostile"
out=$("$MC" --both 2>&1); rc=$?
eq "a hostile host path exits 1" 1 "$rc"
has "a hostile host path is named" "unsafe conversation path from host: '../escape.jsonl'" "$out"
printf 's1/tool-results/../../escape.txt' >"$FAKE/hostile"
out=$("$MC" --both 2>&1); rc=$?
rm -f "$FAKE/hostile"
eq "a hostile saved-file path exits 1" 1 "$rc"
has "a hostile saved-file path is named" "unsafe conversation path from host: 's1/tool-results/../../escape.txt'" "$out"
printf '{"projects": 5}' >"$FAKE/answer-discover"
out=$("$MC" --to 2>&1); rc=$?
rm -f "$FAKE/answer-discover"
eq "a malformed host answer exits 1" 1 "$rc"
has "a malformed host answer is named" "bad answer from contabo: expected a projects list" "$out"
lacks "a malformed host answer prints no traceback" "Traceback" "$out"
printf '["only one"]' >"$FAKE/answer-inventory"
out=$("$MC" --to 2>&1); rc=$?
rm -f "$FAKE/answer-inventory"
eq "an inventory of the wrong shape exits 1 without a traceback" "1 0" "$rc $(grep -c Traceback <<<"$out")"
eq "refusals change nothing" "$before" "$(snap)"

# --- 8. a project whose folder name passes 200 characters is skipped ---------
fresh
long=$(printf 'p%.0s' $(seq 1 200))
mkdir -p "$LP/$long" "$SP/$long"
out=$("$MC" --to 2>&1)
has "a long project path is reported" "skipped-long-path: $long" "$out"

# --- 9. --dry-run changes nothing on either side -----------------------------
fresh
put "$APP_M/n1.jsonl" "{}\n"
put "$APP_S/n2.jsonl" "{}\n"
put "$APP_M/c1.jsonl" "{\"cwd\":\"$LP/my_app\"}\n"
put "$APP_S/c1.jsonl" "{\"cwd\":\"$SP/my_app\"}\n{}\n"
before=$(snap)
out=$("$MC" --both --dry-run 2>&1); rc=$?
eq "--dry-run exits 0" 0 "$rc"
eq "--dry-run changes no file on either side" "$before" "$(snap)"
has "--dry-run lists the copy" "would be copied: my_app/n1.jsonl -> contabo" "$out"
has "--dry-run lists the upgrade" "would be upgraded: my_app/c1.jsonl <- contabo" "$out"

# --- 10. a second registry host, run through a symlink under PYTHONSAFEPATH=1 -
fresh
put "$APP_M/h2.jsonl" "{\"cwd\":\"$LP/my_app\"}\n"
ln -s "$MC" "$T/bin/move-conversations"
out=$(cd "$T" && PYTHONSAFEPATH=1 "$T/bin/move-conversations" --host second --to 2>&1); rc=$?
eq "--host second exits 0 through a symlink under PYTHONSAFEPATH=1" 0 "$rc"
eq "--host second writes to the second host" "{\"cwd\":\"$T/srv2/Projects/my_app\"}" \
  "$(cat "$T/srv2/.claude-work/projects/$(slug "$T/srv2/Projects/my_app")/h2.jsonl" 2>&1)"
rm "$T/bin/move-conversations"

# --- 11. raw non-UTF-8 bytes survive --------------------------------------
fresh
put "$APP_M/b1.jsonl" "{\"cwd\":\"$LP/my_app\",\"raw\":\"\\xff\\xfe\\x80\"}\n"
"$MC" --to >/dev/null 2>&1
eq "raw non-UTF-8 bytes reach the host untouched" "$(printf '%b' "{\"cwd\":\"$SP/my_app\",\"raw\":\"\\xff\\xfe\\x80\"}\n" | od -An -tx1)" "$(od -An -tx1 <"$APP_S/b1.jsonl")"

# --- 12. TOCTOU: a target that appears or changes mid-run is never clobbered --
fresh
put "$APP_M/t1.jsonl" "{\"mac\":1}\n"
printf 'mkdir -p %q; printf appeared >%q/t1.jsonl\n' "$APP_S" "$APP_S" >"$FAKE/hook-verify_to"
out=$("$MC" --to 2>&1); rc=$?
eq "--to copy target appearing mid-run exits 1" 1 "$rc"
eq "--to copy target appearing mid-run is kept" appeared "$(cat "$APP_S/t1.jsonl")"
has "--to copy conflict is named" "conflict: my_app/t1.jsonl -> contabo: changed on contabo" "$out"

fresh
put "$APP_S/t2.jsonl" "{}\n"
put "$APP_M/t2.jsonl" "{}\n{\"mac\":2}\n"
printf 'printf "{\\"host\\":9}\\n" >>%q/t2.jsonl\n' "$APP_S" >"$FAKE/hook-verify_to"
out=$("$MC" --to 2>&1); rc=$?
eq "--to upgrade target changing mid-run exits 1" 1 "$rc"
eq "--to upgrade target changing mid-run is kept" "$(printf '{}\n{"host":9}')" "$(cat "$APP_S/t2.jsonl")"

fresh
put "$APP_S/t3.jsonl" "{\"host\":3}\n"
printf 'mkdir -p %q; printf appeared >%q/t3.jsonl\n' "$APP_M" "$APP_M" >"$FAKE/hook-rsync"
out=$("$MC" --from 2>&1); rc=$?
eq "--from copy target appearing mid-run exits 1" 1 "$rc"
eq "--from copy target appearing mid-run is kept" appeared "$(cat "$APP_M/t3.jsonl")"

fresh
put "$APP_M/t4.jsonl" "{}\n"
put "$APP_S/t4.jsonl" "{}\n{\"host\":4}\n"
printf 'printf "{\\"mac\\":4}\\n" >>%q/t4.jsonl\n' "$APP_M" >"$FAKE/hook-rsync"
out=$("$MC" --from 2>&1); rc=$?
eq "--from upgrade target changing mid-run exits 1" 1 "$rc"
eq "--from upgrade target changing mid-run is kept" "$(printf '{}\n{"mac":4}')" "$(cat "$APP_M/t4.jsonl")"
has "--from upgrade conflict is named" "conflict: my_app/t4.jsonl <- contabo: changed on this Mac" "$out"

# The sender changing after the inventory is caught before anything is staged.
fresh
put "$APP_M/t5.jsonl" "{\"mac\":5}\n"
printf 'printf "{\\"more\\":1}\\n" >>%q/t5.jsonl\n' "$APP_M" >"$FAKE/hook-verify_to"
out=$("$MC" --to 2>&1); rc=$?
eq "--to sender changing mid-run exits 1" 1 "$rc"
has "--to sender changing mid-run is named" "conflict: my_app/t5.jsonl -> contabo: changed on this Mac" "$out"
eq "--to sender changing mid-run sends nothing" 0 "$(test -e "$APP_S/t5.jsonl" && echo 1 || echo 0)"

# A copy target appearing between the host's re-check and rsync: --ignore-existing
# keeps it, and the summary says so instead of "copied".
fresh
put "$APP_M/t6.jsonl" "{\"mac\":6}\n"
printf 'mkdir -p %q; printf appeared >%q/t6.jsonl\n' "$APP_S" "$APP_S" >"$FAKE/hook-rsync"
out=$("$MC" --to 2>&1); rc=$?
eq "--to copy skipped by rsync exits 1" 1 "$rc"
eq "--to copy skipped by rsync keeps the host's file" appeared "$(cat "$APP_S/t6.jsonl")"
has "--to copy skipped by rsync is a conflict" "conflict: my_app/t6.jsonl -> contabo: the host's file differs from what was sent" "$out"
lacks "--to copy skipped by rsync is not reported copied" "copied: my_app/t6.jsonl" "$out"

# rsync failing mid-batch: the summary still prints, with what did arrive, and exit 1.
fresh
put "$APP_M/f1.jsonl" "{\"mac\":7}\n"
printf '#!/usr/bin/env bash\nrsync "$@" || exit\nexit 23\n' >"$T/bin/rsync-fails"
chmod +x "$T/bin/rsync-fails"
out=$(MOVE_CONV_RSYNC=$T/bin/rsync-fails "$MC" --to 2>&1); rc=$?
eq "an rsync failure exits 1" 1 "$rc"
has "an rsync failure is listed as failed" "failed: rsync failed (exit 23)" "$out"
has "an rsync failure still prints the summary" "copied 1, upgraded 0" "$out"
lacks "an rsync failure prints no traceback" "Traceback" "$out"

# Every exit lists every file. A Mac file that vanishes before staging is failed; the rest still go.
fresh
put "$APP_M/g1.jsonl" "{\"mac\":1}\n"
put "$APP_M/g2.jsonl" "{\"mac\":2}\n"
printf 'rm %q/g1.jsonl\n' "$APP_M" >"$FAKE/hook-verify_to"
out=$("$MC" --to 2>&1); rc=$?
eq "a Mac file vanishing before staging exits 1" 1 "$rc"
has "a vanished Mac file is failed" "failed: my_app/g1.jsonl -> contabo:" "$out"
has "the other file still goes" "copied: my_app/g2.jsonl -> contabo" "$out"
eq "the other file reached the host" "{\"mac\":2}" "$(cat "$APP_S/g2.jsonl" 2>&1)"

# A confirm that fails lists each staged file as not confirmed and keeps the first error.
fresh
put "$APP_M/g3.jsonl" "{\"mac\":3}\n"
printf '[]' >"$FAKE/answer-confirm"
out=$("$MC" --to 2>&1); rc=$?
eq "a failed confirm exits 1" 1 "$rc"
has "a failed confirm lists the file" "failed: my_app/g3.jsonl -> contabo: not confirmed" "$out"
has "a failed confirm keeps its error" "bad answer from contabo: expected 1 hashes" "$out"
rm -f "$APP_S/g3.jsonl"
out=$(MOVE_CONV_RSYNC=$T/bin/rsync-fails "$MC" --to 2>&1)
has "a failed confirm after an rsync failure keeps the rsync error" "failed: rsync failed (exit 23)" "$out"
lacks "a failed confirm after an rsync failure drops the later error" "bad answer from contabo" "$out"
rm -f "$FAKE/answer-confirm"

# --both: a push failure still runs pull, and both directions are listed.
fresh
put "$APP_M/g4.jsonl" "{\"mac\":4}\n"
put "$APP_S/g5.jsonl" "{\"host\":5}\n"
out=$(MOVE_CONV_RSYNC=$T/bin/rsync-fails "$MC" --both 2>&1); rc=$?
eq "--both with failing rsync exits 1" 1 "$rc"
has "--both lists the push file" "copied: my_app/g4.jsonl -> contabo" "$out"
has "--both still pulls after a push failure" "copied: my_app/g5.jsonl <- contabo" "$out"

# --from: files that never arrived after an rsync failure are listed.
fresh
put "$APP_S/g6.jsonl" "{\"host\":6}\n"
printf '#!/usr/bin/env bash\nexit 23\n' >"$T/bin/rsync-dead"
chmod +x "$T/bin/rsync-dead"
out=$(MOVE_CONV_RSYNC=$T/bin/rsync-dead "$MC" --from 2>&1); rc=$?
eq "--from with a dead rsync exits 1" 1 "$rc"
has "--from lists a file that never arrived" "failed: my_app/g6.jsonl <- contabo: not fetched" "$out"

# --- 13. macOS /usr/bin/rsync (openrsync) both ways --------------------------
if [[ -x /usr/bin/rsync && $(uname -s) == Darwin ]]; then
  fresh
  put "$APP_M/o1.jsonl" "{\"cwd\":\"$LP/my_app\"}\n"
  put "$APP_S/o2/subagents/a.jsonl" "{\"cwd\":\"$SP/my_app\"}\n"
  out=$(MOVE_CONV_RSYNC=/usr/bin/rsync "$MC" --both 2>&1); rc=$?
  eq "/usr/bin/rsync --both exits 0" 0 "$rc"
  eq "/usr/bin/rsync sends to the host" "{\"cwd\":\"$SP/my_app\"}" "$(cat "$APP_S/o1.jsonl" 2>&1)"
  eq "/usr/bin/rsync brings a subagent back" "{\"cwd\":\"$LP/my_app\"}" "$(cat "$APP_M/o2/subagents/a.jsonl" 2>&1)"
else
  printf 'skip /usr/bin/rsync rows: not macOS\n'
fi

# --- 14. normalisation: a root straddling a 64 KB chunk is still one token ---
out=$(python3 - "$IT/connect" "$T" <<'PY'
import hashlib, re, sys
sys.path.insert(0, sys.argv[1])
import conv_remote as cs
import conv_sync
def expect(data, roots):
    ordered = sorted({r.encode() for r in roots}, key=len, reverse=True)
    return hashlib.sha256(re.sub(b"|".join(map(re.escape, ordered)), cs.SENTINEL, data)).hexdigest()
for roots in (["/Users/alice/Projects", "/home/alice/Projects"], ["/r/Projects", "/r/Projects2"]):
    for root in roots:
        # Across the 64 KB boundary at every split point, and within a file's last bytes.
        cases = [b"x" * (cs.CHUNK - offset) + root.encode() + b"/app\n" + b"y" * 10 for offset in range(1, len(root))]
        for data in cases + [b"{}" + root.encode() + b"\n", b"x" * cs.CHUNK + root.encode()]:
            path = f"{sys.argv[2]}/straddle"
            open(path, "wb").write(data)
            got = cs.normalized_digest(path, cs.Roots(roots)).norm_sha
            if got != expect(data, roots):
                print(f"MISMATCH {roots} {root} in a file of {len(data)} bytes")
program = conv_sync.remote_program({"op": "confirm"}).decode()
source = open(f"{sys.argv[1]}/conv_remote.py").read()
if not program.startswith(source) or program[len(source):] != "\nserve('{\"op\": \"confirm\"}')\n":
    print("the host program is not exactly conv_remote.py and one serve call")
for mac_only in ("classify_pair", "ClassifyContext", "carry_bytes", "slug_of", "answer_of"):
    if mac_only in program:
        print(f"the host program carries Mac-only code: {mac_only}")
print("done")
PY
)
eq "every root straddling the chunk boundary normalises as one token" done "$out"

((fails == 0)) && echo "move-conversations tests passed" || { echo "$fails move-conversations tests failed" >&2; exit 1; }
