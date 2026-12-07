#!/usr/bin/env bash
# test-site-tools.sh — drives compare-audits.sh and search-status.py from fixtures written here.
# No outside network: the one fetch goes to a closed local port. Exit 0 only when every row passes.
set -u
export LC_ALL=C
HERE=$(cd "$(dirname "$0")" && pwd)
PYTHON="${PYTHON:-python3}"
T=$(mktemp -d "${TMPDIR:-/tmp}/site-tools.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
FAILS=0
ok()   { printf 'ok    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }
has()  { grep -qF -- "$2" "$1" && ok "$3" || { bad "$3"; sed 's/^/      /' "$1"; }; }
lacks(){ grep -qF -- "$2" "$1" && { bad "$3"; sed 's/^/      /' "$1"; } || ok "$3"; }
code() { [ "$1" = "$2" ] && ok "$3" || bad "$3 (exit $1, expected $2)"; }

# ---- compare-audits.sh ------------------------------------------------------------------------
printf '%s\n' \
  '## LIVE' \
  '[PASS] TS-21 - live robots.txt (1 Sitemap directive(s))' \
  '[PASS] TS-23 - HTTPS base' \
  '[WARN] TS-23 - alt host www.example.test unreachable' \
  '[FAIL] TS-27 - garbage URL returns 200 (soft-404 if 200)' \
  '[PASS] SAMPLE - sampled 40 page(s) across 5 URL families' \
  '[PASS] TS-13 - sampled pages other than the homepage have their own titles and meta descriptions' \
  '[WARN] TS-45 - 2 indexable page(s) with no H1: /a, /b' \
  '[PASS] GE-01 - live /llms.txt (200, text/plain)' >"$T/old.txt"
printf '%s\n' \
  '## LIVE' \
  '[PASS] TS-21 - live robots.txt (1 Sitemap directive(s))' \
  '[FAIL] TS-21 - the Googlebot group disallows /' \
  '[PASS] TS-23 - HTTPS base' \
  '[WARN] TS-23 - alt host www.example.test unreachable' \
  '[PASS] TS-27 - garbage URL returns 404' \
  '[SKIP] SAMPLE - blocked to the audit client (homepage: 403)' \
  '[SKIP] TS-13 - not run' \
  '[PASS] TS-45 - sampled indexable pages have an H1' \
  '[WARN] MD-01 - 3 image(s) without an alt attribute' >"$T/new.txt"
bash "$HERE/compare-audits.sh" "$T/old.txt" "$T/new.txt" >"$T/cmp.txt" 2>"$T/cmp.err"; code $? 0 "compare: exit 0 when both files were read"
awk '/^## WORSENED/{on=1;next} /^## /{on=0} on' "$T/cmp.txt" >"$T/worse.txt"
awk '/^## NO LONGER VERIFIED/{on=1;next} /^## /{on=0} on' "$T/cmp.txt" >"$T/unv.txt"
awk '/^## IMPROVED/{on=1;next} /^## /{on=0} on' "$T/cmp.txt" >"$T/better.txt"
awk '/^## NEW CHECKS/{on=1;next} /^## /{on=0} on' "$T/cmp.txt" >"$T/added.txt"
awk '/^## GONE CHECKS/{on=1;next} /^## /{on=0} on' "$T/cmp.txt" >"$T/gone.txt"
has "$T/worse.txt" 'TS-21: PASS -> FAIL' "compare: a check whose worst line became FAIL is under WORSENED"
has "$T/unv.txt" 'TS-13: PASS -> SKIP' "compare: PASS to SKIP is under NO LONGER VERIFIED, not IMPROVED"
has "$T/unv.txt" 'SAMPLE: PASS -> SKIP' "compare: the SAMPLE anchor that became a SKIP is listed"
has "$T/better.txt" 'TS-27: FAIL -> PASS' "compare: FAIL to PASS is under IMPROVED"
has "$T/better.txt" 'TS-45: WARN -> PASS' "compare: WARN to PASS is under IMPROVED"
lacks "$T/cmp.txt" 'TS-23:' "compare: an unchanged check (worst status WARN both times) is not listed"
has "$T/added.txt" 'MD-01: WARN' "compare: an ID only in the new run is under NEW CHECKS"
has "$T/gone.txt" 'GE-01: was PASS' "compare: an ID only in the old run is under GONE CHECKS"
has "$T/cmp.txt" 'old sample: [PASS] SAMPLE - sampled 40 page(s)' "compare: prints the old run's SAMPLE line"
has "$T/cmp.txt" 'new sample: [SKIP] SAMPLE - blocked' "compare: prints the new run's SAMPLE line"
bash "$HERE/compare-audits.sh" "$T/old.txt" >/dev/null 2>&1; code $? 2 "compare: one argument is a usage error"
bash "$HERE/compare-audits.sh" "$T/old.txt" "$T/missing.txt" >/dev/null 2>&1; code $? 2 "compare: an unreadable file is a usage error"

# ---- search-status.py -------------------------------------------------------------------------
printf '%s\n' '[
 {"id":"a","begin":"2026-11-10T18:06:00+00:00","end":"2026-11-24T14:03:00+00:00","external_desc":"November 2026 core update","service_name":"Ranking","uri":"incidents/a"},
 {"id":"b","begin":"2026-11-24T15:02:00+00:00","external_desc":"December 2026 core update","service_name":"Ranking","uri":"incidents/b"},
 {"id":"c","begin":"2026-09-24T10:00:00+00:00","end":"2026-10-02T10:00:00+00:00","external_desc":"September 2026 spam update","service_name":"Ranking","uri":"incidents/c"},
 {"id":"d","begin":"2026-11-15T03:55:00Z","end":"2026-11-15T04:10:00Z","external_desc":"Serving was experiencing an issue","service_name":"Serving","uri":"incidents/d"},
 {"id":"e","begin":"2026-12-05T00:00:00+00:00","end":"2026-12-06T00:00:00+00:00","external_desc":"Later incident","service_name":"Crawling","uri":"incidents/e"}
]' >"$T/feed.json"
status() { "$PYTHON" -I "$HERE/search-status.py" "$@"; }
status --file "$T/feed.json" --from 2026-11-01 --to 2026-11-30 >"$T/st.txt" 2>"$T/st.err"; code $? 0 "status: exit 0 on a saved feed"
has "$T/st.txt" 'ranking update overlaps 2026-11-01 to 2026-11-30: November 2026 core update (2026-11-10 to 2026-11-24)' "status: a ranking update inside the window is listed with its span"
has "$T/st.txt" 'December 2026 core update (2026-11-24 to still running)' "status: an incident with no end is listed as still running"
has "$T/st.txt" 'serving incident overlaps' "status: a non-ranking incident in the window is listed"
lacks "$T/st.txt" 'September 2026 spam update' "status: an incident that ended before the window is not listed"
lacks "$T/st.txt" 'Later incident' "status: an incident that begins after the window is not listed"
[ "$(grep -n 'ranking update' "$T/st.txt" | tail -1 | cut -d: -f1)" -lt "$(grep -n 'serving incident' "$T/st.txt" | head -1 | cut -d: -f1)" ] \
  && ok "status: ranking updates come first" || bad "status: ranking updates come first"
has "$T/st.txt" 'https://status.search.google.com/incidents/a' "status: each line links the dashboard entry"
status --file "$T/feed.json" --from 2026-10-10 --to 2026-10-20 >"$T/st2.txt" 2>&1; code $? 0 "status: exit 0 with nothing in the window"
has "$T/st2.txt" '[PASS] TS-52 - no incident' "status: a window with no incident is a PASS naming the feed size"
status --file "$T/feed.json" --from 2026-08-01 --to 2026-08-31 >"$T/st3.txt" 2>&1
has "$T/st3.txt" "the feed's earliest incident begins 2026-09-24" "status: a window before the feed's first incident warns that the feed does not cover it"
lacks "$T/st3.txt" '[PASS]' "status: no PASS for a window the feed does not cover"
status --feed http://127.0.0.1:9/incidents.json --from 2026-11-01 --to 2026-11-30 >"$T/st4.txt" 2>&1; code $? 0 "status: an unreachable feed still exits 0"
has "$T/st4.txt" '[SKIP] TS-52 - feed not fetched' "status: an unreachable feed is a SKIP line"
status --feed http://127.0.0.1:bad/incidents.json --from 2026-11-01 --to 2026-11-30 >"$T/st6.txt" 2>&1; code $? 0 "status: a malformed --feed URL still exits 0"
has "$T/st6.txt" '[SKIP] TS-52 - feed not fetched' "status: a malformed --feed URL is a SKIP line, not a traceback"
printf 'not json' >"$T/bad.json"
status --file "$T/bad.json" --from 2026-11-01 --to 2026-11-30 >"$T/st5.txt" 2>&1; code $? 0 "status: a feed that is not JSON exits 0"
has "$T/st5.txt" '[SKIP] TS-52' "status: a feed that is not JSON is a SKIP"
status --from 2026-11-01 >/dev/null 2>&1; code $? 2 "status: a missing --to is a usage error"
status --from 11/01/2026 --to 2026-11-30 >/dev/null 2>&1; code $? 2 "status: a date in another format is a usage error"
status --file "$T/none.json" --from 2026-11-01 --to 2026-11-30 >/dev/null 2>&1; code $? 2 "status: an unreadable --file is a usage error"

echo ""
if [ "$FAILS" -eq 0 ]; then echo "all site-tools rows pass"; exit 0; fi
echo "$FAILS row(s) failed"; exit 1
