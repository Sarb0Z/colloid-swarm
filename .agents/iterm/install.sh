#!/usr/bin/env bash
# Install the iTerm2 pane commands, the Dev server tab and the phone link for
# this user. Safe to rerun: what is in place is left alone, and nothing that is
# not this script's own link is replaced.
#
#   install.sh [--zone <IANA zone>]   Link bin/*, connect/dev-server,
#                                     connect/rem and connect/dev-sessions into
#                                     ~/.local/bin; write the Dev server profile
#                                     (connect/dev-server.json, with this home
#                                     in its command) to iTerm2's DynamicProfiles;
#                                     install com.colloid.dev-sessions-watch.plist
#                                     in ~/Library/LaunchAgents; and install the
#                                     phone link (phone/install.py says what
#                                     that is): its hook in each Claude
#                                     account's settings.json and its two
#                                     launchd agents. --zone is the phone's time
#                                     zone, by default this Mac's. A refusal
#                                     changes nothing, the links, the watch
#                                     agent and the profile included.
#   install.sh --tls-proxy HOST:PORT  The same, with the phone link's signal-cli
#                                     reaching Signal through the Signal TLS
#                                     proxy at HOST:PORT. The setting is saved,
#                                     so a later install without the flag keeps
#                                     it; --tls-proxy none clears it.
#   install.sh --check                Print what an install would change, and
#                                     change nothing.
#   install.sh --uninstall [--check]  Remove the phone link's parts, and only
#                                     those: the pane commands, rem,
#                                     dev-sessions, its watch agent and the
#                                     profile stay.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
mode=install check="" zone="" proxy=""
while (($#)); do
  case $1 in
    --check) check=--check ;;
    --uninstall) mode=uninstall ;;
    --zone)
      [[ $# -ge 2 ]] || { echo "install.sh: --zone needs a time zone, for example Europe/Lisbon" >&2; exit 2; }
      zone=$2
      shift
      ;;
    --tls-proxy)
      [[ $# -ge 2 ]] || { echo "install.sh: --tls-proxy needs HOST:PORT, for example 62.171.166.213:8443, or none" >&2; exit 2; }
      proxy=$2
      shift
      ;;
    *)
      echo "usage: install.sh [--check] [--uninstall] [--zone <IANA zone>] [--tls-proxy HOST:PORT|none]" >&2
      exit 2
      ;;
  esac
  shift
done

bin_dir=$HOME/.local/bin
profile_dir="$HOME/Library/Application Support/iTerm2/DynamicProfiles"
profile=$profile_dir/dev-server.json
watch_label=com.colloid.dev-sessions-watch
watch_plist="$HOME/Library/LaunchAgents/$watch_label.plist"
watch_launchctl=${DEV_SESSIONS_LAUNCHCTL:-${PHONE_LINK_LAUNCHCTL:-}}
sources=("$here"/bin/* "$here/connect/dev-server" "$here/connect/rem" "$here/connect/dev-sessions")
for extra in put exchange-setup exchange-sweep move-conversations; do
  [[ -f $here/connect/$extra ]] && sources+=("$here/connect/$extra")
done

# The profile as installed: the repository's, with its stand-in home replaced
# by this one. Written through python so any home stays valid JSON. iTerm2
# splits Command into words itself (quotes and backslashes, as a shell does;
# componentsInShellCommand in sources/Categories/NSStringITerm.m), so the
# program's path is shell-quoted when the home holds a space or a quote.
render_profile() {
  python3 -I - "$here/connect/dev-server.json" "$HOME" <<'PY'
import json, shlex, sys
profiles = json.load(open(sys.argv[1]))
for entry in profiles["Profiles"]:
    program, _, arguments = entry["Command"].partition(" ")
    command = shlex.quote(program.replace("/Users/alice", sys.argv[2]))
    entry["Command"] = command + (" " + arguments if arguments else "")
sys.stdout.write(json.dumps(profiles, separators=(",", ":")) + "\n")
PY
}

check_watch_prereqs() {
  python3 -I - "$HOME" "$watch_plist" "$watch_label" "$watch_launchctl" <<'PY'
import os, plistlib, pwd, shutil, sys
import xml.parsers.expat
from pathlib import Path

home, plist_str, label, named_ctl = sys.argv[1:5]
plist_path = Path(plist_str)
if plist_path.is_symlink():
    print(f"install.sh: {plist_path} is a symlink; refusing to replace a foreign plist", file=sys.stderr)
    sys.exit(1)
if plist_path.exists():
    try:
        with open(plist_path, "rb") as stream:
            data = plistlib.load(stream)
    except (OSError, plistlib.InvalidFileException, ValueError, xml.parsers.expat.ExpatError) as exc:
        print(f"install.sh: {plist_path} is unreadable or not a valid plist ({exc}); refusing to replace it", file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict) or data.get("Label") != label:
        print(f"install.sh: {plist_path} has Label {data.get('Label') if isinstance(data, dict) else None!r}, expected {label!r}; refusing to replace a foreign plist", file=sys.stderr)
        sys.exit(1)

if not named_ctl:
    real_home = pwd.getpwuid(os.getuid()).pw_dir
    if os.path.realpath(home) != os.path.realpath(real_home):
        print(
            f"install.sh: HOME is {home}, not this user's home {real_home}: launchd agents are the user's "
            "(a test names a stand-in in DEV_SESSIONS_LAUNCHCTL or PHONE_LINK_LAUNCHCTL)",
            file=sys.stderr,
        )
        sys.exit(1)
    if not shutil.which("launchctl"):
        print("install.sh: launchctl is not on PATH", file=sys.stderr)
        sys.exit(1)
PY
}

manage_watch_agent() {
  local ctl=${watch_launchctl:-launchctl}
  python3 -I - "$HOME" "$watch_plist" "$watch_label" "$ctl" "$check" <<'PY'
import os, plistlib, subprocess, sys, tempfile, time
from pathlib import Path

home, plist_str, label, ctl, check_flag = sys.argv[1:6]
check = bool(check_flag)
plist_path = Path(plist_str)
state_dir = Path(home) / ".local" / "state" / "dev-sessions"
log_path = state_dir / "watch.log"
expected = {
    "Label": label,
    "ProgramArguments": [f"{home}/.local/bin/dev-sessions", "watch"],
    "StartInterval": 15,
    "EnvironmentVariables": {
        "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    },
    "StandardOutPath": str(log_path),
    "StandardErrorPath": str(log_path),
}
current = None
if plist_path.exists():
    with open(plist_path, "rb") as stream:
        current = plistlib.load(stream)
differs = current != expected

domain = f"gui/{os.getuid()}"
loaded = subprocess.run([ctl, "print", f"{domain}/{label}"], capture_output=True, text=True).returncode == 0

if check:
    if differs:
        print(f"would: launchd agent written: {plist_path}")
    if differs and loaded:
        print(f"would: restarted: {label}")
    elif not loaded:
        print(f"would: started: {label}")
    else:
        print(f"unchanged: {label} is loaded")
    sys.exit(0)

state_dir.mkdir(parents=True, exist_ok=True)
os.chmod(state_dir, 0o700)
if differs:
    plist_path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{plist_path.name}.", dir=str(plist_path.parent))
    try:
        with os.fdopen(fd, "wb") as stream:
            plistlib.dump(expected, stream)
        os.chmod(tmp_name, 0o644)
        os.replace(tmp_name, plist_path)
    except OSError:
        Path(tmp_name).unlink(missing_ok=True)
        raise
    print(f"launchd agent written: {plist_path}")

if differs and loaded:
    stop = subprocess.run([ctl, "bootout", f"{domain}/{label}"], capture_output=True, text=True)
    if stop.returncode != 0:
        print(f"install.sh: launchctl bootout {domain}/{label} failed: {stop.stderr.strip() or stop.returncode}", file=sys.stderr)
        sys.exit(1)
    deadline = time.time() + 5.0
    while time.time() < deadline:
        if subprocess.run([ctl, "print", f"{domain}/{label}"], capture_output=True, text=True).returncode != 0:
            break
        time.sleep(0.1)
    start = subprocess.run([ctl, "bootstrap", domain, str(plist_path)], capture_output=True, text=True)
    if start.returncode != 0:
        print(f"install.sh: launchctl bootstrap {domain} {plist_path} failed: {start.stderr.strip() or start.returncode}", file=sys.stderr)
        sys.exit(1)
    print(f"restarted: {label}")
elif not loaded:
    start = subprocess.run([ctl, "bootstrap", domain, str(plist_path)], capture_output=True, text=True)
    if start.returncode != 0:
        print(f"install.sh: launchctl bootstrap {domain} {plist_path} failed: {start.stderr.strip() or start.returncode}", file=sys.stderr)
        sys.exit(1)
    print(f"started: {label}")
else:
    print(f"unchanged: {label} is loaded")
PY
}

if [[ $mode == install ]]; then
  # A file of the user's in a link's place, or a foreign watch plist, refuses
  # the whole run before phone/install.py changes anything.
  for source in "${sources[@]}"; do
    target=$bin_dir/$(basename "$source")
    if [[ -e $target || -L $target ]] && [[ $(readlink "$target" 2>/dev/null) != "$source" ]]; then
      echo "install.sh: $target exists and is not a link to $source; not replacing it" >&2
      exit 1
    fi
  done
  check_watch_prereqs
fi

arguments=("$mode")
[[ -z $check ]] || arguments+=("$check")
[[ -z $zone ]] || arguments+=(--zone "$zone")
[[ -z $proxy ]] || arguments+=(--tls-proxy "$proxy")
python3 "$here/phone/install.py" "${arguments[@]}" || exit $?

[[ $mode == install ]] || exit 0

# The phone link went in (or would, under --check); the links and the profile
# follow, so a refusal or a failed step there leaves none of them behind.
for source in "${sources[@]}"; do
  target=$bin_dir/$(basename "$source")
  if [[ -L $target ]]; then
    echo "unchanged: $target"
  elif [[ -n $check ]]; then
    echo "would: linked: $target -> $source"
  else
    mkdir -p "$bin_dir"
    ln -s "$source" "$target"
    echo "linked: $target -> $source"
  fi
done

rendered=$(render_profile)
if [[ -f $profile && $(<"$profile") == "$rendered" ]]; then
  echo "unchanged: $profile"
elif [[ -n $check ]]; then
  echo "would: profile written: $profile"
else
  mkdir -p "$profile_dir"
  # iTerm2 watches DynamicProfiles: write beside it (same volume), then rename
  # in, so it never reads a half-written profile.
  staged=$(mktemp "$(dirname "$profile_dir")/dev-server.json.XXXXXX")
  trap 'rm -f "$staged"' EXIT
  printf '%s\n' "$rendered" >"$staged"
  mv "$staged" "$profile"
  echo "profile written: $profile"
fi

manage_watch_agent
