#!/usr/bin/env bash
# Firing tests for store-listing.py. No network: fixtures sit in fixtures/, and the request, clock and
# sleep tests pass fakes to main(). Expected lines are worked by hand from the fixture text and the
# limits the contract names. PYTHON selects the interpreter under test.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
fx="$here/fixtures"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }
has() { [[ "$1" == *"$2"* ]] || fail "$3: expected '$2' in:"$'\n'"$1"; }
lacks() { [[ "$1" != *"$2"* ]] || fail "$3: unexpected '$2' in:"$'\n'"$1"; }
run() { "$py" -I "$here/store-listing.py" "$@"; }
code_of() { set +e; "$py" -I "$here/store-listing.py" "$@" >/dev/null 2>"$scratch/err"; local c=$?; set -e; echo "$c"; }

# apple-lint: names, keywords, hygiene
out="$(run apple-lint --name "Tide Times" --subtitle "Surf forecast" --keywords "tide, surf,tides,app,ab")"
has "$out" "[WARN] AS-04 - a space after a comma" "space after a comma"
has "$out" "[WARN] AS-04 - already in the name, subtitle or category: tide, surf" "tide and surf repeat the name and subtitle"
has "$out" "[WARN] AS-04 - plural of another keyword: tides (plural of tide)" "tides is a plural"
has "$out" "[WARN] AS-04 - generic term: app" "app is generic"
has "$out" "[WARN] AS-04 - two characters or fewer: ab" "ab is short"
lacks "$out" "[PASS] AS-04" "no hygiene pass beside warnings"
has "$out" "[PASS] AS-01 - app name is 10 characters" "10-character name"
has "$out" "[PASS] AS-02 - subtitle is 13 of 30" "13-character subtitle"
has "$out" "[PASS] AS-03 - keyword field uses 23 of 100 bytes" "23-byte keyword field"
has "$out" "[SKIP] AS-05 - no --description-file given" "description not given"
has "$out" "[SKIP] AS-05 - no --promo given" "promo not given"
has "$out" "SUMMARY PASS=3 FAIL=0 WARN=5 SKIP=2 DATA=0" "summary counts"
out="$(run apple-lint --name "Tide Times" --keywords "harbour,swell,the,#wind,@x,and")"
has "$out" "[WARN] AS-04 - filler word: the" "filler Apple names"
has "$out" "[WARN] AS-04 - filler word (working rule): and" "filler beyond Apple's examples is labelled"
lacks "$out" "filler word: the, and" "a working-rule filler word is not presented as Apple's"
has "$out" "[WARN] AS-04 - special character (# or @): #wind, @x" "special characters"
out="$(run apple-lint --name "Tide Times" --keywords "harbour,swell,windguru")"
has "$out" "[PASS] AS-04 - no keyword hygiene problem in 3 term(s)" "clean keywords pass"
out="$(run apple-lint --name "A" --subtitle "$(printf 'x%.0s' $(seq 31))")"
has "$out" "[FAIL] AS-01 - app name is 1 characters" "1-character name fails"
has "$out" "[FAIL] AS-02 - subtitle is 31 characters, over the limit of 30" "31-character subtitle fails"
printf '%s' "$(printf 'd%.0s' $(seq 4001))" >"$scratch/desc.txt"
out="$(run apple-lint --name "Tide Times" --description-file "$scratch/desc.txt" --promo "$(printf 'p%.0s' $(seq 170))")"
has "$out" "[FAIL] AS-05 - description is 4001 characters, over the limit of 4000" "4001-character description fails"
has "$out" "[PASS] AS-05 - promotional text is 170 of 170" "170-character promo passes"
ok "apple-lint warns on each hygiene kind, and checks name, subtitle, description and promo limits"

# AS-03: 97 ASCII + 2 two-byte Cyrillic letters = 99 characters, 101 bytes
kw="$(printf 'a%.0s' $(seq 97))$(printf '\xd0\xb6\xd0\xb6')"
out="$(run apple-lint --name "Tide Times" --keywords "$kw")"
has "$out" "[FAIL] AS-03 - keyword field is 101 bytes (99 characters), over 100 bytes; Apple's two pages differ" "bytes and characters"
kw="$(printf 'a%.0s' $(seq 100))"
out="$(run apple-lint --name "Tide Times" --keywords "$kw")"
has "$out" "[PASS] AS-03 - keyword field uses 100 of 100 bytes" "100 bytes pass"
ok "the keyword field is judged in bytes and the detail names both counts"

# apple --file
out="$(run apple --file "$fx/apple-ok.json")"
has "$out" "[PASS] AS-01 - [file] app name is 10 characters" "valid name"
has "$out" "[DATA] AS-07 - [file] average rating 4.50 from 1200 ratings" "rating data"
has "$out" "[PASS] AS-06 - [file] 3 iPhone and 1 iPad screenshots" "three iPhone screenshots"
has "$out" "[DATA] AS-08 - [file] version 2.1, released " "version data"
has "$out" " days ago, release notes present" "release notes data"
has "$out" "[DATA] AS-09 - [file] \"Tide Times\" by Tide Labs (bundle com.example.tides); languages EN,DE; primary category Weather" "identity, language and category data"
[ "$(grep -c 'AS-10' <<<"$out")" = 1 ] || fail "exactly one AS-10 line"
has "$out" "[SKIP] AS-10" "AS-10 is a SKIP"
has "$out" "SUMMARY PASS=3 FAIL=0 WARN=0 SKIP=1 DATA=3" "apple summary"
out="$(run apple --file "$fx/apple-long-name.json")"
has "$out" "[FAIL] AS-01 - [file] app name is 34 characters" "34-character name"
out="$(run apple --file "$fx/apple-two-shots.json")"
has "$out" "[WARN] AS-06 - [file] 2 iPhone and 0 iPad screenshots" "two iPhone screenshots"
has "$out" "depending on platform, orientation and whether a preview exists" "the AS-06 warning carries Apple's conditions"
out="$(run apple --file "$fx/apple-empty.json")"
has "$out" "[SKIP] AS-01 - [file] not available in this storefront" "resultCount 0"
lacks "$out" "[PASS]" "no PASS from an empty record"
ok "apple --file: pass, fail, warn and skip rows fire on the planted fixtures"

# usage errors
[ "$(code_of apple --id 1 --country us,de,fr,it,es,gb,ca,au,nl,se,no)" = 2 ] || fail "11 countries exit 2"
has "$(cat "$scratch/err")" "at most 10" "country limit message"
locales="$(printf 'en-US,%.0s' $(seq 25))en-GB"
[ "$(code_of play --id x --locale "$locales")" = 2 ] || fail "26 locales exit 2"
[ "$(code_of play --id x --locale en_US)" = 2 ] || fail "a malformed locale exits 2"
[ "$(code_of bogus)" = 2 ] || fail "unknown mode exits 2"
has "$(cat "$scratch/err")" "usage:" "usage on stderr"
[ "$(code_of apple)" = 2 ] || fail "missing --id exits 2"
[ "$(code_of play)" = 2 ] || fail "play without --id exits 2"
[ "$(code_of apple --id 1 --file "$scratch/missing.json")" = 2 ] || fail "unreadable --file exits 2"
[ "$(code_of apple-lint --name x --description-file "$scratch/missing.txt")" = 2 ] || fail "unreadable description exits 2"
ok "unknown mode, missing --id, too many countries or locales and unreadable files exit 2 with usage on stderr"

# play --file
out="$(run play --file "$fx/play-ok.html")"
has "$out" "[PASS] GP-01 - [file] app name is 10 of 30 characters" "name"
has "$out" "[DATA] GP-02 - [file] meta description is 45 characters: Tide tables & surf forecasts for every coast." "meta description is unescaped"
has "$out" "[DATA] GP-07 - [file] rating 4.5 from 1200 ratings" "rating"
has "$out" "[DATA] GP-08 - [file] category WEATHER; content rating Everyone; developer Example Dev" "category"
out="$(run play --file "$fx/play-long-name.html")"
has "$out" "[FAIL] GP-01 - [file] app name is 34 characters, over the limit of 30" "34-character name"
out="$(run play --file "$fx/play-no-ld.html")"
has "$out" "[SKIP] GP-09 - [file] HTTP 200, page title 'Not Found'; no parsable SoftwareApplication block, so nothing was checked" "no JSON-LD"
lacks "$out" "[PASS]" "no pass without a block"
lacks "$out" "[FAIL]" "no fail without a block"
[ "$(grep -c '^\[' <<<"$out")" = 1 ] || fail "only one check line when the block is missing"
ok "play --file: name limit fires, and a page with no JSON-LD is one SKIP"

# play-lint
title="$(printf 'BEST Notes #1 \xf0\x9f\x94\xa5')"
out="$(run play-lint --title "$title" --short "Download now, the best notes app")"
has "$out" "[WARN] GP-04 - title has an emoji or emoticon" "emoji"
has "$out" "[WARN] GP-04 - title has ALL CAPS word(s) BEST" "capitals"
has "$out" "[WARN] GP-04 - title has store-performance or ranking text (#1)" "#1"
has "$out" "[WARN] GP-05 - short description uses best, download now" "short terms"
has "$out" "not a removal rule" "guidance wording"
has "$out" "[DATA] GP-06 - most repeated words of four letters or more: best x2, notes x2" "repeats"
has "$out" "[SKIP] GP-03 - no full description given" "no full text"
out="$(run play-lint --title "Tide Times" --short "Tide tables for every coast")"
has "$out" "[PASS] GP-04" "clean title"
has "$out" "[PASS] GP-05" "clean short description"
out="$(run play-lint --title "$(printf 'Tide \xe2\x98\x85 Times \xe2\x9c\x93')")"
has "$out" "[PASS] GP-04" "a star (U+2605) and a tick (U+2713) are text symbols, not emoji"
out="$(run play-lint --title "$(printf 'Tide Times \xe2\x9a\xa1')")"
has "$out" "[WARN] GP-04 - title has an emoji or emoticon" "a high-voltage sign (U+26A1) shows as emoji by default"
out="$(run play-lint --title "Wow!! Notes :)" --short "$(printf 's%.0s' $(seq 81))")"
has "$out" "a repeated special character" "repeated special character"
has "$out" "an emoji or emoticon" "emoticon"
has "$out" "[FAIL] GP-02 - short description is 81 characters, over the limit of 80" "81-character short"
printf '%s' "$(printf 'f%.0s' $(seq 4001))" >"$scratch/full.txt"
out="$(run play-lint --title "$(printf 't%.0s' $(seq 31))" --full-file "$scratch/full.txt")"
has "$out" "[FAIL] GP-01 - title is 31 characters" "31-character title"
has "$out" "[FAIL] GP-03 - full description is 4001 characters" "4001-character full text"
ok "play-lint: title policy, short-description guidance and length limits fire"

# fetch seam: request counts, URLs, spacing, failures
PY_UNDER_TEST="$here/store-listing.py" FX="$fx" "$py" -I - <<'PY'
import importlib.util, io, os, sys
from datetime import date
from urllib.parse import urlsplit, parse_qs

spec = importlib.util.spec_from_file_location("store_listing", os.environ["PY_UNDER_TEST"])
sl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sl)
fx = os.environ["FX"]
apple_body = open(fx + "/apple-ok.json", "rb").read()
play_body = open(fx + "/play-ok.html", "rb").read()

def die(message):
    sys.exit("FAIL: " + message)

class World:
    def __init__(self, respond):
        self.now = 100.0
        self.respond = respond
        self.requests = []   # (clock at request, url)
        self.slept = []
    def clock(self):
        return self.now
    def sleep(self, seconds):
        self.slept.append(seconds)
        self.now += seconds
    def fetch(self, url):
        self.requests.append((self.now, url))
        self.now += 0.2
        return self.respond(url)

def run(argv, respond):
    world = World(respond)
    out = io.StringIO()
    code = sl.main(argv, world.fetch, world.clock, world.sleep, lambda: date(2026, 12, 2), out)
    return world, code, out.getvalue()

# acceptance 5: three countries, three requests, spaced at least 3 seconds
world, code, text = run(["apple", "--id", "324715238", "--country", "us,de,fr"],
                        lambda url: (200, apple_body))
if code != 0: die("apple exits 0, got %r" % code)
if len(world.requests) != 3: die("three requests, got %d" % len(world.requests))
for _, url in world.requests:
    if not url.startswith("https://itunes.apple.com/lookup?"): die("lookup url " + url)
countries = [parse_qs(urlsplit(u).query)["country"][0] for _, u in world.requests]
if countries != ["us", "de", "fr"]: die("countries %r" % countries)
if text.count("READ https://itunes.apple.com/lookup") != 3: die("three READ lines")
times = [t for t, _ in world.requests]
if min(b - a for a, b in zip(times, times[1:])) < 3: die("requests closer than 3 seconds: %r" % times)
if len(world.slept) != 2: die("two sleeps, got %r" % world.slept)
if text.count("[SKIP] AS-10") != 1: die("one AS-10 line across countries")
# release 2026-11-23, clock 2026-12-02: nine days
if "[us] version 2.1, released 9 days ago, release notes present" not in text: die("days since release:\n" + text)

# acceptance 7: two locales, two requests, hl and gl set
world, code, text = run(["play", "--id", "org.example", "--locale", "en-US,de-DE"],
                        lambda url: (200, play_body))
if code != 0 or len(world.requests) != 2: die("two play requests, got %d" % len(world.requests))
pairs = []
for _, url in world.requests:
    if not url.startswith("https://play.google.com/store/apps/details?"): die("details url " + url)
    query = parse_qs(urlsplit(url).query)
    pairs.append((query["id"][0], query["hl"][0], query["gl"][0]))
if pairs != [("org.example", "en", "US"), ("org.example", "de", "DE")]: die("hl/gl %r" % pairs)
if min(world.requests[1][0] - world.requests[0][0], 99) < 3: die("play requests closer than 3 seconds")

# acceptance 9: a timeout and a 503 are one SKIP each and exit 0
def timeout(url):
    raise TimeoutError("timed out")
world, code, text = run(["apple", "--id", "1"], timeout)
if code != 0: die("timeout exits 0")
if "[SKIP] AS-01 - [us] request failed (TimeoutError: timed out)" not in text: die("timeout skip:\n" + text)
if "[PASS]" in text: die("no PASS after a timeout")
world, code, text = run(["apple", "--id", "1"], lambda url: (503, b""))
if code != 0 or "[SKIP] AS-01 - [us] lookup answered HTTP 503" not in text: die("503 skip:\n" + text)
world, code, text = run(["play", "--id", "org.example"], timeout)
if code != 0 or "[SKIP] GP-09 - [en-US] request failed (TimeoutError: timed out)" not in text: die("play timeout:\n" + text)
world, code, text = run(["play", "--id", "org.example"], lambda url: (503, b""))
if code != 0 or "[SKIP] GP-09 - [en-US] listing answered HTTP 503" not in text: die("play 503:\n" + text)
if "[PASS]" in text or "[FAIL]" in text: die("no verdict after a 503")
print("ok    fake fetcher: request count, URLs, 3-second spacing, timeouts and 503 behave")
PY

# acceptance 11: the oldest supported interpreter, where installed
if [ -z "${PYTHON:-}" ] && command -v python3.8 >/dev/null 2>&1; then
  PYTHON=python3.8 bash "${BASH_SOURCE[0]}" >/dev/null || fail "suite fails under python3.8"
  ok "suite passes under python3.8 -I"
fi
