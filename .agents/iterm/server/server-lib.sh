# shellcheck shell=bash
# Helpers shared by setup-server.sh and setup-remote.sh; sourced, never run.
# `apply` stages it beside them. The sourcing script sets, before sourcing:
#   prog     its own name, for die's message
#   R        SETUP_ROOT, a folder put in front of every absolute path (tests only)
#   user     the server account whose files it writes; home is that account's home
#   backup   the folder where a file is copied once before its first change
#   check    1 under --check, else 0
#   changes, problems   counters, both starting at 0
# `exit` in a helper ends the sourcing script.
: "${prog:?} ${R?} ${user:?} ${home:?} ${backup:?} ${check:?} ${changes:?} ${problems:?}"
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=l

# die <message>: stop the run. A run that has already started changes says so and
# names its backup folder, as the normal end does, so the operator can find what
# stands; the count includes the change whose step stopped.
die() {
  printf '%s: %s\n' "$prog" "$*" >&2
  if ((changes > 0 && !check)); then
    printf '%s: stopped after %d change(s) started' "$prog" "$changes" >&2
    [[ -d $backup ]] && printf '; backups: %s' "${backup#"$R"}" >&2
    printf '\n' >&2
  fi
  exit 1
}
problem() {
  printf 'PROBLEM: %s\n' "$*" >&2
  problems=$((problems + 1))
}

# change <what>: count and print one change; true when it is to be made now.
change() {
  changes=$((changes + 1))
  if ((check)); then
    echo "would: $1"
    return 1
  fi
  echo "do:    $1"
}

# keep <path>: copy a file or folder into the backup before its first change.
keep() {
  local dest=$backup${1#"$R"}
  if [[ -e $1 && ! -e $dest ]]; then
    mkdir -p "$(dirname "$dest")"
    cp -a "$1" "$dest"
  fi
}

# logged <log name> <command...>: run with its output in the backup folder.
logged() {
  local log=$backup/$1.log
  shift
  mkdir -p "$backup"
  if ! "$@" >"$log" 2>&1; then
    tail -n 20 "$log" >&2
    die "$* failed; its full output is in ${log#"$R"}"
  fi
}

# runuser -u keeps root's environment, so the user's own names are set here.
as_user() {
  runuser -u "$user" -- env -u XDG_RUNTIME_DIR HOME="$home" USER="$user" LOGNAME="$user" "$@"
}

# make_parent <path> <owner>: the folder a new file goes in, made when missing,
# owned by the user for the user's files and by root (0755) for the system's.
make_parent() {
  local dir
  dir=$(dirname "$1")
  [[ -d $dir ]] && return 0
  if [[ $2 == "$user:$user" ]]; then
    as_user mkdir -p "$dir"
  else
    local made=() d=$dir
    while [[ ! -d $d ]]; do
      made=("$d" "${made[@]}")
      d=$(dirname "$d")
    done
    for d in "${made[@]}"; do
      mkdir "$d"
      chmod 755 "$d"
      chown "$2" "$d"
    done
  fi
}

# put <source> <destination> <mode> <what> [owner]: a file the server keeps as shipped.
put() {
  local owner=${5:-$user:$user}
  if [[ -f $2 ]] && cmp -s "$1" "$2"; then
    return 0
  fi
  if change "$4"; then
    keep "$2"
    make_parent "$2" "$owner"
    cp "$1" "$2"
    chmod "$3" "$2"
    chown "$owner" "$2"
  fi
}

# A package dpkg does not know is reported on stderr; here that only means "absent".
installed() { [[ $(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null) == ii* ]]; }
# candidate <package>: apt has a version of it to install.
candidate() {
  local found
  found=$(apt-cache policy "$1" | awk '/Candidate:/ { print $2 }')
  [[ -n $found && $found != "(none)" ]]
}

# refuse_upgrades <package...>: show what apt would install, and stop (a problem
# under --check) when it would upgrade or remove an installed package.
refuse_upgrades() {
  local simulated touched
  simulated=$(apt-get -s install "$@" 2>&1) || die "apt cannot install $*: $simulated"
  grep -E '^Inst ' <<<"$simulated" | sed 's/^/         /' || true
  # "Inst name [installed version] (new version)" is an upgrade.
  touched=$(grep -E '^(Inst [^ ]+ \[|Remv )' <<<"$simulated" || true)
  [[ -n $touched ]] || return 0
  if ((check)); then
    problem "installing $* would upgrade or remove installed packages: $touched"
  else
    die "installing $* would upgrade or remove installed packages, so nothing is installed: $touched"
  fi
}

# install_held <log name> <package> [apt option...]: install a package whose
# postinst may start its service: et's does, and tailscale's does on a reinstall
# of a unit that was enabled. A policy-rc.d answering 101 stops that start, as
# Debian's deb-systemd-invoke reads it, so the first start is this script's,
# after the service's settings are written.
gate=$R/usr/sbin/policy-rc.d
install_held() {
  [[ ! -e $gate ]] || die "$gate already exists; this script will not replace it"
  trap 'rm -f "$gate"' EXIT
  printf '#!/bin/sh\nexit 101\n' >"$gate"
  chmod 755 "$gate"
  logged "$1" apt-get install -y "${@:3}" "$2"
  rm -f "$gate"
  trap - EXIT
  grep -E '^Setting up ' "$backup/$1.log" | sed 's/^/         /' || true
}

# ufw_keep: the firewall's rule files and its numbered listing, backed up before
# the first rule this run adds.
ufw_keep() {
  keep "$R/etc/ufw/user.rules"
  keep "$R/etc/ufw/user6.rules"
  mkdir -p "$backup"
  if [[ ! -e $backup/ufw-status.txt ]]; then
    ufw status numbered >"$backup/ufw-status.txt"
  fi
}

# ufw_allow <port/protocol> <why>: open a port once, the firewall backed up first.
# allow, not limit: ufw's limit rules count every port in one list per address,
# so a client retrying once a second would lock the Mac out of 22.
ufw_allow() {
  if grep -qE "^$1[[:space:]]+ALLOW" <<<"$(ufw status)"; then
    return 0
  fi
  if change "ufw allow $1 ($2)"; then
    ufw_keep
    ufw allow "$1"
  fi
}

# ufw_allow_in <interface> <port/protocol> <position> <why>: allow a port in on
# one interface only, once, the firewall backed up first. <position> is a rule
# number to insert at, or "end". An empty interface is refused: the rule would
# then open the port on every network.
ufw_allow_in() {
  local iface=$1 spec=$2 position=$3 why=$4
  [[ -n $iface ]] || die "ufw_allow_in $spec: no interface; the rule would open the port on every network"
  if grep -qE "^${spec}[[:space:]]+on ${iface}[[:space:]]+ALLOW" <<<"$(ufw status)"; then
    return 0
  fi
  local rule=(allow in on "$iface" to any port "${spec%/*}" proto "${spec#*/}")
  if change "ufw ${rule[*]} at $position ($why)"; then
    ufw_keep
    if [[ $position == end ]]; then
      ufw "${rule[@]}"
    else
      ufw insert "$position" "${rule[@]}"
    fi
  fi
}

# sha256 <file>: the file's SHA-256, as a bare hex string.
sha256() { sha256sum "$1" | awk '{ print $1 }'; }

# fetch_pinned <file> <url> <sha256>: a download that must match its pin. It
# writes only <file>: a refusal leaves every earlier step's changes standing and
# makes none of its own.
fetch_pinned() {
  echo "fetch: $2"
  curl -fsSL --retry 3 -o "$1" "$2" || die "cannot download $2; this step changed nothing"
  [[ $(sha256 "$1") == "$3" ]] || die "$2 has sha256 $(sha256 "$1"), not the pinned $3; this step changed nothing"
}
