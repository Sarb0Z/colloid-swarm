#!/usr/bin/env python3
"""Read an app's public App Store and Google Play listing and lint listing text.

Modes: apple, apple-lint, play, play-lint. Python 3.8, standard library only.
Output is one `[STATUS] ID - detail` line per check (PASS, FAIL, WARN, SKIP,
DATA), a `READ <url>` line before each request and a final SUMMARY line.
Exit 0 when the mode ran, 2 on a usage error or an unreadable file.

The length limits and rules are the stores' own published ones (Apple App
Store Connect help and Apple's search-ads keyword guidance; Google Play
Console help and the Metadata policy). Network, clock and sleep are passed to
main(), so tests supply fakes.
"""
import argparse
import html
import http.client
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from datetime import date, datetime
from html.parser import HTMLParser
from typing import NoReturn

USER_AGENT = "app-store-audit/1.0 (+store-listing.py)"
TIMEOUT_SECONDS = 20
MAX_BYTES = 3 * 1024 * 1024
MIN_GAP_SECONDS = 3.0
APPLE_LOOKUP = "https://itunes.apple.com/lookup"
PLAY_DETAILS = "https://play.google.com/store/apps/details"
MAX_APPLE_COUNTRIES = 10
MAX_PLAY_LOCALES = 25

APPLE_NAME_MIN, APPLE_NAME_MAX = 2, 30
APPLE_SUBTITLE_MAX = 30
APPLE_KEYWORD_MAX = 100
APPLE_DESCRIPTION_MAX = 4000
APPLE_PROMO_MAX = 170
APPLE_SEARCH_SCREENSHOTS = 3
PLAY_TITLE_MAX = 30
PLAY_SHORT_MAX = 80
PLAY_FULL_MAX = 4000

# Apple's keyword help names "the" and "to" as filler words; the others are this skill's working rule.
KEYWORD_FILLER_APPLE = ("the", "to")
KEYWORD_FILLER_WORKING = ("and", "of", "for")
KEYWORD_GENERIC = ("app", "game")
PLAY_RANKING_PHRASES = ("app of the year", "best of play", "popular")
PLAY_SHORT_TERMS = (
    "best", "#1", "top", "new", "discount", "sale", "million downloads",
    "download now", "install now", "play now", "try now",
)
# Characters shown as emoji by default: the supplementary pictograph blocks, and below them only the
# code points Unicode marks Emoji_Presentation (emoji-data.txt, Unicode 17.0), so a text symbol such
# as a star (U+2605) or a tick (U+2713) is not an emoji. The variation selector U+FE0F turns a text
# symbol into its emoji form, and the zero-width joiner U+200D builds emoji sequences.
EMOJI_RANGES = ((0x1F000, 0x1FAFF),
                (0x231A, 0x231B), (0x23E9, 0x23EC), (0x23F0, 0x23F0), (0x23F3, 0x23F3),
                (0x25FD, 0x25FE), (0x2614, 0x2615), (0x2648, 0x2653), (0x267F, 0x267F),
                (0x2693, 0x2693), (0x26A1, 0x26A1), (0x26AA, 0x26AB), (0x26BD, 0x26BE),
                (0x26C4, 0x26C5), (0x26CE, 0x26CE), (0x26D4, 0x26D4), (0x26EA, 0x26EA),
                (0x26F2, 0x26F3), (0x26F5, 0x26F5), (0x26FA, 0x26FA), (0x26FD, 0x26FD),
                (0x2705, 0x2705), (0x270A, 0x270B), (0x2728, 0x2728), (0x274C, 0x274C),
                (0x274E, 0x274E), (0x2753, 0x2755), (0x2757, 0x2757), (0x2795, 0x2797),
                (0x27B0, 0x27B0), (0x27BF, 0x27BF), (0x2B1B, 0x2B1C), (0x2B50, 0x2B50),
                (0x2B55, 0x2B55), (0xFE0F, 0xFE0F), (0x200D, 0x200D))
EMOJI = re.compile("[%s]" % "".join(
    "%s-%s" % (chr(low), chr(high)) for low, high in EMOJI_RANGES))
EMOTICON = re.compile(r"(?<!\w)[:;=][-']?[)(DPp/\\](?!\w)")
REPEATED_SPECIAL = re.compile(r"([^\w\s])\1")
RANK_ONE = re.compile(r"#\s?1(?!\d)")
LETTERS = re.compile(r"[^\W\d_]+")


# ---------------------------------------------------------------- network

class _SameHostRedirect(urllib.request.HTTPRedirectHandler):
    """Follow a redirect only while the host stays the same and stays https."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        old, new = urllib.parse.urlsplit(req.full_url), urllib.parse.urlsplit(newurl)
        if new.netloc != old.netloc or new.scheme != "https":
            return None
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def http_get(url):
    """GET one URL; return (status, body). A refused redirect returns its 3xx status."""
    request = urllib.request.Request(
        url, headers={"User-Agent": USER_AGENT}, method="GET")
    opener = urllib.request.build_opener(_SameHostRedirect)
    try:
        with opener.open(request, timeout=TIMEOUT_SECONDS) as response:
            return response.status, response.read(MAX_BYTES)
    except urllib.error.HTTPError as error:
        return error.code, b""


class Report:
    """Prints check lines, counts them and spaces requests to one host."""

    STATUSES = ("PASS", "FAIL", "WARN", "SKIP", "DATA")

    def __init__(self, out, fetch, clock, sleep):
        self.out = out
        self.fetch = fetch
        self.clock = clock
        self.sleep = sleep
        self.counts = dict.fromkeys(self.STATUSES, 0)
        self.last_request = {}

    def line(self, status, check_id, detail):
        self.counts[status] += 1
        self.out.write("[%s] %s - %s\n" % (status, check_id, detail))

    def get(self, url):
        """Return (status, body, error); exactly one of status and error is set."""
        host = urllib.parse.urlsplit(url).netloc
        if host in self.last_request:
            wait = MIN_GAP_SECONDS - (self.clock() - self.last_request[host])
            if wait > 0:
                self.sleep(wait)
        self.out.write("READ %s\n" % url)
        try:
            status, body = self.fetch(url)
            return status, body, None
        except (OSError, http.client.HTTPException) as error:
            return None, b"", "%s: %s" % (type(error).__name__, error)
        finally:
            self.last_request[host] = self.clock()

    def summary(self):
        self.out.write("SUMMARY " + " ".join(
            "%s=%d" % (name, self.counts[name]) for name in self.STATUSES) + "\n")


def limit_check(report, check_id, label, text, maximum):
    if len(text) > maximum:
        report.line("FAIL", check_id, "%s is %d characters, over the limit of %d"
                    % (label, len(text), maximum))
    else:
        report.line("PASS", check_id, "%s is %d of %d characters"
                    % (label, len(text), maximum))


def name_check(report, prefix, name):
    length = len(name)
    if APPLE_NAME_MIN <= length <= APPLE_NAME_MAX:
        report.line("PASS", "AS-01", "%sapp name is %d characters (2 to 30 allowed)"
                    % (prefix, length))
    else:
        report.line("FAIL", "AS-01", "%sapp name is %d characters; Apple allows 2 to 30"
                    % (prefix, length))


# ------------------------------------------------------------------ apple

def apple_record_checks(report, label, record, today):
    prefix = "[%s] " % label
    name_check(report, prefix, record.get("trackName", ""))
    limit_check(report, "AS-05", prefix + "description", record.get("description", ""),
                APPLE_DESCRIPTION_MAX)
    phones = len(record.get("screenshotUrls") or [])
    pads = len(record.get("ipadScreenshotUrls") or [])
    shots = "%s%d iPhone and %d iPad screenshots" % (prefix, phones, pads)
    if phones < APPLE_SEARCH_SCREENSHOTS:
        report.line("WARN", "AS-06", "%s; Apple shows up to %d screenshots or previews in "
                    "search results depending on platform, orientation and whether a preview "
                    "exists, so this set may leave the result short - read it as a searcher would"
                    % (shots, APPLE_SEARCH_SCREENSHOTS))
    else:
        report.line("PASS", "AS-06", "%s (Apple shows up to %d in search results, depending "
                    "on platform, orientation and previews)" % (shots, APPLE_SEARCH_SCREENSHOTS))
    rating, count = record.get("averageUserRating"), record.get("userRatingCount")
    if rating is None or count is None:
        report.line("DATA", "AS-07", prefix + "no rating in this storefront")
    else:
        report.line("DATA", "AS-07", "%saverage rating %.2f from %d ratings"
                    % (prefix, rating, count))
    report.line("DATA", "AS-08", "%sversion %s, %s, release notes %s" % (
        prefix, record.get("version", "unknown"),
        days_since(record.get("currentVersionReleaseDate"), today),
        "present" if record.get("releaseNotes") else "absent"))
    report.line("DATA", "AS-09", "%s\"%s\" by %s (bundle %s); languages %s; primary category %s" % (
        prefix, record.get("trackName", ""), record.get("sellerName", "unknown seller"),
        record.get("bundleId", "unknown"),
        ",".join(record.get("languageCodesISO2A") or []) or "none listed",
        record.get("primaryGenreName", "unknown")))


def days_since(stamp, today):
    try:
        released = datetime.strptime(stamp[:10], "%Y-%m-%d").date()
    except (TypeError, ValueError):
        return "release date unknown"
    return "released %d days ago" % (today - released).days


def apple_parse(report, label, status, body, error):
    """Return the lookup record, or None after printing the SKIP line."""
    if error is not None:
        report.line("SKIP", "AS-01", "[%s] request failed (%s); nothing checked" % (label, error))
        return None
    if status != 200:
        report.line("SKIP", "AS-01", "[%s] lookup answered HTTP %s; nothing checked"
                    % (label, status))
        return None
    try:
        results = json.loads(body.decode("utf-8")).get("results") or []
    except (ValueError, AttributeError):
        report.line("SKIP", "AS-01", "[%s] response is not a lookup JSON; nothing checked" % label)
        return None
    if not results:
        report.line("SKIP", "AS-01", "[%s] not available in this storefront (resultCount 0)"
                    % label)
        return None
    return results[0]


def run_apple(args, report, today):
    if args.file:
        status, body, error = 200, args.file_bytes, None
        records = [("file", apple_parse(report, "file", status, body, error))]
    else:
        records = []
        for country in args.countries:
            url = "%s?%s" % (APPLE_LOOKUP, urllib.parse.urlencode(
                {"id": args.id, "country": country}))
            status, body, error = report.get(url)
            records.append((country, apple_parse(report, country, status, body, error)))
    for label, record in records:
        if record is not None:
            apple_record_checks(report, label, record, today)
    report.line("SKIP", "AS-10", "subtitle, keyword field and promotional text are not in "
                "public data; pass the App Store Connect values to apple-lint")


# ------------------------------------------------------------ apple-lint

def keyword_terms(keywords):
    return [term.strip() for term in keywords.split(",") if term.strip()]


def run_apple_lint(args, report):
    name_check(report, "", args.name)
    if args.subtitle is None:
        report.line("SKIP", "AS-02", "no --subtitle given")
    else:
        limit_check(report, "AS-02", "subtitle", args.subtitle, APPLE_SUBTITLE_MAX)
    if args.keywords is None:
        report.line("SKIP", "AS-03", "no --keywords given")
        report.line("SKIP", "AS-04", "no --keywords given")
    else:
        keyword_length_check(report, args.keywords)
        keyword_hygiene(report, args)
    if args.description is None:
        report.line("SKIP", "AS-05", "no --description-file given for the description")
    else:
        limit_check(report, "AS-05", "description", args.description, APPLE_DESCRIPTION_MAX)
    if args.promo is None:
        report.line("SKIP", "AS-05", "no --promo given for the promotional text")
    else:
        limit_check(report, "AS-05", "promotional text", args.promo, APPLE_PROMO_MAX)


def keyword_length_check(report, keywords):
    size, length = len(keywords.encode("utf-8")), len(keywords)
    if size > APPLE_KEYWORD_MAX:
        note = ""
        if length <= APPLE_KEYWORD_MAX:
            note = ("; Apple's two pages differ, 100 characters in one and 100 bytes in "
                    "the other, and the byte limit is the stricter")
        report.line("FAIL", "AS-03", "keyword field is %d bytes (%d characters), over 100 bytes%s"
                    % (size, length, note))
    else:
        report.line("PASS", "AS-03", "keyword field uses %d of 100 bytes (%d characters)"
                    % (size, length))


def keyword_hygiene(report, args):
    terms = keyword_terms(args.keywords)
    lowered = [term.lower() for term in terms]
    taken = set()
    for text in (args.name, args.subtitle or "", args.category or ""):
        taken.update(word.lower() for word in LETTERS.findall(text))
    found = []
    spaces = len(re.findall(r",\s", args.keywords))
    if spaces:
        found.append("a space after a comma (%d place(s)); Apple asks for no spaces" % spaces)
    repeats = [t for t in terms if any(w.lower() in taken for w in LETTERS.findall(t))]
    if repeats:
        found.append("already in the name, subtitle or category: %s" % ", ".join(repeats))
    plurals = ["%s (plural of %s)" % (t, u) for t in lowered for u in lowered
               if t != u and t in (u + "s", u + "es")]
    if plurals:
        found.append("plural of another keyword: %s" % ", ".join(plurals))
    short = [t for t in terms if len(t) <= 2]
    if short:
        found.append("two characters or fewer: %s" % ", ".join(short))
    generic = [t for t in terms if t.lower() in KEYWORD_GENERIC]
    if generic:
        found.append("generic term: %s" % ", ".join(generic))
    filler = [t for t in terms if t.lower() in KEYWORD_FILLER_APPLE]
    if filler:
        found.append("filler word: %s" % ", ".join(filler))
    filler = [t for t in terms if t.lower() in KEYWORD_FILLER_WORKING]
    if filler:
        found.append("filler word (working rule): %s" % ", ".join(filler))
    special = [t for t in terms if "#" in t or "@" in t]
    if special:
        found.append("special character (# or @): %s" % ", ".join(special))
    for text in found:
        report.line("WARN", "AS-04", text)
    if not found:
        report.line("PASS", "AS-04", "no keyword hygiene problem in %d term(s)" % len(terms))


# ------------------------------------------------------------------- play

class ListingParser(HTMLParser):
    """Collects the JSON-LD blocks, the meta description and the title."""

    def __init__(self):
        super().__init__()
        self.blocks = []
        self.meta_description = None
        self.title = ""
        self._in_ld = False
        self._in_title = False

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == "script" and attributes.get("type") == "application/ld+json":
            self._in_ld = True
            self.blocks.append("")
        elif tag == "title":
            self._in_title = True
        elif (tag == "meta" and (attributes.get("name") or "").lower() == "description"
              and self.meta_description is None):
            self.meta_description = attributes.get("content") or ""

    def handle_endtag(self, tag):
        if tag == "script":
            self._in_ld = False
        elif tag == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_ld:
            self.blocks[-1] += data
        elif self._in_title:
            self.title += data


def software_application(blocks):
    for block in blocks:
        try:
            data = json.loads(block)
        except ValueError:
            continue
        for item in (data if isinstance(data, list) else [data]):
            if isinstance(item, dict) and item.get("@type") == "SoftwareApplication":
                return item
    return None


def play_page_checks(report, label, status, body):
    prefix = "[%s] " % label
    parser = ListingParser()
    parser.feed(body.decode("utf-8", "replace"))
    app = software_application(parser.blocks)
    if app is None:
        report.line("SKIP", "GP-09", "%sHTTP %s, page title %r; no parsable SoftwareApplication "
                    "block, so nothing was checked" % (prefix, status, parser.title.strip()))
        return
    name = str(app.get("name", ""))
    limit_check(report, "GP-01", prefix + "app name", name, PLAY_TITLE_MAX)
    meta = html.unescape(parser.meta_description) if parser.meta_description else None
    if meta is None:
        report.line("DATA", "GP-02", prefix + "page has no meta description")
    else:
        report.line("DATA", "GP-02", "%smeta description is %d characters: %s"
                    % (prefix, len(meta), meta))
    rating = app.get("aggregateRating") or {}
    value = rating.get("ratingValue", "not in page")
    try:
        value = round(float(value), 2)  # a page may serve 3.9854369163513184
    except (TypeError, ValueError):
        pass
    report.line("DATA", "GP-07", "%srating %s from %s ratings"
                % (prefix, value, rating.get("ratingCount", "not in page")))
    author = app.get("author")
    developer = author.get("name") if isinstance(author, dict) else None
    report.line("DATA", "GP-08", "%scategory %s; content rating %s; developer %s" % (
        prefix, app.get("applicationCategory", "not in page"),
        app.get("contentRating", "not in page"), developer or "not in page"))


def run_play(args, report):
    if args.file:
        play_page_checks(report, "file", 200, args.file_bytes)
        return
    for locale in args.locales:
        language, region = locale.split("-")
        url = "%s?%s" % (PLAY_DETAILS, urllib.parse.urlencode(
            {"id": args.id, "hl": language, "gl": region}))
        status, body, error = report.get(url)
        if error is not None:
            report.line("SKIP", "GP-09", "[%s] request failed (%s); nothing checked"
                        % (locale, error))
        elif status != 200:
            report.line("SKIP", "GP-09", "[%s] listing answered HTTP %s; nothing checked"
                        % (locale, status))
        else:
            play_page_checks(report, locale, status, body)


# ------------------------------------------------------------- play-lint

def term_in(text, term):
    if term == "#1":
        return bool(RANK_ONE.search(text))
    return re.search(r"(?<!\w)%s(?!\w)" % re.escape(term), text, re.IGNORECASE) is not None


def title_problems(title):
    problems = []
    if EMOJI.search(title) or EMOTICON.search(title):
        problems.append("an emoji or emoticon; the Metadata policy bans them in the title")
    if REPEATED_SPECIAL.search(title):
        problems.append("a repeated special character; the Metadata policy bans them")
    shouting = [w for w in LETTERS.findall(title)
                if len(w) >= 3 and w == w.upper() and w != w.lower()]
    if shouting:
        problems.append("ALL CAPS word(s) %s; the policy allows capitals only in a brand name"
                        % ", ".join(shouting))
    ranking = [t for t in ("#1",) + PLAY_RANKING_PHRASES if term_in(title, t)]
    if ranking:
        problems.append("store-performance or ranking text (%s); the Metadata policy bans it in the title"
                        % ", ".join(ranking))
    return problems


def run_play_lint(args, report):
    limit_check(report, "GP-01", "title", args.title, PLAY_TITLE_MAX)
    for check_id, label, text, maximum in (
            ("GP-02", "short description", args.short, PLAY_SHORT_MAX),
            ("GP-03", "full description", args.full, PLAY_FULL_MAX)):
        if text is None:
            report.line("SKIP", check_id, "no %s given" % label)
        else:
            limit_check(report, check_id, label, text, maximum)
    problems = title_problems(args.title)
    for problem in problems:
        report.line("WARN", "GP-04", "title has " + problem)
    if not problems:
        report.line("PASS", "GP-04", "title has no emoji, repeated special character, "
                    "capitalised word or ranking text")
    if args.short is None:
        report.line("SKIP", "GP-05", "no --short given")
    else:
        hits = [t for t in PLAY_SHORT_TERMS if term_in(args.short, t)]
        if hits:
            report.line("WARN", "GP-05", "short description uses %s; Google marks avoiding "
                        "these as highly recommended guidance that limits promotion, not a "
                        "removal rule" % ", ".join(hits))
        else:
            report.line("PASS", "GP-05", "short description uses none of the discouraged terms")
    words = Counter(w.lower() for text in (args.title, args.short or "", args.full or "")
                    for w in LETTERS.findall(text) if len(w) >= 4)
    repeated = [(w, n) for w, n in words.most_common(5) if n > 1]
    detail = ", ".join("%s x%d" % pair for pair in repeated) if repeated else "no word repeats"
    report.line("DATA", "GP-06", "most repeated words of four letters or more: %s; Google "
                "names no count, only 'avoid repetitive or unrelated keywords'" % detail)


# ------------------------------------------------------------------ entry

class Parser(argparse.ArgumentParser):
    def error(self, message) -> NoReturn:
        self.print_usage(sys.stderr)
        sys.stderr.write("%s: error: %s\n" % (self.prog, message))
        raise SystemExit(2)


def read_file(parser: argparse.ArgumentParser, path, binary):
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError as error:
        parser.error("cannot read %s: %s" % (path, error))
    if binary:
        return data
    text = data.decode("utf-8", "replace")
    return text[:-1] if text.endswith("\n") else text


def split_list(parser, option, value, pattern, limit):
    items = [item.strip() for item in value.split(",") if item.strip()]
    if not items:
        parser.error("%s needs at least one value" % option)
    if len(items) > limit:
        parser.error("%s takes at most %d values, got %d" % (option, limit, len(items)))
    for item in items:
        if not re.fullmatch(pattern, item):
            parser.error("%s: %r is not of the form %s" % (option, item, pattern))
    return items


def build_parser():
    parser = Parser(prog="store-listing.py")
    modes = parser.add_subparsers(dest="mode", metavar="MODE")
    modes.required = True
    apple = modes.add_parser("apple", help="read Apple's public lookup record and check it")
    apple.add_argument("--id", help="numeric App Store id (not needed with --file)")
    apple.add_argument("--country", default="us", help="comma list of storefronts, max 10")
    apple.add_argument("--file", help="saved lookup response, instead of fetching")
    lint = modes.add_parser("apple-lint", help="lint App Store Connect text; no network")
    lint.add_argument("--name", required=True)
    lint.add_argument("--subtitle")
    lint.add_argument("--keywords")
    lint.add_argument("--category")
    lint.add_argument("--description-file")
    lint.add_argument("--promo")
    play = modes.add_parser("play", help="read a Google Play listing page and check it")
    play.add_argument("--id", help="package name (not needed with --file)")
    play.add_argument("--locale", default="en-US", help="comma list of ll-CC, max 25")
    play.add_argument("--file", help="saved listing page, instead of fetching")
    play_lint = modes.add_parser("play-lint", help="lint Play Console text; no network")
    play_lint.add_argument("--title", required=True)
    play_lint.add_argument("--short")
    play_lint.add_argument("--full-file")
    return parser


def main(argv, fetch, clock, sleep, today, out):
    parser = build_parser()
    try:
        args = parser.parse_args(argv)
        if args.mode == "apple":
            if not args.file and not (args.id and re.fullmatch(r"\d+", args.id)):
                parser.error("--id must be the numeric App Store id (or pass --file)")
            args.countries = split_list(
                parser, "--country", args.country, r"[a-z]{2}", MAX_APPLE_COUNTRIES)
            args.file_bytes = read_file(parser, args.file, True) if args.file else None
        elif args.mode == "apple-lint":
            args.description = (read_file(parser, args.description_file, False)
                                if args.description_file else None)
        elif args.mode == "play":
            if not args.file and not (args.id and re.fullmatch(r"[A-Za-z0-9_.]+", args.id)):
                parser.error("--id must be a package name such as org.wikipedia (or pass --file)")
            args.locales = split_list(
                parser, "--locale", args.locale, r"[a-z]{2,3}-[A-Z]{2}", MAX_PLAY_LOCALES)
            args.file_bytes = read_file(parser, args.file, True) if args.file else None
        else:
            args.full = read_file(parser, args.full_file, False) if args.full_file else None
    except SystemExit as stop:
        return stop.code
    report = Report(out, fetch, clock, sleep)
    if args.mode == "apple":
        run_apple(args, report, today())
    elif args.mode == "apple-lint":
        run_apple_lint(args, report)
    elif args.mode == "play":
        run_play(args, report)
    else:
        run_play_lint(args, report)
    report.summary()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], http_get, time.monotonic, time.sleep, date.today, sys.stdout))
