#!/usr/bin/env bash
# Firing tests for segments.py against small CSV fixtures. PYTHON selects the interpreter under test.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

gsc="$scratch/gsc"
mkdir -p "$gsc" "$scratch/empty"
# Brand queries hold 60 of 100 listed clicks; Pages lists 140 clicks, so 40 clicks are unlisted queries.
printf '\xef\xbb\xbf"Top queries",Clicks,Impressions,CTR,Position\n"acme login",40,400,10%%,1\nacme pricing,20,300,6%%,2\nbest widgets,25,"2,500",1%%,8\nwidget guide,15,900,1.6%%,9\n' >"$gsc/Queries.csv"
printf 'Top pages,Clicks,Impressions\n/,90,"1,000"\n/pricing,50,700\n' >"$gsc/Pages.csv"
printf 'Country,Clicks,Impressions\nUnited States,70,800\nIndia,20,300\nGermany,10,100\n' >"$gsc/Countries.csv"
printf 'Device,Clicks,Impressions\nMobile,60,700\nDesktop,35,400\nTablet,5,50\n' >"$gsc/Devices.csv"
printf 'Note,Rows\nx,1\n' >"$gsc/Other.csv"

out="$scratch/out.txt"
code=0
run() { code=0; "$py" -I "$here/segments.py" "$@" >"$out" 2>"$scratch/err.txt" || code=$?; }
line_has() { grep -F -- "$1" "$out" | grep -qF -- "$2" || { cat "$out" >&2; fail "no '$1' line containing: $2"; }; }

# 8. Brand share and the unlisted-query gap
run --gsc "$gsc" --brand acme
[ "$code" = 0 ] || fail "row 8 exit $code"
line_has "[DATA] SG-02" "60 of 100 clicks (60%)"
line_has "[DATA] SG-02" "other queries: 40 (40%)"
line_has "[DATA] SG-03" "100 of 140 clicks"
ok "8 brand split and unlisted queries"

# 9. Countries and Devices shares sum to 100
line_has "[DATA] SG-01" "Country (Countries.csv): clicks 100"
line_has "[DATA] SG-01" "United States 70 (70%), India 20 (20%), Germany 10 (10%)"
line_has "[DATA] SG-01" "Mobile 60 (60%), Desktop 35 (35%), Tablet 5 (5%)"
[ "$(grep -c 'Other.csv' "$out")" = 0 ] || fail "a file without Clicks and Impressions was read"
ok "9 country and device shares"

# 10. Empty folder, and a missing --dimension
run --gsc "$scratch/empty"
[ "$code" = 0 ] || fail "empty folder exit $code"
grep -qF "[SKIP] SG-01" "$out" || fail "no SKIP SG-01"
printf '# Property: Acme\n# Date range: Nov 2026\nSession default channel group,Sessions,Users\nOrganic Search,60,50\nDirect,30,25\nReferral,10,9\n' >"$scratch/ga.csv"
run --csv "$scratch/ga.csv" --dimension "Source" --metric Sessions
[ "$code" = 2 ] || fail "missing dimension: expected exit 2, got $code"
grep -qF "Session default channel group, Sessions, Users" "$scratch/err.txt" || { cat "$scratch/err.txt" >&2; fail "columns not named"; }
ok "10 empty folder and missing column"

# 11. A GA4-style export with leading # lines
run --csv "$scratch/ga.csv" --dimension "Session default channel group" --metric Sessions
[ "$code" = 0 ] || fail "row 11 exit $code"
line_has "[DATA] SG-04" "Organic Search 60 (60%), Direct 30 (30%), Referral 10 (10%)"
line_has "[DATA] SG-04" "total 100"
ok "11 channel shares from a commented export"

# No input given is a usage error
run
[ "$code" = 2 ] || fail "no input: expected exit 2, got $code"
ok "no input"

# 12. python3.8 runs the same rows when installed
if command -v python3.8 >/dev/null 2>&1 && [ "$py" != python3.8 ]; then
  PYTHON=python3.8 bash "${BASH_SOURCE[0]}" >/dev/null || fail "python3.8 run failed"
  ok "12 python3.8"
fi
printf 'all segments rows pass\n'
