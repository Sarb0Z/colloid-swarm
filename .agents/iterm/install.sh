#!/usr/bin/env bash
# Install the iTerm2 pane commands, the Dev server tab and the phone link for
# this user. Safe to rerun: what is in place is left alone, and nothing that is
# not this script's own link is replaced.
#
#   install.sh [--zone <IANA zone>]   Link bin/*, connect/dev-server and
#                                     connect/rem into ~/.local/bin; write the
#                                     Dev server profile (connect/dev-server.json,
#                                     with this home in its command) to iTerm2's
#                                     DynamicProfiles; and install the phone link
#                                     (phone/install.py says what that is): its
#                                     hook in each Claude account's settings.json
#                                     and its two launchd agents. --zone is the
#                                     phone's time zone, by default this Mac's.
#                                     A refusal changes nothing, the links and
#                                     the profile included.
#   install.sh --tls-proxy HOST:PORT  The same, with the phone link's signal-cli
#                                     reaching Signal through the Signal TLS
#                                     proxy at HOST:PORT. The setting is saved,
#                                     so a later install without the flag keeps
#                                     it; --tls-proxy none clears it.
#   install.sh --check                Print what an install would change, and
#                                     change nothing.
#   install.sh --uninstall [--check]  Remove the phone link's parts, and only
#                                     those: the pane commands, rem and the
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
sources=("$here"/bin/* "$here/connect/dev-server" "$here/connect/rem")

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

if [[ $mode == install ]]; then
  # A file of the user's in a link's place refuses the whole run, before the
  # phone link changes anything.
  for source in "${sources[@]}"; do
    target=$bin_dir/$(basename "$source")
    if [[ -e $target || -L $target ]] && [[ $(readlink "$target" 2>/dev/null) != "$source" ]]; then
      echo "install.sh: $target exists and is not a link to $source; not replacing it" >&2
      exit 1
    fi
  done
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
