#!/usr/bin/env bash
# Tests for .agents/iterm/server/setup-remote.sh over a pretend server folder
# (SETUP_ROOT), with apt-get, dpkg-query, ufw, iptables, tailscale and systemctl
# replaced by stand-ins that log each state-changing call. No network, no root.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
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
mkdir -p "$T/bin"
: >"$ALLCALLS"
stub() { # name body
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"
  chmod +x "$T/bin/$1"
}
stub id '[[ $1 == -u ]] && echo 0'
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
  out=$(cd / && SETUP_ROOT=$R bash "$HERE/setup-remote.sh" "$@" 2>&1)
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
has "check explains why no ufw rule is added" "tailnet traffic already passes; no ufw rule is added" "$out"
lacks "check adds no ufw rule" "ufw allow" "$out"
has "check counts the changes" "check: 2 change(s) to make; nothing was changed" "$out"

# --- ts-input absent: both rules, the 22 rule before the limit --------------------
fresh
rm "$STATE/chain-ts-input"
before=$(tree "$R")
out=$(run --check); rc=$?
eq "check with no ts-input exits 0" 0 "$rc"
has "check names the 22 rule at the limit's place" "would: ufw allow in on tailscale0 to any port 22 proto tcp at 1" "$out"
has "check names the mosh rule" "would: ufw allow in on tailscale0 to any port 60000:61000 proto udp at end" "$out"
has "check counts four changes" "check: 4 change(s) to make; nothing was changed" "$out"
eq "check leaves the server unchanged" "$before" "$(tree "$R")"
eq "check calls nothing that changes state" "" "$(cat "$CALLS")"

out=$(run); rc=$?
eq "run exits 0" 0 "$rc"
calls=$(cat "$CALLS")
has "run installs mosh and fzf with needrestart suspended" \
  "apt-get install -y mosh fzf NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive" "$calls"
has "run turns the advertisement off" "tailscale set --advertise-exit-node=false" "$calls"
eq "the other advertised route stays" '["10.9.0.0/24"]' "$(cat "$STATE/routes")"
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
lacks "no advertisement, no tailscale set" "tailscale set" "$(cat "$CALLS")"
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

((fails == 0)) && echo "remote tests passed" || {
  echo "$fails failed" >&2
  exit 1
}
