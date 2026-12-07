#!/usr/bin/env python3
"""search-status.py: Google Search Status Dashboard incidents that overlap a date window.

Usage: search-status.py --from YYYY-MM-DD --to YYYY-MM-DD [--file PATH] [--feed URL]

Reads the dashboard's feed (https://status.search.google.com/incidents.json), or a saved copy
with --file, and prints one line per incident whose span overlaps the window, ranking updates
first (TS-52). An incident with no end is still running. A feed that could not be fetched is a
SKIP line. Exit 0 when the script ran; 2 on a usage error or an unreadable --file.
"""
import datetime
import http.client
import json
import sys
import urllib.request
from typing import NoReturn

FEED = "https://status.search.google.com/incidents.json"
DASHBOARD = "https://status.search.google.com/"
USER_AGENT = "seo-geo-growth-audit/2.0 (+search-status.py)"
USAGE = "Usage: search-status.py --from YYYY-MM-DD --to YYYY-MM-DD [--file PATH] [--feed URL]\n"
MAX_BYTES = 2 * 1024 * 1024
TIMEOUT = 20
UTC = datetime.timezone.utc


def usage(message) -> NoReturn:
    sys.stderr.write("%s\n%s" % (message, USAGE))
    sys.exit(2)


def parse_day(text, flag):
    try:
        return datetime.datetime.strptime(text, "%Y-%m-%d").replace(tzinfo=UTC)
    except ValueError:
        usage("%s needs a date as YYYY-MM-DD, got '%s'" % (flag, text))


def parse_stamp(text):
    """An ISO 8601 timestamp from the feed as an aware datetime, or None when it does not parse."""
    try:
        stamp = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except (AttributeError, ValueError):
        return None
    return stamp if stamp.tzinfo else stamp.replace(tzinfo=UTC)


def parse_args(argv):
    known = {"--from": None, "--to": None, "--file": None, "--feed": FEED}
    i = 0
    while i < len(argv):
        flag = argv[i]
        if flag in ("-h", "--help"):
            sys.stdout.write(USAGE)
            sys.exit(0)
        if flag not in known or i + 1 >= len(argv):
            usage("unknown or incomplete argument: %s" % flag)
        known[flag] = argv[i + 1]
        i += 2
    if not known["--from"] or not known["--to"]:
        usage("--from and --to are required")
    start = parse_day(known["--from"], "--from")
    end = parse_day(known["--to"], "--to") + datetime.timedelta(days=1) - datetime.timedelta(seconds=1)
    if end < start:
        usage("--to is earlier than --from")
    return start, end, known["--file"], known["--feed"]


def fetch_feed(url):
    """The feed's text. Raises OSError (urllib's errors are subclasses) when it cannot be read,
    ValueError for a URL urllib cannot open, and http.client.HTTPException for a malformed URL
    (a non-numeric port) or a broken response (a body cut mid-chunk, a bad status line)."""
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        return response.read(MAX_BYTES).decode("utf-8", errors="replace")


def read_file(path):
    with open(path, encoding="utf-8", errors="replace") as handle:
        return handle.read()


def overlapping(incidents, start, end):
    """(begin, end or None, service, description, uri) for incidents whose span meets the window."""
    found = []
    for item in incidents:
        if not isinstance(item, dict):
            continue
        begin = parse_stamp(item.get("begin"))
        finish = parse_stamp(item.get("end")) if item.get("end") else None
        if begin is None or begin > end or (finish is not None and finish < start):
            continue
        found.append((begin, finish, str(item.get("service_name") or "unknown"),
                      " ".join(str(item.get("external_desc") or "").split()), str(item.get("uri") or "")))
    found.sort(key=lambda row: (row[2] != "Ranking", row[0]))
    return found


def report(text, start, end, source):
    try:
        incidents = json.loads(text)
    except ValueError as error:
        return ["[SKIP] TS-52 - %s is not JSON (%s) - incidents not read" % (source, error)]
    if not isinstance(incidents, list):
        return ["[SKIP] TS-52 - %s is not a list of incidents - not read" % source]
    window = "%s to %s" % (start.date(), end.date())
    lines = []
    for begin, finish, service, description, uri in overlapping(incidents, start, end):
        span = "%s to %s" % (begin.date(), finish.date() if finish else "still running")
        kind = "ranking update" if service == "Ranking" else "%s incident" % service.lower()
        lines.append("[WARN] TS-52 - %s overlaps %s: %s (%s) %s%s" % (kind, window, description, span, DASHBOARD, uri))
    begins = sorted(b for b in (parse_stamp(i.get("begin")) for i in incidents if isinstance(i, dict)) if b)
    if begins and start < begins[0]:
        lines.append("[WARN] TS-52 - the feed's earliest incident begins %s and the window starts before it - older "
                     "incidents are not in the feed; the dashboard's history page keeps five years" % begins[0].date())
    if not lines:
        lines.append("[PASS] TS-52 - no incident on Google's Search Status Dashboard overlaps %s (%d in the feed)"
                     % (window, len(incidents)))
    return lines


def main(argv, fetch, read):
    start, end, path, feed = parse_args(argv)
    if path:
        try:
            text = read(path)
        except OSError as error:
            sys.stderr.write("cannot read --file %s: %s\n" % (path, error))
            return 2
        source = path
    else:
        try:
            text = fetch(feed)
        except (OSError, ValueError, http.client.HTTPException) as error:
            print("[SKIP] TS-52 - feed not fetched (%s): %s" % (feed, error))
            return 0
        source = feed
    for line in report(text, start, end, source):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], fetch_feed, read_file))
