#!/usr/bin/env bash
# Firing tests for gsc-intent.py (SI-02, SI-03, SI-04), run by test-quick-audit.sh. Expected lines are
# worked by hand from the fixture rows below; boundary positions (3.5, 7.9, 8,0 with a comma, 10.4, 20.0,
# 20.1), an http/www duplicate of one page, a competing home page and long-tail rows each sit on their own
# row. PYTHON selects the interpreter under test.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }
has() { [[ "$1" == *"$2"* ]] || fail "$3: expected '$2' in:"$'\n'"$1"; }
lacks() { [[ "$1" != *"$2"* ]] || fail "$3: unexpected '$2' in:"$'\n'"$1"; }
run() { "$py" "$here/gsc-intent.py" "$@"; }

gsc="$scratch/gsc"; mkdir -p "$gsc/pq/b" "$gsc/pq/c" "$gsc/pq/home" "$gsc/pq/d" "$gsc/pq/nofilter"
printf '\xef\xbb\xbf"Top pages","Clicks","Impressions","CTR","Position"\n' >"$gsc/Pages.csv"
printf '%s\n' \
  'https://example.com/,2000,10000,20%,1.2' \
  'https://example.com/e/,27,900,3%,3.5' \
  'https://example.com/f/,160,800,20%,2.0' \
  'https://example.com/a/,1,1000,0.1%,10.4' \
  'https://example.com/b/,10,500,2%,12' \
  'https://example.com/c/,4,200,2%,15' \
  'http://www.example.com/c/,4,200,2%,15' \
  'https://example.com/d/,6,300,2%,20.0' \
  'https://example.com/g/,2,90,2.22%,7.9' \
  'https://example.com/h/,1,60,"1,67 %","8,0"' \
  'https://example.com/i/,5,500,1%,20.1' >>"$gsc/Pages.csv"
printf 'Filter,Value\nSearch type,Web\nDate,Last 3 months\n' >"$gsc/Filters.csv"

page_export() {  # folder, page URL, then query rows
  local dir="$1" page="$2"; shift 2
  printf 'Filter,Value\nSearch type,Web\nPage,%s\n' "$page" >"$gsc/pq/$dir/Filters.csv"
  printf 'Top queries,Clicks,Impressions,CTR,Position\n' >"$gsc/pq/$dir/Queries.csv"
  printf '%s\n' "$@" >>"$gsc/pq/$dir/Queries.csv"
}
mkdir -p "$gsc/pq/b-www"
page_export b https://example.com/b/ '"widget price",10,100,10%,9' 'gadget,5,100,5%,11' 'rare,0,5,0%,30' 'gizmo,1,50,2%,6'
page_export b-www http://www.example.com/b/ 'gizmo,1,50,2%,6'
page_export c https://example.com/c/ '"Widget Price",3,30,10%,14' 'rare,0,9,0%,40'
page_export home https://example.com/ '"widget price",50,1000,5%,2'
page_export d https://example.com/d/ 'gadget,1,10,10%,18'
rmdir "$gsc/pq/nofilter"

out="$(run --pages "$gsc/Pages.csv" --page-queries "$gsc/pq")"
has "$out" "[PASS] GSC - read 10 page(s) from $gsc/Pages.csv (period: Last 3 months)" "the http/www duplicate merges into one page; the period comes from Filters.csv"
has "$out" "[WARN] SI-03 - 2 page(s) get under half the click rate of pages at a similar position: https://example.com/a/ (CTR 0.1% at position 10.4, similar pages 2.0%, 1000 impressions), https://example.com/e/ (CTR 3.0% at position 3.5, similar pages 20.0%, 900 impressions)" \
  "10.4 compares with the 11-20 band and 3.5 with the 1-3 band"
lacks "$out" "https://example.com/i/ (CTR" "a band with one page has no median"
lacks "$out" "https://example.com/g/ (CTR" "under 100 impressions is not compared"
has "$out" "[WARN] SI-04 - 5 page(s) sit at average position 8-20 with 50+ impressions - work on these first: https://example.com/a/ (position 10.4, 1000 impressions), https://example.com/b/ (position 12.0, 500 impressions), https://example.com/c/ (position 15.0, 400 impressions), https://example.com/d/ (position 20.0, 300 impressions), https://example.com/h/ (position 8.0, 60 impressions)" \
  "8,0 and 20.0 are in; 7.9 and 20.1 are out; the merged page counts once"
has "$out" '[WARN] SI-02 - 1 quer(ies) where two or more pages compete, across 3 page exports: "widget price": https://example.com/b/ (100 impressions, position 9.0) · https://example.com/c/ (30 impressions, position 14.0)' \
  "queries match case-insensitively; the home page and long-tail rows are left out; http/www exports of /b/ count once"
lacks "$out" '"gadget"' "a second page under 20% of the impressions does not compete"
lacks "$out" '"gizmo"' "the http/www exports of one page do not compete with each other"
ok "low click rate, near page one and competing pages fire on the planted rows only"

out="$(run --pages "$gsc/Pages.csv")"
has "$out" "[SKIP] SI-02 - no per-page query exports (--page-queries) - competing pages not checked" "SI-02 without per-page exports"
mkdir -p "$scratch/empty" "$scratch/one/b"
out="$(run --pages "$gsc/Pages.csv" --page-queries "$scratch/empty")"
has "$out" "[SKIP] SI-02 - 0 per-page export(s) read; competing pages need 2+" "an empty exports folder compares nothing"
cp "$gsc/pq/b/"*.csv "$scratch/one/b/"
out="$(run --pages "$gsc/Pages.csv" --page-queries "$scratch/one")"
has "$out" "[SKIP] SI-02 - 1 per-page export(s) read; competing pages need 2+" "one page has nothing to compete with"
lacks "$out" "[PASS] SI-02" "no SI-02 pass without two pages compared"
ok "without per-page exports, or with fewer than two pages, SI-02 is a SKIP, not a pass"

set +e
err="$(run --pages "$gsc/pq/b/Queries.csv" 2>&1)"; code=$?
set -e
[ "$code" = 2 ] || fail "a Queries export passed as --pages exits 2, got $code"
has "$err" "not a Pages export" "a Queries export is refused as a Pages export"
mkdir "$gsc/pq/nofilter" && printf 'Top queries,Clicks,Impressions,CTR,Position\nx,1,20,5%%,3\n' >"$gsc/pq/nofilter/Queries.csv"
set +e
err="$(run --pages "$gsc/Pages.csv" --page-queries "$gsc/pq" 2>&1)"; code=$?
set -e
[ "$code" = 2 ] || fail "a per-page export without Filters.csv exits 2, got $code"
has "$err" "no Filters.csv naming the page" "a per-page export must name its page"
ok "a file that is not the expected export is a usage error (exit 2), never a pass"
