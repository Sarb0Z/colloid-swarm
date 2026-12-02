#!/usr/bin/env bash
# compare-audits.sh OLD NEW — what changed between two saved quick-audit.sh outputs.
# Per check ID it takes the worst status in each file (FAIL, then WARN, then SKIP, then PASS) and
# lists the IDs that worsened, stopped being verified, improved, appeared, or vanished.
# Exit 0 when both files were read (differences never change the exit code); 2 on a usage error.
set -u
export LC_ALL=C

usage() { sed -n '2,5p' "$0" >&2; exit 2; }
[ $# -eq 2 ] || usage
for f in "$1" "$2"; do
  [ -f "$f" ] && [ -r "$f" ] || { echo "cannot read: $f" >&2; exit 2; }
done

# A SKIP is a check that could not be read, so it ranks as "unknown" when judging direction:
# PASS or SKIP to WARN or FAIL worsens, FAIL or WARN to anything milder improves, and anything
# that becomes SKIP is reported apart, because a check that stopped running is not a fix.
awk -v old="$1" -v new="$2" '
  function rank(s) { return s == "FAIL" ? 3 : s == "WARN" ? 2 : s == "SKIP" ? 1 : 0 }
  function sev(s)  { return s == "FAIL" ? 2 : s == "WARN" ? 1 : 0 }
  function show(title, list, n,   i) {
    printf "\n## %s (%d)\n", title, n
    for (i = 1; i <= n; i++) print list[i]
  }
  FNR == 1 { file++ }
  match($0, /^\[(PASS|FAIL|WARN|SKIP)\] [A-Za-z]+(-[0-9]+)? - /) {
    st = substr($0, 2, 4); id = $2; detail = substr($0, RLENGTH + 1)
    if (id == "SAMPLE" && !((file) in anchor)) anchor[file] = $0
    if (!((file, id) in worst) || rank(st) > rank(worst[file, id])) { worst[file, id] = st; line[file, id] = detail }
    if (!(id in seen)) { seen[id] = 1; order[++count] = id }
  }
  END {
    printf "## COMPARE\nold: %s\nnew: %s\n", old, new
    printf "old sample: %s\nnew sample: %s\n", ((1 in anchor) ? anchor[1] : "none"), ((2 in anchor) ? anchor[2] : "none")
    for (i = 1; i <= count; i++) {
      id = order[i]; a = ((1, id) in worst) ? worst[1, id] : ""; b = ((2, id) in worst) ? worst[2, id] : ""
      if (a == "") { added[++na] = id ": " b " | " line[2, id]; continue }
      if (b == "") { gone[++ng] = id ": was " a " | " line[1, id]; continue }
      if (a == b) continue
      entry = id ": " a " -> " b " | " line[2, id]
      if (b == "SKIP") unverified[++nu] = entry
      else if (sev(b) > sev(a)) worse[++nw] = entry
      else better[++nb] = entry
    }
    show("WORSENED", worse, nw)
    show("NO LONGER VERIFIED", unverified, nu)
    show("IMPROVED", better, nb)
    show("NEW CHECKS", added, na)
    show("GONE CHECKS", gone, ng)
  }' "$1" "$2"
exit 0
