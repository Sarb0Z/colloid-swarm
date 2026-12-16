#!/usr/bin/env bash
# Offline tests for exchange-setup, exchange-sweep, and put.
# Seam: local Python http.server mock of Syncthing REST API + stub binaries
# (syncthing, Tailscale, brew, ssh, pbcopy, fake-launchctl) in a scratch HOME.
# Catches: --check mutations, pre-start config.xml lockdown omissions, running
# PATCH/restart-required handling, REST readback mismatches, multi-host pairing,
# directory/file symlink sweeps without escaping Exchange, since=0 / X-Api-Key
# reload on daemon restart, atomic put suffixing, symlink refusal, and warnings.
# Misses: real Syncthing 2.2.0 binary behavior, brew services, and real launchd.
set -uo pipefail

IT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
SETUP=$IT/connect/exchange-setup
SWEEP=$IT/connect/exchange-sweep
PUT=$IT/connect/put
FAKE_LAUNCHCTL=$IT/tests/fake-launchctl

T=$(cd "$(mktemp -d)" && pwd -P)
MOCK_PID=""
SWEEP_PID=""
cleanup() {
  [[ -n $SWEEP_PID ]] && kill "$SWEEP_PID" 2>/dev/null || true
  if [[ -f $T/work/mock.pid ]]; then
    kill "$(cat "$T/work/mock.pid")" 2>/dev/null || true
  fi
  [[ -n $MOCK_PID ]] && kill "$MOCK_PID" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2] in [$3]"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: unexpected [$2] in [$3]"; fi; }

# Write the reusable mock Syncthing REST API server script.
cat >"$T/mock_syncthing.py" <<'PY'
#!/usr/bin/env python3
import http.server
import json
import sys
import threading
import time
import urllib.parse

STATE_FILE = sys.argv[2]
PORT = int(sys.argv[1])
LOCK = threading.Lock()
COND = threading.Condition(LOCK)


def load_state():
    with open(STATE_FILE, encoding="utf-8") as f:
        return json.load(f)


def save_state(state):
    with open(STATE_FILE, "w", encoding="utf-8") as f:
        json.dump(state, f)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        return

    def _send(self, code, obj):
        body = json.dumps(obj).encode("utf-8") if obj is not None else b""
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _read_json(self):
        n = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(n).decode("utf-8") if n else "{}"
        return json.loads(raw)

    def _auth_ok(self, state):
        return self.headers.get("X-Api-Key") == state.get("api_key")

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/_mock/state":
            with LOCK:
                self._send(200, load_state())
            return
        with LOCK:
            state = load_state()
        if not self._auth_ok(state):
            self._send(401, {"error": "unauthorized"})
            return
        if parsed.path == "/rest/config/options":
            self._handle_get_options(state)
        elif parsed.path == "/rest/config/restart-required":
            self._send(200, {"requiresRestart": bool(state.get("requires_restart", False))})
        elif parsed.path == "/rest/config/devices":
            self._send(200, state.get("devices", []))
        elif parsed.path == "/rest/config/folders":
            self._send(200, state.get("folders", []))
        elif parsed.path.startswith("/rest/config/folders/"):
            fid = parsed.path.split("/")[-1]
            found = next((f for f in state.get("folders", []) if f.get("id") == fid), None)
            self._send(200 if found else 404, found or {"error": "not found"})
        elif parsed.path == "/rest/system/connections":
            self._send(200, {"connections": state.get("connections", {})})
        elif parsed.path == "/rest/events":
            self._handle_events(parsed)
        else:
            self._send(404, {"error": "unknown endpoint"})

    def _handle_get_options(self, state):
        opts = dict(state.get("options", {}))
        if state.get("corrupt_options"):
            opts["announceLANAddresses"] = True
        self._send(200, opts)

    def _handle_events(self, parsed):
        qs = urllib.parse.parse_qs(parsed.query)
        since = int(qs.get("since", ["0"])[0])
        with LOCK:
            state = load_state()
            hold_s = float(state.get("poll_hold_s", 0.5))
            state.setdefault("poll_log", []).append({"since": since, "key": self.headers.get("X-Api-Key"), "hold_s": hold_s})
            save_state(state)
            if state.get("drop_next_poll"):
                state["drop_next_poll"] = False
                save_state(state)
                self._send(500, {"error": "simulated restart"})
                return
            deadline = time.monotonic() + hold_s
            while True:
                state = load_state()
                events = [e for e in state.get("events", []) if e["id"] > since]
                if events or time.monotonic() >= deadline:
                    self._send(200, events)
                    return
                COND.wait(timeout=0.05)

    def do_PATCH(self):
        parsed = urllib.parse.urlparse(self.path)
        with LOCK:
            state = load_state()
            if not self._auth_ok(state):
                self._send(401, {"error": "unauthorized"})
                return
            if parsed.path == "/rest/config/options":
                patch = self._read_json()
                state.setdefault("options", {}).update(patch)
                if state.get("trigger_restart_on_patch"):
                    state["requires_restart"] = True
                    state["trigger_restart_on_patch"] = False
                save_state(state)
                self._send(200, state["options"])
                return
        self._send(404, {"error": "unknown"})

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        body = self._read_json()
        if parsed.path == "/_mock/control":
            with LOCK:
                state = load_state()
                state.update(body)
                save_state(state)
                COND.notify_all()
            self._send(200, {"ok": True})
            return
        with LOCK:
            state = load_state()
            if not self._auth_ok(state):
                self._send(401, {"error": "unauthorized"})
                return
            if parsed.path == "/rest/config/devices":
                devs = [d for d in state.get("devices", []) if d.get("deviceID") != body.get("deviceID")]
                devs.append(body)
                state["devices"] = devs
                save_state(state)
                self._send(200, body)
                return
            if parsed.path == "/rest/config/folders":
                if state.get("corrupt_versioning"):
                    body = dict(body)
                    body["versioning"] = {"type": "trashcan", "params": {"cleanoutDays": "0", "maxSize": "0"}}
                folders = [f for f in state.get("folders", []) if f.get("id") != body.get("id")]
                folders.append(body)
                state["folders"] = folders
                save_state(state)
                self._send(200, body)
                return
        self._send(404, {"error": "unknown"})


server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
server.serve_forever()
PY

free_port() {
  python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

stop_mock() {
  if [[ -f $T/work/mock.pid ]]; then
    local pid
    pid=$(cat "$T/work/mock.pid" 2>/dev/null || true)
    if [[ -n $pid ]]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
    rm -f "$T/work/mock.pid"
  fi
  if [[ -n $MOCK_PID ]]; then
    kill "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
    MOCK_PID=""
  fi
}

start_mock() {
  local port=$1 state_file=$2
  stop_mock
  python3 "$T/mock_syncthing.py" "$port" "$state_file" &
  MOCK_PID=$!
  for _ in $(seq 40); do
    curl -sf -m 1 "http://127.0.0.1:$port/_mock/state" >/dev/null 2>&1 && return 0
    sleep 0.05
  done
  echo "mock server failed to start on port $port" >&2
  return 1
}

init_env() {
  stop_mock
  if [[ -n $SWEEP_PID ]]; then
    kill "$SWEEP_PID" 2>/dev/null || true
    wait "$SWEEP_PID" 2>/dev/null || true
    SWEEP_PID=""
  fi
  rm -rf "$T/work"
  mkdir -p "$T/work/home/.config" "$T/work/bin" "$T/work/state" "$T/work/launchctl"
  PORT=$(free_port)
  STATE_FILE="$T/work/mock_state.json"
  cat >"$STATE_FILE" <<'JSON'
{
  "api_key": "KEY-INIT-001",
  "options": {
    "listenAddresses": ["tcp://100.73.116.122:22000"],
    "globalAnnounceEnabled": false,
    "localAnnounceEnabled": false,
    "relaysEnabled": false,
    "natEnabled": false,
    "urAccepted": -1,
    "crashReportingEnabled": false,
    "autoUpgradeIntervalH": 0,
    "startBrowser": false,
    "stunKeepaliveStartS": 0,
    "announceLANAddresses": false
  },
  "requires_restart": false,
  "devices": [],
  "folders": [],
  "connections": {},
  "events": [],
  "poll_log": []
}
JSON

  cat >"$T/work/home/.config/dev-hosts.json" <<'JSON'
[
  {"name": "contabo", "ssh": "contabo-ts", "home": "/home/openclawops"},
  {"name": "second", "ssh": "second-ts", "home": "/home/two"}
]
JSON

  cat >"$T/work/bin/Tailscale" <<'STUB'
#!/usr/bin/env bash
if [[ ${FAKE_TS_DOWN:-0} == 1 ]]; then
  echo "Tailscale is stopped." >&2
  exit 1
fi
echo "100.73.116.122"
STUB

  cat >"$T/work/bin/syncthing" <<'STUB'
#!/usr/bin/env bash
cmd=${1:-}; shift || true
home=""
for a in "$@"; do
  case $a in --home=*) home=${a#--home=} ;; esac
done
if [[ $cmd == generate ]]; then
  mkdir -p "$home"
  cat >"$home/config.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<configuration version="51">
    <gui enabled="true" tls="false">
        <address>0.0.0.0:8384</address>
        <apikey>KEY-INIT-001</apikey>
    </gui>
    <options>
        <listenAddress>default</listenAddress>
        <globalAnnounceEnabled>true</globalAnnounceEnabled>
        <localAnnounceEnabled>true</localAnnounceEnabled>
        <relaysEnabled>true</relaysEnabled>
        <natEnabled>true</natEnabled>
        <urAccepted>0</urAccepted>
        <crashReportingEnabled>true</crashReportingEnabled>
        <autoUpgradeIntervalH>12</autoUpgradeIntervalH>
        <startBrowser>true</startBrowser>
        <stunKeepaliveStartS>180</stunKeepaliveStartS>
        <announceLANAddresses>true</announceLANAddresses>
    </options>
</configuration>
XML
  touch "$home/cert.pem"
  exit 0
fi
if [[ $cmd == device-id ]]; then
  echo "MACAAAA-BBBBBBB-CCCCCCC-DDDDDDD-EEEEEEE-FFFFFFF-GGGGGGG-HHHHHHH"
  exit 0
fi
exit 1
STUB

  cat >"$T/work/bin/brew" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$T/work/brew.calls"
if [[ \$1 == services && \$2 == start && \$3 == syncthing ]]; then
  cp "$T/work/st_home/config.xml" "$T/work/config_at_start.xml" 2>/dev/null || true
  python3 "$T/mock_syncthing.py" "$PORT" "$STATE_FILE" </dev/null >/dev/null 2>"$T/work/mock.err" &
  echo \$! >"$T/work/mock.pid"
  for _ in \$(seq 40); do
    curl -sf -m 1 "http://127.0.0.1:$PORT/_mock/state" >/dev/null 2>&1 && exit 0
    sleep 0.05
  done
  exit 1
fi
if [[ \$1 == services && \$2 == restart && \$3 == syncthing ]]; then
  curl -sf -X POST -d '{"requires_restart": false}' "http://127.0.0.1:$PORT/_mock/control" >/dev/null
  exit 0
fi
exit 0
STUB

  cat >"$T/work/bin/ssh" <<'STUB'
#!/usr/bin/env bash
# ssh -- <alias> <cmd...>
[[ ${1:-} == -- ]] && shift
alias=$1; shift
cmd="$*"
if [[ ${FAKE_NO_SYNCTHING:-} == *"$alias"* ]]; then
  exit 1
fi
case $cmd in
  *"device-id"*)
    if [[ $alias == contabo-ts ]]; then
      echo "SRVAAAA-2222222-3333333-4444444-5555555-6666666-7777777-AAAAAAA"
    else
      echo "SRVBBBB-2222222-3333333-4444444-5555555-6666666-7777777-BBBBBBB"
    fi
    ;;
  *"tailscale ip -4"*)
    if [[ $alias == contabo-ts ]]; then
      echo "100.90.166.113"
    else
      echo "100.90.166.114"
    fi
    ;;
esac
STUB

  cat >"$T/work/bin/pbcopy" <<STUB
#!/usr/bin/env bash
cat >"$T/work/clipboard.txt"
STUB

  chmod +x "$T/work/bin/"*

  export HOME="$T/work/home"
  export EXCHANGE_HOSTS="$T/work/home/.config/dev-hosts.json"
  export EXCHANGE_SYNCTHING="$T/work/bin/syncthing"
  export EXCHANGE_SYNCTHING_HOME="$T/work/st_home"
  export EXCHANGE_TAILSCALE="$T/work/bin/Tailscale"
  export EXCHANGE_BREW="$T/work/bin/brew"
  export EXCHANGE_SSH="$T/work/bin/ssh"
  export EXCHANGE_API="http://127.0.0.1:$PORT"
  export EXCHANGE_LAUNCHCTL="$FAKE_LAUNCHCTL"
  export FAKE_LAUNCHCTL_STATE="$T/work/launchctl"
  export EXCHANGE_DIR="$T/work/Exchange"
  export EXCHANGE_SWEEP_BIN="$T/work/home/.local/bin/exchange-sweep"
  export EXCHANGE_STATE="$T/work/state"
  export EXCHANGE_PBCOPY="$T/work/bin/pbcopy"
}

# ==============================================================================
# 1. exchange-setup tests
# ==============================================================================
init_env
out=$(EXCHANGE_SYNCTHING="$T/work/bin/missing-syncthing" "$SETUP" 2>&1); rc=$?
eq "missing syncthing exits 1" "1" "$rc"
has "missing syncthing prints brew install instruction" "brew install syncthing" "$out"
eq "missing syncthing does not run brew" "0" "$(test -e "$T/work/brew.calls" && echo 1 || echo 0)"

init_env
printf '[{"name": "contabo", "ssh": "contabo-ts:22", "home": "/home/openclawops"}]\n' >"$T/work/hosts-colon.json"
out=$(EXCHANGE_HOSTS="$T/work/hosts-colon.json" "$SETUP" 2>&1); rc=$?
eq "registry ssh alias with a colon exits 1" "1" "$rc"
has "registry ssh alias with a colon is named" "invalid ssh alias 'contabo-ts:22'" "$out"

init_env
out=$(FAKE_TS_DOWN=1 "$SETUP" 2>&1); rc=$?
eq "stopped Tailscale exits 1" "1" "$rc"
has "stopped Tailscale fails loudly" "Tailscale is not running" "$out"

init_env
out=$(HOME="$T/work/home" EXCHANGE_LAUNCHCTL="" "$SETUP" 2>&1); rc=$?
eq "real launchctl refused when HOME != real home" "1" "$rc"
has "real launchctl refusal names guard" "refusing real launchctl" "$out"

# --check before config.xml exists: zero changes
init_env
out=$("$SETUP" --check 2>&1); rc=$?
eq "exchange-setup --check exits 0" "0" "$rc"
has "--check prints would:" "would:" "$out"
eq "--check creates no config.xml" "0" "$(test -e "$EXCHANGE_SYNCTHING_HOME/config.xml" && echo 1 || echo 0)"
eq "--check creates no Exchange dir" "0" "$(test -e "$EXCHANGE_DIR" && echo 1 || echo 0)"
eq "--check creates no LaunchAgent plist" "0" "$(test -e "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist" && echo 1 || echo 0)"
eq "--check runs no brew services" "0" "$(test -e "$T/work/brew.calls" && echo 1 || echo 0)"
eq "--check runs no launchctl bootstrap" "0" "$(grep -c '^bootstrap ' "$FAKE_LAUNCHCTL_STATE/calls" 2>/dev/null || true)"

# Pre-start config.xml lockdown + missing server Syncthing message
init_env
out=$(FAKE_NO_SYNCTHING="contabo-ts second-ts" "$SETUP" 2>&1); rc=$?
MOCK_PID=$(cat "$T/work/mock.pid" 2>/dev/null || true)
eq "initial setup with missing server syncthing exits 0" "0" "$rc"
has "prints missing server syncthing message for contabo" "contabo: no Syncthing yet; run apply, then exchange-setup again" "$out"
has "prints missing server syncthing message for second" "second: no Syncthing yet; run apply, then exchange-setup again" "$out"
eq "creates Exchange/contabo/.stignore" "(?d).DS_Store" "$(cat "$EXCHANGE_DIR/contabo/.stignore")"
eq "creates Exchange/second/.stignore" "(?d).DS_Store" "$(cat "$EXCHANGE_DIR/second/.stignore")"

# Verify config.xml WAS patched BEFORE brew services start syncthing ran!
xml_ok=$(python3 -c '
import xml.etree.ElementTree as ET, sys
root = ET.parse(sys.argv[1]).getroot()
gui = root.find("gui")
opts = root.find("options")
checks = [
    gui.get("enabled") == "true",
    gui.get("tls") == "false",
    gui.findtext("address").strip() == "127.0.0.1:8384",
    [e.text.strip() for e in opts.findall("listenAddress")] == ["tcp://100.73.116.122:22000"],
    opts.findtext("globalAnnounceEnabled").strip() == "false",
    opts.findtext("localAnnounceEnabled").strip() == "false",
    opts.findtext("relaysEnabled").strip() == "false",
    opts.findtext("natEnabled").strip() == "false",
    opts.findtext("urAccepted").strip() == "-1",
    opts.findtext("crashReportingEnabled").strip() == "false",
    opts.findtext("autoUpgradeIntervalH").strip() == "0",
    opts.findtext("startBrowser").strip() == "false",
    opts.findtext("stunKeepaliveStartS").strip() == "0",
    opts.findtext("announceLANAddresses").strip() == "false",
]
print("ok" if all(checks) else f"bad:{checks}")
' "$T/work/config_at_start.xml")
eq "config.xml locked down BEFORE brew services start" "ok" "$xml_ok"

# Verify LaunchAgent plist and launchctl bootstrap
plist_ok=$(python3 -c '
import plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
print("ok" if p["Label"] == "com.colloid.exchange-sweep" and p["KeepAlive"] is True and p["ProgramArguments"] == [sys.argv[2]] else p)
' "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist" "$EXCHANGE_SWEEP_BIN")
eq "LaunchAgent plist matches spec" "ok" "$plist_ok"
eq "launchctl loaded agent" "1" "$(test -e "$FAKE_LAUNCHCTL_STATE/loaded/com.colloid.exchange-sweep" && echo 1 || echo 0)"

# Running-daemon PATCH + restart-required + full multi-host pairing + versioning.params readback
curl -sf -X POST -d '{
  "options": {
    "listenAddresses": ["default"],
    "globalAnnounceEnabled": true,
    "localAnnounceEnabled": false,
    "relaysEnabled": false,
    "natEnabled": false,
    "urAccepted": -1,
    "crashReportingEnabled": false,
    "autoUpgradeIntervalH": 0,
    "startBrowser": false,
    "stunKeepaliveStartS": 0,
    "announceLANAddresses": true
  },
  "trigger_restart_on_patch": true
}' "$EXCHANGE_API/_mock/control" >/dev/null

out=$("$SETUP" 2>&1); rc=$?
eq "running daemon PATCH + restart-required + multi-host pairing exits 0" "0" "$rc"
has "restart-required triggers brew services restart" "services restart syncthing" "$(cat "$T/work/brew.calls")"
has "pairs contabo device" "paired: device contabo" "$out"
has "pairs second device" "paired: device second" "$out"
has "configures exchange-contabo folder" "configured: folder exchange-contabo" "$out"
has "configures exchange-second folder" "configured: folder exchange-second" "$out"

state_ok=$(python3 -c '
import json, urllib.request, sys
st = json.load(urllib.request.urlopen(sys.argv[1] + "/_mock/state"))
opts = st["options"]
devs = {d["name"]: d for d in st["devices"]}
flds = {f["id"]: f for f in st["folders"]}
ok = (
    opts["listenAddresses"] == ["tcp://100.73.116.122:22000"]
    and opts["announceLANAddresses"] is False
    and opts["globalAnnounceEnabled"] is False
    and st["requires_restart"] is False
    and devs["contabo"]["addresses"] == ["tcp://100.90.166.113:22000"]
    and devs["contabo"]["allowedNetworks"] == ["100.64.0.0/10"]
    and devs["contabo"]["autoAcceptFolders"] is False
    and devs["second"]["addresses"] == ["tcp://100.90.166.114:22000"]
    and flds["exchange-contabo"]["versioning"]["params"] == {"cleanoutDays": "30", "maxSize": "2147483648"}
    and flds["exchange-contabo"]["minDiskFree"] == {"value": 10, "unit": "GB"}
    and flds["exchange-contabo"]["ignorePerms"] is True
    and flds["exchange-contabo"]["fsWatcherDelayS"] == 1
    and flds["exchange-second"]["path"].endswith("/Exchange/second")
)
print("ok" if ok else st)
' "$EXCHANGE_API")
eq "REST state verified for options, multi-host devices, and versioning.params" "ok" "$state_ok"

# Second run is idempotent (unchanged LaunchAgent, no extra bootout/bootstrap, recreates state_dir)
rm -rf "$HOME/.local/state/exchange"
calls_before=$(wc -l <"$FAKE_LAUNCHCTL_STATE/calls")
out=$("$SETUP" 2>&1); rc=$?
eq "second run exits 0" "0" "$rc"
has "second run reports unchanged LaunchAgent" "unchanged: com.colloid.exchange-sweep" "$out"
eq "second run does not bootstrap again" "1" "$(grep -c '^bootstrap ' "$FAKE_LAUNCHCTL_STATE/calls")"
eq "second run ensures state_dir exists even when plist unchanged" "1" "$(test -d "$HOME/.local/state/exchange" && echo 1 || echo 0)"

# Readback failure on corrupted options or versioning.params fails loudly
curl -sf -X POST -d '{"corrupt_options": true}' "$EXCHANGE_API/_mock/control" >/dev/null
out=$("$SETUP" 2>&1); rc=$?
eq "options readback mismatch fails loudly" "1" "$rc"
has "options readback mismatch names field" "readback mismatch" "$out"

curl -sf -X POST -d '{"corrupt_options": false, "corrupt_versioning": true, "folders": []}' "$EXCHANGE_API/_mock/control" >/dev/null
out=$("$SETUP" 2>&1); rc=$?
eq "versioning.params readback mismatch fails loudly" "1" "$rc"
has "versioning.params readback mismatch fails" "folder readback mismatch" "$out"
stop_mock

# LaunchAgent plist safety: refuse symlinks, corrupt/unreadable plists, and foreign Labels before mutating
init_env
mkdir -p "$HOME/Library/LaunchAgents"
echo "precious" >"$T/work/foreign.plist"
ln -s "$T/work/foreign.plist" "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist"
out=$("$SETUP" 2>&1); rc=$?
eq "symlink plist refused with exit 1" "1" "$rc"
has "symlink plist refusal names symlink" "symlink" "$out"
eq "symlink plist target untouched" "precious" "$(cat "$T/work/foreign.plist")"
eq "symlink plist left intact" "1" "$(test -L "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist" && echo 1 || echo 0)"
eq "symlink plist refusal makes no state_dir" "0" "$(test -e "$HOME/.local/state/exchange" && echo 1 || echo 0)"

init_env
mkdir -p "$HOME/Library/LaunchAgents"
printf '<plist><broken' >"$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist"
out=$("$SETUP" 2>&1); rc=$?
eq "corrupt plist refused with exit 1" "1" "$rc"
has "corrupt plist refusal names plist" "LaunchAgent plist" "$out"
eq "corrupt plist not overwritten" "<plist><broken" "$(cat "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist")"
eq "corrupt plist refusal creates no config.xml" "0" "$(test -e "$EXCHANGE_SYNCTHING_HOME/config.xml" && echo 1 || echo 0)"

init_env
mkdir -p "$HOME/Library/LaunchAgents"
python3 -c '
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"Label": "com.example.other", "ProgramArguments": ["/bin/true"]}, f)
' "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist"
foreign_before=$(python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist")
out=$("$SETUP" 2>&1); rc=$?
foreign_after=$(python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist")
eq "foreign plist refused with exit 1" "1" "$rc"
has "foreign plist refusal names Label" "Label" "$out"
eq "foreign plist not overwritten" "$foreign_before" "$foreign_after"
eq "foreign plist refusal does not invoke launchctl" "0" "$(test -e "$FAKE_LAUNCHCTL_STATE/calls" && echo 1 || echo 0)"

if [[ $(id -u) -ne 0 ]]; then
  init_env
  mkdir -p "$HOME/Library/LaunchAgents"
  printf 'secret' >"$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist"
  chmod 000 "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist"
  out=$("$SETUP" 2>&1); rc=$?
  chmod 600 "$HOME/Library/LaunchAgents/com.colloid.exchange-sweep.plist"
  eq "unreadable plist refused with exit 1" "1" "$rc"
  has "unreadable plist refusal names plist" "LaunchAgent plist" "$out"
fi

# ==============================================================================
# 2. exchange-sweep tests
# ==============================================================================
init_env
"$T/work/bin/syncthing" generate "--home=$EXCHANGE_SYNCTHING_HOME"
mkdir -p "$EXCHANGE_DIR/contabo/nested/.stversions" "$T/work/outside"
echo "keep-me" >"$EXCHANGE_DIR/contabo/real.txt"
echo "secret" >"$T/work/outside/secret.txt"
ln -s "/etc/hosts" "$T/work/outside/inner_link"
ln -s "/etc/hosts" "$EXCHANGE_DIR/contabo/file_link"
ln -s "$T/work/outside" "$EXCHANGE_DIR/contabo/dir_link"
ln -s "/etc/passwd" "$EXCHANGE_DIR/contabo/nested/.stversions/ver_link"

"$SWEEP" --once
rc=$?
eq "exchange-sweep --once exits 0" "0" "$rc"
eq "file symlink removed" "0" "$(test -L "$EXCHANGE_DIR/contabo/file_link" && echo 1 || echo 0)"
eq "dir symlink removed" "0" "$(test -L "$EXCHANGE_DIR/contabo/dir_link" && echo 1 || echo 0)"
eq ".stversions symlink removed" "0" "$(test -L "$EXCHANGE_DIR/contabo/nested/.stversions/ver_link" && echo 1 || echo 0)"
eq "real file preserved" "keep-me" "$(cat "$EXCHANGE_DIR/contabo/real.txt")"
eq "outside secret untouched (dir symlink not followed)" "secret" "$(cat "$T/work/outside/secret.txt")"
eq "outside inner symlink untouched (dir symlink not followed)" "1" "$(test -L "$T/work/outside/inner_link" && echo 1 || echo 0)"
log_text=$(cat "$EXCHANGE_STATE/sweep.log")
has "sweep.log logs file_link" "file_link" "$log_text"
has "sweep.log logs dir_link" "dir_link" "$log_text"
has "sweep.log logs ver_link" "ver_link" "$log_text"

# Log rotation at 256 KB
python3 -c 'import sys; open(sys.argv[1], "w").write("x" * (256 * 1024 + 10))' "$EXCHANGE_STATE/sweep.log"
ln -s "/etc/hosts" "$EXCHANGE_DIR/contabo/rot_link"
"$SWEEP" --once
eq "sweep.log rotated to sweep.log.1 at 256 KB" "1" "$(test -f "$EXCHANGE_STATE/sweep.log.1" && echo 1 || echo 0)"
has "new sweep.log records rot_link" "rot_link" "$(cat "$EXCHANGE_STATE/sweep.log")"

# Daemon long-poll: ItemFinished batch + daemon restart (since=0 reset + X-Api-Key reload)
start_mock "$PORT" "$STATE_FILE"
"$SWEEP" >/dev/null 2>"$T/work/sweep_daemon.err" &
SWEEP_PID=$!

# Wait for initial poll
for _ in $(seq 30); do
  n=$(python3 -c 'import json, urllib.request, sys; print(len(json.load(urllib.request.urlopen(sys.argv[1]+"/_mock/state"))["poll_log"]))' "$EXCHANGE_API")
  ((n >= 1)) && break
  sleep 0.05
done

# Emit batch of 3 ItemFinished events touching exchange-contabo
ln -s "/etc/hosts" "$EXCHANGE_DIR/contabo/batch_link"
curl -sf -X POST -d '{"events": [
  {"id": 10, "type": "ItemFinished", "data": {"folder": "exchange-contabo", "item": "a"}},
  {"id": 11, "type": "ItemFinished", "data": {"folder": "exchange-contabo", "item": "b"}},
  {"id": 12, "type": "ItemFinished", "data": {"folder": "exchange-contabo", "item": "batch_link"}}
]}' "$EXCHANGE_API/_mock/control" >/dev/null

for _ in $(seq 40); do
  [[ ! -L "$EXCHANGE_DIR/contabo/batch_link" ]] && break
  sleep 0.05
done
eq "daemon sweeps symlink on ItemFinished batch" "0" "$(test -L "$EXCHANGE_DIR/contabo/batch_link" && echo 1 || echo 0)"

# Wait for next poll with since=12
for _ in $(seq 30); do
  has12=$(python3 -c 'import json, urllib.request, sys; log=json.load(urllib.request.urlopen(sys.argv[1]+"/_mock/state"))["poll_log"]; print(any(e["since"]==12 for e in log))' "$EXCHANGE_API")
  [[ $has12 == True ]] && break
  sleep 0.05
done
eq "poll advances since to 12 after batch" "True" "$has12"

# Simulate daemon restart: fail next poll, rotate X-Api-Key in config.xml and mock, reset events from id=1
python3 -c '
import xml.etree.ElementTree as ET, sys
t = ET.parse(sys.argv[1])
t.getroot().find("gui/apikey").text = "KEY-ROTATED-002"
t.write(sys.argv[1], encoding="utf-8", xml_declaration=True)
' "$EXCHANGE_SYNCTHING_HOME/config.xml"
ln -s "/etc/hosts" "$EXCHANGE_DIR/contabo/restart_link"
curl -sf -X POST -d '{"drop_next_poll": true, "api_key": "KEY-ROTATED-002", "events": []}' "$EXCHANGE_API/_mock/control" >/dev/null

for _ in $(seq 50); do
  reloaded=$(python3 -c 'import json, urllib.request, sys; log=json.load(urllib.request.urlopen(sys.argv[1]+"/_mock/state"))["poll_log"]; print(any(e["since"]==0 and e["key"]=="KEY-ROTATED-002" for e in log))' "$EXCHANGE_API")
  [[ $reloaded == True ]] && break
  sleep 0.1
done
eq "after restart, sweep resets since=0 and reloads X-Api-Key" "True" "$reloaded"
eq "after restart, sweep removes symlink" "0" "$(test -L "$EXCHANGE_DIR/contabo/restart_link" && echo 1 || echo 0)"
eq "daemon error messages do not write to stderr" "" "$(cat "$T/work/sweep_daemon.err")"
has "daemon error messages logged to sweep.log" "resetting since=0" "$(cat "$EXCHANGE_STATE/sweep.log")"

# SIGTERM during active long-poll aborts blocking urlopen and exits 0 within 2s
curl -sf -X POST -d '{"poll_hold_s": 10.0}' "$EXCHANGE_API/_mock/control" >/dev/null
for _ in $(seq 30); do
  in_long_poll=$(python3 -c 'import json, urllib.request, sys; log=json.load(urllib.request.urlopen(sys.argv[1]+"/_mock/state"))["poll_log"]; print(any(e.get("hold_s", 0)>=10.0 for e in log))' "$EXCHANGE_API")
  [[ $in_long_poll == True ]] && break
  sleep 0.05
done
eq "daemon entered 10s long-poll before SIGTERM" "True" "$in_long_poll"
sleep 0.1
t0=$(python3 -c 'import time; print(time.monotonic())')
python3 -c 'import os, signal, sys, time
time.sleep(2.0)
try:
    os.kill(int(sys.argv[1]), signal.SIGKILL)
except ProcessLookupError:
    pass
' "$SWEEP_PID" &
watchdog_pid=$!
kill -TERM "$SWEEP_PID"
wait "$SWEEP_PID" 2>/dev/null; sw_rc=$?
kill "$watchdog_pid" 2>/dev/null || true
wait "$watchdog_pid" 2>/dev/null || true
SWEEP_PID=""
elapsed_ok=$(python3 -c 'import sys, time; dt = time.monotonic() - float(sys.argv[1]); print("ok" if dt < 2.0 else f"slow:{dt:.2f}")' "$t0")
eq "SIGTERM during long-poll exits 0" "0" "$sw_rc"
eq "SIGTERM during long-poll exits within 2s" "ok" "$elapsed_ok"
stop_mock

# ==============================================================================
# 3. put tests
# ==============================================================================
init_env
"$T/work/bin/syncthing" generate "--home=$EXCHANGE_SYNCTHING_HOME"
mkdir -p "$EXCHANGE_DIR/contabo" "$EXCHANGE_DIR/second" "$T/work/src/adir"
echo "hello" >"$T/work/src/a.txt"
echo "secret-env" >"$T/work/src/.env"
echo "second-file" >"$T/work/src/s.txt"

start_mock "$PORT" "$STATE_FILE"
curl -sf -X POST -d '{
  "folders": [
    {"id": "exchange-contabo", "devices": [{"deviceID": "MAC"}, {"deviceID": "SRV1"}]},
    {"id": "exchange-second", "devices": [{"deviceID": "MAC"}, {"deviceID": "SRV2"}]}
  ],
  "connections": {
    "SRV1": {"connected": true},
    "SRV2": {"connected": false}
  }
}' "$EXCHANGE_API/_mock/control" >/dev/null

# Atomic suffixing a.txt -> a-2.txt -> a-3.txt and .env -> .env-2
out1=$("$PUT" "$T/work/src/a.txt" 2>"$T/work/err1"); rc1=$?
eq "put a.txt exits 0" "0" "$rc1"
eq "put a.txt prints remote path" "/home/openclawops/Exchange/a.txt" "$out1"
eq "put a.txt copies to clipboard" "/home/openclawops/Exchange/a.txt" "$(cat "$T/work/clipboard.txt")"
eq "put a.txt warns nothing when connected" "" "$(cat "$T/work/err1")"

out2=$("$PUT" "$T/work/src/a.txt" 2>"$T/work/err2"); rc2=$?
eq "second put a.txt suffixes to a-2.txt" "/home/openclawops/Exchange/a-2.txt" "$out2"
eq "a-2.txt exists with contents" "hello" "$(cat "$EXCHANGE_DIR/contabo/a-2.txt")"

out_env1=$("$PUT" "$T/work/src/.env" 2>/dev/null)
out_env2=$("$PUT" "$T/work/src/.env" 2>/dev/null)
eq "put .env first" "/home/openclawops/Exchange/.env" "$out_env1"
eq "put .env suffixes to .env-2" "/home/openclawops/Exchange/.env-2" "$out_env2"

# Multi-file clipboard output (newline-joined)
out_multi=$("$PUT" "$T/work/src/a.txt" "$T/work/src/s.txt" 2>/dev/null)
expected_multi=$'/home/openclawops/Exchange/a-3.txt\n/home/openclawops/Exchange/s.txt'
eq "multi-file put prints newline-joined paths" "$expected_multi" "$out_multi"
eq "multi-file put clipboard matches" "$expected_multi" "$(cat "$T/work/clipboard.txt")"

# Refuse writing through planted symlink
echo "precious" >"$T/work/target.txt"
ln -s "$T/work/target.txt" "$EXCHANGE_DIR/contabo/planted.txt"
echo "overwrite-attempt" >"$T/work/src/planted.txt"
out_sym=$("$PUT" "$T/work/src/planted.txt" 2>/dev/null)
eq "planted symlink causes suffixing to planted-2.txt" "/home/openclawops/Exchange/planted-2.txt" "$out_sym"
eq "planted symlink target untouched" "precious" "$(cat "$T/work/target.txt")"
eq "planted symlink itself untouched" "1" "$(test -L "$EXCHANGE_DIR/contabo/planted.txt" && echo 1 || echo 0)"

# Registry home that is not absolute is refused before any copy
printf '[{"name": "contabo", "ssh": "contabo-ts", "home": "home/openclawops"}]\n' >"$T/work/hosts-relhome.json"
echo "relhome" >"$T/work/src/relhome.txt"
out_rel=$(EXCHANGE_HOSTS="$T/work/hosts-relhome.json" "$PUT" "$T/work/src/relhome.txt" 2>&1); rc_rel=$?
eq "registry relative home exits 1" "1" "$rc_rel"
has "registry relative home is named" "must be an absolute path" "$out_rel"
eq "registry relative home copies nothing" "0" "$(test -e "$EXCHANGE_DIR/contabo/relhome.txt" && echo 1 || echo 0)"

# Reject directory argument
out_dir=$("$PUT" "$T/work/src/adir" 2>&1); rc_dir=$?
eq "put directory exits 1" "1" "$rc_dir"
has "put directory error message" "directory" "$out_dir"

# --host second + disconnected-host warning
out_host=$("$PUT" --host second "$T/work/src/s.txt" 2>"$T/work/err_disc"); rc_host=$?
eq "put --host second exits 0" "0" "$rc_host"
eq "put --host second writes to second Exchange" "second-file" "$(cat "$EXCHANGE_DIR/second/s.txt")"
eq "put --host second copies second home path" "/home/two/Exchange/s.txt" "$(cat "$T/work/clipboard.txt")"
has "disconnected peer warns on stderr" "disconnected" "$(cat "$T/work/err_disc")"
lacks "disconnected peer warning does not say unreachable" "unreachable" "$(cat "$T/work/err_disc")"

# Unreachable daemon warning (distinct from disconnected)
stop_mock
out_unreach=$("$PUT" "$T/work/src/s.txt" 2>"$T/work/err_unreach"); rc_unreach=$?
eq "put with unreachable daemon exits 0" "0" "$rc_unreach"
has "unreachable daemon warns unreachable" "unreachable" "$(cat "$T/work/err_unreach")"
lacks "unreachable daemon does not say disconnected" "disconnected" "$(cat "$T/work/err_unreach")"

# >1 GB folder warning
python3 -c '
import sys
with open(sys.argv[1], "wb") as f:
    f.truncate(1024 * 1024 * 1024 + 4096)
' "$EXCHANGE_DIR/contabo/huge.bin"
"$PUT" "$T/work/src/s.txt" >/dev/null 2>"$T/work/err_big"
has "folder >1 GB warns on stderr" "exceeds 1 GB" "$(cat "$T/work/err_big")"

printf '\n=== %d failures ===\n' "$fails"
exit "$fails"
