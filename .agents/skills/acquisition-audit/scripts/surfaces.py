#!/usr/bin/env python3
"""List the other surfaces a site declares (store links, profiles, feeds, email forms)
and check that they can be measured and agree with each other.

Usage: python3 -I surfaces.py BASE_URL [--url URL ...]

Reads the homepage, at most 10 further pages named with --url, and the web app
manifest the homepage links. GET only, the audited host or its www/apex pair only.
Output: one line per item, `[STATUS] ID - detail`, then `SUMMARY PASS=n WARN=n SKIP=n DATA=n`.
Exit 0 when the script ran, 2 on a usage error.
"""
import argparse
import http.client
import json
import re
import sys
import urllib.error
import urllib.request
from html.parser import HTMLParser
from urllib.parse import parse_qs, urljoin, urlsplit

USER_AGENT = "acquisition-audit/1.0 (+surfaces.py)"
TIMEOUT_SECONDS = 20
MAX_BYTES = 4 * 1024 * 1024
MAX_HOPS = 5
MAX_EXTRA_URLS = 10
BOT_WALL_STATUSES = (401, 403, 429, 503)
BOT_WALL_TITLE = re.compile(r"just a moment|attention required|access denied", re.I)
REDIRECT_STATUSES = (301, 302, 303, 307, 308)

PROFILE_HOSTS = {
    "youtube.com": "youtube", "linkedin.com": "linkedin", "x.com": "x", "twitter.com": "x",
    "facebook.com": "facebook", "instagram.com": "instagram", "tiktok.com": "tiktok",
    "github.com": "github", "reddit.com": "reddit", "discord.gg": "discord",
    "discord.com": "discord", "t.me": "telegram", "threads.net": "threads", "bsky.app": "bluesky",
    "mastodon.social": "mastodon", "pinterest.com": "pinterest", "medium.com": "medium",
    "substack.com": "substack", "producthunt.com": "producthunt", "g2.com": "g2",
    "capterra.com": "capterra", "trustpilot.com": "trustpilot", "wa.me": "whatsapp",
}
APPLE_HOSTS = ("apps.apple.com", "itunes.apple.com")
PLAY_HOST = "play.google.com"
# Schema.org's Organization subtypes whose names do not end in "Organization" (schema.org/Organization,
# "More specific Types"), plus the LocalBusiness subtypes sites use most. A product or app node
# (SoftwareApplication, WebSite) is never the organization.
ORG_TYPES = {
    "Airline", "Consortium", "Corporation", "FundingScheme", "LibrarySystem", "LocalBusiness", "NGO",
    "OnlineBusiness", "OnlineStore", "PerformingGroup", "PoliticalParty", "Project", "ResearchProject",
    "FundingAgency", "SportsTeam", "WorkersUnion", "Store", "Restaurant", "ProfessionalService",
}
FEED_TYPES = ("application/rss+xml", "application/atom+xml")
WORKING_RULE = " (working rule)"


class Page:
    """What one fetched page declares."""

    def __init__(self, url):
        self.url = url
        self.links = []        # (absolute url, rel, position)
        self.metas = {}        # lowercase name -> content
        self.link_tags = []    # attribute dicts of <link>
        self.email_forms = 0
        self.jsonld = []       # parsed JSON-LD values
        self.title = ""


class PageParser(HTMLParser):
    def __init__(self, page):
        super().__init__(convert_charrefs=True)
        self.page = page
        self.depth = {"header": 0, "nav": 0, "footer": 0}
        self.in_form = False
        self.form_has_email = False
        self.script_buf = None
        self.in_title = False

    def position(self):
        for name in ("footer", "header", "nav"):
            if self.depth[name] > 0:
                return name
        return "body"

    def handle_starttag(self, tag, attrs):
        a = {k.lower(): (v or "") for k, v in attrs}
        if tag in self.depth:
            self.depth[tag] += 1
        elif tag == "a" and a.get("href"):
            href = a["href"].strip()
            absolute = urljoin(self.page.url, href)
            if urlsplit(absolute).scheme in ("http", "https"):
                self.page.links.append((absolute, a.get("rel", "").lower(), self.position()))
        elif tag == "meta" and a.get("name"):
            self.page.metas[a["name"].lower()] = a.get("content", "")
        elif tag == "link":
            self.page.link_tags.append(a)
        elif tag == "form":
            self.in_form = True
            self.form_has_email = False
        elif tag == "input" and self.in_form:
            kind = a.get("type", "text").lower()
            if kind == "email" or (kind != "hidden" and "email" in (a.get("name", "") + a.get("id", "")).lower()):
                self.form_has_email = True
        elif tag == "script" and a.get("type", "").lower() == "application/ld+json":
            self.script_buf = []
        elif tag == "title":
            self.in_title = True

    def handle_endtag(self, tag):
        if tag in self.depth and self.depth[tag] > 0:
            self.depth[tag] -= 1
        elif tag == "form" and self.in_form:
            self.in_form = False
            if self.form_has_email:
                self.page.email_forms += 1
        elif tag == "script" and self.script_buf is not None:
            try:
                self.page.jsonld.append(json.loads("".join(self.script_buf)))
            except ValueError:
                pass
            self.script_buf = None
        elif tag == "title":
            self.in_title = False

    def handle_data(self, data):
        if self.script_buf is not None:
            self.script_buf.append(data)
        elif self.in_title:
            self.page.title += data


def parse_page(url, html):
    page = Page(url)
    parser = PageParser(page)
    parser.feed(html)
    parser.close()
    return page


def host_key(netloc):
    host = netloc.lower()
    return host[4:] if host.startswith("www.") else host


def norm(url):
    parts = urlsplit(url.strip())
    key = host_key(parts.netloc) + parts.path.rstrip("/")
    return key + ("?" + parts.query if parts.query else "")


def platform_of(url):
    host = urlsplit(url).hostname or ""
    for domain, name in PROFILE_HOSTS.items():
        if host == domain or host.endswith("." + domain):
            return name
    return None


def store_of(url):
    """Return (kind, id, query dict) for an App Store or Google Play link, else None."""
    parts = urlsplit(url)
    host = (parts.hostname or "").lower()
    query = parse_qs(parts.query)
    if host in APPLE_HOSTS:
        found = re.search(r"/id(\d+)", parts.path)
        return ("app-store", found.group(1) if found else "", query)
    if host == PLAY_HOST and parts.path.startswith("/store/apps"):
        return ("google-play", (query.get("id") or [""])[0], query)
    return None


def play_has_utm_source(query):
    if "utm_source" in query:
        return True
    return any("utm_source" in parse_qs(value) for value in query.get("referrer", []))


def _kinds(node):
    kinds = node.get("@type", [])
    return [kinds] if isinstance(kinds, str) else [k for k in kinds if isinstance(k, str)] if isinstance(kinds, list) else []


def _is_org(node):
    return any(k.endswith("Organization") or k in ORG_TYPES for k in _kinds(node))


def org_nodes(value):
    """Yield the site's own Organization nodes in a parsed JSON-LD value: a top-level node, a node in
    @graph, or a WebSite's publisher. An Organization elsewhere (a product's brand, a review's author, a
    parentOrganization) is another organization and is not read."""
    if isinstance(value, list):
        for item in value:
            yield from org_nodes(item)
        return
    if not isinstance(value, dict):
        return
    if "@graph" in value:
        yield from org_nodes(value["@graph"])
    if _is_org(value):
        yield value
    elif "WebSite" in _kinds(value):
        publisher = value.get("publisher")
        for node in publisher if isinstance(publisher, list) else [publisher]:
            if isinstance(node, dict) and _is_org(node):
                yield node


def same_as_urls(pages):
    """(whether any Organization node was found, its sameAs URLs once each in first-seen order).

    A site repeats its Organization block on every page, so one URL is kept once by its norm()."""
    urls, seen, found = [], set(), False
    for page in pages:
        for value in page.jsonld:
            for node in org_nodes(value):
                found = True
                raw = node.get("sameAs", [])
                for item in [raw] if isinstance(raw, str) else raw:
                    if isinstance(item, str) and item.strip() and norm(item) not in seen:
                        seen.add(norm(item))
                        urls.append(item.strip())
    return found, urls


def is_bot_wall(status, headers, page_title):
    return (status in BOT_WALL_STATUSES or "cf-mitigated" in headers
            or bool(BOT_WALL_TITLE.search(page_title or "")))


def title_of(body_text):
    found = re.search(r"<title[^>]*>(.*?)</title>", body_text, re.I | re.S)
    return found.group(1).strip() if found else ""


def decode(body, headers):
    charset = re.search(r"charset=([\w-]+)", headers.get("content-type", ""))
    try:
        return body.decode(charset.group(1) if charset else "utf-8", "replace")
    except LookupError:
        return body.decode("utf-8", "replace")


class Report:
    def __init__(self, out):
        self.out = out
        self.counts = {"PASS": 0, "WARN": 0, "SKIP": 0, "DATA": 0}

    def line(self, status, ident, detail):
        self.counts[status] += 1
        self.out.write("[%s] %s - %s\n" % (status, ident, detail))

    def read(self, url):
        self.out.write("READ %s\n" % url)

    def summary(self):
        self.out.write("SUMMARY PASS=%(PASS)d WARN=%(WARN)d SKIP=%(SKIP)d DATA=%(DATA)d\n" % self.counts)


def fetch_once(url):
    """Real network effect: one GET without following redirects. Returns (status, headers, body)."""
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None

    opener = urllib.request.build_opener(NoRedirect)
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT}, method="GET")
    try:
        response = opener.open(request, timeout=TIMEOUT_SECONDS)
    except urllib.error.HTTPError as err:
        response = err
    try:
        headers = {k.lower(): v for k, v in response.headers.items()}
        return response.status if hasattr(response, "status") else response.code, headers, response.read(MAX_BYTES)
    finally:
        response.close()


def get_page(url, pair, fetch, report):
    """Fetch url within the host pair, following redirects. Returns a Page or None after printing a SKIP."""
    current = url
    for _ in range(MAX_HOPS + 1):
        report.read(current)
        try:
            status, headers, body = fetch(current)
        except (OSError, ValueError, http.client.HTTPException) as err:
            report.line("SKIP", "FETCH", "%s: request failed (%s)" % (current, err))
            return None
        if status in REDIRECT_STATUSES and headers.get("location"):
            current = urljoin(current, headers["location"])
            parts = urlsplit(current)
            if parts.scheme not in ("http", "https") or host_key(parts.netloc) != pair:
                report.line("SKIP", "FETCH", "%s: redirects to %s outside the audited host" % (url, current))
                return None
            continue
        text = decode(body, headers)
        if is_bot_wall(status, headers, title_of(text)):
            report.line("SKIP", "FETCH", "%s: bot wall (HTTP %d); the page was not read" % (current, status))
            return None
        if status != 200:
            report.line("SKIP", "FETCH", "%s: HTTP %d" % (current, status))
            return None
        return parse_page(current, text), body
    report.line("SKIP", "FETCH", "%s: more than %d redirects" % (url, MAX_HOPS))
    return None


def get_manifest(url, pair, fetch, report):
    parts = urlsplit(url)
    if parts.scheme not in ("http", "https") or host_key(parts.netloc) != pair:
        report.line("SKIP", "XL-04", "manifest %s is on another host; not fetched" % url)
        return None
    current = url
    for _ in range(MAX_HOPS + 1):
        report.read(current)
        try:
            status, headers, body = fetch(current)
        except (OSError, ValueError, http.client.HTTPException) as err:
            report.line("SKIP", "XL-04", "manifest %s: request failed (%s)" % (current, err))
            return None
        if status in REDIRECT_STATUSES and headers.get("location"):
            current = urljoin(current, headers["location"])
            nxt = urlsplit(current)
            if nxt.scheme not in ("http", "https") or host_key(nxt.netloc) != pair:
                report.line("SKIP", "XL-04", "manifest %s redirects outside the audited host" % url)
                return None
            continue
        if is_bot_wall(status, headers, "") or status != 200:
            report.line("SKIP", "XL-04", "manifest %s: HTTP %d" % (current, status))
            return None
        try:
            data = json.loads(decode(body, headers))
        except ValueError:
            report.line("SKIP", "XL-04", "manifest %s is not valid JSON" % current)
            return None
        return data if isinstance(data, dict) else {}
    report.line("SKIP", "XL-04", "manifest %s: more than %d redirects" % (url, MAX_HOPS))
    return None


def collect_store_links(pages):
    seen, links = set(), []
    for page in pages:
        for url, _rel, pos in page.links:
            store = store_of(url)
            if store and (url, pos) not in seen:
                seen.add((url, pos))
                links.append((url, pos, store))
    return links


def check_store_links(links, report):
    for url, pos, (kind, ident, query) in links:
        params = ",".join("%s=%s" % (k, v[0]) for k, v in sorted(query.items())) or "none"
        report.line("DATA", "XL-01", "%s %s %s params: %s" % (kind, pos, url, params))
    unique = {}
    for url, _pos, store in links:
        unique.setdefault(url, store)
    if not unique:
        return
    weak = []
    for url, (kind, _ident, query) in unique.items():
        if kind == "app-store" and not ("pt" in query and "ct" in query):
            weak.append("App Store link %s lacks pt and ct" % url)
        elif kind == "google-play" and not play_has_utm_source(query):
            weak.append("Google Play link %s lacks utm_source" % url)
    for item in weak:
        report.line("WARN", "XL-02", "%s; installs from this link cannot be told apart in the store's analytics%s"
                    % (item, WORKING_RULE))
    if not weak:
        report.line("PASS", "XL-02", "every store link carries campaign parameters")


def check_banner(pages, links, report):
    apple_ids = {store[1] for _u, _p, store in links if store[0] == "app-store" and store[1]}
    for page in pages:
        content = page.metas.get("apple-itunes-app")
        if content is None:
            continue
        fields = {}
        for part in content.split(","):
            key, _sep, value = part.strip().partition("=")
            fields[key.strip()] = value.strip()
        app_id = fields.get("app-id", "")
        report.line("DATA", "XL-03", "%s app-id=%s app-argument=%s" % (page.url, app_id or "none", fields.get("app-argument", "none")))
        if apple_ids and app_id not in apple_ids:
            report.line("WARN", "XL-03", "banner app-id %s matches no App Store link found (%s)%s"
                        % (app_id or "none", ", ".join(sorted(apple_ids)), WORKING_RULE))


def check_manifest(manifest, links, report):
    ids = {store[1] for _u, _p, store in links if store[1]}
    related = manifest.get("related_applications", [])
    related = related if isinstance(related, list) else []
    prefer = manifest.get("prefer_related_applications", False)
    report.line("DATA", "XL-04", "related_applications: %s; prefer_related_applications=%s" % (
        ", ".join("%s %s" % (r.get("platform", "?"), r.get("id", "none")) for r in related if isinstance(r, dict)) or "none",
        str(prefer).lower()))
    for item in related:
        if isinstance(item, dict) and item.get("id") and str(item["id"]) not in ids:
            report.line("WARN", "XL-04", "manifest lists %s id %s but no store link found carries it%s"
                        % (item.get("platform", "?"), item["id"], WORKING_RULE))


def check_profiles(pages, report):
    seen, profiles = set(), []
    for page in pages:
        for url, _rel, pos in page.links:
            name = platform_of(url)
            if name and (url, pos) not in seen:
                seen.add((url, pos))
                profiles.append((name, pos, url))
    for name, pos, url in profiles:
        report.line("DATA", "XL-05", "%s %s %s" % (name, pos, url))
    found, same_as = same_as_urls(pages)
    if not found:
        report.line("SKIP", "XL-06", "no Organization JSON-LD node found")
        return
    declared = {norm(u) for u in same_as}
    chrome = {}
    for name, pos, url in profiles:
        if pos in ("header", "footer"):
            chrome.setdefault(norm(url), (name, pos, url))
    linked = {norm(url) for page in pages for url, _r, _p in page.links}
    problems = 0
    for key, (name, pos, url) in chrome.items():
        if key not in declared:
            problems += 1
            report.line("WARN", "XL-06", "%s profile %s is linked in the %s but missing from sameAs%s" % (name, url, pos, WORKING_RULE))
    for url in same_as:
        if norm(url) not in linked:
            problems += 1
            report.line("WARN", "XL-06", "sameAs lists %s but no fetched page links it%s" % (url, WORKING_RULE))
    if problems == 0:
        if declared and chrome:
            report.line("PASS", "XL-06", "header/footer profiles and sameAs agree (%d)" % len(declared))
        else:
            report.line("SKIP", "XL-06", "Organization found; sameAs has %d URLs and header/footer link %d profiles, so there is nothing to compare"
                        % (len(declared), len(chrome)))


def check_feeds_forms_hosts(pages, pair, report):
    for page in pages:
        for tag in page.link_tags:
            rels = tag.get("rel", "").lower().split()
            if "alternate" in rels and tag.get("type", "").lower() in FEED_TYPES and tag.get("href"):
                report.line("DATA", "XL-07", "%s feed %s" % (tag["type"].lower(), urljoin(page.url, tag["href"])))
    for page in pages:
        report.line("DATA", "XL-08", "%s has %d form(s) with an email input" % (page.url, page.email_forms))
    hosts = []
    for page in pages:
        for tag in page.link_tags:
            if "alternate" in tag.get("rel", "").lower().split() and tag.get("hreflang") and tag.get("href"):
                netloc = urlsplit(urljoin(page.url, tag["href"])).netloc.lower()
                if host_key(netloc) != pair and netloc not in hosts:
                    hosts.append(netloc)
    if hosts:
        report.line("DATA", "XL-09", "hreflang alternates on other hosts: %s" % ", ".join(hosts))
    external = {}
    for page in pages:
        for url, rel, pos in page.links:
            parts = urlsplit(url)
            if pos not in ("header", "footer") or host_key(parts.netloc) == pair:
                continue
            if platform_of(url) or store_of(url):
                continue
            external.setdefault(parts.netloc.lower(), set()).update(rel.split() or ["-"])
    for host in sorted(external):
        report.line("DATA", "XL-10", "%s rel=%s" % (host, ",".join(sorted(external[host]))))


def audit(base, extra_urls, fetch, out):
    report = Report(out)
    pair = host_key(urlsplit(base).netloc)
    pages = []
    homepage = get_page(base, pair, fetch, report)
    if homepage:
        pages.append(homepage[0])
    for raw in extra_urls:
        url = urljoin(base, raw)
        parts = urlsplit(url)
        if parts.scheme not in ("http", "https") or host_key(parts.netloc) != pair:
            report.line("SKIP", "FETCH", "%s is not on the audited host; not fetched" % url)
            continue
        fetched = get_page(url, pair, fetch, report)
        if fetched:
            pages.append(fetched[0])
    if pages:
        links = collect_store_links(pages)
        check_store_links(links, report)
        check_banner(pages, links, report)
        if homepage:
            for tag in homepage[0].link_tags:
                if "manifest" in tag.get("rel", "").lower().split() and tag.get("href"):
                    manifest = get_manifest(urljoin(homepage[0].url, tag["href"]), pair, fetch, report)
                    if manifest is not None:
                        check_manifest(manifest, links, report)
                    break
        check_profiles(pages, report)
        check_feeds_forms_hosts(pages, pair, report)
    report.summary()
    return 0


def build_parser():
    parser = argparse.ArgumentParser(prog="surfaces.py", description="List the surfaces a site declares and check they agree.")
    parser.add_argument("base_url", metavar="BASE_URL")
    parser.add_argument("--url", action="append", default=[], metavar="URL", help="a further page to read (at most %d)" % MAX_EXTRA_URLS)
    return parser


def main(argv, fetch, out):
    parser = build_parser()
    args = parser.parse_args(argv)
    parts = urlsplit(args.base_url)
    if parts.scheme not in ("http", "https") or not parts.netloc:
        parser.error("BASE_URL must be an http or https URL")
    if len(args.url) > MAX_EXTRA_URLS:
        parser.error("at most %d --url values; got %d" % (MAX_EXTRA_URLS, len(args.url)))
    return audit(args.base_url, args.url, fetch, out)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], fetch_once, sys.stdout))
