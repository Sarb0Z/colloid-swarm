#!/usr/bin/env bash
# Tests for .agents/iterm/server/setup-remote.sh over a pretend server folder
# (SETUP_ROOT), with apt-get, dpkg-query, ufw, iptables, tailscale, systemctl,
# runuser, chown, curl, sha256sum, Ubuntu's tmux and /proc replaced by
# stand-ins that log each state-changing call. No network, no root.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
REAL_SHA256SUM=$(command -v sha256sum)
fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() {
  printf 'FAIL %s\n' "$1" >&2
  fails=$((fails + 1))
}
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2] in: $3"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: unexpected [$2] in: $3"; fi; }
tree() { (cd "$1" && find . | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort); }

# --- stand-ins ----------------------------------------------------------------
# $CALLS logs what changes state; $ALLCALLS keeps every run's log.
export STATE=$T/state CALLS=$T/calls ALLCALLS=$T/allcalls
mkdir -p "$T/bin" "$T/tmpd"
: >"$ALLCALLS"
stub() { # name body
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"
  chmod +x "$T/bin/$1"
}
# id -u is root's 0; id -u openclawops is 1000.
stub id '[[ $1 == -u ]] && { [[ -n ${2:-} ]] && echo 1000 || echo 0; }'
stub runuser 'while [[ $1 != -- ]]; do shift; done; shift; exec "$@"'
stub chown 'echo "chown $*" >>"$CALLS"'
# curl -fsSL --retry 3 -o <file> <url> copies the fixture named by the url's last part.
stub curl 'echo "curl ${*: -1}" >>"$CALLS"; cp "$STATE/fixtures/$(basename "${*: -1}")" "${*: -2:1}"'
# util-linux script -qec <command> /dev/null runs the command on a pseudo-terminal;
# the stand-in logs it and runs it, or answers as tmux does for an unknown
# terminal while $STATE/attach-fails exists.
stub script '[[ $1 == -qec && $3 == /dev/null ]] || { echo "script stand-in: unexpected $*" >&2; exit 3; }
echo "TERM=$TERM $2" >>"$STATE/attach"
[[ -e $STATE/attach-fails ]] && { echo "open terminal failed: missing or unsuitable terminal: xterm-256color"; exit 1; }
bash -c "$2"'
# A file whose real sha256 has a line in $STATE/hash-map reads as the pinned
# value on that line, so a fixture stands for the real download; any other file
# keeps its real sha256.
stub sha256sum 'real=$("'"$REAL_SHA256SUM"'" "$1" | cut -d" " -f1)
pinned=$(awk -v r="$real" "\$1 == r { print \$2 }" "$STATE/hash-map" 2>/dev/null)
echo "${pinned:-$real}  $1"'
stub dpkg-query '[[ -e $STATE/installed-${*: -1} ]] && { printf "ii "; exit 0; }; exit 1'
stub apt-get 'packages=(); for a in "${@:2}"; do [[ $a == -* ]] || packages+=("$a"); done
case $1 in
  -s)
    [[ -e $STATE/sim-upgrade ]] && echo "Inst libc6 [2.39-0ubuntu8.6] (2.39-0ubuntu8.7 Ubuntu:24.04/noble-updates [amd64])"
    for p in "${packages[@]:1}"; do echo "Inst $p (1.0-1 Ubuntu:24.04/noble [amd64])"; done ;;
  install)
    echo "apt-get $* NEEDRESTART_SUSPEND=${NEEDRESTART_SUSPEND:-} DEBIAN_FRONTEND=${DEBIAN_FRONTEND:-}" >>"$CALLS"
    for p in "${packages[@]}"; do touch "$STATE/installed-$p"; done ;;
  *) echo "apt-get stand-in: unexpected $*" >&2; exit 3 ;;
esac'
# No service is started, stopped or restarted: any call is logged for the tests to find.
stub systemctl 'echo "systemctl $*" >>"$CALLS"'
# A rule is one line of $STATE/ufw-rules, as `ufw status` prints it. An allow
# without "on <interface>" is stored as a bare port, which the tests must never see.
stub ufw 'render() { cat "$STATE/ufw-rules"; }
add() { # position, then the allow arguments
  local pos=$1 spec to
  shift
  [[ $1 == allow ]] && shift
  if [[ $1 == in && $2 == on ]]; then
    spec="${7}/${9} on $3"
  else
    spec="$*"
  fi
  printf "%-27s  %-10sAnywhere\n" "$spec" ALLOW >"$STATE/new-rule"
  if [[ $pos == end ]]; then cat "$STATE/new-rule" >>"$STATE/ufw-rules"
  else
    { head -n $((pos - 1)) "$STATE/ufw-rules"; cat "$STATE/new-rule"; tail -n +"$pos" "$STATE/ufw-rules"; } >"$STATE/ufw-next"
    mv "$STATE/ufw-next" "$STATE/ufw-rules"
  fi
}
case $1 in
  status)
    echo "Status: active"; echo
    if [[ ${2:-} == numbered ]]; then
      echo "     To                         Action      From"
      awk "{ printf \"[%2d] %s\n\", NR, \$0 }" "$STATE/ufw-rules"
    else
      echo "To                         Action      From"; render
    fi ;;
  insert) echo "ufw $*" >>"$CALLS"; pos=$2; shift 2; add "$pos" "$@" ;;
  allow|allow\ *) echo "ufw $*" >>"$CALLS"; add end "$@" ;;
  *) echo "ufw stand-in: unexpected $*" >&2; exit 3 ;;
esac'
# iptables -S <chain> prints $STATE/chain-<chain>; a chain with no file does not exist.
stub iptables '[[ $1 == -S && -e $STATE/chain-$2 ]] || { echo "iptables: No chain/target/match by that name." >&2; exit 1; }
cat "$STATE/chain-$2"'
# tailscale debug prefs prints the node's preferences; AdvertiseRoutes comes from $STATE/routes.
stub tailscale 'case "$*" in
  "debug prefs") [[ -e $STATE/ts-down ]] && { echo "failed to connect to local tailscaled" >&2; exit 1; }
    [[ -e $STATE/ts-prefs ]] && { cat "$STATE/ts-prefs"; exit 0; }
    printf "{\"WantRunning\": true, \"AdvertiseRoutes\": %s}\n" "$(cat "$STATE/routes")" ;;
  "set --advertise-exit-node=false") echo "tailscale $*" >>"$CALLS"
    jq -c "map(select(. != \"0.0.0.0/0\" and . != \"::/0\"))" "$STATE/routes" >"$STATE/routes.next"
    mv "$STATE/routes.next" "$STATE/routes" ;;
  "set --advertise-routes="*) echo "tailscale $*" >>"$CALLS"
    jq -cn --arg list "${2#--advertise-routes=}" "\$list | split(\",\")" >"$STATE/routes" ;;
  *) echo "tailscale stand-in: unexpected $*" >&2; exit 3 ;;
esac'
export PATH=$T/bin:$PATH

# A pretend server: what contabo-hop's firewall held on 2026-12-08 as far as the
# script reads it. Tailscale advertises an exit node, neither package is installed,
# and ts-input accepts tailscale0 first (the common case); a row changes one thing.
R=$T/root
fresh() {
  rm -rf "$R" "$STATE"
  mkdir -p "$STATE" "$R/etc/ufw" "$R/usr/sbin" "$R/root"
  echo "### tuple ### limit tcp 22 0.0.0.0/0 any 0.0.0.0/0 in" >"$R/etc/ufw/user.rules"
  echo "### tuple ### limit tcp 22 ::/0 any ::/0 in" >"$R/etc/ufw/user6.rules"
  {
    printf "%-27s%-12sAnywhere\n" "22/tcp" LIMIT
    printf "%-27s%-12sAnywhere\n" "2022/tcp" ALLOW
    printf "%-27s%-12sAnywhere (v6)\n" "22/tcp (v6)" LIMIT
  } >"$STATE/ufw-rules"
  printf '%s\n' '["0.0.0.0/0","::/0","10.9.0.0/24"]' >"$STATE/routes"
  printf '%s\n' '-P INPUT DROP' '-A INPUT -j ts-input' '-A INPUT -j ufw-before-logging-input' '-A INPUT -j ufw-before-input' >"$STATE/chain-INPUT"
  printf '%s\n' '-N ts-input' '-A ts-input -i lo -s 100.90.166.113/32 -j ACCEPT' \
    '-A ts-input ! -i tailscale0 -s 100.64.0.0/10 -j DROP' '-A ts-input -i tailscale0 -j ACCEPT' >"$STATE/chain-ts-input"
  : >"$CALLS"
}
run() {
  local out rc
  out=$(cd / && SETUP_ROOT=$R TMPDIR=$T/tmpd bash "$HERE/setup-remote.sh" "$@" 2>&1)
  rc=$?
  cat "$CALLS" >>"$ALLCALLS"
  printf '%s\n' "$out"
  return $rc
}
ufw_rules() { sed 's/  */ /g' "$STATE/ufw-rules" | paste -sd'|' -; }

for f in setup-remote.sh server-lib.sh test-remote.sh; do
  bash -n "$HERE/$f" && ok "bash -n $f" || bad "bash -n $f"
done

# --- ts-input accepts tailscale0 ahead of ufw: no ufw rule ----------------------
fresh
out=$(run --check); rc=$?
eq "check exits 0" 0 "$rc"
has "check names the packages" "would: install mosh fzf" "$out"
has "check names the exit node change" "would: turn off this node's Tailscale exit node advertisement" "$out"
has "check names the Proton routes" "would: advertise Proton's address ranges (AS62371) as Tailscale subnet routes" "$out"
has "check explains why no ufw rule is added" "tailnet traffic already passes; no ufw rule is added" "$out"
lacks "check adds no ufw rule" "ufw allow" "$out"
has "check counts the changes" "check: 3 change(s) to make; nothing was changed" "$out"
has "without --cutover a missing tmux 3.8 is only a note" "note: tmux 3.8 is not installed as /usr/local/bin/tmux" "$out"
lacks "and no tmux server is listed or stopped" "tmux 3.4 server on" "$out"

# --- ts-input absent: both rules, the 22 rule before the limit --------------------
fresh
rm "$STATE/chain-ts-input"
before=$(tree "$R")
out=$(run --check); rc=$?
eq "check with no ts-input exits 0" 0 "$rc"
has "check names the 22 rule at the limit's place" "would: ufw allow in on tailscale0 to any port 22 proto tcp at 1" "$out"
has "check names the mosh rule" "would: ufw allow in on tailscale0 to any port 60000:61000 proto udp at end" "$out"
has "check counts five changes" "check: 5 change(s) to make; nothing was changed" "$out"
eq "check leaves the server unchanged" "$before" "$(tree "$R")"
eq "check calls nothing that changes state" "" "$(cat "$CALLS")"

out=$(run); rc=$?
eq "run exits 0" 0 "$rc"
calls=$(cat "$CALLS")
has "run installs mosh and fzf with needrestart suspended" \
  "apt-get install -y mosh fzf NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive" "$calls"
has "run turns the advertisement off" "tailscale set --advertise-exit-node=false" "$calls"
eq "the other route stays, Proton's ranges join it, and no default route" \
  '["10.9.0.0/24","185.70.40.0/22","79.135.106.0/23","95.36.96.0/24","95.36.98.0/24","109.224.244.0/24","176.119.200.0/24","185.205.70.0/24","194.0.147.0/24"]' \
  "$(cat "$STATE/routes")"
has "run says the ranges need approval" "approve them at login.tailscale.com/admin/machines" "$out"
eq "the tailnet's 22 rule sits before the limit, the mosh range after the rules" \
  "22/tcp on tailscale0 ALLOW Anywhere|22/tcp LIMIT Anywhere|2022/tcp ALLOW Anywhere|22/tcp (v6) LIMIT Anywhere (v6)|60000:61000/udp on tailscale0 ALLOW Anywhere" \
  "$(ufw_rules)"
bk=$R/root/backups/remote-$(date +%Y%m%d)
[[ -f $bk/etc/ufw/user.rules && -f $bk/etc/ufw/user6.rules && -f $bk/ufw-status.txt ]] &&
  ok "the firewall is backed up before its first rule" || bad "firewall backup missing"
has "run names the backup folder" "backups: /root/backups/remote-" "$out"
lacks "no service is touched" "systemctl" "$calls"

# --- a second run changes nothing -------------------------------------------------
after=$(tree "$R")
: >"$CALLS"
out=$(run); rc=$?
eq "a second run exits 0" 0 "$rc"
has "a second run says so" "nothing to change" "$out"
eq "a second run calls nothing that changes state" "" "$(cat "$CALLS")"
eq "a second run leaves the server unchanged" "$after" "$(tree "$R")"
out=$(run --check)
has "a second check prints no change" "check: 0 change(s) to make" "$out"

# --- a rule already there is skipped, the other added ------------------------------
fresh
rm "$STATE/chain-ts-input"
printf "%-27s%-12sAnywhere\n" "22/tcp on tailscale0" ALLOW >>"$STATE/ufw-rules"
run >/dev/null
lacks "a present 22 rule is not added again" "port 22 proto tcp" "$(cat "$CALLS")"
has "the missing mosh rule is added" "port 60000:61000 proto udp" "$(cat "$CALLS")"

# --- the other firewall shapes ------------------------------------------------------
fresh
printf '%s\n' '-P INPUT DROP' '-A INPUT -j ufw-before-input' '-A INPUT -j ts-input' >"$STATE/chain-INPUT"
run >/dev/null
has "ts-input behind ufw's chains does not count: rules added" "ufw insert 1 allow in on tailscale0" "$(cat "$CALLS")"
fresh
printf '%s\n' '-N ts-input' '-A ts-input ! -i tailscale0 -j ACCEPT' >"$STATE/chain-ts-input"
run >/dev/null
has "ts-input not accepting tailscale0 does not count: rules added" "ufw insert 1 allow in on tailscale0" "$(cat "$CALLS")"
fresh
rm "$STATE/chain-INPUT" "$STATE/chain-ts-input"
run >/dev/null
has "unreadable chains do not count: rules added" "ufw insert 1 allow in on tailscale0" "$(cat "$CALLS")"

# --- the exit node: turned off only when on ----------------------------------------
fresh
printf '%s\n' '["10.9.0.0/24"]' >"$STATE/routes"
out=$(run --check)
lacks "no advertisement, no change" "exit node" "$out"
run >/dev/null
lacks "no advertisement, no exit node call" "advertise-exit-node" "$(cat "$CALLS")"

# --- Proton's ranges: set only when one is missing ---------------------------------
fresh
printf '%s\n' '["10.9.0.0/24","185.70.40.0/22","79.135.106.0/23","95.36.96.0/24","95.36.98.0/24","109.224.244.0/24","176.119.200.0/24","185.205.70.0/24","194.0.147.0/24"]' >"$STATE/routes"
run >/dev/null
lacks "every Proton range advertised: no routes call" "advertise-routes" "$(cat "$CALLS")"
fresh
printf '%s\n' '["185.70.40.0/22"]' >"$STATE/routes"
out=$(run --check)
has "one range is not enough: the change is named" "would: advertise Proton's address ranges" "$out"
fresh
touch "$STATE/ts-down"
out=$(run); rc=$?
eq "tailscale preferences unreadable: the run fails" 1 "$rc"
has "and says what is unchecked" "PROBLEM: cannot read tailscale's preferences" "$out"
fresh
echo "not json" >"$STATE/ts-prefs"
out=$(run --check); rc=$?
eq "non-JSON tailscale preferences under --check: exits 1" 1 "$rc"
has "and names the parse problem under --check" "PROBLEM: cannot parse tailscale's preferences as JSON" "$out"
lacks "and makes no tailscale set call under --check" "tailscale set" "$(cat "$CALLS")"
: >"$CALLS"
out=$(run); rc=$?
eq "non-JSON tailscale preferences in live run: exits 1" 1 "$rc"
has "and names the parse problem in live run" "PROBLEM: cannot parse tailscale's preferences as JSON" "$out"
lacks "and makes no tailscale set call in live run" "tailscale set" "$(cat "$CALLS")"

# --- a held-package conflict stops the run ------------------------------------------
fresh
touch "$STATE/sim-upgrade"
out=$(run --check); rc=$?
eq "check with an upgrade pending exits 1" 1 "$rc"
has "check names the upgrade as a problem" "PROBLEM: installing mosh fzf would upgrade or remove installed packages" "$out"
fresh
touch "$STATE/sim-upgrade"
out=$(run); rc=$?
eq "a run with an upgrade pending exits 1" 1 "$rc"
has "and says nothing is installed" "so nothing is installed" "$out"
eq "and changes nothing, not even the later steps" "" "$(cat "$CALLS")"

# --- no rule without an interface -----------------------------------------------------
eq "no ufw call in any run lacks 'on tailscale0'" "" "$(grep '^ufw ' "$ALLCALLS" | grep -v ' on tailscale0 ' || true)"
[[ -s $ALLCALLS ]] && grep -q '^ufw ' "$ALLCALLS" && ok "the runs did add ufw rules to check" || bad "no ufw rule was added in any run"
fresh
out=$(cd / && SETUP_ROOT=$R bash -c 'prog=t R=$SETUP_ROOT user=u home=/h backup=$SETUP_ROOT/b check=0 changes=0 problems=0; source "$1"; ufw_allow_in "" 22/tcp end why' _ "$HERE/server-lib.sh" 2>&1)
rc=$?
eq "ufw_allow_in refuses an empty interface" 1 "$rc"
has "and says why" "no interface" "$out"
eq "and calls no ufw" "" "$(cat "$CALLS")"

# --- the tmux cutover --------------------------------------------------------------
# Fixtures for the two downloads: a build holding a stand-in tmux, and a source
# tarball holding the man page. hash-map makes them read as the pinned values.
PIN_BUILD=147849ff18b62a8aa3d5d8f75dd07c3f9fdfad529f932236afdec838fc1d15e1
PIN_BINARY=76b53fb73d5228ea2f27093f697e49c7047f193eae73c1f8777cf1a16e83cc4b
PIN_SOURCE=e79c699c7e949dccd0a4a125e17b8d1261e311b16979dbc8eb34542f3966d82e
FX=$T/fixtures
mkdir -p "$FX/build" "$FX/other" "$FX/source/tmux-3.8"
printf '#!/usr/bin/env bash\ncase $1 in -V) echo "tmux 3.8" ;; esac\nexit 0\n' >"$FX/build/tmux"
printf '#!/usr/bin/env bash\necho "a binary that is not the pinned one"\n' >"$FX/other/tmux"
chmod 755 "$FX/build/tmux" "$FX/other/tmux"
printf '.TH TMUX 1\n' >"$FX/source/tmux-3.8/tmux.1"
tar -czf "$FX/build.tar.gz" -C "$FX/build" tmux
tar -czf "$FX/other.tar.gz" -C "$FX/other" tmux
tar -czf "$FX/source.tar.gz" -C "$FX/source" tmux-3.8
real() { "$REAL_SHA256SUM" "$1" | cut -d' ' -f1; }
# proc <pid> <ppid> <comm> <exe> <cwd> [VAR=value...]: one process of openclawops
# (uid 1000) in the pretend /proc; its command line is its program alone.
proc() {
  local d=$R/proc/$1
  mkdir -p "$d"
  printf 'Name:\t%s\nUid:\t1000\t1000\t1000\t1000\nPPid:\t%s\n' "$3" "$2" >"$d/status"
  printf '%s\n' "$3" >"$d/comm"
  printf '%s\0' "$4" >"$d/cmdline"
  ln -s "$4" "$d/exe"
  ln -s "$5" "$d/cwd"
  printf '%s\0' "${@:6}" >"$d/environ"
}
# server <pid> <socket name> <exe> <command line...>: a tmux server process that
# Ubuntu's tmux stand-in answers for on that socket.
server() {
  proc "$1" 1 "tmux: server" "$3" /home/openclawops
  printf '%s\0' "${@:4}" >"$R/proc/$1/cmdline"
  echo "$1" >"$STATE/server-$2"
}
# Ubuntu's tmux talks to a server through $STATE: server-<socket> holds its pid.
# Like the real 3.4 client, it talks to a tmux 3.8 server too (both speak
# protocol 8). kill-server ends the server's /proc entry unless $STATE/survive
# exists; with $STATE/respawn, a new tmux 3.4 server (pid 6000) starts meanwhile.
OLD_TMUX='#!/usr/bin/env bash
sock=$2 name=$(basename "$2")
case $3 in
  display-message) cat "$STATE/server-$name" ;;
  list-sessions) cat "$STATE/sessions-$name" ;;
  list-panes) cat "$STATE/panes-$name" 2>/dev/null || true ;;
  kill-server) echo "kill-server ${sock#"$SETUP_ROOT"}" >>"$CALLS"
    [[ -e $STATE/survive ]] || rm -rf "$SETUP_ROOT/proc/$(cat "$STATE/server-$name")"
    if [[ -e $STATE/respawn ]]; then
      rm "$STATE/respawn"; d=$SETUP_ROOT/proc/6000; mkdir -p "$d"
      printf "Uid:\t1000\t1000\t1000\t1000\nPPid:\t1\n" >"$d/status"; echo "tmux: server" >"$d/comm"
      printf "tmux\0-L\0late\0" >"$d/cmdline"; : >"$d/environ"; ln -s /usr/bin/tmux "$d/exe"
    fi ;;
  *) echo "tmux stand-in: unexpected $*" >&2; exit 3 ;;
esac'
# contabo on 2026-12-09, plus what the cutover must tell apart: Ubuntu's tmux
# serving sessions on the default socket, with a work Claude (session file
# present) and a guest Claude (none) in its panes; the stale `tmux -CC` client;
# a tmux 3.8 server on another socket.
cutover_server() {
  fresh
  mkdir -p "$STATE/fixtures" "$R/usr/bin" "$R/home/openclawops/.claude-work/sessions"
  cp "$FX/build.tar.gz" "$STATE/fixtures/tmux-3.8-linux-x86_64.tar.gz"
  cp "$FX/source.tar.gz" "$STATE/fixtures/tmux-3.8.tar.gz"
  printf '%s %s\n' "$(real "$FX/build.tar.gz")" "$PIN_BUILD" "$(real "$FX/build/tmux")" "$PIN_BINARY" \
    "$(real "$FX/source.tar.gz")" "$PIN_SOURCE" >"$STATE/hash-map"
  printf '%s\n' "$OLD_TMUX" >"$R/usr/bin/tmux"
  chmod +x "$R/usr/bin/tmux"
  printf '%s\n' main "my notes" >"$STATE/sessions-default"
  # As tmux prints -F '#{pane_pid} #{session_name}'.
  printf '900 main\n901 my notes\n' >"$STATE/panes-default"
  server 889360 default /usr/bin/tmux tmux new-session -d -s main
  server 7000 new /usr/local/bin/tmux /usr/local/bin/tmux -L new new-session -d
  proc 97243 1 "tmux: client" /usr/bin/tmux /home/openclawops
  proc 900 889360 bash /usr/bin/bash /home/openclawops
  proc 901 889360 bash /usr/bin/bash /home/openclawops
  proc 910 900 2.1.325 /home/openclawops/.local/share/claude/versions/2.1.325 /home/openclawops/Projects/Acme/app \
    CLAUDE_PROFILE=work CLAUDE_CONFIG_DIR=/home/openclawops/.claude-work
  proc 911 901 claude /home/openclawops/.local/bin/claude "/home/openclawops/Projects/my notes" \
    CLAUDE_CONFIG_DIR=/home/openclawops/.claude-guest
  proc 912 910 bash /usr/bin/bash /home/openclawops/Projects/Acme/app
  echo '{"pid": 910, "sessionId": "5f0c1d2e-aaaa-bbbb-cccc-0123456789ab"}' >"$R/home/openclawops/.claude-work/sessions/910.json"
  : >"$CALLS"
}
WORK_RESUME='session main, Claude pid 910: cd /home/openclawops/Projects/Acme/app && claudew --resume 5f0c1d2e-aaaa-bbbb-cccc-0123456789ab'
GUEST_RESUME='session my notes, Claude pid 911: cd /home/openclawops/Projects/my\ notes && claudeg --resume'

cutover_server
before=$(tree "$R")
out=$(run --check --cutover); rc=$?
eq "check --cutover exits 0" 0 "$rc"
has "check --cutover names the tmux 3.4 server and its sessions" "tmux 3.4 server on /tmp/tmux-1000/default (pid 889360), sessions: main, my notes"$'\n' "$out"
has "and the work Claude with its session ID" "$WORK_RESUME" "$out"
has "and the guest Claude, which has no session file, with a bare --resume" "$GUEST_RESUME"$'\n' "$out"
has "check --cutover names the stop" "would: stop the tmux 3.4 server on /tmp/tmux-1000/default (pid 889360)" "$out"
has "the tmux 3.8 server is kept" "keep:  openclawops's tmux server pid 7000 runs /usr/local/bin/tmux; it stays running" "$out"
lacks "the stale tmux client is not taken for a server" "97243" "$out"
has "check --cutover names the install" "would: install tmux 3.8 (tmux/tmux-builds v3.8, sha256 76b53fb73d52) as /usr/local/bin/tmux" "$out"
has "check --cutover names the man page" "would: install tmux 3.8's man page" "$out"
has "check --cutover counts three changes" "check: 3 change(s) to make; nothing was changed" "$out"
lacks "check --cutover leaves the transport alone" "mosh" "$out"
eq "check --cutover downloads nothing and stops nothing" "" "$(cat "$CALLS")"
eq "check --cutover leaves the server unchanged" "$before" "$(tree "$R")"
out=$(run --cutover --check); rc=$?
has "the flags work in either order" "check: 3 change(s) to make" "$out"

# A download that is not the pinned one stops the cutover before any server stops.
cutover_server
cp "$FX/other.tar.gz" "$STATE/fixtures/tmux-3.8-linux-x86_64.tar.gz"
out=$(run --cutover); rc=$?
eq "a build archive with another sha256 fails the cutover" 1 "$rc"
has "and says so" "tmux-3.8-linux-x86_64.tar.gz has sha256 $(real "$FX/other.tar.gz"), not the pinned $PIN_BUILD" "$out"
lacks "and stops no server" "kill-server" "$(cat "$CALLS")"
[[ ! -e $R/usr/local/bin/tmux ]] && ok "and installs nothing" || bad "a mismatched archive installed tmux"
cutover_server
cp "$FX/other.tar.gz" "$STATE/fixtures/tmux-3.8-linux-x86_64.tar.gz"
printf '%s %s\n' "$(real "$FX/other.tar.gz")" "$PIN_BUILD" >>"$STATE/hash-map"
out=$(run --cutover); rc=$?
eq "a pinned archive holding another binary fails the cutover" 1 "$rc"
has "and says so" "the extracted tmux binary's sha256 is $(real "$FX/other/tmux"), not the pinned $PIN_BINARY" "$out"
lacks "and stops no server" "kill-server" "$(cat "$CALLS")"
[[ ! -e $R/usr/local/bin/tmux ]] && ok "and installs nothing" || bad "a mismatched binary was installed"
eq "and leaves no scratch folder" "" "$(find "$T/tmpd" -mindepth 1)"

# A live server whose program cannot be read (root without ptrace access, as in
# a container) stops the cutover instead of being left off the list.
cutover_server
rm "$R/proc/889360/exe"
out=$(run --check --cutover); rc=$?
eq "an unreadable server program fails the check" 1 "$rc"
has "and names it" "cannot read /proc/889360/exe, the program of openclawops's tmux server pid 889360; nothing was changed" "$out"
out=$(run --cutover); rc=$?
eq "and fails the cutover" 1 "$rc"
eq "before any download or stop" "" "$(cat "$CALLS")"

# A tmux 3.4 server on a socket of its own (-S) is found by its process.
cutover_server
server 5000 work.sock /usr/bin/tmux tmux -S /home/openclawops/work.sock new-session -d -s w
echo w >"$STATE/sessions-work.sock"
out=$(run --check --cutover); rc=$?
has "a tmux 3.4 server on another socket is listed" "tmux 3.4 server on /home/openclawops/work.sock (pid 5000), sessions: w"$'\n'"  no Claude process in its panes" "$out"
has "and would be stopped" "would: stop the tmux 3.4 server on /home/openclawops/work.sock (pid 5000)" "$out"

# The new tmux must attach a client with tmux.conf before any server stops.
cutover_server
touch "$STATE/attach-fails"
out=$(run --cutover); rc=$?
eq "a client the new tmux cannot attach fails the cutover" 1 "$rc"
has "and says so" "tmux 3.8 cannot attach a client with tmux.conf on this host: open terminal failed: missing or unsuitable terminal: xterm-256color" "$out"
lacks "and stops no server" "kill-server" "$(cat "$CALLS")"
[[ ! -e $R/usr/local/bin/tmux ]] && ok "and installs nothing" || bad "tmux installed after a failed attach"

# A tmux 3.4 server started while the cutover ran fails it after the install.
cutover_server
touch "$STATE/respawn"
out=$(run --cutover); rc=$?
eq "a tmux 3.4 server left after the install fails the cutover" 1 "$rc"
has "and names it with the command that stops it" \
  "PROBLEM: the tmux 3.4 server pid 6000 on /tmp/tmux-1000/late still runs; stop it with /usr/bin/tmux -S /tmp/tmux-1000/late kill-server" "$out"

# A server that outlives kill-server stops the cutover before the install.
cutover_server
touch "$STATE/survive"
out=$(run --cutover); rc=$?
eq "a server still running after kill-server fails the cutover" 1 "$rc"
has "and says so" "the tmux 3.4 server on /tmp/tmux-1000/default (pid 889360) still runs 10 s after kill-server; tmux 3.8 is not installed" "$out"
[[ ! -e $R/usr/local/bin/tmux ]] && ok "and installs nothing" || bad "tmux installed while a 3.4 server ran"

# The cutover.
cutover_server
out=$(run --cutover); rc=$?
eq "the cutover exits 0" 0 "$rc"
calls=$(cat "$CALLS")
eq "it downloads both, stops only Ubuntu's tmux server, then installs as root" \
  "curl https://github.com/tmux/tmux-builds/releases/download/v3.8/tmux-3.8-linux-x86_64.tar.gz|curl https://github.com/tmux/tmux/releases/download/3.8/tmux-3.8.tar.gz|kill-server /tmp/tmux-1000/default|chown root:root $R/usr/local|chown root:root $R/usr/local/bin|chown root:root $R/usr/local/bin/tmux|chown root:root $R/usr/local/share|chown root:root $R/usr/local/share/man|chown root:root $R/usr/local/share/man/man1|chown root:root $R/usr/local/share/man/man1/tmux.1" \
  "$(paste -sd'|' - <<<"$calls")"
cmp -s "$FX/build/tmux" "$R/usr/local/bin/tmux" && ok "the pinned binary is installed" || bad "the installed tmux differs"
eq "with mode 755" "-rwxr-xr-x" "$(ls -l "$R/usr/local/bin/tmux" | cut -c1-10)"
cmp -s "$FX/source/tmux-3.8/tmux.1" "$R/usr/local/share/man/man1/tmux.1" && ok "the man page is installed" || bad "the man page differs"
[[ -d $R/proc/7000 ]] && ok "the tmux 3.8 server still runs" || bad "the tmux 3.8 server was stopped"
has "the resume list is printed again after the install" \
  "The Claude sessions the cutover ended, and the commands that resume them:"$'\n'"tmux 3.4 server on /tmp/tmux-1000/default" "$out"
eq "the resume list comes twice" 2 "$(grep -cF -- "$WORK_RESUME" <<<"$out")"
eq "the cutover leaves no scratch folder" "" "$(find "$T/tmpd" -mindepth 1)"
has "the new tmux attached a client in a terminal with the shipped tmux.conf" "TERM=xterm-256color" "$(cat "$STATE/attach")"
has "and with tmux.conf beside the script" "-f $HERE/tmux.conf new-session exit" "$(cat "$STATE/attach")"

# A rerun with the pinned binary in place and no tmux 3.4 server changes nothing.
after=$(tree "$R")
: >"$CALLS"
out=$(run --cutover); rc=$?
eq "a second cutover exits 0" 0 "$rc"
has "and says there is nothing to change" "nothing to change" "$out"
has "and finds no tmux 3.4 server" "no tmux server of openclawops runs /usr/bin/tmux" "$out"
eq "and downloads and stops nothing" "" "$(cat "$CALLS")"
eq "and leaves the server unchanged" "$after" "$(tree "$R")"
out=$(run --check)
lacks "once tmux 3.8 is installed a plain run notes nothing about it" "tmux 3.8 is not installed" "$out"

((fails == 0)) && echo "remote tests passed" || {
  echo "$fails failed" >&2
  exit 1
}
