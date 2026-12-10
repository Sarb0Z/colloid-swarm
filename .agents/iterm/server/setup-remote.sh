#!/usr/bin/env bash
# The server's side of the remote workflow (docs/notes/2026-12-08-remote-
# workflow-spec.md, sections 2 and 3). It runs as root on the server; `apply`
# sends it with setup-server.sh.
#
# A plain run: mosh and fzf, the Tailscale exit node advertisement off, the
# firewall for ssh and mosh over the tailnet, and a note while tmux 3.8 is not
# installed. No service is started, stopped or restarted, and no port is opened
# to any network but the tailnet's interface.
#
# --cutover does only the tmux cutover, at a moment the operator picks: list
# each tmux server process of openclawops running Ubuntu's /usr/bin/tmux, with
# its sessions and the command that resumes each Claude process in its panes;
# download and check the pinned tmux 3.8 build; stop those servers; install
# /usr/local/bin/tmux and its man page; print the list again. A server running
# any other tmux is never stopped. Downloads happen only when the install is due.
#
# Each step reads the current state and changes only what differs, so a second
# run changes nothing. Before its first change, a file is copied once into
# /root/backups/remote-<date>/ under its own path. --check prints each change a
# run would make, downloads nothing and changes nothing.
#
# Usage: setup-remote.sh [--check] [--cutover]
# Beside it: server-lib.sh and tmux.conf.
# SETUP_ROOT puts a folder in front of every absolute path; only the tests set it.
set -euo pipefail

check=0
cutover=0
for arg in "$@"; do
  case $arg in
    --check) check=1 ;;
    --cutover) cutover=1 ;;
    *)
      echo "usage: setup-remote.sh [--check] [--cutover]" >&2
      exit 2
      ;;
  esac
done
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

# tmux 3.8 from the tmux organization's static builds (tmux/tmux-builds), which
# ship no man page; the man page comes from the 3.8 source release.
tmux_url=https://github.com/tmux/tmux-builds/releases/download/v3.8/tmux-3.8-linux-x86_64.tar.gz
tmux_archive_sha=147849ff18b62a8aa3d5d8f75dd07c3f9fdfad529f932236afdec838fc1d15e1
tmux_binary_sha=76b53fb73d5228ea2f27093f697e49c7047f193eae73c1f8777cf1a16e83cc4b
source_url=https://github.com/tmux/tmux/releases/download/3.8/tmux-3.8.tar.gz
source_sha=e79c699c7e949dccd0a4a125e17b8d1261e311b16979dbc8eb34542f3966d82e
man_member=tmux-3.8/tmux.1
new_tmux=$R/usr/local/bin/tmux
new_man=$R/usr/local/share/man/man1/tmux.1
old_tmux=/usr/bin/tmux

[[ $(id -u) == 0 ]] || die "run as root: apply logs in to contabo-hop as root"
command -v jq >/dev/null || die "jq is needed to read tailscale's preferences and Claude's session files"

sha256() { sha256sum "$1" | awk '{ print $1 }'; }
tmux_binary_pinned() { [[ -f $new_tmux ]] && [[ $(sha256 "$new_tmux") == "$tmux_binary_sha" ]]; }

# ── The transport: mosh, fzf, Tailscale, firewall ────────────────────────────
transport() {
  local missing=() package prefs input ts_input ts_first limit
  for package in mosh fzf; do
    installed "$package" || missing+=("$package")
  done
  if ((${#missing[@]})); then
    refuse_upgrades "${missing[@]}"
    if change "install ${missing[*]}; needrestart restarts nothing"; then
      logged apt-get-install-remote apt-get install -y "${missing[@]}"
    fi
  fi

  # The server offers no exit node (spec ruling 4). `tailscale set` changes the
  # running node's preference and leaves the service as it is. An advertised
  # exit node is the default routes in AdvertiseRoutes; any other route stays.
  #
  # It does offer Proton's address ranges as subnet routes: the Mac's network
  # resets connections to Proton, and the Mac accepts tailnet routes, so only
  # Proton's packets leave through this server. AS62371's IPv4 prefixes from
  # stat.ripe.net/data/announced-prefixes/data.json?resource=AS62371 (2026-12-10).
  # --advertise-routes replaces the whole list, so it is rebuilt from the
  # current routes, without the exit node's default routes.
  local proton_routes=(185.70.40.0/22 79.135.106.0/23 95.36.96.0/24 95.36.98.0/24
    109.224.244.0/24 176.119.200.0/24 185.205.70.0/24 194.0.147.0/24) routes
  if ! command -v tailscale >/dev/null; then
    echo "skip:  tailscale is not installed, so there is no exit node to turn off and no route to offer"
  elif ! prefs=$(tailscale debug prefs 2>&1); then
    problem "cannot read tailscale's preferences, so the exit node advertisement and Proton's routes are unchecked: $prefs"
  elif ! jq -e 'type == "object"' <<<"$prefs" >/dev/null 2>&1; then
    problem "cannot parse tailscale's preferences as JSON, so the exit node advertisement and Proton's routes are unchecked: $prefs"
  else
    if jq -e '[.AdvertiseRoutes[]?] | any(. == "0.0.0.0/0" or . == "::/0")' <<<"$prefs" >/dev/null; then
      if change "turn off this node's Tailscale exit node advertisement"; then
        tailscale set --advertise-exit-node=false
      fi
    fi
    if ! jq -e --args '[.AdvertiseRoutes[]?] as $have | $ARGS.positional - $have | length == 0' \
      "${proton_routes[@]}" <<<"$prefs" >/dev/null; then
      if change "advertise Proton's address ranges (AS62371) as Tailscale subnet routes"; then
        routes=$(jq -r --args '[.AdvertiseRoutes[]? | select(. != "0.0.0.0/0" and . != "::/0")] as $keep
          | $keep + ($ARGS.positional - $keep) | join(",")' "${proton_routes[@]}" <<<"$prefs")
        tailscale set --advertise-routes="$routes"
        echo "note: approve them at login.tailscale.com/admin/machines (this node › Edit route settings); until then no client uses them"
      fi
    fi
  fi

  # tailscaled puts `-j ts-input` ahead of ufw's chains in INPUT and ts-input
  # accepts everything arriving on tailscale0, so tailnet traffic may never reach
  # ufw. When it does not, ufw gets rules for tailscale0 only; the `limit` on 22
  # counts every login, and the tailnet's must not be locked out by it.
  # iptables prints nothing for a chain it cannot read.
  input=$(iptables -S INPUT 2>/dev/null || true)
  ts_input=$(iptables -S ts-input 2>/dev/null || true)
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

  if ! tmux_binary_pinned || [[ ! -f $new_man ]]; then
    echo "note: tmux 3.8 is not installed as /usr/local/bin/tmux; apply --cutover installs it and ends the tmux 3.4 servers"
  fi
}

# ── The tmux cutover ─────────────────────────────────────────────────────────
# launcher <pid>: the command that starts Claude Code as the account the process
# runs as, read from its environment.
launcher() {
  local env profile dir
  env=$(tr '\0' '\n' <"$R/proc/$1/environ")
  profile=$(sed -n 's/^CLAUDE_PROFILE=//p' <<<"$env" | head -n 1)
  dir=$(sed -n 's/^CLAUDE_CONFIG_DIR=//p' <<<"$env" | head -n 1)
  [[ -n $profile ]] || profile=$(sed -nE 's#^.*/\.claude-(work|personal|family|guest)/*$#\1#p' <<<"$dir")
  case $profile in
    work) echo claudew ;;
    personal) echo claudep ;;
    family) echo claudef ;;
    guest) echo claudeg ;;
    *) if [[ -n $dir ]]; then echo "CLAUDE_CONFIG_DIR=$(printf '%q' "$dir") command claude"; else echo "command claude"; fi ;;
  esac
}

# resume_line <pid> <session>: where a Claude process runs, and how to resume it.
resume_line() {
  local pid=$1 env dir folder id=
  env=$(tr '\0' '\n' <"$R/proc/$pid/environ")
  dir=$(sed -n 's/^CLAUDE_CONFIG_DIR=//p' <<<"$env" | head -n 1)
  folder=$(readlink "$R/proc/$pid/cwd")
  # Claude Code keeps one file per running process, named by its pid.
  if [[ -f $R${dir:-/home/$user/.claude}/sessions/$pid.json ]]; then
    id=$(jq -r '.sessionId // empty' "$R${dir:-/home/$user/.claude}/sessions/$pid.json")
  fi
  printf '  session %s, Claude pid %s: cd %q && %s --resume%s\n' "$2" "$pid" "$folder" "$(launcher "$pid")" "${id:+ $id}"
}

# is_claude <pid>: Claude Code's process is named claude, or after its version.
is_claude() {
  local comm
  comm=$(<"$R/proc/$1/comm")
  [[ $comm == claude || $comm =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

# server_socket <pid>: the socket a tmux server listens on, from its command line
# (-S <path> or -L <name>) and TMUX_TMPDIR, as tmux itself picks it.
server_socket() {
  local args dir name=default sock=''
  mapfile -d '' -t args <"$R/proc/$1/cmdline"
  dir=$(tr '\0' '\n' <"$R/proc/$1/environ" | sed -n 's/^TMUX_TMPDIR=//p' | head -n 1)
  set -- "${args[@]:1}"
  while (($#)) && [[ $1 == -* ]]; do
    case $1 in
      -S | -L | -c | -f | -T) [[ $1 == -S ]] && sock=${2:-}; [[ $1 == -L ]] && name=${2:-}; shift ;;
      -S*) sock=${1#-S} ;;
      -L*) name=${1#-L} ;;
    esac
    shift
  done
  echo "$R${sock:-${dir:-/tmp}/tmux-$uid/$name}"
}

# find_old_servers: old_servers maps the pid of each tmux server process of
# openclawops that runs Ubuntu's /usr/bin/tmux to its socket; the others are named
# and kept. A live server whose program cannot be read stops the run, since it
# can be neither listed nor left out safely.
find_old_servers() {
  local d pid exe
  old_servers=()
  for d in "$R"/proc/[0-9]*; do
    pid=${d##*/}
    [[ $(cat "$d/comm" 2>/dev/null) == "tmux: server" ]] || continue
    [[ $(awk '$1 == "Uid:" { print $2 }' "$d/status" 2>/dev/null) == "$uid" ]] || continue
    if ! exe=$(readlink "$d/exe"); then
      [[ -d $d ]] || continue
      die "cannot read /proc/$pid/exe, the program of $user's tmux server pid $pid; nothing was changed"
    fi
    if [[ $exe == "$old_tmux" || $exe == "$old_tmux (deleted)" ]]; then
      old_servers[$pid]=$(server_socket "$pid")
    else
      echo "keep:  $user's tmux server pid $pid runs $exe; it stays running"
    fi
  done
}

# list_old_servers: each old server's sessions and the Claude processes in its
# panes, walked through every descendant of each pane's process.
list_old_servers() {
  local status p pid sock sessions panes pane_pid session found queue more
  local -A kids=()
  for status in "$R"/proc/[0-9]*/status; do
    p=$(awk '$1 == "PPid:" { print $2 }' "$status" 2>/dev/null) || continue
    [[ -n $p ]] && kids[$p]+=" $(basename "$(dirname "$status")")"
  done
  resume_list=''
  for pid in $(printf '%s\n' "${!old_servers[@]}" | sort -n); do
    sock=${old_servers[$pid]}
    sessions=$(as_user "$R$old_tmux" -S "$sock" list-sessions -F '#{session_name}') ||
      die "cannot list the sessions of the tmux server on ${sock#"$R"} (pid $pid)"
    # The pid comes first, space-separated: tmux 3.4 prints a tab in -F output
    # as "_", and a session name may hold spaces.
    panes=$(as_user "$R$old_tmux" -S "$sock" list-panes -a -F '#{pane_pid} #{session_name}') ||
      die "cannot list the panes of the tmux server on ${sock#"$R"} (pid $pid)"
    resume_list+="tmux 3.4 server on ${sock#"$R"} (pid $pid), sessions: ${sessions//$'\n'/, }"$'\n'
    found=0
    while read -r pane_pid session; do
      queue=(${pane_pid:+"$pane_pid"})
      while ((${#queue[@]})); do
        p=${queue[0]} queue=("${queue[@]:1}")
        if [[ -d $R/proc/$p ]] && is_claude "$p"; then
          resume_list+=$(resume_line "$p" "$session")$'\n' found=1
        fi
        read -ra more <<<"${kids[$p]:-}"
        queue+=("${more[@]}")
      done
    done <<<"$panes"
    ((found)) || resume_list+="  no Claude process in its panes"$'\n'
  done
  ((${#old_servers[@]})) || resume_list="no tmux server of $user runs $old_tmux"$'\n'
  printf '%s' "$resume_list"
}

# fetch_pinned <file> <url> <sha256>: a download that must match its pin.
fetch_pinned() {
  echo "fetch: $2"
  curl -fsSL --retry 3 -o "$1" "$2" || die "cannot download $2; nothing was changed"
  [[ $(sha256 "$1") == "$3" ]] || die "$2 has sha256 $(sha256 "$1"), not the pinned $3; nothing was changed"
}

# fetch_build: the pinned build and man page in $work, checked before any server
# stops. A client attached through a pseudo-terminal with the shipped tmux.conf,
# as a server tab's is, proves the build reads this host's terminfo and the
# config; the plugins are not on this scratch HOME, and their two run-shell lines
# fail as setup-server.sh allows.
fetch_build() {
  local attach
  # Global, as the EXIT trap reads it after this function returns.
  work=$(mktemp -d "${TMPDIR:-/tmp}/remote-tmux.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  fetch_pinned "$work/build.tar.gz" "$tmux_url" "$tmux_archive_sha"
  fetch_pinned "$work/source.tar.gz" "$source_url" "$source_sha"
  tar --no-same-owner -xzf "$work/build.tar.gz" -C "$work" tmux
  tar --no-same-owner -xzf "$work/source.tar.gz" -C "$work" "$man_member"
  [[ $(sha256 "$work/tmux") == "$tmux_binary_sha" ]] ||
    die "the extracted tmux binary's sha256 is $(sha256 "$work/tmux"), not the pinned $tmux_binary_sha; nothing was changed"
  [[ $("$work/tmux" -V) == "tmux 3.8" ]] || die "the new binary reports $("$work/tmux" -V), not tmux 3.8; nothing was changed"
  if ! attach=$(cd "$work" && HOME=$work TERM=xterm-256color script -qec \
    "$(printf '%q ' "$work/tmux" -S "$work/smoke" -f "$here/tmux.conf" new-session exit)" /dev/null </dev/null 2>&1) ||
    [[ $attach == *"missing or unsuitable terminal"* ]]; then
    die "tmux 3.8 cannot attach a client with tmux.conf on this host: $attach; nothing was changed"
  fi
  if "$work/tmux" -S "$work/smoke" has-session 2>/dev/null; then
    "$work/tmux" -S "$work/smoke" kill-server
  fi
  echo "ok:    tmux 3.8 matches its pinned sha256 values and attaches a client with tmux.conf"
}

# stop_old_servers: kill-server on each, as openclawops; a server still running
# 10 s later stops the run before the install.
stop_old_servers() {
  local pid sock
  for pid in $(printf '%s\n' "${!old_servers[@]}" | sort -n); do
    sock=${old_servers[$pid]}
    change "stop the tmux 3.4 server on ${sock#"$R"} (pid $pid): its sessions and the Claude processes listed above end" || continue
    as_user "$R$old_tmux" -S "$sock" kill-server || echo "kill-server on ${sock#"$R"} exited $?" >&2
    for _ in {1..20}; do
      [[ -d $R/proc/$pid ]] || break
      sleep 0.5
    done
    [[ ! -d $R/proc/$pid ]] ||
      die "the tmux 3.4 server on ${sock#"$R"} (pid $pid) still runs 10 s after kill-server; tmux 3.8 is not installed"
  done
}

# install_build: root's /usr/local/bin/tmux, first on every login's PATH, and the
# man page; then no /usr/bin/tmux server may be left, one started meanwhile too.
install_build() {
  local what="install tmux 3.8 (tmux/tmux-builds v3.8, sha256 ${tmux_binary_sha:0:12}) as /usr/local/bin/tmux"
  local man="install tmux 3.8's man page as /usr/local/share/man/man1/tmux.1" pid
  if ((check)); then
    tmux_binary_pinned || change "$what" || true
    [[ -f $new_man ]] || change "$man" || true
    return 0
  fi
  if [[ -n ${work:-} ]]; then
    put "$work/tmux" "$new_tmux" 755 "$what" root:root
    put "$work/$man_member" "$new_man" 644 "$man" root:root
  fi
  find_old_servers >/dev/null
  for pid in "${!old_servers[@]}"; do
    problem "the tmux 3.4 server pid $pid on ${old_servers[$pid]#"$R"} still runs; stop it with /usr/bin/tmux -S ${old_servers[$pid]#"$R"} kill-server"
  done
}

tmux_cutover() {
  declare -gA old_servers=()
  uid=$(id -u "$user")
  [[ -f $here/tmux.conf ]] || die "missing $here/tmux.conf, which the new tmux is checked against"
  find_old_servers
  list_old_servers
  local stopping=${#old_servers[@]}
  if ((!check)) && { ! tmux_binary_pinned || [[ ! -f $new_man ]]; }; then
    fetch_build
  fi
  stop_old_servers
  install_build
  if ((stopping && !check)); then
    echo "The Claude sessions the cutover ended, and the commands that resume them:"
    printf '%s' "$resume_list"
  fi
}

if ((cutover)); then
  tmux_cutover
else
  transport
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
