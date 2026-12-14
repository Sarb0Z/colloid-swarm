#!/usr/bin/env bash
# Offline tests for .agents/iterm/server/setup-exchange.sh, get, and apply's
# Exchange staging. Uses SETUP_ROOT, a local Python mock REST server, and
# command stand-ins; makes no network calls and needs no root.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
T=$(mktemp -d)
API_PID=""
cleanup() {
  [[ -n $API_PID ]] && kill "$API_PID" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2] in: $3"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: unexpected [$2] in: $3"; fi; }
tree() { (cd "$1" && find . | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort); }

MAC_ID="AAAAAAA-BBBBBBB-CCCCCCC-DDDDDDD-EEEEEEE-FFFFFFF-GGGGGGG-HHHHHHH"
SRV_ID="BBBBBBB-CCCCCCC-DDDDDDD-EEEEEEE-FFFFFFF-GGGGGGG-HHHHHHH-2222222"
MAC_IP="100.73.116.122"
SRV_IP="100.90.166.113"
API_KEY="test-syncthing-api-key"

export STATE=$T/state CALLS=$T/calls ALLCALLS=$T/allcalls
mkdir -p "$T/bin" "$T/tmpd" "$STATE"
: >"$ALLCALLS"

stub() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"
  chmod +x "$T/bin/$1"
}

stub id '[[ $1 == -u ]] && { [[ -n ${2:-} ]] && echo 1000 || echo "${FAKE_UID:-0}"; }'
stub runuser 'while [[ $1 != -- ]]; do shift; done; shift; exec "$@"'
stub chown 'echo "chown $*" >>"$CALLS"'
stub tailscale 'case "$*" in
  "ip -4") [[ -e $STATE/ts-down ]] && exit 1; echo "'"$SRV_IP"'" ;;
  *) echo "tailscale stand-in: unexpected $*" >&2; exit 3 ;;
esac'
stub dpkg-query '[[ -e $STATE/installed-${*: -1} ]] && { printf "ii "; exit 0; }; exit 1'
stub apt-cache '[[ $1 == policy && $2 == syncthing ]] || exit 0
inst="(none)"; [[ -e $STATE/installed-syncthing ]] && inst=$(cat "$STATE/installed-ver" 2>/dev/null || echo "2.2.0")
if [[ -e $STATE/cand-1.27 ]]; then cand="1.27.2~ds4-1ubuntu0.24.04.3"
elif [[ -e $STATE/lists-v2 ]]; then cand="2.2.0"
else cand="1.27.2~ds4-1ubuntu0.24.04.3"; fi
printf "syncthing:\n  Installed: %s\n  Candidate: %s\n  Version table:\n" "$inst" "$cand"
# Emit >64 KB so an early-exiting downstream pipe triggers SIGPIPE under pipefail.
python3 -c "print(\"     1.27.2~ds4-1 500\\n        500 http://archive.ubuntu.com/ubuntu noble/universe amd64 Packages\\n\" * 900)"'
stub apt-get 'case $1 in
  -s) echo "Inst syncthing (2.2.0 apt.syncthing.net)" ;;
  update) echo "apt-get update" >>"$CALLS"
    [[ -e $STATE/force-1.27 ]] || touch "$STATE/lists-v2" ;;
  install)
    gate=$SETUP_ROOT/usr/sbin/policy-rc.d; answer=none
    [[ -x $gate ]] && { "$gate"; answer=$?; }
    echo "apt-get $* policy-rc.d=$answer NEEDRESTART_SUSPEND=${NEEDRESTART_SUSPEND:-} DEBIAN_FRONTEND=${DEBIAN_FRONTEND:-}" >>"$CALLS"
    touch "$STATE/installed-syncthing"; echo "2.2.0" >"$STATE/installed-ver" ;;
  *) echo "apt-get stand-in: unexpected $*" >&2; exit 3 ;;
esac'
stub systemctl 'unit=${*: -1}
case $1 in
  daemon-reload) echo "systemctl daemon-reload" >>"$CALLS" ;;
  is-enabled) [[ -e $STATE/$unit-enabled ]] ;;
  is-active) [[ -e $STATE/$unit-active ]] ;;
  enable)
    echo "systemctl $*" >>"$CALLS"
    if [[ $2 == --now ]]; then
      cfg="$SETUP_ROOT/home/openclawops/.local/state/syncthing/config.xml"
      grep -q "<listenAddress>tcp://'"$SRV_IP"':22000</listenAddress>" "$cfg" &&
        grep -q "<globalAnnounceEnabled>false</globalAnnounceEnabled>" "$cfg" &&
        echo "prestart-locked" >"$STATE/prestart-check" || echo "prestart-UNSAFE" >"$STATE/prestart-check"
      touch "$STATE/$unit-active"
    fi
    touch "$STATE/$unit-enabled" ;;
  restart) echo "systemctl $*" >>"$CALLS"; rm -f "$STATE/restart-required"; touch "$STATE/$unit-active" ;;
  *) echo "systemctl stand-in: unexpected $*" >&2; exit 3 ;;
esac'
stub syncthing 'case $1 in
  generate)
    home_dir=${2#--home=}
    mkdir -p "$home_dir"
    cat >"$home_dir/config.xml" <<XML
<configuration version="51">
  <gui enabled="true" tls="false">
    <address>127.0.0.1:8384</address>
    <apikey>'"$API_KEY"'</apikey>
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
    echo "syncthing generate $home_dir" >>"$CALLS" ;;
  device-id) echo "'"$SRV_ID"'" ;;
  *) echo "syncthing stand-in: unexpected $*" >&2; exit 3 ;;
esac'
stub iptables '[[ $1 == -S && -e $STATE/chain-$2 ]] || { echo "iptables: No chain." >&2; exit 1; }
cat "$STATE/chain-$2"'
stub ufw 'case $1 in
  status) echo "Status: active"; echo; cat "$STATE/ufw-rules" 2>/dev/null || true ;;
  allow) echo "ufw $*" >>"$CALLS"; echo "$*" >>"$STATE/ufw-rules" ;;
  *) echo "ufw stand-in: unexpected $*" >&2; exit 3 ;;
esac'
export PATH=$T/bin:$PATH

start_mock_api() {
  cat >"$T/mock_api.py" <<'PY'
import http.server, json, os, pathlib, sys
state = pathlib.Path(sys.argv[1])
calls = pathlib.Path(sys.argv[2])
api_key, srv_id = sys.argv[3], sys.argv[4]

def db_path():
    return state / "api_db.json"

def load_db():
    if db_path().exists():
        return json.loads(db_path().read_text())
    return {"options": {}, "devices": {}, "folders": {}, "myID": srv_id}

def save_db(db):
    db_path().write_text(json.dumps(db))

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        return
    def _send(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def _auth(self):
        if self.headers.get("X-Api-Key") != api_key:
            self._send(403, {"error": "forbidden"})
            return False
        return True
    def _handle(self, method):
        if not self._auth():
            return
        n = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(n).decode()) if n else None
        if method in ("PATCH", "PUT", "POST"):
            with calls.open("a") as fh:
                fh.write(f"API {method} {self.path}\n")
        db = load_db()
        if self.path == "/rest/config/options":
            if method == "PATCH":
                db["options"].update(body)
                if (state / "corrupt-options-readback").exists():
                    db["options"]["relaysEnabled"] = True
                save_db(db)
            self._send(200, db["options"])
        elif self.path == "/rest/config/restart-required":
            self._send(200, {"requiresRestart": (state / "restart-required").exists()})
        elif self.path == "/rest/system/status":
            self._send(200, {"myID": db["myID"]})
        elif self.path.startswith("/rest/config/devices/"):
            did = self.path.split("/")[-1]
            if method == "PUT":
                db["devices"][did] = body
                save_db(db)
            if did in db["devices"]:
                self._send(200, db["devices"][did])
            else:
                self._send(404, {"error": "not found"})
        elif self.path.startswith("/rest/config/folders/"):
            fid = self.path.split("/")[-1]
            if method == "PUT":
                cv_file = state / "corrupt-versioning"
                if cv_file.exists():
                    mode = cv_file.read_text().strip() or "maxSize"
                    if mode == "type":
                        body["versioning"]["type"] = "simple"
                    elif mode == "cleanoutDays":
                        body["versioning"]["params"]["cleanoutDays"] = "7"
                    else:
                        body["versioning"]["params"]["maxSize"] = "999"
                db["folders"][fid] = body
                save_db(db)
            if fid in db["folders"]:
                fld = json.loads(json.dumps(db["folders"][fid]))
                ver = fld.get("versioning")
                if isinstance(ver, dict):
                    ver.setdefault("cleanupIntervalS", 3600)
                    ver.setdefault("fsPath", "")
                    ver.setdefault("fsType", "basic")
                self._send(200, fld)
            else:
                self._send(404, {"error": "not found"})
        else:
            self._send(404, {"error": "unknown"})
    def do_GET(self): self._handle("GET")
    def do_PATCH(self): self._handle("PATCH")
    def do_PUT(self): self._handle("PUT")

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
(state / "api_port").write_text(str(srv.server_address[1]))
srv.serve_forever()
PY
  python3 "$T/mock_api.py" "$STATE" "$CALLS" "$API_KEY" "$SRV_ID" &
  API_PID=$!
  for _ in $(seq 40); do
    [[ -s $STATE/api_port ]] && break
    sleep 0.05
  done
  API_PORT=$(cat "$STATE/api_port")
  export SYNCTHING_API="http://127.0.0.1:$API_PORT"
}
start_mock_api

R=$T/root
H=$R/home/openclawops
B=$T/bundle
fresh() {
  rm -rf "$R" "$B" "$STATE/api_db.json" "$STATE/lists-v2" "$STATE/installed-syncthing" \
    "$STATE/installed-ver" "$STATE/cand-1.27" "$STATE/force-1.27" "$STATE/ts-down" \
    "$STATE/syncthing@openclawops-enabled" "$STATE/syncthing@openclawops-active" \
    "$STATE/prestart-check" "$STATE/restart-required" "$STATE/corrupt-options-readback" \
    "$STATE/corrupt-versioning" "$STATE/ufw-rules" "$STATE/chain-INPUT" "$STATE/chain-ts-input"
  mkdir -p "$R/etc/apt/sources.list.d" "$R/etc/ufw" "$R/usr/sbin" "$R/root" "$H/.local/bin" "$H/.config" "$B"
  cp "$HERE/setup-exchange.sh" "$HERE/server-lib.sh" "$HERE/syncthing-archive-keyring.gpg" "$HERE/get" "$B/"
  printf 'EXCHANGE_HOST=contabo\nMAC_DEVICE_ID=%s\nMAC_TAILNET_IP=%s\n' "$MAC_ID" "$MAC_IP" >"$B/exchange.env"
  printf '%s\n' '-P INPUT DROP' '-A INPUT -j ts-input' '-A INPUT -j ufw-before-input' >"$STATE/chain-INPUT"
  printf '%s\n' '-N ts-input' '-A ts-input -i tailscale0 -j ACCEPT' >"$STATE/chain-ts-input"
  : >"$CALLS"
}
run() {
  local out rc
  out=$(cd / && SETUP_ROOT=$R TMPDIR=$T/tmpd SYNCTHING_WAIT_TRIES=10 bash "$B/setup-exchange.sh" "$@" 2>&1)
  rc=$?
  cat "$CALLS" >>"$ALLCALLS"
  printf '%s\n' "$out"
  return $rc
}

# --- syntax & lint ------------------------------------------------------------
for f in setup-exchange.sh apply test-exchange.sh; do
  bash -n "$HERE/$f" && ok "bash -n $f" || bad "bash -n $f"
done
python3 -m py_compile "$HERE/get" && ok "py_compile get" || bad "py_compile get"
if command -v shellcheck >/dev/null; then
  shellcheck -S warning -x -P "$HERE" "$HERE/setup-exchange.sh" "$HERE/apply" "$HERE/test-exchange.sh" >"$T/sc.out" 2>&1 &&
    ok "shellcheck server Exchange scripts" || bad "shellcheck: $(cat "$T/sc.out")"
fi

# --- --check on fresh root changes nothing & notes 1.27.2 ---------------------
fresh
before=$(tree "$R")
out=$(run --check); rc=$?
eq "check exits 0" 0 "$rc"
has "check lists keyring" "would: install Syncthing's apt signing key" "$out"
has "check lists source" "would: list Syncthing's stable-v2 apt repository" "$out"
has "check lists pin" "would: pin apt.syncthing.net at priority 990" "$out"
has "check lists update" "would: apt-get update" "$out"
has "check notes 1.27.2 before source fetched" "sees Ubuntu noble's 1.27.2" "$out"
has "check lists install" "would: install syncthing (stable-v2)" "$out"
has "check lists systemd drop-in" "would: write /etc/systemd/system/syncthing@openclawops.service.d/override.conf" "$out"
has "check lists generate" "would: generate Syncthing config" "$out"
has "check lists harden" "would: harden Syncthing options" "$out"
has "check lists start" "would: enable and start syncthing@openclawops" "$out"
has "check lists REST config" "would: configure Mac device" "$out"
has "check skips ufw when ts-input accepts tailscale0" "tailnet traffic already passes; no ufw rule is added" "$out"
has "check counts every change including write_text_file" "check: 14 change(s) to make; nothing was changed" "$out"
eq "check leaves root unchanged" "$before" "$(tree "$R")"
eq "check makes zero mutating calls" "" "$(cat "$CALLS")"

# --- 1.27.2 downgrade refusal -------------------------------------------------
fresh
touch "$STATE/force-1.27"
out=$(run); rc=$?
eq "refuses install when candidate remains 1.27.2 after update" 1 "$rc"
has "names Ubuntu 1.27.2 refusal" "refusing Ubuntu 1.27.2" "$out"
lacks "never calls apt-get install on 1.27.2" "apt-get install" "$(cat "$CALLS")"

fresh
touch "$STATE/installed-syncthing"
echo "1.27.2~ds4-1ubuntu0.24.04.3" >"$STATE/installed-ver"
out=$(run); rc=$?
eq "refuses already-installed 1.27.2" 1 "$rc"
has "names installed 1.27.2 mismatch" "installed syncthing is 1.27.2" "$out"

# --- exchange.env strict key=value validation ---------------------------------
fresh
rm "$B/exchange.env"
out=$(run); rc=$?
eq "missing exchange.env fails" 1 "$rc"

for bad_line in \
  'EXCHANGE_HOST=$(touch '"$T"'/pwned)' \
  'EXCHANGE_HOST=bad_host' \
  'MAC_DEVICE_ID=not-valid' \
  'MAC_TAILNET_IP=192.168.1.1' \
  'EXTRA_KEY=foo' \
  'not_an_assignment'; do
  fresh
  printf 'EXCHANGE_HOST=contabo\nMAC_DEVICE_ID=%s\nMAC_TAILNET_IP=%s\n' "$MAC_ID" "$MAC_IP" >"$B/exchange.env"
  case $bad_line in
    EXCHANGE_HOST=*) printf '%s\nMAC_DEVICE_ID=%s\nMAC_TAILNET_IP=%s\n' "$bad_line" "$MAC_ID" "$MAC_IP" >"$B/exchange.env" ;;
    MAC_DEVICE_ID=*) printf 'EXCHANGE_HOST=contabo\n%s\nMAC_TAILNET_IP=%s\n' "$bad_line" "$MAC_IP" >"$B/exchange.env" ;;
    MAC_TAILNET_IP=*) printf 'EXCHANGE_HOST=contabo\nMAC_DEVICE_ID=%s\n%s\n' "$MAC_ID" "$bad_line" >"$B/exchange.env" ;;
    *) printf '%s\n' "$bad_line" >>"$B/exchange.env" ;;
  esac
  out=$(run); rc=$?
  eq "rejects invalid exchange.env ($bad_line)" 1 "$rc"
  eq "no calls on invalid exchange.env ($bad_line)" "" "$(cat "$CALLS")"
done
[[ ! -e $T/pwned ]] && ok "never executes exchange.env via source" || bad "shell injection executed"

# --- full live run: apt, drop-in, pre-start lockdown, REST upsert, readback ---
fresh
# Seed mock REST server options to match what hardened config.xml boots with.
python3 - "$STATE/api_db.json" "$SRV_IP" "$SRV_ID" <<'PY'
import json, pathlib, sys
pathlib.Path(sys.argv[1]).write_text(json.dumps({
    "options": {
        "listenAddresses": [f"tcp://{sys.argv[2]}:22000"],
        "globalAnnounceEnabled": False, "localAnnounceEnabled": False,
        "relaysEnabled": False, "natEnabled": False, "urAccepted": -1,
        "crashReportingEnabled": False, "autoUpgradeIntervalH": 0,
        "startBrowser": False, "stunKeepaliveStartS": 0, "announceLANAddresses": False,
    },
    "devices": {}, "folders": {}, "myID": sys.argv[3],
}))
PY
out=$(run); rc=$?
eq "live run exits 0" 0 "$rc"
calls=$(cat "$CALLS")
cmp -s "$HERE/syncthing-archive-keyring.gpg" "$R/etc/apt/keyrings/syncthing-archive-keyring.gpg" &&
  ok "keyring installed cleanly" || bad "keyring differs"
eq "apt source matches stable-v2" \
  "deb [signed-by=/etc/apt/keyrings/syncthing-archive-keyring.gpg] https://apt.syncthing.net/ syncthing stable-v2" \
  "$(cat "$R/etc/apt/sources.list.d/syncthing.list")"
has "apt pin priority 990" "Pin-Priority: 990" "$(cat "$R/etc/apt/preferences.d/syncthing.pref")"
has "installs syncthing with policy-rc.d=101" "apt-get install -y syncthing policy-rc.d=101" "$calls"
[[ ! -e $R/usr/sbin/policy-rc.d ]] && ok "policy-rc.d removed after install" || bad "policy-rc.d left"
dropin="$R/etc/systemd/system/syncthing@openclawops.service.d/override.conf"
has "drop-in has [Unit] After=tailscaled.service" "After=tailscaled.service" "$(cat "$dropin")"
has "drop-in has MemoryMax=512M" "MemoryMax=512M" "$(cat "$dropin")"
has "drop-in has GOMEMLIMIT=400MiB" "Environment=GOMEMLIMIT=400MiB" "$(cat "$dropin")"
has "drop-in has UMask=7027" "UMask=7027" "$(cat "$dropin")"
has "calls systemctl daemon-reload" "systemctl daemon-reload" "$calls"
eq "config.xml locked down BEFORE systemctl enable --now" "prestart-locked" "$(cat "$STATE/prestart-check")"
eq "Exchange mode 750" "750" "$(stat -c '%a' "$H/Exchange" 2>/dev/null || stat -f '%Lp' "$H/Exchange")"
eq ".stignore content" "(?d).DS_Store" "$(cat "$H/Exchange/.stignore")"
eq "exchange-host content" "contabo" "$(cat "$H/.config/exchange-host")"
cmp -s "$HERE/get" "$H/.local/bin/get" && ok "get installed" || bad "get differs"
has "calls PUT device" "API PUT /rest/config/devices/$MAC_ID" "$calls"
has "calls PUT folder" "API PUT /rest/config/folders/exchange-contabo" "$calls"

# --- idempotent second run & running daemon reconciliation ------------------
after=$(tree "$R")
: >"$CALLS"
out=$(run); rc=$?
eq "second run exits 0" 0 "$rc"
has "second run prints nothing to change" "nothing to change" "$out"
eq "second run makes zero state calls" "" "$(cat "$CALLS")"
eq "second run leaves root unchanged" "$after" "$(tree "$R")"

# Planted symlink at ~/Exchange/.stignore must be refused without touching target
printf 'root-secret\n' >"$T/root-secret"
rm -f "$R/home/openclawops/Exchange/.stignore"
ln -s "$T/root-secret" "$R/home/openclawops/Exchange/.stignore"
out=$(run); rc=$?
eq "planted .stignore symlink is refused" 1 "$rc"
has "and names the symlink" "is a symlink; refusing" "$out"
eq "symlink target untouched" "root-secret" "$(cat "$T/root-secret")"
rm -f "$R/home/openclawops/Exchange/.stignore"
out=$(run); rc=$?
eq "re-run after removing symlink restores .stignore" 0 "$rc"

# Drift in running daemon -> --check detects without mutating, live PATCHes & restarts once
python3 - "$STATE/api_db.json" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["options"]["listenAddresses"] = ["default"]
d["options"]["announceLANAddresses"] = True
p.write_text(json.dumps(d))
PY
touch "$STATE/restart-required"
: >"$CALLS"
out=$(run --check); rc=$?
eq "running --check with drift exits 0" 0 "$rc"
has "running --check names PATCH" "would: reconcile Syncthing options via PATCH /rest/config/options" "$out"
eq "running --check makes no PATCH or restart" "" "$(cat "$CALLS")"

out=$(run); rc=$?
eq "running reconcile exits 0" 0 "$rc"
calls=$(cat "$CALLS")
has "running reconcile calls PATCH" "API PATCH /rest/config/options" "$calls"
has "running reconcile restarts once on restart-required" "systemctl restart syncthing@openclawops" "$calls"

# --- readback mismatch failures -----------------------------------------------
touch "$STATE/corrupt-options-readback"
python3 - "$STATE/api_db.json" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text()); d["options"]["relaysEnabled"] = True; p.write_text(json.dumps(d))
PY
out=$(run); rc=$?
eq "options readback mismatch fails loudly" 1 "$rc"
rm -f "$STATE/corrupt-options-readback"

# Fix options, test versioning (maxSize, cleanoutDays, type) drift & readback mismatch
python3 - "$STATE/api_db.json" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["options"]["relaysEnabled"] = False
p.write_text(json.dumps(d))
PY
for bad_field in maxSize cleanoutDays type; do
  python3 - "$STATE/api_db.json" "$bad_field" <<'PY'
import json, pathlib, sys
p, field = pathlib.Path(sys.argv[1]), sys.argv[2]
d = json.loads(p.read_text())
ver = {"type": "trashcan", "params": {"cleanoutDays": "30", "maxSize": "2147483648"}}
if field == "type":
    ver["type"] = "simple"
elif field == "cleanoutDays":
    ver["params"]["cleanoutDays"] = "7"
else:
    ver["params"]["maxSize"] = "999"
d["folders"]["exchange-contabo"]["versioning"] = ver
p.write_text(json.dumps(d))
PY
  printf '%s\n' "$bad_field" >"$STATE/corrupt-versioning"
  : >"$CALLS"
  out=$(run); rc=$?
  has "versioning $bad_field drift triggers PUT" "API PUT /rest/config/folders/exchange-contabo" "$(cat "$CALLS")"
  eq "versioning $bad_field readback mismatch fails loudly" 1 "$rc"
  has "names readback mismatch ($bad_field)" "readback mismatch" "$out"
done
rm -f "$STATE/corrupt-versioning"

# --- firewall: ts-input absent adds ufw tailscale0 22000/tcp ------------------
rm -f "$STATE/chain-ts-input"
: >"$CALLS"
python3 - "$STATE/api_db.json" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
d["folders"]["exchange-contabo"]["versioning"] = {"type": "trashcan", "params": {"cleanoutDays": "30", "maxSize": "2147483648"}}
p.write_text(json.dumps(d))
PY
out=$(run); rc=$?
eq "ufw fallback run exits 0" 0 "$rc"
has "adds ufw tailscale0 22000/tcp" "ufw allow in on tailscale0 to any port 22000 proto tcp" "$(cat "$CALLS")"
eq "no bare ufw rule without tailscale0" "" "$(grep '^ufw ' "$ALLCALLS" | grep -v ' on tailscale0 ' || true)"

# --- get CLI tool -------------------------------------------------------------
GH=$T/gethome
mkdir -p "$GH/.config" "$GH/Exchange" "$T/src/subdir"
GET=$HERE/get
out=$(HOME=$GH python3 "$GET" "$T/src/a.txt" 2>&1); rc=$?
eq "get fails without ~/.config/exchange-host" 1 "$rc"
: >"$GH/.config/exchange-host"
out=$(HOME=$GH python3 "$GET" "$T/src/a.txt" 2>&1); rc=$?
eq "get fails on empty ~/.config/exchange-host" 1 "$rc"
echo "../bad" >"$GH/.config/exchange-host"
out=$(HOME=$GH python3 "$GET" "$T/src/a.txt" 2>&1); rc=$?
eq "get fails on invalid ~/.config/exchange-host" 1 "$rc"

echo "contabo" >"$GH/.config/exchange-host"
printf 'one' >"$T/src/a.txt"
printf 'tar' >"$T/src/archive.tar.gz"
printf 'sec' >"$T/src/.env"

tilde='~'
eq "get a.txt prints Mac path" "$tilde/Exchange/contabo/a.txt" "$(HOME=$GH python3 "$GET" "$T/src/a.txt")"
eq "get a.txt again suffixes before last dot" "$tilde/Exchange/contabo/a-2.txt" "$(HOME=$GH python3 "$GET" "$T/src/a.txt")"
eq "get a.txt third time gives -3" "$tilde/Exchange/contabo/a-3.txt" "$(HOME=$GH python3 "$GET" "$T/src/a.txt")"
eq "get archive.tar.gz" "$tilde/Exchange/contabo/archive.tar.gz" "$(HOME=$GH python3 "$GET" "$T/src/archive.tar.gz")"
eq "get archive.tar.gz again suffixes before last dot" "$tilde/Exchange/contabo/archive.tar-2.gz" "$(HOME=$GH python3 "$GET" "$T/src/archive.tar.gz")"
eq "get .env" "$tilde/Exchange/contabo/.env" "$(HOME=$GH python3 "$GET" "$T/src/.env")"
eq "get .env again suffixes dotfile" "$tilde/Exchange/contabo/.env-2" "$(HOME=$GH python3 "$GET" "$T/src/.env")"
eq "copied bytes match" "one" "$(cat "$GH/Exchange/a-2.txt")"

out=$(HOME=$GH python3 "$GET" "$T/src/subdir" 2>&1); rc=$?
eq "get rejects directory source" 1 "$rc"

ln -s "$T/src/a.txt" "$T/src/link.txt"
out=$(HOME=$GH python3 "$GET" "$T/src/link.txt" 2>&1); rc=$?
eq "get rejects symlink source" 1 "$rc"

echo "keep" >"$T/victim"
ln -s "$T/victim" "$GH/Exchange/trap.txt"
printf 'bad' >"$T/src/trap.txt"
out=$(HOME=$GH python3 "$GET" "$T/src/trap.txt" 2>&1); rc=$?
eq "get refuses planted symlink target" 1 "$rc"
eq "planted symlink target untouched" "keep" "$(cat "$T/victim")"

# --- apply staging vs skipping ------------------------------------------------
AH=$T/apply_home
mkdir -p "$AH/.ssh" "$T/ap_dev/accounts" "$T/ap_skills" "$T/ap_st" "$T/ap_bin"
echo "ssh-ed25519 AAAA test@mac" >"$AH/.ssh/id_ed25519.pub"
echo '{"managedSettings":{}}' >"$T/ap_dev/policy.json"
echo '{"managedSettings":{}}' >"$T/ap_dev/accounts/a.json"
echo '{"identities":{}}' >"$T/ap_reg.json"
printf '[{"name":"other","ssh":"other-ts","home":"/home/u"},{"name":"contabo","ssh":"contabo-ts","home":"/home/openclawops"}]\n' >"$T/ap_hosts.json"
printf '#!/usr/bin/env bash\necho "2.1.325 (Claude Code)"\n' >"$T/ap_bin/claude"
printf '#!/usr/bin/env bash\ncase $1 in -C) echo "https://github.com/Sarb0Z/colloid-swarm.git" ;; esac\n' >"$T/ap_bin/git"
printf '#!/usr/bin/env bash\nif [[ $1 == contabo-hop ]]; then cat >"%s/ap_sent.tar"; echo "%s" >"%s/ap_ssh_cmd"; fi\n' "$T" '$2' "$T" >"$T/ap_bin/ssh"
printf '#!/usr/bin/env bash\ncase "$*" in "status --json") echo "{\"BackendState\":\"${AP_TS_STATE:-Running}\"}" ;; "ip -4") [[ ${AP_TS_STATE:-Running} == Running ]] && echo "'"$MAC_IP"'" || exit 1 ;; esac\n' >"$T/ap_bin/tailscale"
printf '#!/usr/bin/env bash\necho "'"$MAC_ID"'"\n' >"$T/ap_bin/syncthing"
if [[ $(uname) != Darwin ]]; then
  printf '#!/usr/bin/env bash\nargs=(); for a in "$@"; do [[ $a == --no-mac-metadata || $a == --no-xattrs ]] || args+=("$a"); done; exec /bin/tar "${args[@]}"\n' >"$T/ap_bin/tar"
  chmod +x "$T/ap_bin/tar"
fi
chmod +x "$T/ap_bin/"*

ap_run() {
  PATH="$T/ap_bin:$PATH" HOME=$AH \
    CLAUDE_DEVICE_DIR="$T/ap_dev" GIT_IDENTITIES="$T/ap_reg.json" CLAUDE_SKILLS_DIR="$T/ap_skills" \
    APPLY_TAILSCALE="$T/ap_bin/tailscale" APPLY_SYNCTHING="$1" \
    APPLY_SYNCTHING_HOME="$T/ap_st" APPLY_HOSTS="$T/ap_hosts.json" \
    bash "$HERE/apply" --check 2>&1
}

out=$(ap_run "$T/ap_bin/syncthing"); rc=$?
eq "apply skips when cert.pem absent" 0 "$rc"
has "apply prints skip message" "Exchange: skipped, no Syncthing on this Mac (run exchange-setup first)" "$out"
lacks "apply omits setup-exchange.sh from ssh cmd when skipped" "setup-exchange.sh" "$(cat "$T/ap_ssh_cmd")"
lacks "apply omits setup-exchange.sh from tar when skipped" "setup-exchange.sh" "$(tar -tf "$T/ap_sent.tar")"

: >"$T/ap_st/cert.pem"
rm -f "$T/ap_sent.tar" "$T/ap_ssh_cmd"
out=$(AP_TS_STATE=Stopped ap_run "$T/ap_bin/syncthing"); rc=$?
eq "apply fails loudly when Tailscale is stopped" 1 "$rc"
[[ ! -e $T/ap_sent.tar ]] && ok "apply does not invoke ssh when Tailscale stopped" || bad "apply invoked ssh with Tailscale stopped"

out=$(ap_run "$T/ap_bin/syncthing"); rc=$?
eq "apply with Syncthing present exits 0" 0 "$rc"
sent=$(tar -tf "$T/ap_sent.tar" | sed 's#^\./##')
for f in exchange.env setup-exchange.sh syncthing-archive-keyring.gpg get; do
  has "apply stages $f" "$f" "$sent"
done
env_staged=$(tar -xOf "$T/ap_sent.tar" ./exchange.env)
has "exchange.env resolves contabo-ts entry" "EXCHANGE_HOST=contabo" "$env_staged"
has "exchange.env has Mac device ID" "MAC_DEVICE_ID=$MAC_ID" "$env_staged"
has "exchange.env has Mac tailnet IP" "MAC_TAILNET_IP=$MAC_IP" "$env_staged"
has "apply chains setup-exchange.sh inside { ...; }" 'setup-remote.sh" --check && bash "$d/setup-exchange.sh" --check' "$(cat "$T/ap_ssh_cmd")"

# Fallback to first entry when contabo-ts is not in dev-hosts.json
printf '[{"name":"alpha","ssh":"alpha-ts","home":"/home/u"},{"name":"beta","ssh":"beta-ts","home":"/home/u"}]\n' >"$T/ap_hosts.json"
out=$(ap_run "$T/ap_bin/syncthing"); rc=$?
eq "apply falls back to first dev-hosts entry" 0 "$rc"
has "exchange.env uses first host name" "EXCHANGE_HOST=alpha" "$(tar -xOf "$T/ap_sent.tar" ./exchange.env)"

((fails == 0)) && echo "exchange tests passed" || { echo "$fails failed" >&2; exit 1; }
