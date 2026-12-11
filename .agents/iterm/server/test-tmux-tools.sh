#!/usr/bin/env bash
# Tests for tmux-project-picker and tmux-claude-status against a real tmux on an
# isolated socket (TMUX_TMPDIR in a scratch folder; the user's own tmux server is
# never touched). fzf is a stand-in that logs its arguments and input; the
# picker's attach and switch-client calls go through a tmux shim that logs them
# and runs the attach detached, because the tests have no terminal to attach;
# one row (real client) attaches a real client, whose terminal is a pane of a
# second scratch server.
# The Claude process is a copy of bash named "claude" that runs each hook the
# way Claude Code does (sh -c <command>, JSON on stdin), so the tools'
# process-tree walk is the real one. No test seam exists in the tools.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
PICKER=$HERE/tmux-project-picker
STATUS=$HERE/tmux-claude-status

for need in tmux jq; do
  command -v "$need" >/dev/null || {
    echo "test-tmux-tools.sh needs $need on PATH" >&2
    exit 1
  }
done

T=$(mktemp -d)
TT=$(mktemp -d /tmp/tct.XXXXXX) # tmux socket folder: socket paths are length-limited
REAL_TMUX=$(command -v tmux)
BASH_BIN=$(command -v bash)
export HOME=$T/home TMUX_TMPDIR=$TT
unset TMUX TMUX_PANE
mkdir -p "$HOME" "$T/shim" "$T/fake"

(
  sleep 180
  echo "test-tmux-tools.sh: watchdog timeout" >&2
  kill -TERM $$
) &
WATCHDOG=$!
cleanup() {
  chmod -R u+rwx "$T/home/Projects/locked" 2>/dev/null || true
  "$REAL_TMUX" -L outer kill-server 2>/dev/null || true
  pkill -P "$WATCHDOG" 2>/dev/null || true # its sleep would hold a pipe open
  kill "$WATCHDOG" 2>/dev/null || true
  "$REAL_TMUX" kill-server 2>/dev/null || true
  pkill -f "$T/fake" 2>/dev/null || true
  # A hook job a killed server started can still be writing into $HOME for a
  # moment; under load rm then fails with "Directory not empty". Retry for up
  # to 2 s; the last attempt still fails the run if the folders stay.
  for _ in {1..20}; do
    rm -rf "$T" "$TT" 2>/dev/null && return 0
    sleep 0.1
  done
  rm -rf "$T" "$TT"
}
trap cleanup EXIT

fails=0
passes=0
ok() {
  printf 'ok   %s\n' "$1"
  passes=$((passes + 1))
}
bad() {
  printf 'FAIL %s\n' "$1" >&2
  fails=$((fails + 1))
}
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2] in: $3"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: unexpected [$2] in: $3"; fi; }

tm() { "$REAL_TMUX" "$@"; }

# ---------------------------------------------------------------- fixtures
mkdir -p "$HOME/Projects"/{locked/data,alpha,alphabet,my.app,"ver:1",notrepo,x/shared,y/shared,Group/deepproj/vendor/inner,tall/a/b/leaf,Beta}
for d in alpha alphabet my.app "ver:1" x/shared y/shared Group/deepproj Group/deepproj/vendor/inner tall/a/b/leaf; do
  mkdir -p "$HOME/Projects/$d/.git"
done
printf 'gitdir: /elsewhere\n' >"$HOME/Projects/Beta/.git"

chmod 000 "$HOME/Projects/locked/data" # an unreadable folder is not a project

cat >"$T/shim/fzf" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FZF_LOG"
input=$(cat)
printf '%s\n' "$input" >"$FZF_LOG.in"
[[ -n ${FZF_PICK:-} ]] || exit 130
grep -m1 "^$FZF_PICK" <<<"$input"
SH
cat >"$T/shim/tmux" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$T/tmux.log"
case \$1 in
  attach-session | switch-client) exit 0 ;;
esac
if [[ \$1 == new-session && \$2 == -A ]]; then
  name=\$4
  path=\$6
  "$REAL_TMUX" has-session -t "=\$name" 2>/dev/null || "$REAL_TMUX" new-session -d -s "\$name" -c "\$path"
  shift 6
  if [[ \${1:-} == ';' ]]; then shift; exec "$REAL_TMUX" "\$@"; fi
  exit 0
fi
exec "$REAL_TMUX" "\$@"
SH
chmod +x "$T/shim/fzf" "$T/shim/tmux"
export FZF_LOG=$T/fzf.log

# The Claude stand-in: a copy of bash named "claude" running body.sh, which reads
# one JSON line per event from a fifo and runs the hook like Claude Code does.
cp "$BASH_BIN" "$T/fake/claude"
cat >"$T/fake/body.sh" <<'SH'
in=$1 ack=$2 pidfile=$3
echo $$ >"$pidfile"
while IFS= read -r line <"$in"; do
  printf '%s' "$line" | sh -c "$STATUS" 2>>"$HOOK_ERR"
  echo >"$ack"
done
SH
cat >"$T/fake/launch.sh" <<SH
#!/bin/sh
exec "$T/fake/claude" "$T/fake/body.sh" "\$@"
SH
chmod +x "$T/fake/launch.sh"
export STATUS HOOK_ERR=$T/hook.err
: >"$HOOK_ERR"

tm -f /dev/null new-session -d -s base -x 80 -y 24
SOCKINFO=$(tm display-message -p '#{socket_path},#{pid},0')

picker() { env -u TMUX PATH="$T/shim:$PATH" "$PICKER" "$@"; }
picker_in() { env TMUX="$SOCKINFO" PATH="$T/shim:$PATH" "$PICKER" "$@"; }
tool() { env TMUX="$SOCKINFO" "$STATUS" "$@"; }
tlog() { cat "$T/tmux.log" 2>/dev/null || true; }
tlog_reset() { : >"$T/tmux.log"; }
fzf_reset() { rm -f "$FZF_LOG" "$FZF_LOG.in"; }

# ---------------------------------------------------------------- picker: matching
P=$HOME/Projects
rc=0
out=$(picker --path alpha 2>&1) || rc=$?
eq "unreadable folder: the listing goes on (rc)" 0 "$rc"
eq "unreadable folder: the listing goes on (path)" "$P/alpha" "$out"
eq "path: exact name" "$P/alpha" "$(picker --path alpha)"
eq "path: one case-insensitive prefix" "$P/Beta" "$(picker --path bet)"
eq "path: a project at depth 2" "$P/Group/deepproj" "$(picker --path DEEP)"
eq "path: dots and colons become underscores" "$P/my.app" "$(picker --path my_app)"
eq "path: colon folder" "$P/ver:1" "$(picker --path ver_1)"

rc=0
out=$(picker --path alph 2>&1) || rc=$?
eq "path: several matches exit 1" 1 "$rc"
has "path: several matches are listed" alphabet "$out"

rc=0
out=$(picker --path zzz 2>&1) || rc=$?
eq "path: no match exits 1" 1 "$rc"
list=$out
has "none: lists a project" Beta "$list"
has "none: lists a nested project" deepproj "$list"
lacks "projects: project inside a project is ignored" inner "$list"
lacks "projects: depth 4 is ignored" "leaf" "$list"
lacks "projects: folder without .git is ignored" notrepo "$list"
has "D7: first shared name" x_shared "$list"
has "D7: second shared name" y_shared "$list"
rc=0
picker --path shared >/dev/null 2>&1 || rc=$?
eq "D7: the bare shared name no longer matches" 1 "$rc"
eq "D7: x_shared path" "$P/x/shared" "$(picker --path x_shared)"
has "names: dot replaced" my_app "$list"

# ---------------------------------------------------------------- picker: attach
tlog_reset
fzf_reset
picker --attach alpha
has "attach exact: new-session -A with the project path" "new-session -A -s alpha -c $P/alpha" "$(tlog)"
[[ ! -f $FZF_LOG ]] && ok "attach exact: no fzf" || bad "attach exact: fzf ran"
tm has-session -t =alpha 2>/dev/null && ok "attach exact: session created" || bad "attach exact: no session alpha"

tlog_reset
picker --attach deep
has "attach one prefix: Group/deepproj" "new-session -A -s deepproj -c $P/Group/deepproj" "$(tlog)"
[[ ! -f $FZF_LOG ]] && ok "attach one prefix: no fzf" || bad "attach one prefix: fzf ran"

tlog_reset
FZF_PICK=alphabet picker --attach alph
has "attach several: fzf gets the query" "--query alph" "$(cat "$FZF_LOG")"
has "attach several: fzf lists the matches" alphabet "$(cat "$FZF_LOG.in")"
lacks "attach several: fzf lists only the matches" Beta "$(cat "$FZF_LOG.in")"
has "attach several: the pick attaches" "new-session -A -s alphabet" "$(tlog)"

rc=0
tlog_reset
out=$(picker --attach nope 2>&1) || rc=$?
eq "attach none: exit 1" 1 "$rc"
has "attach none: lists projects" Beta "$out"
lacks "attach none: no attach" "new-session" "$(tlog)"

picker --attach alpha --label contabo
eq "label: @dev_host set" contabo "$(tm show-options -gv @dev_host)"

tlog_reset
picker_in --attach Beta
has "inside tmux: switch-client" "switch-client -t =Beta" "$(tlog)"
tm has-session -t =Beta 2>/dev/null && ok "inside tmux: session created detached" || bad "inside tmux: no session Beta"
lacks "inside tmux: no attach" "new-session -A" "$(tlog)"

tlog_reset
FZF_PICK=my_app picker_in
has "inside tmux, no argument: fzf pick switches" "switch-client -t =my_app" "$(tlog)"

# no argument outside tmux: most recent session, else fzf
sleep 1.1
tm new-session -d -s late
tlog_reset
picker
has "no argument: attaches the most recent session" "attach-session -t =late" "$(tlog)"

# ---------------------------------------------------------------- picker: --sessions
tm new-window -d -t alpha: -n w2
tm set-option -w -t alpha:0 @claude_state idle
tm set-option -w -t alpha:w2 @claude_state waiting
tm set-option -w -t Beta: @claude_state working
sessions=$(picker --sessions)
has "sessions: highest state wins" "$(printf 'alpha\t0\twaiting')" "$sessions"
has "sessions: working" "$(printf 'Beta\t0\tworking')" "$sessions"
has "sessions: no state is empty" "$(printf 'late\t0\t')" "$sessions"
tm set-option -w -u -t alpha:0 @claude_state
tm set-option -w -u -t alpha:w2 @claude_state
tm set-option -w -u -t Beta: @claude_state
# a name with ":" and "." (tmux 3.8 keeps the colon; 3.4 changes it): the name is the last field
tm new-session -d -s 'a:b.c'
odd=$(tm list-sessions -F '#{session_name}' | grep '^a.b' | head -n 1)
odd_win=$(tm list-windows -a -F '#{window_id} #{session_name}' | awk -v n="$odd" 'substr($0, index($0, " ") + 1) == n { print $1; exit }')
tm set-option -w -t "$odd_win" @claude_state working
has "sessions: odd name with its state" "$(printf '%s\t0\tworking' "$odd")" "$(picker --sessions)"
tm kill-window -t "$odd_win"
# a name ending in ":" (kept by tmux 3.8, changed by 3.4) keeps its last character
tm new-session -d -s 'foo:'
colon=$(tm list-sessions -F '#{session_name}' | grep '^foo' | head -n 1)
colon_win=$(tm list-windows -a -F '#{window_id} #{session_name}' | awk -v n="$colon" 'substr($0, index($0, " ") + 1) == n { print $1; exit }')
tm set-option -w -t "$colon_win" @claude_state idle
has "sessions: a name ending in a colon round-trips" "$(printf '%s\t0\tidle' "$colon")" "$(picker --sessions)"
tm kill-session -t "$colon"

# ---------------------------------------------------------------- picker: --tab and --record
TABS=$HOME/.local/state/server-tabs

# A real pty: the picker runs in a pane (outside "tmux" for itself) so tty works.
tm kill-session -t Beta
sleep 1.1 # Beta, created next, is then the most recent session
tm new-window -d -t base: -n tabrun "env -u TMUX PATH='$T/shim:$PATH' '$PICKER' --tab TAB1 --attach Beta --label contabo; touch '$T/tabrun.done'"
for _ in $(seq 50); do [[ -f $T/tabrun.done ]] && break || sleep 0.1; done
eq "tab attach: session recorded" Beta "$(cat "$TABS/TAB1" 2>/dev/null || true)"
tty_map=$(find "$TABS" -name 'tty.*' | head -n 1)
read -r map_tab map_pid <"$tty_map"
eq "tab attach: the map names the tab" TAB1 "$map_tab"
[[ $map_pid =~ ^[0-9]+$ ]] && ok "tab attach: the map holds the picker's pid" || bad "tab attach: map pid [$map_pid]"
for badtab in 'a/../b' 'x y' ''; do
  rc=0
  out=$(picker --tab "$badtab" 2>&1) || rc=$?
  eq "tab id [$badtab]: only letters, digits and - are accepted" "2 1" "$rc $([[ $out == usage:* ]] && echo 1 || echo 0)"
done
[[ $(picker --tab "A1-b" --path alpha) == "$P/alpha" ]] && ok "tab id: letters, digits and - pass" || bad "tab id: a valid id was refused"
rc=0
picker --record /dev/pts/999 gamma || rc=$?
eq "record: unknown tty exits 0" 0 "$rc"
[[ ! -e $TABS/gamma && -z $(grep -rl gamma "$TABS" 2>/dev/null || true) ]] && ok "record: unknown tty writes nothing" || bad "record: unknown tty wrote a record"

tlog_reset
picker --tab TAB1
has "tab found: attaches the recorded session" "attach-session -t =Beta" "$(tlog)"
has "tab found: logged" "restore TAB1: found Beta" "$(cat "$TABS/picker.log")"

printf 'vanished\n' >"$TABS/TAB2"
tlog_reset
picker --tab TAB2
has "tab not found: logged" "restore TAB2: not found" "$(cat "$TABS/picker.log")"
has "tab not found: falls back to the most recent session" "attach-session -t =Beta" "$(tlog)"

tlog_reset
picker --tab TAB3
has "tab without a record: logged" "restore TAB3: not found" "$(cat "$TABS/picker.log")"

printf 'old\n' >"$TABS/TAB-OLD"
touch -t 202001010000 "$TABS/TAB-OLD" "$TABS/picker.log"
picker --sessions >/dev/null
[[ ! -e $TABS/TAB-OLD ]] && ok "prune: old record removed" || bad "prune: old record kept"
[[ -e $TABS/TAB1 ]] && ok "prune: fresh record kept" || bad "prune: fresh record removed"
[[ -e $TABS/picker.log ]] && ok "prune: the log is kept" || bad "prune: the log was removed"

# --record with no reachable tmux server leaves the map alone and writes nothing.
printf 'TABX 4242\n' >"$TABS/tty._dev_pts_77"
printf 'kept\n' >"$TABS/TABX"
rc=0
env -u TMUX TMUX_TMPDIR=$T/no-server "$PICKER" --record /dev/pts/77 gamma || rc=$?
eq "record: no reachable server exits 0" 0 "$rc"
[[ -f $TABS/tty._dev_pts_77 ]] && ok "record: no reachable server keeps the map" || bad "record: the map was dropped"
eq "record: no reachable server writes nothing" kept "$(cat "$TABS/TABX")"
rm -f "$TABS/tty._dev_pts_77" "$TABS/TABX"

# A real client on the inner server, its terminal a pane of a second scratch server:
# the real client-attached and client-session-changed hooks call --record.
# The attach hook waits for $T/gate, so the test can overwrite the record the
# picker wrote before its exec: only the hook can bring it back.
tm set-hook -g client-attached "run-shell \"while [ ! -e '$T/gate' ]; do sleep 0.05; done; '$PICKER' --record '#{client_tty}' '#{session_name}'\""
tm set-hook -g client-session-changed "run-shell \"'$PICKER' --record '#{client_tty}' '#{session_name}'\""
tm -L outer -f /dev/null new-session -d -s o -x 100 -y 30 "env -u TMUX '$PICKER' --tab REAL1 --attach alpha"
client_tty=
for _ in $(seq 50); do
  client_tty=$(tm list-clients -F '#{client_tty}' 2>/dev/null | head -n 1)
  [[ -n $client_tty ]] && break || sleep 0.1
done
[[ -n $client_tty ]] && ok "real client: attached" || bad "real client: never attached"
client_pid=$(tm list-clients -F '#{client_pid}' | head -n 1)
eq "real client: the picker recorded the session before its exec" alpha "$(cat "$TABS/REAL1" 2>/dev/null || true)"
printf 'sentinel\n' >"$TABS/REAL1"
touch "$T/gate"
for _ in $(seq 50); do [[ $(cat "$TABS/REAL1" 2>/dev/null || true) == alpha ]] && break || sleep 0.1; done
eq "real client: client-attached restored the record the test overwrote" alpha "$(cat "$TABS/REAL1" 2>/dev/null || true)"
real_map=$TABS/tty.${client_tty//\//_}
read -r _ map_pid <"$real_map"
eq "real client: the map holds the client's pid" "$client_pid" "$map_pid"
ln "$TABS/REAL1" "$T/REAL1.before"
tm switch-client -c "$client_tty" -t =late
for _ in $(seq 50); do [[ $(cat "$TABS/REAL1") == late ]] && break || sleep 0.1; done
eq "real client: client-session-changed recorded the switch" late "$(cat "$TABS/REAL1")"
# A record is replaced by a rename, never emptied in place, so a reader racing
# the hook sees the old line or the new one: the file is a new one each time.
[[ ! "$TABS/REAL1" -ef "$T/REAL1.before" ]] && ok "record: a rewrite replaces the file whole" || bad "record: a rewrite emptied the file in place"
eq "record: no temporary file is left behind" "" "$(find "$TABS" -name '.record.*')"
printf 'REAL1 1\n' >"$real_map" # a reused tty: the map's pid is no longer the client's
picker --record "$client_tty" Beta
eq "record: a stale map writes nothing" late "$(cat "$TABS/REAL1")"
[[ ! -e $real_map ]] && ok "record: a stale map is dropped" || bad "record: stale map kept"
tm -L outer kill-server 2>/dev/null || true

# ---------------------------------------------------------------- status: fake Claude panes
STATE=$HOME/.local/state/tmux-claude-status
pane_n=0
# start_fake <wrap 0|1>: sets FP (pane id), FIN, FACK, FPID.
start_fake() {
  pane_n=$((pane_n + 1))
  FIN=$T/in.$pane_n FACK=$T/ack.$pane_n
  local pidfile=$T/pid.$pane_n cmd
  mkfifo "$FIN" "$FACK"
  cmd="'$T/fake/launch.sh' '$FIN' '$FACK' '$pidfile'"
  if [[ ${1:-0} == 1 ]]; then cmd="sh -c \"$cmd & wait; exec sleep 300\""; fi
  FP=$(tm new-window -d -P -F '#{pane_id}' -t base: "$cmd")
  for _ in $(seq 50); do [[ -s $pidfile ]] && break || sleep 0.1; done
  FPID=$(cat "$pidfile")
}
fire() { # fire <in fifo> <ack fifo> <json>
  printf '%s\n' "$3" >"$1"
  read -r <"$2"
}
st() { sed -n 's/^state=//p' "$STATE/$1.state" 2>/dev/null || true; }
wopt() { tm show-options -wv -t "$1" @claude_state 2>/dev/null || true; }
event() { # event <event> [notification_type]
  local json
  json=$(jq -nc --arg e "$1" --arg n "${2:-}" '{hook_event_name: $e} + (if $n == "" then {} else {notification_type: $n} end)')
  fire "$FIN" "$FACK" "$json"
}
expect_state() { # expect_state <label> <state>
  eq "$1: state file" "$2" "$(st "$FP")"
  eq "$1: window option" "$2" "$(wopt "$FP")"
}

start_fake 0
event SessionStart
[[ ! -e $STATE/$FP.state ]] && ok "SessionStart: no state created" || bad "SessionStart: created state"
event UserPromptSubmit
expect_state "UserPromptSubmit" working
eq "claude_pid is the Claude process" "$FPID" "$(sed -n 's/^claude_pid=//p' "$STATE/$FP.state")"
event PermissionRequest
expect_state "PermissionRequest" waiting
eq "recompute prints the waiting count" "1 waiting" "$(tool --recompute)"
# A hook marking the state dirty during a round makes a second round: only the last prints.
mkdir -p "$T/dirty"
cat >"$T/dirty/tmux" <<SH
#!/usr/bin/env bash
if [[ \$1 == list-panes && ! -e "$T/dirty.once" ]]; then : >"$T/dirty.once"; : >"$STATE/.dirty"; fi
exec "$REAL_TMUX" "\$@"
SH
chmod +x "$T/dirty/tmux"
eq "recompute: two rounds print the last round's output once" "1 waiting" "$(env TMUX="$SOCKINFO" PATH="$T/dirty:$PATH" "$STATUS" --recompute)"
[[ -e $T/dirty.once ]] && ok "recompute: the second round really ran" || bad "recompute: no second round"
event PostToolUse
expect_state "PostToolUse" working
inode_before=$(ls -i "$STATE/$FP.state")
event PreToolUse
eq "same state: the state file is not rewritten" "$inode_before" "$(ls -i "$STATE/$FP.state")"
eq "recompute prints nothing without waiting" "" "$(tool --recompute)"
printf 'state=working\nclaude_pid=999999\n' >"$STATE/$FP.state"
printf 'state=working\nclaude_pid=\n' >"$STATE/$FP.state"
event PreToolUse
eq "same state with no claude_pid recorded: nothing is walked or rewritten" "state=working claude_pid=" "$(tr '\n' ' ' <"$STATE/$FP.state" | sed 's/ $//')"
printf 'state=working\nclaude_pid=999999\n' >"$STATE/$FP.state"
event PreToolUse
eq "same state with a dead claude_pid: the walk runs and the pid is rewritten" "$FPID" "$(sed -n 's/^claude_pid=//p' "$STATE/$FP.state")"
event Notification permission_prompt
expect_state "Notification permission_prompt" waiting
event PostToolUseFailure
expect_state "PostToolUseFailure" working
event Notification elicitation_dialog
expect_state "Notification elicitation_dialog" waiting
event Notification idle_prompt
expect_state "Notification idle_prompt" idle
event PreToolUse
expect_state "PreToolUse" working
event Stop
expect_state "Stop" idle
event PermissionRequest
event StopFailure
expect_state "StopFailure" idle
event UserPromptSubmit
event SubagentStop
expect_state "SubagentStop leaves the state" working
event SessionStart
expect_state "SessionStart leaves the state" working
event Notification auth_success
expect_state "other Notification leaves the state" working
event SomeFutureEvent
expect_state "unknown event leaves the state" working
event SessionEnd
[[ ! -e $STATE/$FP.state ]] && ok "SessionEnd: state deleted" || bad "SessionEnd: state kept"
eq "SessionEnd: window option unset" "" "$(wopt "$FP")"
eq "hooks printed nothing on stderr" "" "$(cat "$HOOK_ERR")"

# non-tmux, malformed input, no stdout from the hook
rc=0
out=$(printf '{"hook_event_name":"Stop"}' | env -u TMUX -u TMUX_PANE "$STATUS" 2>&1) || rc=$?
eq "no TMUX_PANE: exit 0" 0 "$rc"
eq "no TMUX_PANE: silent" "" "$out"
# A terminal on stdin is not drained: the hook returns without waiting for input.
rm -f "$T/tty-hook.done"
tm new-window -d -t base: -n ttyhook "env -u TMUX -u TMUX_PANE '$STATUS'; touch '$T/tty-hook.done'"
for _ in $(seq 30); do [[ -f $T/tty-hook.done ]] && break || sleep 0.1; done
[[ -f $T/tty-hook.done ]] && ok "no TMUX_PANE with a terminal on stdin: returns at once" || bad "no TMUX_PANE with a terminal on stdin: waits for input"
rc=0
head -c 400000 /dev/zero | tr '\0' x | env -u TMUX -u TMUX_PANE "$STATUS" || rc=$?
eq "no TMUX_PANE: a large payload is drained (no closed pipe for the writer)" 0 "$rc"
rc=0
out=$(printf 'not json' | TMUX_PANE=$FP TMUX=$SOCKINFO "$STATUS" 2>&1 >/dev/null) || rc=$?
eq "bad JSON: exit 0" 0 "$rc"
has "bad JSON: reported on stderr" "tmux-claude-status" "$out"
out=$(printf '{"hook_event_name":"Stop"}' | TMUX_PANE=%99999 TMUX=$SOCKINFO "$STATUS" 2>/dev/null) || rc=$?
eq "hook stdout is empty" "" "$out"
rm -f "$STATE"/%99999.state

# window aggregation: two panes in one window, waiting > working > idle
start_fake 0
A=$FP AIN=$FIN AACK=$FACK
mkfifo "$T/in.b" "$T/ack.b"
B=$(tm split-window -d -P -F '#{pane_id}' -t "$A" "'$T/fake/launch.sh' '$T/in.b' '$T/ack.b' '$T/pid.b'")
for _ in $(seq 50); do [[ -s $T/pid.b ]] && break || sleep 0.1; done
fire "$AIN" "$AACK" '{"hook_event_name":"UserPromptSubmit"}'
fire "$T/in.b" "$T/ack.b" '{"hook_event_name":"Stop"}'
eq "window: working beats idle" working "$(wopt "$A")"
fire "$T/in.b" "$T/ack.b" '{"hook_event_name":"PermissionRequest"}'
eq "window: waiting beats working" waiting "$(wopt "$A")"
tm kill-pane -t "$B"
tool --recompute >/dev/null
[[ ! -e $STATE/$B.state ]] && ok "kill-pane: its state is pruned" || bad "kill-pane: state of $B kept"
eq "kill-pane: the window falls back to the other pane" working "$(wopt "$A")"

# pruning after kill -9 of the Claude process; the pane (a shell) stays
start_fake 1
event UserPromptSubmit
expect_state "wrapped pane" working
kill -9 "$FPID"
sleep 0.2
tm list-panes -a -F '#{pane_id}' | grep -qx "$FP" && ok "kill -9: the pane survives" || bad "kill -9: the pane went away"
out=$(tool --recompute)
[[ ! -e $STATE/$FP.state ]] && ok "kill -9: dead pid pruned" || bad "kill -9: state kept"
eq "kill -9: option unset" "" "$(wopt "$FP")"
eq "kill -9: nothing printed" "" "$out"

# concurrent hooks: eight panes at once, plus recomputes racing them
declare -a CP CIN CACK
for i in 1 2 3 4 5 6 7 8; do
  start_fake 0
  CP[i]=$FP CIN[i]=$FIN CACK[i]=$FACK
done
for round in working waiting idle; do
  case $round in working) ev=UserPromptSubmit ;; waiting) ev=PermissionRequest ;; idle) ev=Stop ;; esac
  jobs_pids=()
  for i in 1 2 3 4 5 6 7 8; do
    (fire "${CIN[i]}" "${CACK[i]}" "{\"hook_event_name\":\"$ev\"}") &
    jobs_pids+=($!)
  done
  for _ in 1 2 3 4 5 6; do
    (tool --recompute >/dev/null) &
    jobs_pids+=($!)
  done
  wait "${jobs_pids[@]}"
  good=1
  for i in 1 2 3 4 5 6 7 8; do
    [[ $(st "${CP[i]}") == "$round" && $(wopt "${CP[i]}") == "$round" ]] || good=0
  done
  eq "concurrent hooks: all eight panes $round" 1 "$good"
done
[[ ! -d $STATE/.lock ]] && ok "concurrent hooks: no lock left" || bad "concurrent hooks: lock left behind"
eq "concurrent hooks: nothing on stderr" "" "$(cat "$HOOK_ERR")"

# a lock left by a dead process is taken over
mkdir "$STATE/.lock"
echo 999999 >"$STATE/.lock/pid"
eq "stale lock: recompute still runs" "" "$(tool --recompute)"
[[ ! -d $STATE/.lock ]] && ok "stale lock: removed" || bad "stale lock: kept"

# a lock whose pid now belongs to an unrelated live process (another start time) is taken over
sleep 60 &
reused=$!
mkdir "$STATE/.lock"
echo "$reused Thu Jan  1 00:00:00 2015" >"$STATE/.lock/pid"
eq "reused pid in the lock: recompute still runs" "" "$(tool --recompute)"
[[ ! -d $STATE/.lock ]] && ok "reused pid in the lock: taken over" || bad "reused pid in the lock: kept"
kill "$reused" 2>/dev/null || true

# The Claude version pattern is spelled in three files that cannot share a variable.
claude_pattern='^[0-9]+\.[0-9]+\.[0-9]+$'
for f in tmux.conf setup-remote.sh tmux-claude-status; do
  grep -qF -- "$claude_pattern" "$HERE/$f" && ok "claude pattern: $f carries it" || bad "claude pattern: $f lacks $claude_pattern"
done

printf '\n%d passed, %d failed\n' "$passes" "$fails"
((fails == 0))
