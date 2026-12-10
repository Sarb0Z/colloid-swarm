#!/usr/bin/env bash
# Tests for bin/shortcuts, the shortcut sheet, run as the Mac and as the server
# through a `uname` stand-in. Seam: the sheet's output. Catches a Mac-only
# section (skhd, Files & Git, Neovim) shown on the server, the Server tabs
# section missing, a locale the machine lacks (bash then warns on stderr and
# pads the key column by bytes, so rows with ⌘ or ⌥ go out of line). Misses
# whether a row's key does what its text says.
set -uo pipefail

IT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
SHEET=$IT/bin/shortcuts
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }
eq() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if [[ $3 == *"$2"* ]]; then ok "$1"; else bad "$1: no [$2]"; fi; }
lacks() { if [[ $3 != *"$2"* ]]; then ok "$1"; else bad "$1: found [$2]"; fi; }

for os in Darwin Linux; do
  mkdir -p "$T/$os"
  printf '#!/bin/sh\necho %s\n' "$os" >"$T/$os/uname"
  chmod +x "$T/$os/uname"
done
mkdir -p "$T/home"
# The sheet as each machine runs it: through its shebang, output not a terminal
# (less then copies it through), with no skhd config in a scratch home.
sheet() { # os
  env -u XDG_CONFIG_HOME HOME="$T/home" PATH="$T/$1:$PATH" "$SHEET" 2>"$T/err-$1"
}

linux=$(sheet Linux); rc=$?
eq "on the server the sheet exits 0 with nothing on stderr" "0 " "$rc $(cat "$T/err-Linux")"
esc=$'\033'
headings() { sed -n "s/^${esc}\[1;38;2;122;162;247m \(.*\)${esc}\[0m\$/\1/p" | paste -sd '|' -; }
# "Tabs come back" stays on the server for its one server-tab row.
eq "on the server the sheet shows exactly the sections a server tab uses" \
  "Tabs & splits (iTerm2)|Editing a command (shell)|Claude Code|Tabs come back|Server tabs (tmux on contabo)|This sheet" \
  "$(headings <<<"$linux")"
lacks "on the server the sheet leaves out the Mac's tab-restore rows" "claude-tab-state" "$linux"

mac=$(sheet Darwin); rc=$?
eq "on the Mac the sheet exits 0 with nothing on stderr" "0 " "$rc $(cat "$T/err-Darwin")"
for section in "Anywhere on the Mac" "Files & Git (Mac)" "Neovim (Mac; Space = leader)" "Server tabs (tmux on contabo)"; do
  has "on the Mac the sheet has: $section" "$section" "$mac"
done
lacks "the tdev section is gone" "tdev" "$mac"

# Every key cell is padded to 26 characters (a key of 26 or more gets one
# space). Counted by Python in Unicode characters, not by the sheet's own bash.
widths() {
  python3 -I -c '
import re, sys
row = re.compile("^   \x1b\\[38;2;187;154;247m(.*)\x1b\\[0m (.*)$")
bad = []
for line in sys.stdin.buffer.read().decode("utf-8").splitlines():
    m = row.match(line)
    if not m:
        continue
    cell = m.group(1)
    key = cell.rstrip(" ")
    if len(cell) != max(26, len(key) + 1):
        bad.append(key)
print(" | ".join(bad) if bad else "aligned")
'
}
eq "on the server every key cell is 26 characters wide" aligned "$(widths <<<"$linux")"
eq "on the Mac every key cell is 26 characters wide" aligned "$(widths <<<"$mac")"

if ((fails == 0)); then
  echo "shortcuts tests passed"
else
  echo "$fails shortcuts tests failed" >&2
  exit 1
fi
