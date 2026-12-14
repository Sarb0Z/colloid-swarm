#!/usr/bin/env bash
# Tests for connect/rem and the install that links it, with stand-ins for ssh,
# mosh, Tailscale and code, a registry of two hosts and a scratch HOME. Seam:
# the argv each stand-in receives and the files rem leaves in its state folder.
# Catches a wrong mosh command line or quoting, a second ssh master from
# concurrent tabs, a restore that loses its host, a stale lock that blocks every
# tab, and an installer that writes the profile with the wrong home or changes
# something under --check. Misses real mosh, ssh and iTerm2.
set -uo pipefail
unset ITERM_SESSION_ID

IT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
REM=$IT/connect/rem
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2] in [$3]"; fi; }

cat >"$T/registry.json" <<'JSON'
[{"name": "contabo", "ssh": "contabo-ts", "home": "/home/openclawops"},
 {"name": "second", "ssh": "second-ts", "home": "/home/two"}]
JSON
cat >"$T/tailscale" <<'STUB'
#!/usr/bin/env bash
# FAKE_TS_AFTER=n: Starting for the first n polls, then FAKE_TS (default Running).
state=${FAKE_TS:-Running}
if [[ -n ${FAKE_TS_AFTER:-} ]]; then
  n=$(($(cat "$FAKE_DIR/polls" 2>/dev/null || echo 0) + 1))
  echo "$n" >"$FAKE_DIR/polls"
  ((n <= FAKE_TS_AFTER)) && state=Starting
fi
printf '{"BackendState": "%s"}\n' "$state"
STUB
# ssh: `-O check` succeeds once the master file exists; `-fN` makes it after a
# pause (the first one fails instead when $FAKE_DIR/fail-once exists); any other
# call is a remote command, logged and answered.
cat >"$T/ssh" <<'STUB'
#!/usr/bin/env bash
if [[ $1 == -O ]]; then
  [[ -e $FAKE_DIR/master ]]
  exit
fi
if [[ $* == *-fN* ]]; then
  echo "master $*" >>"$FAKE_DIR/ssh.log"
  if [[ -e $FAKE_DIR/fail-once ]]; then
    rm "$FAKE_DIR/fail-once"
    sleep 0.3
    exit 255
  fi
  sleep "${FAKE_OPEN_SLEEP:-0.6}"
  touch "$FAKE_DIR/master"
  exit 0
fi
echo "call $*" >>"$FAKE_DIR/ssh.log"
case $* in
  *--sessions*) printf 'alpha\t1\tidle\nbeta\t0\twaiting\n' ;;
  *--path*) echo "/home/openclawops/Projects/group/widget" ;;
esac
STUB
cat >"$T/mosh" <<'STUB'
#!/usr/bin/env bash
{ echo "title=${MOSH_TITLE_NOPREFIX:-}"; printf '%s\n' "$@"; echo "--end"; } >>"$FAKE_DIR/mosh.log"
STUB
cat >"$T/code" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$FAKE_DIR/code.log"
STUB
# A sleep that is quick and logs its argument, so a wait's length is countable.
cat >"$T/nap" <<'STUB'
#!/usr/bin/env bash
echo "$1" >>"$FAKE_DIR/nap.log"
sleep 0.02
STUB
chmod +x "$T/tailscale" "$T/ssh" "$T/mosh" "$T/code" "$T/nap"

export FAKE_DIR=$T/fake REM_HOSTS=$T/registry.json REM_TAILSCALE=$T/tailscale REM_SSH=$T/ssh \
  REM_MOSH=$T/mosh REM_CODE=$T/code REM_STATE=$T/state
fresh() { rm -rf "$FAKE_DIR" "$REM_STATE"; mkdir -p "$FAKE_DIR"; }
mosh_words() { tr '\n' ' ' <"$FAKE_DIR/mosh.log"; }
nl=$'\n'

server_words="--experimental-remote-ip=remote --bind-server=ssh --server=MOSH_SERVER_NETWORK_TMOUT=259200 mosh-server"

# --- the registry ---------------------------------------------------------------
fresh
"$REM" alpha >/dev/null 2>&1
eq "the first registry entry is the default" \
  "title=1 $server_words contabo-ts -- /home/openclawops/.local/bin/tmux-project-picker --label contabo --attach alpha --end " "$(mosh_words)"
eq "a bare rem passes no --attach" "title=1 $server_words contabo-ts -- /home/openclawops/.local/bin/tmux-project-picker --label contabo --end " \
  "$(fresh; "$REM" >/dev/null 2>&1; mosh_words)"
fresh
"$REM" --host second alpha >/dev/null 2>&1
has "--host picks that host, its ssh name and home" "second-ts -- /home/two/.local/bin/tmux-project-picker --label second --attach alpha" "$(mosh_words)"
fresh
out=$("$REM" --host nowhere 2>&1); rc=$?
eq "an unknown host exits 2" 2 "$rc"
has "an unknown host lists the names" "contabo second" "$out"
eq "an unknown host runs nothing" "" "$(ls "$FAKE_DIR")"

# --- Tailscale ------------------------------------------------------------------
fresh
out=$(FAKE_TS=Stopped "$REM" alpha 2>&1); rc=$?
eq "Tailscale not running: exit 1" 1 "$rc"
has "Tailscale not running: says so" "Tailscale is not running" "$out"
eq "Tailscale not running: no ssh and no mosh" "" "$(ls "$FAKE_DIR")"

fresh
out=$(FAKE_TS_AFTER=3 REM_SLEEP=$T/nap ITERM_SESSION_ID=w0t0p0:GUID-TS "$REM" --restore 2>&1); rc=$?
eq "--restore waits for Tailscale to be Running, then connects" "0 4 1" "$rc $(<"$FAKE_DIR/polls") $(grep -c '^--end' "$FAKE_DIR/mosh.log")"
fresh
out=$(FAKE_TS=Stopped REM_SLEEP=$T/nap ITERM_SESSION_ID=w0t0p0:GUID-TS "$REM" --restore 2>&1); rc=$?
eq "--restore never Running: fails after 30 one-second steps" "1 30" "$rc $(grep -c '^1$' "$FAKE_DIR/nap.log")"
has "--restore never Running: says so" "Tailscale is not running" "$out"
fresh
FAKE_TS=Stopped REM_SLEEP=$T/nap "$REM" alpha >/dev/null 2>&1
eq "outside --restore Tailscale is not waited for" "" "$(cat "$FAKE_DIR/nap.log" 2>/dev/null)"

# --- the arguments mosh gets ----------------------------------------------------
fresh
"$REM" "my proj's \$x" >/dev/null 2>&1
eq "a project with spaces and quotes is one argv word" "--attach${nl}my proj's \$x${nl}--end" "$(tail -n 3 "$FAKE_DIR/mosh.log")"
fresh
ITERM_SESSION_ID=w0t2p0:GUID-AAA "$REM" alpha >/dev/null 2>&1
has "--tab carries the GUID after the colon" "--label contabo --tab GUID-AAA --attach alpha" "$(mosh_words)"
eq "the tab's host is recorded" "contabo" "$(cat "$REM_STATE/tab-GUID-AAA")"

# --- launchd's PATH -------------------------------------------------------------
# iTerm2 runs the profile's command with launchd's PATH, which lacks Homebrew's
# folders, where mosh lives; mosh then finds mosh-client on the PATH it inherits.
fresh
mkdir -p "$T/brew"
cat >"$T/brew/mosh" <<'STUB'
#!/usr/bin/env bash
echo "client=$(command -v mosh-client)" >>"$FAKE_DIR/mosh.log"
STUB
printf '#!/bin/sh\n' >"$T/brew/mosh-client"
chmod +x "$T/brew/mosh" "$T/brew/mosh-client"
env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin FAKE_DIR="$FAKE_DIR" REM_HOSTS="$REM_HOSTS" \
  REM_TAILSCALE="$REM_TAILSCALE" REM_SSH="$REM_SSH" REM_STATE="$REM_STATE" \
  REM_BREW_BINS="$T/absent $T/brew" "$REM" alpha >/dev/null 2>&1
eq "under launchd's PATH rem finds mosh in a Homebrew folder, and mosh finds mosh-client" \
  "client=$T/brew/mosh-client" "$(cat "$FAKE_DIR/mosh.log" 2>/dev/null)"

# --- one master for six tabs ----------------------------------------------------
fresh
for i in 1 2 3 4 5 6; do ITERM_SESSION_ID=w0t${i}p0:G$i "$REM" alpha >/dev/null 2>&1 & done
wait
eq "six concurrent starts open one master" 1 "$(grep -c '^master' "$FAKE_DIR/ssh.log")"
has "the master open carries a ConnectTimeout" "-o ConnectTimeout=20 -fN contabo-ts" "$(grep '^master' "$FAKE_DIR/ssh.log")"
eq "all six tabs reach mosh" 6 "$(grep -c '^--end' "$FAKE_DIR/mosh.log")"
[[ ! -e $REM_STATE/master-contabo.lock ]] && ok "the lock folder is gone after the master" || bad "the lock folder stayed"

fresh
mkdir -p "$REM_STATE/master-contabo.lock"
touch -t 202001010000 "$REM_STATE/master-contabo.lock"
"$REM" alpha >/dev/null 2>&1
eq "a lock folder older than 30 s with no pid is stale: the master opens" 1 "$(grep -c '^master' "$FAKE_DIR/ssh.log")"

# A lock's id file is "<pid> <start time>". A dead holder: a process that has exited.
true & dead=$!
wait "$dead"
fresh
mkdir -p "$REM_STATE/master-contabo.lock"
echo "$dead Thu Jan  1 00:00:00 2015" >"$REM_STATE/master-contabo.lock/id"
touch -t 202001010000 "$REM_STATE/master-contabo.lock"
for i in 1 2 3 4 5 6; do ITERM_SESSION_ID=w0t${i}p0:G$i "$REM" alpha >/dev/null 2>&1 & done
wait
eq "six starts with a stale lock open exactly one master" 1 "$(grep -c '^master' "$FAKE_DIR/ssh.log")"
eq "...and all six reach mosh" 6 "$(grep -c '^--end' "$FAKE_DIR/mosh.log")"
ls "$REM_STATE" | grep -q 'lock' && bad "a lock or renamed lock stayed: $(ls "$REM_STATE")" || ok "...and no lock or renamed lock stays"

sleep 30 & live=$!
fresh
mkdir -p "$REM_STATE/master-contabo.lock"
echo "$live $(ps -o lstart= -p "$live" | sed 's/^ *//; s/ *$//')" >"$REM_STATE/master-contabo.lock/id"
touch -t 202001010000 "$REM_STATE/master-contabo.lock"
REM_SLEEP=true "$REM" alpha >/dev/null 2>&1; rc=$?
eq "an old lock whose holder is alive (pid and start time match) is not broken" "1 0" "$rc $(grep -c '^master' "$FAKE_DIR/ssh.log" 2>/dev/null || echo 0)"

# The same pid with another start time: the pid was reused. Broken at once, however young the lock.
fresh
mkdir -p "$REM_STATE/master-contabo.lock"
echo "$live Thu Jan  1 00:00:00 2015" >"$REM_STATE/master-contabo.lock/id"
"$REM" alpha >/dev/null 2>&1; rc=$?
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null
eq "a lock whose pid is another process (start time differs) is broken at once: one master" "0 1" "$rc $(grep -c '^master' "$FAKE_DIR/ssh.log")"

# A holder killed while it holds the lock removes it, then exits with the signal's status.
fresh
FAKE_OPEN_SLEEP=2 "$REM" alpha >/dev/null 2>&1 & pid=$!
sleep 0.5
kill -TERM "$pid"; wait "$pid"; rc=$?
eq "SIGTERM while holding the lock: status 143, lock removed" "143 " "$rc $(ls "$REM_STATE" | grep lock)"

fresh
touch "$FAKE_DIR/fail-once"
began=$SECONDS
for i in 1 2; do ITERM_SESSION_ID=w0t${i}p0:G$i REM_SLEEP=$T/nap "$REM" alpha >/dev/null 2>&1 & sleep 0.1; done
wait
((SECONDS - began <= 2)) && ok "...and within about a second of the holder giving up" || bad "...the waiter took $((SECONDS - began)) s"
eq "a waiter whose holder failed opens the master itself (the holder's tab fails, the waiter's connects)" "2 1" "$(grep -c '^master' "$FAKE_DIR/ssh.log") $(grep -c '^--end' "$FAKE_DIR/mosh.log")"

# A slow holder that is alive: waiters outlast the old 10 s (50 naps at 0.02 s here is
# about 3 s of a 30 s budget, the open takes 2 s).
fresh
for i in 1 2 3; do FAKE_OPEN_SLEEP=2 ITERM_SESSION_ID=w0t${i}p0:G$i REM_SLEEP=$T/nap "$REM" alpha >/dev/null 2>&1 & sleep 0.1; done
wait
eq "waiters of a slow live holder do not fail early: one master, three tabs" "1 3" "$(grep -c '^master' "$FAKE_DIR/ssh.log") $(grep -c '^--end' "$FAKE_DIR/mosh.log")"

fresh
mkdir -p "$REM_STATE/master-contabo.lock"
out=$(REM_SLEEP=true "$REM" alpha 2>&1); rc=$?
eq "a fresh lock with no master: the wait ends in exit 1" 1 "$rc"
has "a failed wait says why" "no ssh connection to contabo-ts" "$out"
eq "a fresh lock is not broken" 0 "$(grep -c '^master' "$FAKE_DIR/ssh.log" 2>/dev/null || echo 0)"

# --- restore --------------------------------------------------------------------
fresh
mkdir -p "$REM_STATE"
echo second >"$REM_STATE/tab-GUID-R1"
ITERM_SESSION_ID=w0t0p0:GUID-R1 "$REM" --restore >/dev/null 2>&1
has "restore uses the recorded host, passes --tab, no --attach" "second-ts -- /home/two/.local/bin/tmux-project-picker --label second --tab GUID-R1 --end" "$(mosh_words)"
ITERM_SESSION_ID=w0t0p0:GUID-NEW "$REM" --restore >/dev/null 2>&1
has "restore with no record uses the default host" "--label contabo --tab GUID-NEW --end" "$(mosh_words)"
eq "restore logs the host used, with or without a record (D10)" "restore GUID-R1: host second${nl}restore GUID-NEW: no record, host contabo" "$(cat "$REM_STATE/rem.log")"
eq "a restore records the host it used" "contabo" "$(cat "$REM_STATE/tab-GUID-NEW")"
"$REM" --restore --host second >/dev/null 2>&1; eq "--restore with --host is a usage error" 2 "$?"

# --- pruning --------------------------------------------------------------------
fresh
mkdir -p "$REM_STATE"
echo contabo >"$REM_STATE/tab-OLD"
echo contabo >"$REM_STATE/tab-YOUNG"
touch -t 202001010000 "$REM_STATE/tab-OLD"
"$REM" alpha >/dev/null 2>&1
eq "records older than 30 days are pruned, newer stay" "tab-YOUNG" "$(ls "$REM_STATE" | grep '^tab-')"

# --- --list and --code ----------------------------------------------------------
fresh
out=$("$REM" --list 2>&1)
eq "--list prints the picker's lines" "alpha	1	idle${nl}beta	0	waiting" "$out"
eq "--list is one ssh call running --sessions" "call contabo-ts -- /home/openclawops/.local/bin/tmux-project-picker --sessions " "$(grep '^call' "$FAKE_DIR/ssh.log")"
fresh
"$REM" --code clear >/dev/null 2>&1
eq "--code opens the folder URI" "--folder-uri${nl}vscode-remote://ssh-remote+contabo-ts/home/openclawops/Projects/group/widget" "$(cat "$FAKE_DIR/code.log")"
eq "--code is one ssh call running --path" "call contabo-ts -- /home/openclawops/.local/bin/tmux-project-picker --path clear " "$(grep '^call' "$FAKE_DIR/ssh.log")"

fresh
"$REM" --code "a b" >/dev/null 2>&1
eq "--code quotes a project with a space for the remote shell" "call contabo-ts -- /home/openclawops/.local/bin/tmux-project-picker --path a\\ b " "$(grep '^call' "$FAKE_DIR/ssh.log")"

# --- the install ----------------------------------------------------------------
# install.sh also installs the phone link: stand-ins for launchctl and signal-cli.
printf '#!/bin/sh\n' >"$T/signal-cli"
chmod +x "$T/signal-cli"
export PHONE_LINK_LAUNCHCTL=$IT/tests/fake-launchctl FAKE_LAUNCHCTL_STATE=$T/launchd PHONE_LINK_SIGNAL_CLI=$T/signal-cli
H="$T/home with space"
mkdir -p "$H/.claude"
tree() { (cd "$1" && find . \( -type f -o -type l \) | LC_ALL=C sort | tr '\n' ' '); }
before=$(tree "$H")
profile="$H/Library/Application Support/iTerm2/DynamicProfiles/dev-server.json"
out=$(HOME=$H "$IT/install.sh" --check 2>&1)
eq "install --check changes nothing" "$before" "$(tree "$H")"
has "install --check names the rem link" "would: linked: $H/.local/bin/rem -> $IT/connect/rem" "$out"
has "install --check names the profile" "would: profile written: $profile" "$out"
HOME=$H "$IT/install.sh" >/dev/null 2>&1; eq "install exits 0" 0 "$?"
eq "install links rem to the connect script" "$IT/connect/rem" "$(readlink "$H/.local/bin/rem")"
# iTerm2 splits Command (NSStringITerm.m
# componentsBySplittingStringWithQuotesAndBackslashEscaping) shell-like for
# spaces and quotes, as shlex does; it differs on backslashes.
eq "the profile's command parses to rem under the real home, then --restore" "$H/.local/bin/rem|--restore" \
  "$(python3 -I -c 'import json, shlex, sys; print("|".join(shlex.split(json.load(open(sys.argv[1]))["Profiles"][0]["Command"])))' "$profile")"
eq "no staging file is left beside the profile" "" \
  "$(ls -A "$H/Library/Application Support/iTerm2" | grep -v '^DynamicProfiles$')"
eq "the profile keeps its GUID and the D5 and D6 keys" "3AFFB0DC-D6F9-4461-B7A4-1B7CC0B23C3E true false true true false false 2 true" \
  "$(jq -r '.Profiles[0] | [.Guid, .["BM Growl"], .["Send Bell Alert"], .["Show Bell Icon"], .["Silence Bell"], .["Visual Bell"], .["Flashing Bell"], .["Option Key Sends"], .["Mouse Reporting"]] | join(" ")' "$profile")"
# The profile's key map. iTerm2 handles a key the profile maps before any menu
# shortcut (iTermApplication.m), and a child profile's Keyboard Map replaces
# Main's, so the map carries Main's entries itself (debt: dev-server-keymap-copy).
# In a server tab, iTerm2's
# split keys send tmux's (prefix C-a, then | - arrow z), ⌘← sends C-a twice
# (tmux passes one C-a on: start of line), and ⇧Enter sends ⌥Enter, the new
# line mosh can carry.
keymap=(
  "0x2f-0x100000=29:102A7333-1546-4C64-9264-F5822A0CD949" # Main: ⌘/ opens the sheet
  "0x44-0x120000=11:0x1 0x2d"                             # ⌘⇧D: C-a -
  "0x64-0x100000=11:0x1 0x7c"                             # ⌘D: C-a |
  "0x7f-0x100000=11:0x15"                                 # Main: ⌘⌫
  "0x7f-0x80000=11:0x1b 0x7f"                             # Main: ⌥⌫
  "0xd-0x120000=11:0x1 0x7a"                              # ⌘⇧Enter: C-a z
  "0xd-0x20000=11:0x1b 0xd"                               # ⇧Enter: ⌥Enter
  "f700-0x380000=11:0x1 0x1b 0x5b 0x41"                   # ⌘⌥↑: C-a ↑
  "f701-0x380000=11:0x1 0x1b 0x5b 0x42"                   # ⌘⌥↓: C-a ↓
  "f702-0x280000=10:b"                                    # Main: ⌥←
  "f702-0x300000=11:0x1 0x1"                              # ⌘←: C-a C-a, Main's own key
  "f702-0x380000=11:0x1 0x1b 0x5b 0x44"                   # ⌘⌥←: C-a ←
  "f703-0x280000=10:f"                                    # Main: ⌥→
  "f703-0x300000=11:0x5"                                  # Main: ⌘→
  "f703-0x380000=11:0x1 0x1b 0x5b 0x43"                   # ⌘⌥→: C-a →
  "f728-0x0=11:0x4"                                       # Main: fn⌫
  "f728-0x80000=10:d"                                     # Main: ⌥fn⌫
)
eq "the profile's key map: Main's keys and the server-tab keys, each once" "$(printf '%s\n' "${keymap[@]}")" \
  "$(jq -r '.Profiles[0]["Keyboard Map"] | to_entries[] | "\(.key)=\(.value.Action):\(.value.Text)"' "$profile" | LC_ALL=C sort)"
out=$(HOME=$H "$IT/install.sh" 2>&1)
has "a second install leaves the profile and the link alone" "unchanged: $profile" "$out"

((fails == 0)) && echo "rem tests passed" || { echo "$fails rem tests failed" >&2; exit 1; }
