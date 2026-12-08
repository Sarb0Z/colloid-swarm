#!/usr/bin/env bash
# The server's side of the remote workflow's transport (docs/notes/2026-12-08-
# remote-workflow-spec.md, section 2): mosh and fzf, the Tailscale exit node
# advertisement off, and the firewall for ssh and mosh over the tailnet. It runs
# as root on the server after setup-server.sh, which `apply` also sends it with.
#
# Each step reads the current state and changes only what differs, so a second
# run changes nothing. Before its first change, a file is copied once into
# /root/backups/remote-<date>/ under its own path. --check prints each change a
# run would make, and changes nothing. No service is started, stopped or
# restarted, and no port is opened to any network but the tailnet's interface.
#
# Usage: setup-remote.sh [--check]
# Beside it: server-lib.sh.
# SETUP_ROOT puts a folder in front of every absolute path; only the tests set it.
set -euo pipefail

check=0
if [[ ${1:-} == --check ]]; then
  check=1
  shift
fi
if (($# != 0)); then
  echo "usage: setup-remote.sh [--check]" >&2
  exit 2
fi
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
R=${SETUP_ROOT:-}
prog=setup-remote
user=openclawops
home=$R/home/$user
backup=$R/root/backups/remote-$(date +%Y%m%d)
iface=tailscale0
changes=0
problems=0
# shellcheck source=server-lib.sh
source "$here/server-lib.sh"

[[ $(id -u) == 0 ]] || die "run as root: apply logs in to contabo-hop as root"
command -v jq >/dev/null || die "jq is needed to read tailscale's preferences"

# ── mosh and fzf ─────────────────────────────────────────────────────────────
missing=()
for package in mosh fzf; do
  installed "$package" || missing+=("$package")
done
if ((${#missing[@]})); then
  refuse_upgrades "${missing[@]}"
  if change "install ${missing[*]}; needrestart restarts nothing"; then
    logged apt-get-install-remote apt-get install -y "${missing[@]}"
  fi
fi

# ── Tailscale: no exit node ──────────────────────────────────────────────────
# The server offers no exit node (spec ruling 4). `tailscale set` changes the running node's preference and leaves the
# service as it is. An advertised exit node is the default routes in
# AdvertiseRoutes; any other route stays.
if ! command -v tailscale >/dev/null; then
  echo "skip:  tailscale is not installed, so there is no exit node to turn off"
elif ! prefs=$(tailscale debug prefs 2>&1); then
  problem "cannot read tailscale's preferences, so the exit node advertisement is unchecked: $prefs"
elif ! jq -e 'type == "object"' <<<"$prefs" >/dev/null 2>&1; then
  problem "cannot parse tailscale's preferences as JSON, so the exit node advertisement is unchecked: $prefs"
elif jq -e '[.AdvertiseRoutes[]?] | any(. == "0.0.0.0/0" or . == "::/0")' <<<"$prefs" >/dev/null; then
  if change "turn off this node's Tailscale exit node advertisement"; then
    tailscale set --advertise-exit-node=false
  fi
fi

# ── Firewall: ssh and mosh over the tailnet ──────────────────────────────────
# tailscaled puts `-j ts-input` ahead of ufw's chains in INPUT and ts-input
# accepts everything arriving on tailscale0, so tailnet traffic may never reach
# ufw. When it does not, ufw gets rules for tailscale0 only; the `limit` on 22
# counts every login, and the tailnet's must not be locked out by it.
# chain_rules <chain>: the chain's rules, or nothing when iptables cannot read it.
chain_rules() { iptables -S "$1" 2>/dev/null || true; }
input=$(chain_rules INPUT)
ts_input=$(chain_rules ts-input)
# The first jump to ts-input comes before the first jump to any ufw chain.
ts_first=$(awk '$1 == "-A" && $2 == "INPUT" && / -j ts-input$/ { print "yes"; exit }
  $1 == "-A" && $2 == "INPUT" && / -j ufw-/ { print "no"; exit }' <<<"$input")
if [[ $ts_first == yes ]] && grep -qxF -- "-A ts-input -i $iface -j ACCEPT" <<<"$ts_input"; then
  echo "note: INPUT jumps to ts-input before ufw's chains and ts-input accepts $iface, so tailnet traffic already passes; no ufw rule is added"
else
  # The number of the v4 `limit` rule on 22, so the tailnet's rule comes first.
  limit=$(ufw status numbered | sed -nE 's#^\[ *([0-9]+)\][[:space:]]+22/tcp[[:space:]]+LIMIT.*#\1#p' | head -n 1)
  ufw_allow_in "$iface" 22/tcp "${limit:-end}" "ssh over the tailnet, placed before the limit rule on 22 when there is one"
  ufw_allow_in "$iface" 60000:61000/udp end "mosh over the tailnet"
fi

# ── Result ───────────────────────────────────────────────────────────────────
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
