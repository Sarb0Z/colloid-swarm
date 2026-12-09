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
# --cutover does only the tmux cutover, at a moment the operator picks:
#   1. list each tmux server of openclawops that runs Ubuntu's /usr/bin/tmux, its
#      sessions, and each Claude process in its panes with the command that
#      resumes it;
#   2. download the tmux project's static 3.8 build and the 3.8 source (for the
#      man page), and check the pinned sha256 of both and of the binary;
#   3. smoke-test the new binary on a scratch socket;
#   4. stop each server of step 1 with kill-server, as openclawops; one still
#      running 10 s later stops the script before the install;
#   5. install /usr/local/bin/tmux and its man page, then print step 1's list again.
# A server running /usr/local/bin/tmux is never stopped. Downloads happen only
# when the install is needed.
#
# Each step reads the current state and changes only what differs, so a second
# run changes nothing. Before its first change, a file is copied once into
# /root/backups/remote-<date>/ under its own path. --check prints each change a
# run would make, downloads nothing and changes nothing.
#
# Usage: setup-remote.sh [--check] [--cutover]
# Beside it: server-lib.sh.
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

tmux_cutover() {
  local uid status sock pid exe sessions panes session pane_pid p found queue more list='' old_socks=() old_pids=() i need_install=0
  local -A kids=()
  uid=$(id -u "$user")
  # The parent of every process, to walk each pane's descendants. A process may
  # end while it is read; it then has no descendants to find.
  for status in "$R"/proc/[0-9]*/status; do
    [[ -f $status ]] || continue
    p=$(awk '$1 == "PPid:" { print $2 }' "$status" 2>/dev/null) || continue
    [[ -n $p ]] && kids[$p]+=" $(basename "$(dirname "$status")")"
  done

  # 1. Every server on a socket in openclawops' tmux folder. Ubuntu's client
  # cannot talk to a tmux 3.8 server, which the installed 3.8 client then asks.
  # A socket whose server is gone answers neither, or names a process that has
  # since ended, and is skipped. A live server whose program cannot be read
  # stops the run, since it can be neither listed nor left out safely.
  for sock in "$R/tmp/tmux-$uid"/*; do
    [[ -S $sock ]] || continue
    if ! pid=$(as_user "$R$old_tmux" -S "$sock" display-message -p '#{pid}' 2>/dev/null); then
      [[ -x $new_tmux ]] || continue
      pid=$(as_user "$new_tmux" -S "$sock" display-message -p '#{pid}' 2>/dev/null) || continue
    fi
    if ! exe=$(readlink "$R/proc/$pid/exe"); then
      [[ -d $R/proc/$pid ]] || continue
      die "cannot read /proc/$pid/exe, the program of the tmux server on ${sock#"$R"}; nothing was changed"
    fi
    if [[ $exe != "$old_tmux" && $exe != "$old_tmux (deleted)" ]]; then
      echo "keep:  the tmux server on ${sock#"$R"} (pid $pid) runs $exe; it stays running"
      continue
    fi
    sessions=$(as_user "$R$old_tmux" -S "$sock" list-sessions -F '#{session_name}') ||
      die "cannot list the sessions of the tmux server on ${sock#"$R"} (pid $pid)"
    # The pid comes first, space-separated: tmux 3.4 prints a tab in -F output
    # as "_", and a session name may hold spaces.
    panes=$(as_user "$R$old_tmux" -S "$sock" list-panes -a -F '#{pane_pid} #{session_name}') ||
      die "cannot list the panes of the tmux server on ${sock#"$R"} (pid $pid)"
    old_socks+=("$sock")
    old_pids+=("$pid")
    list+="tmux 3.4 server on ${sock#"$R"} (pid $pid), sessions: ${sessions//$'\n'/, }"$'\n'
    found=0
    while read -r pane_pid session; do
      [[ -n $pane_pid ]] || continue
      queue=("$pane_pid")
      while ((${#queue[@]})); do
        p=${queue[0]}
        queue=("${queue[@]:1}")
        if [[ -d $R/proc/$p ]] && is_claude "$p"; then
          list+=$(resume_line "$p" "$session")$'\n'
          found=1
        fi
        read -ra more <<<"${kids[$p]:-}"
        queue+=("${more[@]}")
      done
    done <<<"$panes"
    ((found)) || list+="  no Claude process in its panes"$'\n'
  done
  if ((${#old_socks[@]} == 0)); then
    list="no tmux server of $user runs $old_tmux"$'\n'
  fi
  printf '%s' "$list"

  # 2 and 3. The build and the man page, checked before any server stops.
  if ! tmux_binary_pinned || [[ ! -f $new_man ]]; then
    need_install=1
  fi
  if ((need_install)) && ((!check)); then
    # Global, as the EXIT trap reads it after this function returns.
    work=$(mktemp -d "${TMPDIR:-/tmp}/remote-tmux.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    echo "fetch: $tmux_url"
    curl -fsSL --retry 3 -o "$work/build.tar.gz" "$tmux_url" || die "cannot download $tmux_url; nothing was changed"
    echo "fetch: $source_url"
    curl -fsSL --retry 3 -o "$work/source.tar.gz" "$source_url" || die "cannot download $source_url; nothing was changed"
    [[ $(sha256 "$work/build.tar.gz") == "$tmux_archive_sha" ]] ||
      die "the tmux 3.8 build's sha256 is $(sha256 "$work/build.tar.gz"), not the pinned $tmux_archive_sha; nothing was changed"
    [[ $(sha256 "$work/source.tar.gz") == "$source_sha" ]] ||
      die "the tmux 3.8 source's sha256 is $(sha256 "$work/source.tar.gz"), not the pinned $source_sha; nothing was changed"
    tar --no-same-owner -xzf "$work/build.tar.gz" -C "$work" tmux
    tar --no-same-owner -xzf "$work/source.tar.gz" -C "$work" "$man_member"
    [[ $(sha256 "$work/tmux") == "$tmux_binary_sha" ]] ||
      die "the extracted tmux binary's sha256 is $(sha256 "$work/tmux"), not the pinned $tmux_binary_sha; nothing was changed"
    # The static build reads this host's terminfo; a server it cannot start here
    # stops the cutover before any running server is touched.
    [[ $("$work/tmux" -V) == "tmux 3.8" ]] || die "the new binary reports $("$work/tmux" -V), not tmux 3.8; nothing was changed"
    "$work/tmux" -S "$work/smoke" -f /dev/null new-session -d -s smoke ||
      die "the new tmux cannot start a server on a scratch socket; nothing was changed"
    "$work/tmux" -S "$work/smoke" kill-server
    echo "ok:    tmux 3.8 matches its pinned sha256 values and starts a server"
  fi

  # 4. Stop each 3.4 server; one still running after 10 s stops the install.
  for i in "${!old_socks[@]}"; do
    sock=${old_socks[$i]}
    pid=${old_pids[$i]}
    if change "stop the tmux 3.4 server on ${sock#"$R"} (pid $pid): its sessions and the Claude processes listed above end"; then
      as_user "$R$old_tmux" -S "$sock" kill-server || echo "kill-server on ${sock#"$R"} exited $?" >&2
      for _ in {1..20}; do
        [[ -d $R/proc/$pid ]] || break
        sleep 0.5
      done
      [[ ! -d $R/proc/$pid ]] ||
        die "the tmux 3.4 server on ${sock#"$R"} (pid $pid) still runs 10 s after kill-server; tmux 3.8 is not installed"
    fi
  done

  # 5. The install, root's, read by every login through /usr/local/bin first.
  if ((need_install)); then
    if ((check)); then
      tmux_binary_pinned || change "install tmux 3.8 (tmux/tmux-builds v3.8, sha256 ${tmux_binary_sha:0:12}) as /usr/local/bin/tmux" || true
      [[ -f $new_man ]] || change "install tmux 3.8's man page as /usr/local/share/man/man1/tmux.1" || true
    else
      put "$work/tmux" "$new_tmux" 755 "install tmux 3.8 (tmux/tmux-builds v3.8, sha256 ${tmux_binary_sha:0:12}) as /usr/local/bin/tmux" root:root
      put "$work/$man_member" "$new_man" 644 "install tmux 3.8's man page as /usr/local/share/man/man1/tmux.1" root:root
    fi
  fi
  if ((${#old_socks[@]})) && ((!check)); then
    echo "The Claude sessions the cutover ended, and the commands that resume them:"
    printf '%s' "$list"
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
