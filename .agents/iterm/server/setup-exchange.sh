#!/usr/bin/env bash
# Server-side Exchange folder setup via Syncthing v2 (docs/notes/2026-12-08-
# remote-workflow-spec.md, section 7). Staged and run by `apply` after
# setup-remote.sh; sources server-lib.sh.
#
# Usage: setup-exchange.sh [--check]
# Beside it: server-lib.sh, exchange.env, syncthing-archive-keyring.gpg, get.
# SETUP_ROOT puts a folder in front of every absolute path (tests only).
# SYNCTHING_API overrides http://127.0.0.1:8384 (tests only).
set -euo pipefail

check=0
for arg in "$@"; do
  case $arg in
    --check) check=1 ;;
    *) echo "usage: setup-exchange.sh [--check]" >&2; exit 2 ;;
  esac
done
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
R=${SETUP_ROOT:-}
prog=setup-exchange
user=openclawops
home=$R/home/$user
backup=$R/root/backups/exchange-$(date +%Y%m%d)
iface=tailscale0
api_url=${SYNCTHING_API:-http://127.0.0.1:8384}
changes=0
problems=0
# shellcheck source=server-lib.sh
source "$here/server-lib.sh"

[[ $(id -u) == 0 ]] || die "run as root: apply logs in to contabo-hop as root"
command -v python3 >/dev/null || die "python3 is needed to configure Syncthing"

write_text_file() {
  local dst=$1 mode=$2 what=$3 owner=$4 body tmp
  [[ ! -L $dst ]] || die "${dst#"$R"} is a symlink; refusing"
  body=$(cat; printf x)
  body=${body%x}
  if [[ -f $dst ]] && [[ $(cat "$dst"; printf x) == "${body}x" ]]; then
    return 0
  fi
  if change "$what"; then
    keep "$dst"
    make_parent "$dst" "$owner"
    tmp=$(mktemp "$(dirname "$dst")/.tmp.XXXXXX")
    printf '%s' "$body" >"$tmp"
    chmod "$mode" "$tmp"
    chown "$owner" "$tmp"
    mv "$tmp" "$dst"
  fi
}

parse_exchange_env() {
  local env_file=$here/exchange.env line key val
  [[ -f $env_file ]] || die "missing $env_file"
  EXCHANGE_HOST='' MAC_DEVICE_ID='' MAC_TAILNET_IP=''
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z $line || $line == \#* ]] && continue
    [[ $line =~ ^([A-Z0-9_]+)=(.*)$ ]] || die "invalid line in exchange.env: $line"
    key=${BASH_REMATCH[1]} val=${BASH_REMATCH[2]}
    case $key in
      EXCHANGE_HOST) EXCHANGE_HOST=$val ;;
      MAC_DEVICE_ID) MAC_DEVICE_ID=$val ;;
      MAC_TAILNET_IP) MAC_TAILNET_IP=$val ;;
      *) die "unexpected key '$key' in exchange.env" ;;
    esac
  done <"$env_file"
  [[ $EXCHANGE_HOST =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "invalid EXCHANGE_HOST '${EXCHANGE_HOST}' in exchange.env"
  [[ $MAC_DEVICE_ID =~ ^[A-Z2-7]{7}(-[A-Z2-7]{7}){7}$ ]] || die "invalid MAC_DEVICE_ID '${MAC_DEVICE_ID}' in exchange.env"
  [[ $MAC_TAILNET_IP =~ ^100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || die "invalid MAC_TAILNET_IP '${MAC_TAILNET_IP}' in exchange.env"
}

syncthing_policy_field() { apt-cache policy syncthing 2>/dev/null | awk -v f="$1" '$1 == f { print $2; exit }'; }

install_syncthing_apt() {
  # Syncthing Release Management <release@syncthing.net> (rsa4096 2024-11-24)
  # Fingerprint: FBA2 E162 F2F4 4657 B38F 0309 E566 5F9B D597 0C47
  local st_key=$R/etc/apt/keyrings/syncthing-archive-keyring.gpg
  local st_list=$R/etc/apt/sources.list.d/syncthing.list
  local st_pref=$R/etc/apt/preferences.d/syncthing.pref
  local st_source="deb [signed-by=/etc/apt/keyrings/syncthing-archive-keyring.gpg] https://apt.syncthing.net/ syncthing stable-v2"
  local st_pref_text=$'Package: *\nPin: origin apt.syncthing.net\nPin-Priority: 990\n'
  local apt_changed=0 cand inst_ver
  [[ -f $here/syncthing-archive-keyring.gpg ]] || die "missing $here/syncthing-archive-keyring.gpg"
  put "$here/syncthing-archive-keyring.gpg" "$st_key" 644 "install Syncthing's apt signing key in /etc/apt/keyrings" root:root
  [[ $(cat "$st_list" 2>/dev/null || true) == "$st_source" ]] || apt_changed=1
  printf '%s\n' "$st_source" | write_text_file "$st_list" 644 "list Syncthing's stable-v2 apt repository" root:root
  [[ -f $st_pref ]] && [[ $(cat "$st_pref"; printf x) == "${st_pref_text}x" ]] || apt_changed=1
  printf '%s' "$st_pref_text" | write_text_file "$st_pref" 644 "pin apt.syncthing.net at priority 990" root:root
  if installed syncthing; then
    inst_ver=$(syncthing_policy_field "Installed:")
    [[ -z $inst_ver || $inst_ver == "(none)" || $inst_ver == 2.* ]] || die "installed syncthing is $inst_ver, expected 2.*"
    return 0
  fi
  cand=$(syncthing_policy_field "Candidate:")
  if ((apt_changed)) || [[ $cand != 2.* ]]; then
    if change "apt-get update, to fetch Syncthing's stable-v2 package list"; then
      logged apt-get-update-syncthing apt-get update
      cand=$(syncthing_policy_field "Candidate:")
    fi
  fi
  if ((!check)) && [[ $cand != 2.* ]]; then
    die "syncthing candidate is '${cand:-none}', expected 2.*; refusing Ubuntu 1.27.2"
  fi
  if [[ $cand == 2.* ]]; then
    refuse_upgrades syncthing
  elif ((check)); then
    echo "         (apt-get -s sees Ubuntu noble's ${cand:-1.27.2} before stable-v2 is fetched; live run requires a 2.* candidate)"
  fi
  if change "install syncthing (stable-v2) with service start held; needrestart restarts nothing"; then
    install_held apt-get-install-syncthing syncthing
  fi
}

install_systemd_dropin() {
  local dropin=$R/etc/systemd/system/syncthing@$user.service.d/override.conf
  local body=$'[Unit]\nAfter=tailscaled.service\n\n[Service]\nMemoryMax=512M\nEnvironment=GOMEMLIMIT=400MiB\nUMask=7027\n'
  if [[ -f $dropin ]] && [[ $(cat "$dropin"; printf x) == "${body}x" ]]; then
    return 0
  fi
  if change "write /etc/systemd/system/syncthing@$user.service.d/override.conf and reload systemd"; then
    keep "$dropin"
    make_parent "$dropin" root:root
    printf '%s' "$body" >"$dropin"
    chmod 644 "$dropin"
    chown root:root "$dropin"
    systemctl daemon-reload
  fi
}

ensure_exchange_files() {
  local ex_dir=$home/Exchange mode
  [[ ! -L $ex_dir ]] || die "${ex_dir#"$R"} is a symlink; refusing"
  if [[ ! -d $ex_dir ]]; then
    if change "create ${ex_dir#"$R"} (0750)"; then
      as_user mkdir -p "$ex_dir"
      chmod 750 "$ex_dir"
      chown "$user:$user" "$ex_dir"
    fi
  else
    mode=$(stat -c '%a' "$ex_dir" 2>/dev/null || stat -f '%Lp' "$ex_dir")
    if [[ $mode != 750 ]] && change "set mode 0750 on ${ex_dir#"$R"}"; then
      chmod 750 "$ex_dir"
      chown "$user:$user" "$ex_dir"
    fi
  fi
  printf '(?d).DS_Store\n' | write_text_file "$ex_dir/.stignore" 644 "write ${ex_dir#"$R"}/.stignore" "$user:$user"
  printf '%s\n' "$EXCHANGE_HOST" | write_text_file "$home/.config/exchange-host" 644 "write $user's ~/.config/exchange-host" "$user:$user"
  [[ -f $here/get ]] || die "missing $here/get"
  [[ ! -L $home/.local/bin/get ]] || die "/home/$user/.local/bin/get is a symlink; refusing"
  put "$here/get" "$home/.local/bin/get" 755 "install get in $user's ~/.local/bin"
}

config_xml_op() {
  python3 - "$1" "$2" "$3" <<'PY'
import os, sys, tempfile, xml.etree.ElementTree as ET
mode, cfg, ip = sys.argv[1], sys.argv[2], sys.argv[3]
OPTS = {
    "globalAnnounceEnabled": "false", "localAnnounceEnabled": "false",
    "relaysEnabled": "false", "natEnabled": "false", "urAccepted": "-1",
    "crashReportingEnabled": "false", "autoUpgradeIntervalH": "0",
    "startBrowser": "false", "stunKeepaliveStartS": "0", "announceLANAddresses": "false",
}
tree = ET.parse(cfg)
root = tree.getroot()
opts, gui = root.find("options"), root.find("gui")
if opts is None or gui is None or not gui.findtext("apikey", ""):
    raise ValueError("config.xml lacks <options>, <gui>, or <apikey>")
listen = f"tcp://{ip}:22000"
dirty = ([e.text for e in opts.findall("listenAddress")] != [listen]
    or any(opts.findtext(k) != v for k, v in OPTS.items())
    or gui.get("enabled") != "true" or gui.get("tls") != "false"
    or gui.findtext("address") != "127.0.0.1:8384")
if mode == "check":
    sys.exit(10 if dirty else 0)
for el in list(opts.findall("listenAddress")):
    opts.remove(el)
ET.SubElement(opts, "listenAddress").text = listen
for k, v in OPTS.items():
    el = opts.find(k) if opts.find(k) is not None else ET.SubElement(opts, k)
    el.text = v
gui.set("enabled", "true")
gui.set("tls", "false")
addr = gui.find("address") if gui.find("address") is not None else ET.SubElement(gui, "address")
addr.text = "127.0.0.1:8384"
ET.indent(tree, space="    ")
with tempfile.NamedTemporaryFile("wb", dir=os.path.dirname(cfg), delete=False) as tf:
    tf.write(ET.tostring(root, encoding="utf-8", xml_declaration=True) + b"\n")
    tf.flush(); os.fsync(tf.fileno()); tmp = tf.name
os.chmod(tmp, 0o600)
os.replace(tmp, cfg)
PY
}

read_api_key() {
  python3 - "$1" <<'PY'
import sys, xml.etree.ElementTree as ET
key = ET.parse(sys.argv[1]).getroot().findtext("./gui/apikey", "")
if not key:
    raise SystemExit("missing gui apikey in config.xml")
print(key)
PY
}

rest_request() {
  python3 - "$1" "$api_url" "$2" "$3" "${4:-}" <<'PY'
import json, sys, urllib.error, urllib.request
method, base, path, key, raw = sys.argv[1], sys.argv[2].rstrip("/"), sys.argv[3], sys.argv[4], sys.argv[5]
hdr = {"X-Api-Key": key}
data = raw.encode() if raw else None
if data is not None:
    hdr["Content-Type"] = "application/json"
req = urllib.request.Request(f"{base}{path}", data=data, headers=hdr, method=method)
try:
    with urllib.request.urlopen(req, timeout=10) as resp:
        print(resp.read().decode())
except urllib.error.HTTPError as exc:
    if exc.code == 404 and method == "GET":
        sys.exit(4)
    raise SystemExit(f"HTTP {exc.code} {method} {path}: {e_body}" if (e_body := exc.read().decode()) else f"HTTP {exc.code} {method} {path}")
except urllib.error.URLError as exc:
    raise SystemExit(f"{method} {path}: {exc.reason}")
PY
}

wait_for_api() {
  local api_key=$1 tries=${SYNCTHING_WAIT_TRIES:-40} i
  for ((i = 0; i < tries; i++)); do
    rest_request GET /rest/config/options "$api_key" >/dev/null 2>&1 && return 0
    sleep 0.25
  done
  die "Syncthing REST API at $api_url did not respond"
}

json_fields_match() {
  python3 - "$1" "$2" <<'PY'
import json, sys
cur, want = json.loads(sys.argv[1]), json.loads(sys.argv[2])
for k, v in want.items():
    if k == "devices":
        if {d.get("deviceID") for d in cur.get("devices", [])} != {d["deviceID"] for d in v}:
            sys.exit(10)
    elif k == "versioning":
        cv = cur.get("versioning")
        if not isinstance(cv, dict) or cv.get("type") != v.get("type"):
            sys.exit(10)
        want_params = v.get("params", {})
        if want_params:
            cp = cv.get("params")
            if not isinstance(cp, dict) or any(cp.get(pk) != pv for pk, pv in want_params.items()):
                sys.exit(10)
    elif cur.get(k) != v:
        sys.exit(10)
PY
}

desired_options_json() {
  python3 - "$1" <<'PY'
import json, sys
print(json.dumps({
    "listenAddresses": [f"tcp://{sys.argv[1]}:22000"],
    "globalAnnounceEnabled": False, "localAnnounceEnabled": False,
    "relaysEnabled": False, "natEnabled": False, "urAccepted": -1,
    "crashReportingEnabled": False, "autoUpgradeIntervalH": 0,
    "startBrowser": False, "stunKeepaliveStartS": 0, "announceLANAddresses": False,
}))
PY
}

ensure_daemon_options() {
  local st_home=$home/.local/state/syncthing st_cfg=$home/.local/state/syncthing/config.xml
  local server_ts_ip opts_json api_key cur_opts rc=0
  server_ts_ip=$(tailscale ip -4 2>/dev/null | head -n 1 || true)
  [[ $server_ts_ip =~ ^100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || die "cannot read server tailnet IP via tailscale ip -4"
  opts_json=$(desired_options_json "$server_ts_ip")
  if [[ ! -f $st_cfg ]] && change "generate Syncthing config in ${st_home#"$R"}"; then
    as_user syncthing generate --home="$st_home"
  fi
  if ! systemctl is-active --quiet "syncthing@$user"; then
    if [[ -f $st_cfg ]]; then
      config_xml_op check "$st_cfg" "$server_ts_ip" || rc=$?
      ((rc == 0 || rc == 10)) || die "invalid Syncthing config.xml in ${st_cfg#"$R"}"
      if ((rc == 10)) && change "harden Syncthing options in ${st_cfg#"$R"} before starting"; then
        keep "$st_cfg"
        config_xml_op patch "$st_cfg" "$server_ts_ip" || die "failed to patch ${st_cfg#"$R"} before starting"
        chown "$user:$user" "$st_cfg"
      fi
    elif ((check)); then
      change "harden Syncthing options in ${st_cfg#"$R"} before first start" || true
    fi
    if change "enable and start syncthing@$user"; then
      systemctl enable --now "syncthing@$user"
      api_key=$(read_api_key "$st_cfg") || die "cannot read API key from ${st_cfg#"$R"}"
      wait_for_api "$api_key"
    fi
    return 0
  fi
  if ! systemctl is-enabled --quiet "syncthing@$user" && change "enable syncthing@$user"; then
    systemctl enable "syncthing@$user"
  fi
  api_key=$(read_api_key "$st_cfg") || die "cannot read API key from ${st_cfg#"$R"}"
  cur_opts=$(rest_request GET /rest/config/options "$api_key") || die "cannot read Syncthing REST options"
  json_fields_match "$cur_opts" "$opts_json" || rc=$?
  ((rc == 0 || rc == 10)) || die "failed comparing Syncthing REST options"
  if ((rc == 10)) && change "reconcile Syncthing options via PATCH /rest/config/options"; then
    rest_request PATCH /rest/config/options "$api_key" "$opts_json" >/dev/null
  fi
}

verify_daemon_options() {
  local st_cfg=$home/.local/state/syncthing/config.xml server_ts_ip opts_json api_key rr_json rr cur_opts
  if ((check)); then
    return 0
  fi
  server_ts_ip=$(tailscale ip -4 2>/dev/null | head -n 1 || true)
  opts_json=$(desired_options_json "$server_ts_ip")
  api_key=$(read_api_key "$st_cfg") || die "cannot read API key from ${st_cfg#"$R"}"
  rr_json=$(rest_request GET /rest/config/restart-required "$api_key") || die "cannot check Syncthing restart-required"
  rr=$(python3 -c 'import json,sys; print("yes" if json.loads(sys.argv[1]).get("requiresRestart") else "no")' "$rr_json")
  if [[ $rr == yes ]]; then
    systemctl restart "syncthing@$user"
    wait_for_api "$api_key"
  fi
  cur_opts=$(rest_request GET /rest/config/options "$api_key") || die "cannot read back Syncthing REST options"
  json_fields_match "$cur_opts" "$opts_json" || die "Syncthing REST options mismatch after verify"
}

sync_rest_entity() {
  local path=$1 want_json=$2 what=$3 api_key=$4
  local cur='' rc=0 merged
  cur=$(rest_request GET "$path" "$api_key") || rc=$?
  ((rc == 0 || rc == 4)) || die "cannot query Syncthing $path"
  if ((rc == 0)); then
    json_fields_match "$cur" "$want_json" || rc=$?
    ((rc == 0 || rc == 10)) || die "failed comparing Syncthing $path"
  else
    rc=10
  fi
  if ((rc == 10)) && change "$what"; then
    merged=$(python3 -c 'import json,sys; c=json.loads(sys.argv[1]) if sys.argv[1] else {}; w=json.loads(sys.argv[2]); print(json.dumps({**c, **w}))' "$cur" "$want_json")
    rest_request PUT "$path" "$api_key" "$merged" >/dev/null
  fi
  if ((!check)); then
    cur=$(rest_request GET "$path" "$api_key") || die "cannot read back Syncthing $path"
    json_fields_match "$cur" "$want_json" || die "Syncthing readback mismatch for $path"
  fi
}

upsert_device_and_folder() {
  local st_home=$home/.local/state/syncthing st_cfg=$home/.local/state/syncthing/config.xml
  local api_key status_json='' local_id dev_json fld_json
  if ((check)) && ! systemctl is-active --quiet "syncthing@$user"; then
    change "configure Mac device $MAC_DEVICE_ID and folder exchange-$EXCHANGE_HOST via Syncthing REST API" || true
    return 0
  fi
  api_key=$(read_api_key "$st_cfg") || die "cannot read API key from ${st_cfg#"$R"}"
  status_json=$(rest_request GET /rest/system/status "$api_key" 2>/dev/null || true)
  local_id=$(python3 -c 'import json,sys; print((json.loads(sys.argv[1]) if sys.argv[1] else {}).get("myID",""))' "$status_json" 2>/dev/null || true)
  [[ -n $local_id ]] || local_id=$(as_user syncthing device-id --home="$st_home" 2>/dev/null || true)
  [[ $local_id =~ ^[A-Z2-7]{7}(-[A-Z2-7]{7}){7}$ ]] || die "cannot read server Syncthing device ID"
  dev_json=$(python3 -c 'import json,sys; print(json.dumps({"deviceID":sys.argv[1],"name":"mac","addresses":[f"tcp://{sys.argv[2]}:22000"],"allowedNetworks":["100.64.0.0/10"],"autoAcceptFolders":False}))' "$MAC_DEVICE_ID" "$MAC_TAILNET_IP")
  fld_json=$(python3 -c 'import json,sys; fid=f"exchange-{sys.argv[1]}"; print(json.dumps({"id":fid,"label":fid,"path":sys.argv[2],"type":"sendreceive","devices":[{"deviceID":sys.argv[3]},{"deviceID":sys.argv[4]}],"fsWatcherEnabled":True,"fsWatcherDelayS":1,"ignorePerms":True,"versioning":{"type":"trashcan","params":{"cleanoutDays":"30","maxSize":"2147483648"}},"minDiskFree":{"value":10,"unit":"GB"}}))' "$EXCHANGE_HOST" "${home#"$R"}/Exchange" "$local_id" "$MAC_DEVICE_ID")
  sync_rest_entity "/rest/config/devices/$MAC_DEVICE_ID" "$dev_json" "configure Mac device $MAC_DEVICE_ID in Syncthing" "$api_key"
  sync_rest_entity "/rest/config/folders/exchange-$EXCHANGE_HOST" "$fld_json" "configure Syncthing folder exchange-$EXCHANGE_HOST" "$api_key"
}

configure_firewall() {
  local input ts_input ts_first
  input=$(iptables -S INPUT 2>/dev/null || true)
  ts_input=$(iptables -S ts-input 2>/dev/null || true)
  ts_first=$(awk '$1 == "-A" && $2 == "INPUT" && / -j ts-input$/ { print "yes"; exit }
    $1 == "-A" && $2 == "INPUT" && / -j ufw-/ { print "no"; exit }' <<<"$input")
  if [[ $ts_first == yes ]] && grep -qxF -- "-A ts-input -i $iface -j ACCEPT" <<<"$ts_input"; then
    echo "note: INPUT jumps to ts-input before ufw's chains and ts-input accepts $iface, so tailnet traffic already passes; no ufw rule is added"
  else
    ufw_allow_in "$iface" 22000/tcp end "Syncthing over the tailnet"
  fi
}

parse_exchange_env
install_syncthing_apt
install_systemd_dropin
ensure_exchange_files
ensure_daemon_options
verify_daemon_options
upsert_device_and_folder
configure_firewall

if ((check)); then
  echo "check: $changes change(s) to make; nothing was changed"
elif ((changes == 0)); then
  echo "nothing to change"
elif [[ -d $backup ]]; then
  echo "backups: ${backup#"$R"}"
fi
if ((problems)); then
  exit 1
fi
