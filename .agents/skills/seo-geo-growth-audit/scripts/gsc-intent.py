#!/usr/bin/env python3
"""Search-intent checks (SI-02, SI-03, SI-04) from Search Console Performance exports.

Reads local CSV files only and makes no network request. Exit 0 when the checks ran,
exit 2 on a usage error or a file that is not a Performance export.

usage: python3 gsc-intent.py --pages Pages.csv [--page-queries DIR]

--pages         the Pages table of Performance > Export > Download CSV (unzipped)
--page-queries  a folder of per-page exports: one subfolder per page, each holding the
                Queries.csv and Filters.csv of the report filtered to that page
"""
import argparse
import csv
import os
import re
import sys
from urllib.parse import urlsplit

# Working cut-offs adapted from seo-supervisor's gsc-import.mjs; Google publishes none of them.
LOW_CTR_MIN_IMPRESSIONS = 100   # a page needs this many impressions before its click rate is compared
LOW_CTR_MIN_PEERS = 3           # a position band needs this many such pages to have a median
LOW_CTR_SHARE = 0.5             # flagged below this share of its band's median click rate
NEAR_TOP_POSITIONS = (8.0, 20.0)
NEAR_TOP_MIN_IMPRESSIONS = 50
COMPETING_MIN_IMPRESSIONS = 10  # per page and query; below it the row is long tail
COMPETING_SECOND_SHARE = 0.2    # the second page's share of the query's qualifying impressions
EXAMPLES = 10


def band(position):
    """Position bands for comparing click rates; average positions are decimals, so bounds are explicit."""
    if position < 4:
        return "1-3"
    if position < 8:
        return "4-7"
    if position <= 10:
        return "8-10"
    if position <= 20:
        return "11-20"
    return "21+"


def count(value):
    digits = re.sub(r"\D", "", value or "")
    if not digits:
        raise ValueError("not a count: %r" % value)
    return int(digits)


def decimal(value):
    """A position or percentage in any UI language: "5,1 %" and "5.1%" are both 5.1."""
    s = re.sub(r"[\s% ]", "", value or "")
    i = max(s.rfind("."), s.rfind(","))
    if i >= 0:
        s = re.sub(r"[.,]", "", s[:i]) + "." + s[i + 1:]
    return float(s)


def read_rows(path):
    with open(path, newline="", encoding="utf-8-sig") as fh:
        return [row for row in csv.reader(fh) if row]


def metric_rows(path, what):
    """Rows of (dimension, clicks, impressions, position); the header row is dropped."""
    rows = read_rows(path)[1:]
    out = []
    for row in rows:
        if len(row) < 5:
            raise ValueError("%s: a row has %d columns, expected the %s, Clicks, Impressions, CTR and Position" % (path, len(row), what))
        out.append((row[0].strip(), count(row[1]), count(row[2]), decimal(row[4])))
    if not out:
        raise ValueError("%s: no data rows" % path)
    return out


def page_key(url):
    """http/https and www/apex variants of one page are one page."""
    parts = urlsplit(url)
    host = parts.hostname or ""
    host = host[4:] if host.startswith("www.") else host
    return host, (parts.path or "/") + ("?" + parts.query if parts.query else "")


def merge(rows):
    """Per page: clicks and impressions summed, position weighted by impressions."""
    pages = {}
    for url, clicks, impressions, position in rows:
        if not re.match(r"https?://", url, re.I):
            raise ValueError("not a Pages export: %r is not a page address" % url)
        key = page_key(url)
        p = pages.setdefault(key, {"url": url, "clicks": 0, "impressions": 0, "weighted": 0.0})
        p["clicks"] += clicks
        p["impressions"] += impressions
        p["weighted"] += position * impressions
    for p in pages.values():
        p["position"] = round(p["weighted"] / p["impressions"], 1) if p["impressions"] else 0.0
        p["ctr"] = p["clicks"] / p["impressions"] if p["impressions"] else 0.0
    return pages


def median(values):
    s = sorted(values)
    m = len(s) // 2
    return s[m] if len(s) % 2 else (s[m - 1] + s[m]) / 2


def pct(x):
    return "%.1f%%" % (x * 100)


def low_ctr(pages):
    bands = {}
    for p in pages.values():
        if p["impressions"] >= LOW_CTR_MIN_IMPRESSIONS:
            bands.setdefault(band(p["position"]), []).append(p)
    flagged = []
    for members in bands.values():
        if len(members) < LOW_CTR_MIN_PEERS:
            continue
        med = median([p["ctr"] for p in members])
        for p in members:
            if p["ctr"] < med * LOW_CTR_SHARE:
                flagged.append((p, med))
    flagged.sort(key=lambda x: -x[0]["impressions"])
    return ["%s (CTR %s at position %s, similar pages %s, %d impressions)" % (p["url"], pct(p["ctr"]), p["position"], pct(med), p["impressions"])
            for p, med in flagged]


def near_top(pages):
    lo, hi = NEAR_TOP_POSITIONS
    hits = [p for p in pages.values() if lo <= p["position"] <= hi and p["impressions"] >= NEAR_TOP_MIN_IMPRESSIONS]
    hits.sort(key=lambda p: -p["impressions"])
    return ["%s (position %s, %d impressions)" % (p["url"], p["position"], p["impressions"]) for p in hits]


def filtered_page(folder):
    """The page a per-page export was filtered to: the Filters.csv value that is a URL."""
    path = os.path.join(folder, "Filters.csv")
    if not os.path.exists(path):
        return None
    for row in read_rows(path):
        if len(row) > 1 and re.match(r"https?://", row[1].strip(), re.I):
            return row[1].strip()
    return None


def competing(folder):
    """(pages compared, findings): exports of one page's http/www variants merge into that page."""
    by_query, pages = {}, set()
    for name in sorted(os.listdir(folder)):
        sub = os.path.join(folder, name)
        queries = os.path.join(sub, "Queries.csv")
        if not os.path.isdir(sub) or not os.path.exists(queries):
            continue
        page = filtered_page(sub)
        if page is None:
            raise ValueError("%s: no Filters.csv naming the page this export was filtered to" % sub)
        key = page_key(page)
        if key[1] == "/":
            continue  # the home page shows for brand queries by design
        pages.add(key)
        for query, _, impressions, position in metric_rows(queries, "query"):
            if impressions >= COMPETING_MIN_IMPRESSIONS:
                row = by_query.setdefault(query.lower(), {}).setdefault(key, {"url": page, "query": query, "impressions": 0, "weighted": 0.0})
                row["impressions"] += impressions
                row["weighted"] += position * impressions
    found = []
    for per_page in by_query.values():
        rows = sorted(per_page.values(), key=lambda r: -r["impressions"])
        total = sum(r["impressions"] for r in rows)
        if len(rows) > 1 and rows[1]["impressions"] >= COMPETING_SECOND_SHARE * total:
            found.append((total, '"%s": %s' % (rows[0]["query"], " · ".join(
                "%s (%d impressions, position %s)" % (r["url"], r["impressions"], round(r["weighted"] / r["impressions"], 1)) for r in rows))))
    found.sort(key=lambda x: -x[0])
    return len(pages), [text for _, text in found]


def emit(status, cid, label, items=()):
    shown = list(items)[:EXAMPLES]
    more = " (+%d more)" % (len(items) - EXAMPLES) if len(items) > EXAMPLES else ""
    print("[%s] %s - %s%s%s" % (status, cid, label, ": " + ", ".join(shown) if shown else "", more))


def period(pages_path):
    path = os.path.join(os.path.dirname(os.path.abspath(pages_path)), "Filters.csv")
    if not os.path.exists(path):
        return "not stated: no Filters.csv beside the Pages export"
    for row in read_rows(path):
        if len(row) > 1 and re.search(r"dat|fecha|p[ée]riod", row[0], re.I):
            return row[1].strip()
    return "not stated in Filters.csv"


def main(argv):
    parser = argparse.ArgumentParser(description="Search-intent checks (SI-02, SI-03, SI-04) from Search Console exports.")
    parser.add_argument("--pages", required=True)
    parser.add_argument("--page-queries")
    args = parser.parse_args(argv)
    try:
        pages = merge(metric_rows(args.pages, "page"))
        competition = competing(args.page_queries) if args.page_queries else None
    except (OSError, ValueError) as e:
        print("gsc-intent: %s" % e, file=sys.stderr)
        return 2
    print("[PASS] GSC - read %d page(s) from %s (period: %s)" % (len(pages), args.pages, period(args.pages)))
    flagged = low_ctr(pages)
    if flagged:
        emit("WARN", "SI-03", "%d page(s) get under half the click rate of pages at a similar position" % len(flagged), flagged)
    else:
        emit("PASS", "SI-03", "no page under half the click rate of pages at a similar position")
    hits = near_top(pages)
    if hits:
        emit("WARN", "SI-04", "%d page(s) sit at average position 8-20 with 50+ impressions - work on these first" % len(hits), hits)
    else:
        emit("PASS", "SI-04", "no page at average position 8-20 with 50+ impressions")
    if competition is None:
        emit("SKIP", "SI-02", "no per-page query exports (--page-queries) - competing pages not checked")
    else:
        compared, found = competition
        if compared < 2:
            emit("SKIP", "SI-02", "%d per-page export(s) read; competing pages need 2+" % compared)
        elif found:
            emit("WARN", "SI-02", "%d quer(ies) where two or more pages compete, across %d page exports" % (len(found), compared), found)
        else:
            emit("PASS", "SI-02", "no query with two or more competing pages across %d page exports" % compared)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
