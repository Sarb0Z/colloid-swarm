#!/usr/bin/env bash
# Offline tests for connect/dev-sessions, rem (--session / --attach-bg),
# connect/dev-server.json bell keys, and install.sh watch-agent lifecycle.
set -uo pipefail

IT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
DS=$IT/connect/dev-sessions
REM=$IT/connect/rem
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
fails=0

ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: [$2] not in [$3]"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: unexpected [$2] in [$3]"; fi; }

export FAKE=$T/fake
mkdir -p "$FAKE" "$T/local" "$T/state"

cat >"$T/hosts.json" <<'JSON'
[
  {"name": "contabo", "ssh": "contabo-ts", "home": "/home/openclawops"},
  {"name": "second", "ssh": "second-ts", "home": "/home/two"}
]
JSON

cat >"$T/ps" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$FAKE/ps.log"
if [[ $* == *"-E"* ]]; then
  cat "$FAKE/ps-env" 2>/dev/null || true
else
  cat "$FAKE/ps-list" 2>/dev/null || true
fi
STUB

cat >"$T/ssh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$FAKE/ssh.log"
if [[ $1 == -O ]]; then
  verb=$2
  shift 2
  [[ $1 == -- ]] && shift
  alias=$1
  if [[ $verb == check ]]; then
    [[ -e $FAKE/master-$alias ]] && exit 0 || exit 255
  elif [[ $verb == exit ]]; then
    echo "exit:$alias" >>"$FAKE/ssh-exit.log"
    rm -f "$FAKE/master-$alias"
    exit 0
  fi
  exit 2
fi
# Skip -o BatchMode=yes -- <alias>
alias=""
while (($#)); do
  case $1 in
    -o) shift 2 ;;
    --) shift; alias=$1; shift; break ;;
    *) alias=$1; shift; break ;;
  esac
done
cmd=$*
if [[ $cmd == *"tmux select-window"* ]]; then
  echo "$alias:$cmd" >>"$FAKE/tmux-select.log"
  exit 0
fi
if [[ -e $FAKE/timeout-$alias ]]; then
  sleep 7
  exit 124
fi
if [[ -f $FAKE/probe-$alias ]]; then
  cat "$FAKE/probe-$alias"
  exit 0
fi
exit 255
STUB

cat >"$T/osascript" <<'STUB'
#!/usr/bin/env bash
# Record argv separated by | so we can verify on run argv usage and no interpolation.
{
  printf 'ARGS:'
  for a in "$@"; do printf ' [%s]' "$a"; done
  printf '\n'
} >>"$FAKE/osascript.log"
script=$2
if [[ $script == *"current tab of current window"* ]]; then
  cat "$FAKE/active-title" 2>/dev/null || true
  printf '\n'
elif [[ $script == *"tty of s is targetTty"* ]]; then
  echo "focused"
elif [[ $script == *"create tab"* ]]; then
  echo "opened"
elif [[ $script == *"display notification"* ]] && [[ -e $FAKE/fail-notify ]]; then
  echo "simulated osascript failure" >&2
  exit 1
fi
STUB

cat >"$T/fzf" <<'STUB'
#!/usr/bin/env bash
cat >"$FAKE/fzf-stdin"
printf '%s\n' "$*" >"$FAKE/fzf-args"
line=$(sed -n "${FAKE_FZF_PICK:-2}p" "$FAKE/fzf-stdin")
printf '%s\n' "$line"
STUB

chmod +x "$T/ps" "$T/ssh" "$T/osascript" "$T/fzf"

export DEV_SESSIONS_HOSTS=$T/hosts.json
export DEV_SESSIONS_LOCAL_DIR=$T/local
export DEV_SESSIONS_STATE=$T/state
export DEV_SESSIONS_SSH=$T/ssh
export DEV_SESSIONS_PS=$T/ps
export DEV_SESSIONS_OSASCRIPT=$T/osascript
export DEV_SESSIONS_FZF=$T/fzf
export DEV_SESSIONS_REM=/Users/test/.local/bin/rem

reset_fake() {
  rm -rf "$FAKE"/* "$T/local"/* "$T/state"/*
}

# --- 1. Local + Remote reader, UTC procStart, ps -ww -E -p, tmux ':', unknown host ---
reset_fake
cat >"$T/local/101.json" <<'JSON'
{"pid": 101, "sessionId": "loc-live", "cwd": "/Users/alice/Projects/app-one", "startedAt": 1765631968000, "procStart": "Mon Dec  8 09:05:01 2026", "kind": "interactive", "name": "local-tab", "status": "idle", "statusUpdatedAt": 1765632000000}
JSON
ln -s "$T/local/101.json" "$T/local/101-dup.json"
cat >"$T/local/102.json" <<'JSON'
{"pid": 102, "sessionId": "loc-noproc", "cwd": "/Users/alice/Projects/app-two", "startedAt": 1765631968000, "procStart": "Mon Dec  8 09:05:01 2026", "kind": "interactive", "status": "busy", "statusUpdatedAt": 1765632100000}
JSON
cat >"$T/local/103.json" <<'JSON'
{"pid": 103, "sessionId": "loc-reused", "cwd": "/Users/alice/Projects/app-three", "startedAt": 1765631968000, "procStart": "Mon Dec  8 09:05:01 2026", "kind": "interactive", "status": "busy", "statusUpdatedAt": 1765632100000}
JSON
cat >"$T/local/104.json" <<'JSON'
{"pid": 104, "sessionId": "loc-default", "cwd": "/Users/alice/Projects/app-four", "startedAt": 1765631968000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "interactive", "status": "idle", "statusUpdatedAt": 1765632050000}
JSON

cat >"$FAKE/ps-list" <<'PS'
  101     1 ttys003  Mon Dec 8 09:05:01 2026
  103     1 ttys004  Tue Dec 9 10:00:00 2026
  104     1 ??       Sun Dec 13 13:19:28 2026
PS
cat >"$FAKE/ps-env" <<'ENV'
  101 /usr/local/bin/claude --some-long-flag-that-exceeds-eighty-columns-easily-yes-it-does TERM=xterm-256color CLAUDE_PROFILE=work
  104 /usr/local/bin/claude TERM=xterm-256color
ENV

touch "$FAKE/master-contabo-ts"
# Note: second-ts has NO master file -> must stay unknown with zero ssh login!
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
FILE	work	/home/openclawops/.claude-work/sessions/201.json
{"pid": 201, "sessionId": "rem-wait", "cwd": "/home/openclawops/Projects/demo-app", "startedAt": 1765631900000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "interactive", "name": "", "status": "waiting", "waitingFor": "Allow Bash?", "statusUpdatedAt": 1765632200000}
===ENDFILE===
FILE	personal	/home/openclawops/.claude-work/sessions/201.json
{"pid": 201, "sessionId": "rem-wait", "cwd": "/home/openclawops/Projects/demo-app", "startedAt": 1765631900000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "interactive", "name": "", "status": "waiting", "waitingFor": "Allow Bash?", "statusUpdatedAt": 1765632200000}
===ENDFILE===
FILE	personal	/home/openclawops/.claude-personal/sessions/202.json
{"pid": 202, "sessionId": "rem-bg-1", "cwd": "/home/openclawops/Projects/worker", "startedAt": 1765631800000, "procStart": "Sun Dec 13 13:20:00 2026", "kind": "background", "name": "bg-job", "status": "busy", "statusUpdatedAt": 1765632150000}
===ENDFILE===
===PS===
  200     1 Sun Dec 13 13:00:00 2026
  201   200 Sun Dec 13 13:19:28 2026
  202     1 Sun Dec 13 13:20:00 2026
===TMUX===
200:@12:%34:my:proj
===ENV===
201:CLAUDE_PROFILE=work
202:CLAUDE_PROFILE=personal
===END===
PROBE

json_out=$("$DS" --json 2>"$T/err"); rc=$?
eq "--json exits 0" 0 "$rc"
eq "--json emits nothing on stderr" "" "$(cat "$T/err")"
python3 - "$json_out" <<'PY' && ok "--json contract: hosts, dedup, UTC lstart, profiles, tmux split, waiting first" || bad "--json contract failed: $json_out"
import json, sys
data = json.loads(sys.argv[1])
hosts = {h["name"]: h for h in data["hosts"]}
assert hosts["local"]["status"] == "ok", hosts
assert hosts["contabo"]["status"] == "ok", hosts
assert hosts["second"]["status"] == "unknown", hosts
s = data["sessions"]
assert len(s) == 4, s
assert s[0]["sessionId"] == "rem-wait" and s[0]["status"] == "waiting", s[0]
assert s[0]["tmux_session"] == "my:proj" and s[0]["window_id"] == "@12" and s[0]["pane_id"] == "%34", s[0]
assert s[0]["account"] == "work", s[0]
by_id = {x["sessionId"]: x for x in s}
assert by_id["loc-live"]["account"] == "work" and by_id["loc-live"]["tty"] == "/dev/ttys003", by_id["loc-live"]
assert by_id["loc-default"]["account"] == "default" and by_id["loc-default"]["tty"] is None, by_id["loc-default"]
assert by_id["rem-bg-1"]["account"] == "personal" and by_id["rem-bg-1"]["tmux_session"] is None, by_id["rem-bg-1"]
assert "loc-noproc" not in by_id and "loc-reused" not in by_id, by_id
PY

has "ps -ww -E -p got comma-separated live pids" "-ww -E -o pid=,command= -p 101,104" "$(cat "$FAKE/ps.log")"
eq "second-ts got -O check only (zero ssh probe logins)" 0 "$(grep -c 'BatchMode=yes -- second-ts' "$FAKE/ssh.log" || true)"
lacks "remote probe never reads bare ~/.claude/sessions" '.claude/sessions' "$(grep '===SESSIONS===' "$FAKE/ssh.log")"

list_out=$("$DS" --list)
line2=$(printf '%s\n' "$list_out" | sed -n '2p')
has "--list shows waiting row on line 2 (first data row)" "contabo" "$line2"
has "--list line 2 includes waiting reason and tmux session" "my:proj" "$line2"
has "--list line 2 shows waiting state" "waiting: Allow Bash?" "$line2"
has "--list shows unknown host row" "second   unknown  (offline/unreachable)" "$list_out"

# --- 2. Enter actions + AppleScript injection safety ---
# 2a. Local row focus
rm -f "$FAKE/osascript.log"
FAKE_FZF_PICK=5 "$DS" >/dev/null 2>&1; rc=$?
eq "Enter on local row exits 0" 0 "$rc"
has "Enter on local row passes /dev/ttys003 via argv" "[--] [/dev/ttys003]" "$(cat "$FAKE/osascript.log")"

# 2b. Remote interactive row with tricky tmux session name
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
FILE	work	/home/openclawops/.claude-work/sessions/201.json
{"pid": 201, "sessionId": "rem-int-1", "cwd": "/home/openclawops/Projects/demo-app", "startedAt": 1765631900000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "interactive", "name": "", "status": "waiting", "waitingFor": "ok", "statusUpdatedAt": 1765632200000}
===ENDFILE===
===PS===
  200     1 Sun Dec 13 13:19:28 2026
  201   200 Sun Dec 13 13:19:28 2026
===TMUX===
200:@12:%34:proj"x\y;id
===ENV===
201:CLAUDE_PROFILE=work
===END===
PROBE
rm -f "$FAKE/osascript.log" "$FAKE/tmux-select.log"
FAKE_FZF_PICK=2 "$DS" >/dev/null 2>&1; rc=$?
eq "Enter on remote interactive row exits 0" 0 "$rc"
has "Enter on remote interactive selects window and pane via ssh" "tmux select-window -t @12 && tmux select-pane -t %34" "$(cat "$FAKE/tmux-select.log")"
has "AppleScript passes expectedTitle via argv (not interpolated)" '[--] [contabo · proj"x\y;id]' "$(cat "$FAKE/osascript.log")"
lacks "AppleScript -e source never interpolates session name" 'proj"x\y;id] [-e' "$(cat "$FAKE/osascript.log")"

# 2c. Remote background row
rm -f "$FAKE/osascript.log"
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
FILE	personal	/home/openclawops/.claude-personal/sessions/202.json
{"pid": 202, "sessionId": "bg_sess-42.ok", "cwd": "/home/openclawops/Projects/worker", "startedAt": 1765631800000, "procStart": "Sun Dec 13 13:20:00 2026", "kind": "background", "name": "bg", "status": "busy", "statusUpdatedAt": 1765632150000}
===ENDFILE===
===PS===
  202     1 Sun Dec 13 13:20:00 2026
===TMUX===
===ENV===
202:CLAUDE_PROFILE=personal
===END===
PROBE
FAKE_FZF_PICK=2 "$DS" >/dev/null 2>&1; rc=$?
eq "Enter on remote background row exits 0" 0 "$rc"
has "Enter on remote background opens rem --attach-bg via argv" "[--] [/Users/test/.local/bin/rem --host contabo --attach-bg personal bg_sess-42.ok]" "$(cat "$FAKE/osascript.log")"

# 2d. Validation rejects bad window_id / sessionId
rm -f "$FAKE/osascript.log" "$FAKE/tmux-select.log"
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
FILE	work	/home/openclawops/.claude-work/sessions/201.json
{"pid": 201, "sessionId": "bad;cmd", "cwd": "/home/openclawops/Projects/worker", "startedAt": 1765631800000, "procStart": "Sun Dec 13 13:20:00 2026", "kind": "background", "name": "bg", "status": "busy", "statusUpdatedAt": 1765632150000}
===ENDFILE===
===PS===
  201     1 Sun Dec 13 13:20:00 2026
===TMUX===
===ENV===
201:CLAUDE_PROFILE=work
===END===
PROBE
FAKE_FZF_PICK=2 "$DS" >/dev/null 2>"$T/err"; rc=$?
eq "Enter rejects invalid sessionId" 1 "$rc"
eq "invalid sessionId never calls osascript" "" "$(cat "$FAKE/osascript.log" 2>/dev/null || true)"

# 2e. Validation rejects bad window_id on remote interactive row
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
FILE	work	/home/openclawops/.claude-work/sessions/201.json
{"pid": 201, "sessionId": "rem-int-bad", "cwd": "/home/openclawops/Projects/demo-app", "startedAt": 1765631900000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "interactive", "name": "", "status": "waiting", "waitingFor": "ok", "statusUpdatedAt": 1765632200000}
===ENDFILE===
===PS===
  200     1 Sun Dec 13 13:19:28 2026
  201   200 Sun Dec 13 13:19:28 2026
===TMUX===
200:@1;bad:%34:proj
===ENV===
201:CLAUDE_PROFILE=work
===END===
PROBE
FAKE_FZF_PICK=2 "$DS" >/dev/null 2>"$T/err"; rc=$?
eq "Enter rejects invalid window_id" 1 "$rc"
eq "invalid window_id never calls tmux select-window" "" "$(cat "$FAKE/tmux-select.log" 2>/dev/null || true)"

# --- 3. watch: notifications, suppression, wake no-replay, local ignored, L8, log cap ---
reset_fake
touch "$FAKE/master-contabo-ts" "$FAKE/master-second-ts"
cat >"$T/local/101.json" <<'JSON'
{"pid": 101, "sessionId": "loc-wait", "cwd": "/Users/alice/Projects/app", "startedAt": 1765631968000, "procStart": "Mon Dec  8 09:05:01 2026", "kind": "interactive", "status": "waiting", "waitingFor": "Local prompt", "statusUpdatedAt": 1765632000000}
JSON
cat >"$FAKE/ps-list" <<'PS'
  101     1 ttys003  Mon Dec 8 09:05:01 2026
PS
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
FILE	work	/home/openclawops/.claude-work/sessions/201.json
{"pid": 201, "sessionId": "w-1", "cwd": "/home/openclawops/Projects/demo-app", "startedAt": 1765631900000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "interactive", "status": "waiting", "waitingFor": "Allow Bash?", "statusUpdatedAt": 1765632200000}
===ENDFILE===
===PS===
  200     1 Sun Dec 13 13:19:28 2026
  201   200 Sun Dec 13 13:19:28 2026
===TMUX===
200:@1:%1:demo-app
===ENV===
201:CLAUDE_PROFILE=work
===END===
PROBE
cat >"$FAKE/probe-second-ts" <<'PROBE'
===SESSIONS===
FILE	personal	/home/two/.claude-personal/sessions/301.json
{"pid": 301, "sessionId": "w-2", "cwd": "/home/two/Projects/api", "startedAt": 1765631900000, "procStart": "Sun Dec 13 13:19:28 2026", "kind": "background", "status": "waiting", "waitingFor": "Need input", "statusUpdatedAt": 1765632200000}
===ENDFILE===
===PS===
  301     1 Sun Dec 13 13:19:28 2026
===TMUX===
===ENV===
301:CLAUDE_PROFILE=personal
===END===
PROBE
echo "OtherTab" >"$FAKE/active-title"

watch_out=$("$DS" watch 2>&1); rc=$?
eq "watch exits 0 and is silent" "0 " "$rc $watch_out"
has "watch notifies contabo waiting session" "[--] [contabo · demo-app] [Allow Bash?]" "$(cat "$FAKE/osascript.log")"
has "watch notifies second host waiting session (Acceptance 19)" "[--] [second · api] [Need input]" "$(cat "$FAKE/osascript.log")"
lacks "watch never notifies local sessions" "Local prompt" "$(cat "$FAKE/osascript.log")"

# Second run with same waiting state: no duplicate alert
rm -f "$FAKE/osascript.log"
"$DS" watch >/dev/null 2>&1
eq "watch does not re-notify same waiting state" "" "$(cat "$FAKE/osascript.log" 2>/dev/null || true)"

# Host goes offline (unknown), then comes back with same waiting state: no replay
rm -f "$FAKE/master-contabo-ts" "$FAKE/ssh.log" "$FAKE/osascript.log"
"$DS" watch >/dev/null 2>&1
eq "unknown host triggers zero ssh logins in watch" 0 "$(grep -c 'BatchMode=yes -- contabo-ts' "$FAKE/ssh.log" || true)"
touch "$FAKE/master-contabo-ts"
"$DS" watch >/dev/null 2>&1
eq "wake/reconnect does not replay preserved waiting alert" "" "$(cat "$FAKE/osascript.log" 2>/dev/null || true)"

# Frontmost matching tab suppresses interactive alert, never background alert
rm -f "$T/state/last.json" "$FAKE/osascript.log"
echo "contabo · demo-app (claude)" >"$FAKE/active-title"
"$DS" watch >/dev/null 2>&1
lacks "frontmost matching tab suppresses notification" "contabo · demo-app" "$(cat "$FAKE/osascript.log")"
has "frontmost never suppresses background session" "[--] [second · api] [Need input]" "$(cat "$FAKE/osascript.log")"

# L8: 1st timeout does not run ssh -O exit; 2nd consecutive timeout runs ssh -O exit and resets
rm -f "$FAKE/ssh-exit.log"
touch "$FAKE/timeout-contabo-ts"
"$DS" watch >/dev/null 2>&1
eq "1st 5s timeout does not call ssh -O exit" "" "$(cat "$FAKE/ssh-exit.log" 2>/dev/null || true)"
has "1st timeout records consecutive_timeouts=1" '"contabo":1' "$(cat "$T/state/last.json")"
"$DS" watch >/dev/null 2>&1
eq "2nd consecutive 5s timeout calls ssh -O exit" "exit:contabo-ts" "$(cat "$FAKE/ssh-exit.log")"
has "2nd timeout resets consecutive_timeouts=0" '"contabo":0' "$(cat "$T/state/last.json")"

# Log cap > 256 KB gets truncated
rm -f "$FAKE/timeout-contabo-ts" "$FAKE/master-contabo-ts" "$FAKE/master-second-ts"
python3 -c 'import sys; open(sys.argv[1], "wb").write(b"line\n" * 60000)' "$T/state/watch.log"
"$DS" watch >/dev/null 2>&1
log_size=$(wc -c <"$T/state/watch.log" | tr -d ' ')
((log_size <= 262144)) && ok "watch.log capped <= 256 KB ($log_size bytes)" || bad "watch.log exceeded 256 KB: $log_size"

# Failing osascript logs to stderr, omits failed session from last.json, and retries next run
rm -f "$T/state/last.json" "$FAKE/osascript.log"
touch "$FAKE/master-contabo-ts" "$FAKE/fail-notify"
echo "OtherTab" >"$FAKE/active-title"
watch_stdout=$("$DS" watch 2>"$T/watch-fail.err"); rc=$?
eq "watch with failing osascript exits 0 and emits nothing on stdout" "0 " "$rc $watch_stdout"
has "watch logs failing osascript to stderr" "notification failed for contabo/w-1: simulated osascript failure" "$(cat "$T/watch-fail.err")"
lacks "watch omits failed notification session from last.json" '"w-1"' "$(cat "$T/state/last.json")"

rm -f "$FAKE/fail-notify" "$FAKE/osascript.log"
"$DS" watch >"$T/watch-retry.out" 2>"$T/watch-retry.err"; rc=$?
eq "watch retry exits 0 cleanly" "0  " "$rc $(cat "$T/watch-retry.out") $(cat "$T/watch-retry.err")"
has "watch retries failed notification on next run" "[--] [contabo · demo-app] [Allow Bash?]" "$(cat "$FAKE/osascript.log")"
has "watch persists session in last.json after retry succeeds" '"w-1"' "$(cat "$T/state/last.json")"

# --- 4. rem --session and --attach-bg ---
mkdir -p "$T/rem-fake" "$T/rem-state"
cat >"$T/ts" <<'STUB'
#!/usr/bin/env bash
echo '{"BackendState": "Running"}'
STUB
cat >"$T/mosh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$REM_FAKE/mosh-argv"
STUB
cat >"$T/rem-ssh" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$T/ts" "$T/mosh" "$T/rem-ssh"
export REM_FAKE=$T/rem-fake REM_HOSTS=$T/hosts.json REM_TAILSCALE=$T/ts REM_MOSH=$T/mosh REM_SSH=$T/rem-ssh REM_STATE=$T/rem-state

"$REM" --session "my:proj" >/dev/null 2>&1; rc=$?
eq "rem --session exits 0" 0 "$rc"
has "rem --session sets @dev_host before attach-session" $'tmux\nset-option\n-g\n@dev_host\ncontabo\n;\nattach-session\n-t\n=my:proj' "$(cat "$T/rem-fake/mosh-argv")"

"$REM" --host second --session "my:proj" >/dev/null 2>&1; rc=$?
eq "rem --host second --session exits 0" 0 "$rc"
has "rem --host second --session sets @dev_host second" $'tmux\nset-option\n-g\n@dev_host\nsecond\n;\nattach-session\n-t\n=my:proj' "$(cat "$T/rem-fake/mosh-argv")"

"$REM" --host second --attach-bg personal sess-123 >/dev/null 2>&1; rc=$?
eq "rem --attach-bg exits 0" 0 "$rc"
has "rem --attach-bg targets second-ts" "second-ts" "$(cat "$T/rem-fake/mosh-argv")"
has "rem --attach-bg sets CLAUDE_PROFILE and attach --" 'CLAUDE_PROFILE="$acct" CLAUDE_CONFIG_DIR="$HOME/.claude-$acct"' "$(cat "$T/rem-fake/mosh-argv")"

"$REM" --attach-bg root sess-123 2>/dev/null; eq "rem --attach-bg rejects bad account" 2 "$?"
"$REM" --attach-bg work "bad;id" 2>/dev/null; eq "rem --attach-bg rejects bad sessionId" 2 "$?"

# --- 5. dev-server.json bell keys ---
python3 - "$IT/connect/dev-server.json" <<'PY' && ok "dev-server.json has Send Bell Alert=false and Show Bell Icon=true" || bad "dev-server.json bell keys"
import json, sys
p = json.load(open(sys.argv[1]))["Profiles"][0]
assert p["Send Bell Alert"] is False, p["Send Bell Alert"]
assert p["Show Bell Icon"] is True, p["Show Bell Icon"]
PY

# --- 6. install.sh watch plist install, upgrade, and foreign-plist refusal ---
H=$T/insthome
mkdir -p "$H/.claude" "$H/Library/LaunchAgents"
printf '#!/bin/sh\n' >"$T/signal-cli"
chmod +x "$T/signal-cli"
export PHONE_LINK_LAUNCHCTL=$IT/tests/fake-launchctl FAKE_LAUNCHCTL_STATE=$T/inst-launchd PHONE_LINK_SIGNAL_CLI=$T/signal-cli

# Foreign plist (wrong Label) refuses BEFORE mutating settings.json or ~/.local/bin
cat >"$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.other.job</string></dict></plist>
PLIST
out=$(HOME=$H "$IT/install.sh" 2>&1); rc=$?
eq "foreign plist refuses install" 1 "$rc"
has "foreign plist error names the plist" "com.colloid.dev-sessions-watch.plist" "$out"
[[ ! -e $H/.local/bin/dev-sessions && ! -e $H/.claude/settings.json ]] && ok "foreign plist refusal changes nothing" || bad "foreign plist refusal mutated home"

# Symlink at plist path also refuses
rm "$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist"
ln -s /tmp/foreign "$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist"
HOME=$H "$IT/install.sh" >/dev/null 2>&1; rc=$?
eq "symlinked plist refuses install" 1 "$rc"
rm "$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist"

# Malformed XML (plistlib raises expat's ExpatError) refuses with a message, not a traceback
printf '<?xml version="1.0"?><plist><dict><key>Label</string></dict></plist>\n' >"$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist"
out=$(HOME=$H "$IT/install.sh" 2>&1); rc=$?
eq "malformed plist refuses install" 1 "$rc"
has "malformed plist refusal names the problem" "not a valid plist" "$out"
lacks "malformed plist refusal prints no traceback" "Traceback" "$out"
rm "$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist"

# Clean install + upgrade via bootout/bootstrap
HOME=$H "$IT/install.sh" >/dev/null 2>&1; rc=$?
eq "clean install exits 0" 0 "$rc"
eq "install links dev-sessions" "$IT/connect/dev-sessions" "$(readlink "$H/.local/bin/dev-sessions")"
python3 - "$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist" "$H" <<'PY' && ok "watch plist has expected fields" || bad "watch plist mismatch"
import plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
h = sys.argv[2]
assert p["Label"] == "com.colloid.dev-sessions-watch"
assert p["ProgramArguments"] == [f"{h}/.local/bin/dev-sessions", "watch"]
assert p["StartInterval"] == 15
assert p["StandardOutPath"] == f"{h}/.local/state/dev-sessions/watch.log"
assert p["StandardErrorPath"] == f"{h}/.local/state/dev-sessions/watch.log"
PY

# Simulate edited plist on disk -> install reloads via bootout + bootstrap
python3 - "$H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist" <<'PY'
import plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
p["StartInterval"] = 60
plistlib.dump(p, open(sys.argv[1], "wb"))
PY
: >"$FAKE_LAUNCHCTL_STATE/calls"
out=$(HOME=$H "$IT/install.sh" 2>&1); rc=$?
eq "changed watch plist reloads cleanly" 0 "$rc"
has "changed watch plist runs bootout" "bootout gui/$(id -u)/com.colloid.dev-sessions-watch" "$(cat "$FAKE_LAUNCHCTL_STATE/calls")"
has "changed watch plist runs bootstrap" "bootstrap gui/$(id -u) $H/Library/LaunchAgents/com.colloid.dev-sessions-watch.plist" "$(cat "$FAKE_LAUNCHCTL_STATE/calls")"

# 1st timeout followed by healthy probe resets consecutive_timeouts without -O exit
reset_fake
touch "$FAKE/master-contabo-ts" "$FAKE/timeout-contabo-ts"
cat >"$T/hosts-single.json" <<'JSON'
[{"name": "contabo", "ssh": "contabo-ts", "home": "/home/openclawops"}]
JSON
DEV_SESSIONS_HOSTS=$T/hosts-single.json "$DS" watch >/dev/null 2>&1
rm -f "$FAKE/timeout-contabo-ts"
cat >"$FAKE/probe-contabo-ts" <<'PROBE'
===SESSIONS===
===PS===
===TMUX===
===ENV===
===END===
PROBE
DEV_SESSIONS_HOSTS=$T/hosts-single.json "$DS" watch >/dev/null 2>&1
has "healthy probe after 1st timeout resets consecutive_timeouts=0" '"contabo":0' "$(cat "$T/state/last.json")"
eq "healthy probe after 1st timeout never calls ssh -O exit" "" "$(cat "$FAKE/ssh-exit.log" 2>/dev/null || true)"

# The shared registry reader (dev_hosts.py) refuses a host name dev-sessions
# once accepted, and a ~/.local/bin-style symlink still imports it with the
# script folder off sys.path.
cat >"$T/hosts-bad-name.json" <<'JSON'
[{"name": "con tabo", "ssh": "contabo-ts", "home": "/home/openclawops"}]
JSON
out=$(DEV_SESSIONS_HOSTS=$T/hosts-bad-name.json "$DS" --json 2>&1); rc=$?
eq "registry host name with a space exits 2" 2 "$rc"
has "registry host name with a space is named" "invalid host name 'con tabo'" "$out"
mkdir -p "$T/bin"
ln -sf "$DS" "$T/bin/dev-sessions"
reset_fake
out=$(cd "$T" && PYTHONSAFEPATH=1 DEV_SESSIONS_HOSTS=$T/hosts-single.json "$T/bin/dev-sessions" --json 2>&1); rc=$?
eq "symlinked dev-sessions under PYTHONSAFEPATH=1 exits 0" 0 "$rc"
has "symlinked dev-sessions under PYTHONSAFEPATH=1 emits JSON" '"hosts"' "$out"

((fails == 0)) && echo "dev-sessions tests passed" || { echo "$fails dev-sessions tests failed" >&2; exit 1; }
