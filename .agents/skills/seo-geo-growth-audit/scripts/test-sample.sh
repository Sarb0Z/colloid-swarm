#!/usr/bin/env bash
# Firing tests for the sampled-page checks of quick-audit.sh (sample.sh and analyze-pages.py),
# run by test-quick-audit.sh. Every defect lives on its own fixture page; the good fixture holds
# the look-alikes each check must not flag. PYTHON selects the interpreter under test, and the audit
# runs under the bash running this file, so `/bin/bash test-sample.sh` exercises bash 3.2 on macOS.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
audit="$here/quick-audit.sh"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
server_pid=""
stop_server() { [ -z "$server_pid" ] || { kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; server_pid=""; }; }
trap 'stop_server; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

cat >"$scratch/server.py" <<'PY'
import gzip
import http.server
import json
import sys
import threading
import time
from urllib.parse import unquote

MODE, LOG, PEAK = sys.argv[1], sys.argv[2], sys.argv[3]
TEXT = "text/plain; charset=utf-8"
HTML = "text/html; charset=utf-8"
YEAR = time.gmtime().tm_year
LOCK = threading.Lock()
IN_FLIGHT = [0, 0]


def page(title, head="", body="", desc=None, canonical=None):
    desc = desc if desc is not None else title + " description"
    canon = '<link rel="canonical" href="%s">' % canonical if canonical else ""
    return ("<!doctype html><html lang=\"en\"><head><title>%s</title><meta name=\"description\" content=\"%s\">%s%s</head>"
            "<body><h1>%s</h1>%s</body></html>" % (title, desc, canon, head, title, body)).encode()


def ld(obj):
    return '<script type="application/ld+json">%s</script>' % json.dumps(obj)


def urlset(base, paths):
    locs = "".join("<url><loc>%s</loc></url>" % (p if "://" in p else base + p) for p in paths)
    return ('<?xml version="1.0"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">%s</urlset>' % locs).encode()


MALFORMED = '<a href="https://[link]">a</a><a href="http://[broken">b</a>'
ROBOTS_OK = (TEXT, b"User-agent: *\nAllow: /\n")


def bad(base):
    org = {"@context": "https://schema.org", "@type": "Organization", "name": "Fixture", "url": base + "/",
           "logo": base + "/logo.png", "aggregateRating": {"@type": "AggregateRating", "ratingValue": 5, "reviewCount": 9}}
    pages = {
        "/": page("Fixture home", ld(org) + '<link rel="icon" type="image/svg+xml" href="/icon.svg">', '<a href="/links">links</a>', canonical=base + "/"),
        "/noindex-meta": page("Meta noindex", '<meta name="robots" content="noindex, follow">'),
        "/noindex-header": page("Header noindex"),
        "/private/page": page("Private page"),
        "/js-redirect": page("Script redirect", "<script>var map={\"/old\":\"/new\"};if(map[location.pathname]){location.replace(map[location.pathname]);}</script>"),
        "/title-patch": page("Title patch", "<script>document.title = 'Patched title';</script>"),
        "/script-noindex": page("Script noindex", "<script>var m=document.createElement('meta');m.name='robots';m.content='noindex';document.head.appendChild(m);</script>"),
        "/script-ld": page("Script JSON-LD", "<script>var s=document.createElement('script');s.type='application/ld+json';s.text='{}';document.head.appendChild(s);</script>"),
        "/script-ld-rewrite": page("Script JSON-LD rewrite", "<script>document.querySelectorAll('script[type=\"application/ld+json\"]').forEach(function(e){e.textContent = e.textContent.replace('a', 'b');});</script>"),
        "/bad-ld": page("Broken JSON-LD", '<script type="application/ld+json">{"@type": "Thing",}</script>'),
        "/dates": page("Reversed dates", ld({"@type": "Article", "headline": "x", "datePublished": "2024-05-02", "dateModified": "2024-05-01"})),
        "/future-date": page("Future date", ld({"@type": "Article", "headline": "x", "datePublished": "2999-01-01T00:00:00Z"})),
        "/empty-sameas": page("Empty sameAs", ld({"@type": "Organization", "name": "Fixture", "sameAs": ["", "https://social.test/fixture"]})),
        "/breadcrumb": page("Relative breadcrumb", ld({"@type": "BreadcrumbList", "itemListElement": [{"@type": "ListItem", "position": 1, "name": "Products", "item": "/products"}]})),
        "/relative-image": page("Relative logo", ld({"@type": "Organization", "name": "Fixture", "logo": "/logo.png"})),
        "/main-entity": page("Main entity", ld({"@type": "WebPage", "url": base + "/other-url"}), canonical=base + "/main-entity"),
        "/freshness": page("Best widgets for %d" % (YEAR - 1)),
        "/lorem": page("Lorem page", body="<p>Lorem ipsum dolor sit amet.</p>"),
        "/bracket": page("Bracket page", body="<p>[Hero headline - offer, one line]</p>"),
        "/bracket-word": page("Bracket word page", body="<p>[Insert testimonial here]</p>"),
        "/webfont": page("Webfont loader", '<script src="https://ajax.googleapis.com/ajax/libs/webfont/1.6.26/webfont.js"></script>'),
        "/webfont-inline": page("Webfont inline", "<script>WebFont.load({google: {families: ['Inter']}});</script>"),
        "/font-import": page("Font import", '<style>@import url("https://fonts.googleapis.com/css2?family=Inter");</style>'),
        "/third-party": page("Third-party script", '<noscript><iframe src="https://tags.vendor.test/ns"></iframe></noscript>'
                             '<script src="https://widgets.vendor.test/w.js"></script>'),
        "/placeholder": page("{{ page.title }}", body='<a href="https://example.com/start">start</a>'),
        "/starter": page("Create Next App", desc="Generated by create next app"),
        "/dup-title": page("Fixture home", desc="A page that reuses the homepage title"),
        "/canon-home": page("Canonical home", canonical="/"),
        "/uk-region": page("UK region", '<link rel="alternate" hreflang="en-UK" href="%s/uk-region">' % base),
        "/frame-any": page("Framing allowed anywhere"),
        "/relative-header": page("Relative header canonical"),
        "/header-mismatch": page("Header mismatch", canonical=base + "/header-mismatch"),
        "/no-title": b'<!doctype html><html lang="en"><head><meta name="description" content="A page with no title"></head><body><h1>No title</h1></body></html>',
        "/no-desc": page("No description", desc=""),
        "/shared-desc-a": page("Shared description A", desc="The same words on two pages"),
        "/shared-desc-b": page("Shared description B", desc="The same words on two pages"),
        "/no-canonical": page("No canonical"),
        "/two-canonicals": page("Two canonicals", '<link rel="canonical" href="%s/two-canonicals"><link rel="canonical" href="%s/elsewhere">' % (base, base)),
        "/relative-canonical": page("Relative canonical", canonical="/relative-canonical"),
        "/body-canonical": page("Body canonical", body='<link rel="canonical" href="%s/body-canonical">' % base),
        "/noindex-canonical": page("Noindex canonical", '<meta name="robots" content="noindex">', canonical=base + "/elsewhere"),
        "/no-lang": b'<!doctype html><html><head><title>No lang</title><meta name="description" content="A page with no lang"></head><body><h1>No lang</h1></body></html>',
        "/en-page": page("English", '<link rel="alternate" hreflang="en" href="%s/en-page"><link rel="alternate" hreflang="es" href="%s/es-page">'
                         '<link rel="alternate" hreflang="fr" href="/fr-page">' % (base, base)),
        "/es-page": page("Spanish", '<link rel="alternate" hreflang="es" href="%s/es-page"><link rel="alternate" hreflang="es-419" href="%s/es-page">'
                         '<link rel="alternate" hreflang="x-default" href="%s/de-page">' % (base, base, base)),
        "/de-page": page("German", '<link rel="alternate" hreflang="en" href="%s/en-page"><link rel="alternate" hreflang="es" href="%s/es-page">' % (base, base)),
        "/www-self": page("Www self", '<link rel="alternate" hreflang="en" href="%s/www-self">' % base.replace("://", "://www.")),
        "/out-of-head": page("Out of head", body='<link rel="alternate" hreflang="en" href="%s/out-of-head">' % base),
        "/powered": page("Powered by"),
        "/report-only": page("Report only CSP"),
        "/app-shell": b'<!doctype html><html><head><title>App shell</title></head><body><div id="root"></div><script src="/bundle.js"></script></body></html>',
        "/app-shell-noindex": b'<!doctype html><html><head><title>Shell noindex</title><meta name="robots" content="noindex"></head><body><div id="root"></div><script src="/bundle.js"></script></body></html>',
        "/no-h1-prose": ("<!doctype html><html lang=\"en\"><head><title>Prose without a heading</title><meta name=\"description\" content=\"Prose and no heading\"></head><body><p>%s</p><script src=\"/bundle.js\"></script></body></html>"
                         % " ".join(["word"] * 40)).encode(),
        "/cafe-utf8": page("Café menu"),
        "/links": page("Links", body='<a href="/missing-link">a</a><a href="/old-link">b</a><a href="/private/secret">c</a>'
                       '<a rel="nofollow" href="/nofollow-target">d</a><a href="/moved-new#top">e</a><a href="/busy">f</a>' + MALFORMED),
        "/store": page("Store", body='<footer><a href="https://apps.apple.com/us/app/fixture/id1">us</a>'
                       '<a href="https://apps.apple.com/gb/app/fixture/id1">gb</a></footer>'),
        "/thank-you": page("Thank you"),
        "/q": page("Query page"),
    }
    listed = ["/", "/missing", "/moved", "/maintenance", "/noindex-meta", "/noindex-header", "/private/page", "/q?a=1&amp;b=2",
              "/files/guide.pdf", "file:///etc/passwd"] + [p for p in pages if p not in ("/", "/private/page", "/q", "/thank-you")]
    routes = {p: (HTML, b) for p, b in pages.items()}
    routes.update({
        "/robots.txt": (TEXT, b"User-agent: *\nDisallow: /private/\n"),
        "/sitemap.xml": ("application/xml", ('<?xml version="1.0"?><sitemapindex><sitemap><loc>%s/sitemap-pages.xml</loc></sitemap>'
                                             '<sitemap><loc>%s/sitemap-more.xml.gz</loc></sitemap></sitemapindex>' % (base, base)).encode()),
        "/sitemap-pages.xml": ("application/xml", urlset(base, listed + ["/cafe-latin1"])),
        "/sitemap-more.xml.gz": ("application/gzip", gzip.compress(urlset(base, ["/thank-you"]))),
        "/cafe-latin1": ("text/html", page("Café menu", '<meta charset="iso-8859-1">', desc="Menu in Latin-1").decode().encode("latin-1")),
        "/icon.svg": ("image/svg+xml", b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"></svg>'),
        "/moved": (HTML, b"", 301, {"Location": base + "/moved-new"}),
        "/old-link": (HTML, b"", 301, {"Location": base + "/moved-new"}),
        "/moved-new": (HTML, page("Moved target")),
        "/busy": (TEXT, b"busy\n", 503),
        "/maintenance": (TEXT, b"down for maintenance\n", 503),
    })
    routes["/noindex-header"] = (HTML, pages["/noindex-header"], 200, {"X-Robots-Tag": "noindex"})
    routes["/"] = (HTML, pages["/"], 200, {"x-wf-region": "us-east-1", "cf-ray": "0-TEST"})
    routes["/no-canonical"] = (HTML, pages["/no-canonical"], 200, {"Link": None})
    routes["/frame-any"] = (HTML, pages["/frame-any"], 200, {"Content-Security-Policy": "frame-ancestors *"})
    routes["/relative-header"] = (HTML, pages["/relative-header"], 200, {"Link": '</relative-header>; rel="canonical"'})
    routes["/header-mismatch"] = (HTML, pages["/header-mismatch"], 200, {"Link": '<%s/elsewhere>; rel="canonical"' % base})
    routes["/powered"] = (HTML, pages["/powered"], 200, {"X-Powered-By": "Express", "Content-Security-Policy": None})
    routes["/report-only"] = (HTML, pages["/report-only"], 200, {"Content-Security-Policy": None,
                                                                  "Content-Security-Policy-Report-Only": "frame-ancestors 'self'"})
    return routes


def good(base):
    org = {"@context": "https://schema.org", "@graph": [
        {"@type": "Organization", "@id": base + "/#org", "name": "Fixture shop", "url": base + "/", "logo": base + "/logo.png",
         "sameAs": ["https://social.test/fixture"]},
        {"@type": "WebPage", "url": base, "name": "Fixture shop"}]}
    payload = "self.__next_f.push([1,\"\\u003cscript type=\\\"application/ld+json\\\"\\u003e{}\\u003c/script\\u003e\"]);document.title='x'"
    rated = {"@type": "AggregateRating", "ratingValue": 4, "reviewCount": 3}
    products = [{"@type": "Product", "name": n, "url": base + "/item/" + n} for n in ("one", "two", "three")]
    hreflang_set = "".join('<link rel="alternate" hreflang="%s" href="%s%s">' % (code, base, path) for code, path in (
        ("en-GB", "/en-gb"), ("de-AT", "/de-at"), ("zh-Hant-TW", "/zh-tw"), ("x-default", "/en-gb")))
    pages = {
        "/blog/one": page("Post one"), "/blog/two": page("Post two"), "/blog/three": page("Post three"), "/blog/four": page("Post four"),
        "/": page("Fixture shop", ld(org) + '<script src="https://cdn.shopify.com/s/theme.js"></script>'
                  '<link rel="icon" href="/favicon.ico"><link rel="apple-touch-icon" href="https://cdn.other.test/touch.png">',
                  '<a href="/links-good">links</a>', canonical=base + "/"),
        "/next-page": page("Next page", "<script>%s</script>" % payload + ld({"@type": "WebPage", "url": base + "/next-page/"}), canonical=base + "/next-page"),
        "/en-gb": page("British English", hreflang_set),
        "/de-at": page("Austrian German", hreflang_set),
        "/zh-tw": page("Traditional Chinese", hreflang_set),
        "/two-h1": page("Two headings", body="<h1>A second main heading</h1>"),
        "/event": page("Spring event", ld({"@type": "Event", "name": "Spring event", "startDate": "2999-04-01",
                                            "offers": {"@type": "Offer", "price": "1", "priceValidUntil": "2999-03-01"}})),
        "/about": page("Best service since 2010", desc="Serving customers since 2010; founded 2009."),
        "/tax": page("Filing taxes for %d" % (YEAR - 1), desc="What changed for the %d tax year." % (YEAR - 1)),
        "/history": page("Our story in %d (%d edition)" % (YEAR - 2, YEAR - 1), '<meta name="page-config" content="{{ settings }}">',
                         "<p>[Update: new rates]</p><p>[Editor note - …]</p><p>[PDF - 2 MB]</p>",
                         desc="Best tools for %d, kept as an archive." % (YEAR - 10)),
        "/code-sample": page("Code sample", body="<pre>{{ x }}</pre><code>https://example.com/api</code><code><a href=\"https://example.com/doc\">doc</a></code>"),
        "/email": page("Contact", body='<a href="/cdn-cgi/l/email-protection" class="__cf_email__" data-cfemail="00">[email&#160;protected]</a> [email protected]'),
        "/directory": page("Directory listing", ld({"@context": "https://schema.org", "@graph": [
            {"@type": "LocalBusiness", "name": "Listed plumber", "url": base + "/directory/listed-plumber", "aggregateRating": rated},
            {"@type": "LocalBusiness", "name": "Other business", "url": "https://other-business.test/", "aggregateRating": rated}]})),
        "/category": page("Category", ld(products)),
        "/stamp": page("Stamped article", ld({"@type": "Article", "headline": "x", "url": base + "/stamp", "datePublished": "2025-01-01T10:00:00.123456789Z",
                                               "dateModified": "2025-01-02T10:00:00.5+02:00"}), canonical=base + "/stamp"),
        "/scripts": page("Scripts page", '<script type="module" src="https://cdn.vendor.test/m.js"></script><script async src="https://tags.vendor.test/t.js"></script>'
                         '<link rel="stylesheet" media="print" href="https://cdn.vendor.test/print.css">'),
        "/image-preview": page("Image preview", '<meta name="robots" content="index, follow, max-image-preview:none">'),
        "/links-good": page("Links", body='<a href="/login">login</a><a href="/about">about</a><a href="/c{a,b}">braces</a>'
                            '<a href="https://apps.apple.com/us/app/one/id2">one</a><a href="https://apps.apple.com/gb/app/two/id3">two</a>'
                            + MALFORMED + '<footer><a href="https://play.google.com/store/apps/details?id=test.fixture">app</a></footer>'),
        "/r[1-3]": page("Bracketed path"),
        "/it's-here": page("Apostrophe path"),
        "/scoped-header": page("Scoped header"),
        "/react-app-guide": page("React App development guide", desc="Help for teams moving off create-react-app"),
    }
    routes = {p: (HTML, b) for p, b in pages.items()}
    routes.update({
        "/robots.txt": ROBOTS_OK,
        "/sitemap.xml": ("application/xml", urlset(base, [p for p in pages if p not in ("/links-good-x", "/it's-here")] + ["/latin", "/it&#39;s-here"])),
        "/latin": ("text/html", page("Résumé tips", '<meta charset="iso-8859-1">').decode().encode("latin-1")),
        "/login": (HTML, b"", 302, {"Location": "/signin"}),
        "/signin": (HTML, page("Sign in")),
        "/c{a,b}": (HTML, page("Braces")),
        "/.well-known/assetlinks.json": ("application/json", b"[]"),
        "/favicon.ico": ("application/octet-stream", b"\x00\x00\x01\x00\x01\x00\x10\x10" + bytes(40)),
    })
    # Some CDNs gzip a cached page whether or not the client asked for it.
    routes["/"] = (HTML, gzip.compress(pages["/"]), 200, {"powered-by": "Shopify", "Content-Encoding": "gzip"})
    routes["/scoped-header"] = (HTML, pages["/scoped-header"], 200, {"X-Robots-Tag": "otherbot: noindex"})
    return routes


def numbered(base, walled):
    routes = {"/robots.txt": ROBOTS_OK, "/": (HTML, page("Home", '<link rel="icon" href="/favicon.ico">', '<a href="/p1">p1</a>'))}
    routes["/sitemap.xml"] = ("application/xml", urlset(base, ["/p%d" % i for i in range(1, 13)]))
    for i in range(1, 13):
        routes["/p%d" % i] = walled.get(i) or (HTML, page("Page %d" % i))
    return routes


def hosts(base):
    other = base.replace("127.0.0.1", "localhost")
    return {
        "/robots.txt": (TEXT, ("User-agent: *\nAllow: /\nSitemap: %s/sm/pages.xml\nSitemap: %s/sm/other.xml\n" % (base, other)).encode()),
        "/sm/pages.xml": ("application/xml", urlset(base, ["/", "/alpha", "/beta"])),
        "/": (HTML, page("Home", body='<a href="/alpha">a</a><a href="%s/elsewhere">x</a>' % other, canonical=other + "/")),
        "/alpha": (HTML, page("Alpha")), "/beta": (HTML, page("Beta")),
    }


def blocked(base):
    wall = b"<!doctype html><html><head><title>Just a moment...</title></head><body></body></html>"
    return {"*": (HTML, wall, 403, {"cf-mitigated": "challenge"})}


def truncated(base):
    oversize = {"Content-Length": "6000000"}
    return {
        "/": (HTML, page("Home", body='<a href="/walled">w</a>')),
        "/walled": (TEXT, b"no\n", 403),
        "/robots.txt": ROBOTS_OK,
        "/sitemap.xml": ("application/xml", urlset(base, ["/slow", "/huge"])),
        "/huge": (HTML, page("Huge"), 200, oversize),
        "/llms.txt": (TEXT, b"# App\n", 200, oversize),
    }


def nositemap(base):
    # No sitemap anywhere: the homepage's own links, its self-link included, become the sample.
    nav = '<a href="/">Home</a><a href="/a">A</a><a href="/b">B</a><a href="/c">C</a>'
    return {
        "/robots.txt": ROBOTS_OK,
        "/": (HTML, page("Home", '<link rel="icon" href="/favicon.ico">', nav)),
        "/a": (HTML, page("Page A")), "/b": (HTML, page("Page B")), "/c": (HTML, page("Page C")),
    }


def favicons(base):
    # A WebP icon (a format Google does not list), an icon path the app's catch-all answers with HTML, an
    # ICO robots.txt blocks, a data: URL, and a CDN icon that is never fetched: none is a verified favicon.
    home = page("Home", '<link rel="icon" href="/fav.webp"><link rel="icon" href="/spa-icon.png"><link rel="icon" href="/blocked.ico">'
                '<link rel="icon" href="https://cdn.other.test/i.png"><link rel="icon" href="data:image/png;base64,iVBORw0KGgo">')
    return {
        "/robots.txt": (TEXT, b"User-agent: *\nDisallow: /blocked.ico\n"),
        "/sitemap.xml": ("application/xml", urlset(base, ["/"])),
        "/": (HTML, home),
        "/fav.webp": ("image/webp", b"RIFF\x24\x00\x00\x00WEBPVP8 " + bytes(24)),
        "/blocked.ico": ("image/x-icon", b"\x00\x00\x01\x00\x01\x00\x10\x10" + bytes(40)),
        "*": (HTML, page("App")),
    }


def offhost(base):
    # A sitemap that lists only another host's URLs, as a leaked staging sitemap does.
    return {
        "/robots.txt": ROBOTS_OK,
        "/sitemap.xml": ("application/xml", urlset(base, ["https://staging.other.test/a", "https://staging.other.test/b"])),
        "/": (HTML, page("Home", body='<a href="/a">A</a>')),
        "/a": (HTML, page("Page A")),
    }


def prelaunch(base):
    # Every page carries noindex, as a site before launch does; two have no title.
    noindex = b'<meta name="robots" content="noindex">'
    untitled = b'<!doctype html><html lang="en"><head><meta name="robots" content="noindex"><meta name="description" content="No title"></head><body><h1>x</h1></body></html>'
    return {
        "/robots.txt": ROBOTS_OK,
        "/sitemap.xml": ("application/xml", urlset(base, ["/", "/a", "/b"])),
        "/": (HTML, page("Home", noindex.decode(), '<a href="/a">A</a>', canonical=base + "/")),
        "/a": (HTML, untitled), "/b": (HTML, untitled),
    }


def images(base, alt):
    # A content image, and a 1x1 tracking pixel that never needs an alt attribute.
    body = '<img src="/hero.png"%s><img src="/pixel.gif" width="1" height="1">' % alt
    return {
        "/robots.txt": ROBOTS_OK,
        "/sitemap.xml": ("application/xml", urlset(base, ["/", "/gallery"])),
        "/": (HTML, page("Home", body="<a href=\"/gallery\">g</a>", canonical=base + "/")),
        "/gallery": (HTML, page("Gallery", body=body, canonical=base + "/gallery")),
    }


def canonicals(base):
    return {
        "/robots.txt": ROBOTS_OK,
        "/sitemap.xml": ("application/xml", urlset(base, ["/", "/syndicated", "/tracked"])),
        "/": (HTML, page("Home", canonical=base + "/")),
        "/syndicated": (HTML, page("Syndicated", canonical="https://origin.example.org/story")),
        "/tracked": (HTML, page("Tracked", canonical=base + "/tracked?ref=1")),
    }


MODES = {
    "sample-images-missing": lambda base: images(base, ""), "sample-images-decorative": lambda base: images(base, ' alt=""'),
    "sample-canonicals": canonicals,
    "sample-prelaunch": prelaunch, "sample-nositemap": nositemap, "sample-favicons": favicons, "sample-offhost": offhost,
    "sample-bad": bad, "sample-good": good, "sample-blocked": blocked, "sample-truncated": truncated, "sample-hosts": hosts,
    "sample-429": lambda base: numbered(base, {5: (TEXT, b"slow down\n", 429)}),
    "sample-mixed": lambda base: numbered(base, {i: (TEXT, b"no\n", 403) for i in range(1, 5)}),
}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.counted(True)

    def do_HEAD(self):
        self.counted(False)

    def counted(self, send_body):
        with LOCK:
            IN_FLIGHT[0] += 1
            IN_FLIGHT[1] = max(IN_FLIGHT)
            with open(LOG, "a") as log:
                log.write("%s %s %s\n" % (self.command, self.path, self.headers.get("Host", "")))
            with open(PEAK, "w") as peak:
                peak.write(str(IN_FLIGHT[1]))
        try:
            self.reply(send_body)
        finally:
            with LOCK:
                IN_FLIGHT[0] -= 1

    def reply(self, send_body):
        base = "http://%s:%d" % self.server.server_address
        path = unquote(self.path.split("?")[0])
        if MODE == "sample-truncated" and path == "/slow":
            return self.stall(send_body)
        if MODE == "sample-good" and send_body and not path.endswith((".txt", ".xml", ".json")):
            time.sleep(0.1)
        if path == "/files/guide.pdf":
            route = ("application/pdf", b"%PDF-1.4", 200) if not send_body else (TEXT, b"downloaded", 500)
        elif path == "/q" and self.path != "/q?a=1&b=2":
            route = (TEXT, b"not found\n", 404)
        else:
            routes = MODES[MODE](base)
            route = routes.get(path) or routes.get("*") or (TEXT, b"not found\n", 404)
        ctype, body = route[0], route[1]
        status = route[2] if len(route) > 2 else 200
        extra = dict(route[3]) if len(route) > 3 else {}
        if ctype.startswith("text/html") and status == 200:
            # A well-run page by default: a self canonical (as a Link header when the HTML names none)
            # and a framing policy. A route switches either off by setting it to None.
            extra.setdefault("Content-Security-Policy", "frame-ancestors 'self'")
            if b'rel="canonical"' not in body:
                extra.setdefault("Link", '<%s%s>; rel="canonical"' % (base, self.path.split("?")[0]))
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        if "Content-Length" not in extra:
            self.send_header("Content-Length", str(len(body)))
        for name, value in extra.items():
            if value is not None:
                self.send_header(name, value)
        self.end_headers()
        if send_body:
            self.wfile.write(body)
        if "Content-Length" in extra:
            self.close_connection = True

    def stall(self, send_body):
        self.send_response(200)
        self.send_header("Content-Type", HTML)
        self.send_header("Content-Length", "100000")
        self.end_headers()
        if send_body:
            self.wfile.write(b'<!doctype html><html><head><title>Slow</title><script type="application/ld+json">{"@type": "Art')
            self.wfile.flush()
            time.sleep(8)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
PY

unset BASE_URL
empty_repo="$scratch/empty-repo"
mkdir -p "$empty_repo"
real_curl="$(command -v curl)"
shim="$scratch/shim"; mkdir -p "$shim"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/curl.log"\nexec "%s" "$@"\n' "$scratch" "$real_curl" >"$shim/curl"
chmod +x "$shim/curl"

serve() {  # <mode> -> starts the fixture server, logging every request; audit_live then runs against it
  stop_server
  : >"$scratch/port"; : >"$scratch/requests"; : >"$scratch/curl.log"; echo 0 >"$scratch/peak"
  "$py" -I "$scratch/server.py" "$1" "$scratch/requests" "$scratch/peak" >"$scratch/port" &
  server_pid=$!
  for _ in $(seq 50); do [ -s "$scratch/port" ] && break; sleep 0.1; done
  [ -s "$scratch/port" ] || fail "test server for '$1' did not start"
  base="http://127.0.0.1:$(cat "$scratch/port")"
}
audit_live() { PATH="$shim:$PATH" "$BASH" "$audit" "$empty_repo" "$base" --timeout 3 "$@"; }
section() { sed -n '/^## SAMPLE$/,/^## SUMMARY$/p' <<<"$1"; }
hits() { grep -c -F -x -- "$1" "$scratch/requests" || true; }
has() { [[ "$1" == *"$2"* ]] || fail "$3: expected '$2' in:"$'\n'"$1"; }
lacks() { [[ "$1" != *"$2"* ]] || fail "$3: unexpected '$2' in:"$'\n'"$1"; }
year=$(date -u +%Y)

serve sample-bad; out="$(audit_live --sample 80)"; s="$(section "$out")"
has "$s" "[PASS] SAMPLE - sampled" "the sample runs past malformed URLs"
[ "$(hits "GET /moved-new 127.0.0.1:$(cat "$scratch/port")")" = 0 ] || fail "a sampled redirect is not followed"
has "$s" "[WARN] SAMPLE - 1 page(s) blocked to the audit client - not analyzed: $base/maintenance (503)" "a 503 page is blocked, not a TS-22 failure"
lacks "$s" "etc/passwd" "a file:// loc leaves no TS-22 row"
lacks "$(cat "$scratch/curl.log")" "file:" "a file:// loc is never handed to curl"
lacks "$s" "q?a=1" "an entity-encoded query loc resolves once decoded"
lacks "$s" "guide.pdf" "a PDF loc is checked by HEAD, never downloaded"
lacks "$s" "nofollow-target" "a nofollow link is not probed"
lacks "$s" "private/secret" "a robots-disallowed link is not probed"
has "$out" "PLATFORM=Webflow (x-wf-region: us-east-1; behind Cloudflare)" "a builder fingerprint behind a proxy"
has "$s" "[FAIL] TS-22 - 1 sitemapped URL(s) answer 404/410/5xx: $base/missing (404)" "a 404 loc"
has "$s" "[FAIL] TS-22 - 1 sitemapped URL(s) redirect - list the final URL: $base/moved -> $base/moved-new" "a redirected loc"
has "$s" "[FAIL] TS-22 - 5 sitemapped page(s) carry noindex: $base/noindex-meta, $base/noindex-header, $base/script-noindex (set by script), $base/noindex-canonical, $base/app-shell-noindex" "noindex by meta, header, and script"
has "$s" "[FAIL] TS-22 - 1 sitemapped URL(s) disallowed for Googlebot by robots.txt: $base/private/page" "a robots-disallowed loc"
has "$s" "[WARN] TS-22 - 1 utility page(s) in the sitemap: $base/thank-you" "a utility page from the gzip child"
has "$s" "[WARN] TS-22 - 1 sitemap URL(s) on other hosts or non-http(s) schemes" "a file:// loc is dropped"
has "$s" "(2 URL(s) that redirected or failed not analyzed; 1 file(s) checked by HEAD only; 5 noindex page(s) left out of the per-page checks: $base/noindex-meta, $base/noindex-header, $base/script-noindex, ...)" "redirects and the PDF are not analyzed, and the noindex pages are counted"
lacks "$s" "] TS-46" "some noindex pages, not the homepage, raise no TS-46 finding"
has "$s" "[WARN] TS-39 - 1 page(s) with a redirect map or path redirect applied by script" "a script redirect map"
has "$s" "[WARN] TS-39 - 1 page(s) with a document.title applied by script" "a script title patch"
has "$s" "[WARN] TS-39 - 1 page(s) with a robots meta applied by script" "a script robots meta"
has "$s" "[WARN] TS-39 - 2 page(s) with a JSON-LD injection or rewrite applied by script: reaches only crawlers that render (TS-39): $base/script-ld, $base/script-ld-rewrite" "script-injected JSON-LD"
has "$s" "[FAIL] SD-10 - 1 JSON-LD block(s) that do not parse: $base/bad-ld" "unparseable JSON-LD"
has "$s" "[FAIL] SD-13 - 1 dateModified earlier than datePublished: $base/dates" "reversed dates"
has "$s" "[WARN] SD-13 - 1 publication date(s) in the future: $base/future-date" "a future date"
has "$s" "[WARN] SD-12 - 1 empty JSON-LD value(s): $base/empty-sameas (sameAs)" "an empty sameAs"
has "$s" "[WARN] SD-12 - 1 self-rated Organization/LocalBusiness" "a self-rated organization"
has "$s" "[WARN] SD-07 - 1 breadcrumb item(s) relative" "a relative breadcrumb item"
has "$s" "[WARN] SD-07 - 1 relative image/logo URL(s) in JSON-LD (practice): $base/relative-image (logo: /logo.png)" "a relative logo"
has "$s" "[WARN] SD-07 - 1 main entity url(s) differ from the page canonical (practice): $base/main-entity" "a main entity off its canonical"
has "$s" "[WARN] TS-19 - 1 page(s) carry a past year as freshness in the title or description: $base/freshness (\"Best widgets for $((year - 1))\")" "a last-year freshness title"
has "$s" "[WARN] LC-39 - 1 page(s) show lorem ipsum: $base/lorem" "lorem ipsum"
has "$s" "[WARN] LC-39 - 2 page(s) show bracket placeholder copy: $base/bracket ([Hero headline - offer, one line]), $base/bracket-word ([Insert testimonial here])" "bracket placeholders"
has "$s" "[WARN] TS-36 - 1 page(s) link or load template placeholder hosts: $base/placeholder" "an example.com link"
has "$s" "[WARN] TS-36 - 1 page(s) with unrendered {{ }} template tags in title/meta: $base/placeholder" "an unrendered template tag"
has "$s" "[WARN] TS-36 - 1 page(s) keep a starter template's default title or description: $base/starter (Create Next App)" "a create-next-app default title"
has "$s" "[WARN] TS-36 - 2 malformed URL value(s) in href, src, canonical, or JSON-LD: $base/links (https://[link]), $base/links (http://[broken)" "malformed hrefs"
has "$s" "[WARN] PF-10 - 1 page(s) load a font loader synchronously in the head: $base/webfont" "a sync webfont loader"
has "$s" "[WARN] PF-10 - 1 page(s) call WebFont.load inline in the head: $base/webfont-inline" "an inline WebFont.load"
has "$s" "[WARN] PF-10 - 1 page(s) @import a font host in an inline style: $base/font-import" "a font-host @import"
has "$s" "[WARN] PF-21 - 2 third-party host(s) render-blocking in the head: ajax.googleapis.com (1 page), widgets.vendor.test (1 page)" "sync third-party head scripts"
has "$s" "[PASS] AA-29 - third-party script hosts (2): ajax.googleapis.com, widgets.vendor.test" "script host inventory"
has "$s" "[WARN] TS-32 - 1 page(s) reuse the homepage title: $base/dup-title" "a page reusing the homepage title"
has "$s" "[WARN] TS-32 - 1 page(s) canonicalize to the homepage: $base/canon-home" "a page canonicalized to the homepage"
has "$s" "[FAIL] TS-32 - 1 page(s) send almost no text in the server HTML and load a script - likely drawn by JavaScript, which crawlers that do not render never see: $base/app-shell (0 words, no H1)" "an empty client-rendered shell"
lacks "$s" "$base/app-shell-noindex (" "a noindex shell is not meant to rank"
has "$s" "[WARN] TS-13 - 1 indexable page(s) with no <title> - Google asks for one on every page: $base/no-title" "a page with no title"
has "$s" "[WARN] TS-13 - 1 indexable page(s) with no meta description: $base/no-desc" "a page with an empty description"
has "$s" "[WARN] TS-13 - 1 meta description(s) shared by 2+ sampled pages: 2 pages: $base/shared-desc-a, $base/shared-desc-b" "two pages sharing a description"
has "$s" "[WARN] TS-14 - 1 indexable page(s) with no canonical (no <link rel=canonical> in <head>, no Link header): $base/no-canonical" "no canonical in HTML or header"
has "$s" "[WARN] TS-14 - 2 page(s) declaring more than one canonical target: $base/header-mismatch ($base/elsewhere, $base/header-mismatch), $base/two-canonicals ($base/elsewhere, $base/two-canonicals)" "two canonical links, and a header that disagrees with the HTML"
has "$s" "[WARN] TS-14 - 3 canonical(s) given as a relative URL - Google recommends absolute: $base/canon-home (/), $base/relative-header (/relative-header), $base/relative-canonical (/relative-canonical)" "relative canonicals in HTML and in the Link header"
has "$s" "[WARN] TS-14 - 1 canonical(s) only outside <head> - Google accepts a canonical link only in <head>: $base/body-canonical" "a canonical in the body"
has "$s" "[WARN] TS-15 - 1 noindex page(s) whose canonical names another URL - two signals that disagree; keep one: $base/noindex-canonical -> $base/elsewhere" "noindex plus a canonical elsewhere"
has "$s" "[WARN] TS-44 - 1 page(s) with no <html lang> - WCAG 3.1.1; Google says it does not use lang: $base/no-lang" "a page with no lang"
has "$s" "[WARN] TS-45 - 1 indexable page(s) with no H1: $base/no-h1-prose" "a page with no H1"
has "$s" "[WARN] TS-42 - 1 hreflang URL(s) not fully qualified: $base/en-page (/fr-page)" "a relative hreflang URL"
has "$s" "[WARN] TS-42 - 2 hreflang link(s) with no return link - Google ignores a pair that does not point both ways: $base/en-page -> $base/es-page, $base/de-page -> $base/en-page" "hreflang pairs that point one way"
has "$s" "[WARN] TS-42 - 1 hreflang value(s) Google does not support (ISO 639-1 language, optional script and ISO 3166-1 region, or x-default): $base/es-page (es-419)" "es-419"
has "$s" "[WARN] TS-42 - 1 hreflang region(s) not an assigned ISO 3166-1 code - Google ignores the region and keeps the language: $base/uk-region (en-UK)" "en-UK keeps its language"
has "$s" "[WARN] TS-42 - 1 page(s) whose hreflang set does not list the page itself: $base/de-page" "no self-reference"
has "$s" "[WARN] TS-42 - 1 page(s) whose hreflang names a different form of the page itself (www, slash, or scheme): $base/www-self (${base/:\/\//://www.}/www-self)" "a www form of the page itself"
has "$s" "[WARN] TS-42 - 1 hreflang link(s) outside <head> - Google requires them inside a well-formed <head>: $base/out-of-head ($base/out-of-head)" "hreflang in the body"
has "$s" "[WARN] TS-28 - 1 response(s) expose X-Powered-By: $base/powered" "X-Powered-By"
has "$s" "[WARN] TS-28 - 2 response(s) without an enforcing Content-Security-Policy header: $base/powered, $base/report-only" "no CSP, or Report-Only"
has "$s" "[WARN] TS-28 - 3 response(s) that do not restrict framing (no CSP frame-ancestors narrower than *, no X-Frame-Options DENY or SAMEORIGIN): $base/frame-any, $base/powered, $base/report-only" "no framing restriction, or frame-ancestors *"
has "$s" "[WARN] TS-43 - no verified favicon is a file Google can show (BMP, GIF, ICO, PNG, JPEG, PPM, TIFF, crawlable): $base/icon.svg (SVG)" "an SVG-only favicon"
lacks "$s" "$base/no-h1-prose (" "a page with real copy but no H1 is not a shell"
has "$s" '[WARN] TS-13 - 2 title(s) shared by 2+ sampled pages: "fixture home" (2 pages' "a shared title"
has "$s" "\"café menu\" (2 pages: $base/cafe-utf8, $base/cafe-latin1)" "a Latin-1 page decodes by its meta charset"
has "$s" "[SKIP] TS-40 - 1 link(s) not checked: 1 blocked to the audit client" "a 503 link is blocked, not broken"
has "$s" "[FAIL] TS-40 - 1 internal link(s) answer 404/410/5xx: $base/missing-link (404)" "a broken internal link"
has "$s" "[WARN] TS-40 - 1 internal link(s) redirect - link the final URL directly: $base/old-link -> $base/moved-new (301)" "a redirected internal link"
has "$s" "[WARN] TS-37 - /.well-known/apple-app-site-association absent (404) while the site links its own App Store app" "a footer App Store link without an association file"
has "$s" "[WARN] TS-37 - one App Store app opens different storefronts: id1 (gb us)" "one app id under two country codes"
ok "the bad fixture fires every sampled-page check once, on its own page"

serve sample-good
out="$(audit_live --sample 6)"
has "$(section "$out")" "[PASS] SAMPLE - sampled 6 page(s) across 4 URL families" "three per family first: the fourth post waits for round-robin"
out="$(audit_live)"; s="$(section "$out")"
port="$(cat "$scratch/port")"
[ "$(hits "GET /r[1-3] 127.0.0.1:$port")" = 1 ] || fail "a bracketed loc is one request: $(grep -F '/r' "$scratch/requests")"
braced="HEAD /c{a,b} 127.0.0.1:$port"   # bash 3.2 brace-expands this inside a nested "$(... "...")"
n=$(hits "$braced"); [ "$n" = 1 ] || fail "a braced link is one request, saw $n"
[ "$(hits "GET /it's-here 127.0.0.1:$port")" = 1 ] || fail "an apostrophe loc decodes from &#39;: $(grep -F 'here' "$scratch/requests")"
has "$out" "PLATFORM=Shopify (powered-by: Shopify)" "platform from response headers"
has "$out" "[PASS] TS-13 - homepage <title> (12 chars): Fixture shop" "a gzip body the client never asked for is decoded"
has "$s" "[PASS] SAMPLE - sampled 27 page(s) across 24 URL families" "positive anchor; the fourth post is filled in round-robin"
has "$s" "[PASS] TS-46 - none of the 27 analyzed pages carries noindex, the homepage included" "an indexable site"
lacks "$(section "$(audit_live --sample 0)")" "TS-46" "--sample 0 evaluates no indexing state"
has "$s" "[PASS] TS-43 - favicon file answers 200 in a format Google supports: $base/favicon.ico (ICO)" "an ICO favicon served as octet-stream; the CDN icon is never fetched"
has "$s" "[PASS] TS-42 - hreflang languages and regions valid (script subtags checked by shape), URLs fully qualified, self-referenced, and reciprocal among sampled pages" "en-GB, de-AT, zh-Hant-TW and x-default"
lacks "$(cat "$scratch/requests")" "cdn.other.test" "an off-host favicon is not fetched"
has "$s" "[PASS] PF-21 - no render-blocking third-party head resources (platform-owned, not counted: cdn.shopify.com)" "a platform-owned host is not a finding"
has "$s" "[PASS] AA-29 - third-party script hosts (3): cdn.shopify.com, cdn.vendor.test, tags.vendor.test" "module and async scripts are inventoried"
has "$s" "1 auth redirect(s) (expected)" "a link to a login redirect"
has "$s" "[PASS] TS-37 - /.well-known/assetlinks.json answers 200 application/json without a redirect" "a footer Play link with its association file"
[ "$(hits "GET /.well-known/apple-app-site-association 127.0.0.1:$port")" = 0 ] || fail "App Store links in page content do not trigger an association fetch"
[ "$(cat "$scratch/peak")" -le 4 ] || fail "at most 4 requests in flight, saw $(cat "$scratch/peak")"
has "$s" "[WARN] TS-36 - 2 malformed URL value(s) in href, src, canonical, or JSON-LD: $base/links-good" "malformed hrefs do not stop the sample"
rest="$(grep -v '^\[WARN\] TS-36 - 2 malformed URL value' <<<"$s")"
for st in FAIL WARN SKIP; do lacks "$rest" "[$st]" "the good fixture"; done
ok "the good fixture's look-alikes raise nothing; URLs go out literally, 4 at a time, decoded"

serve sample-prelaunch; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[FAIL] TS-46 - the homepage carries noindex (3 of 3 analyzed pages do); right only for a private surface or before launch (rerun with --ignore-noindex to audit the pages)" "a homepage with noindex"
lacks "$s" "sitemapped page(s) carry noindex" "TS-46 owns the noindex fact: no TS-22 noindex line beside it"
lacks "$s" "[PASS] TS-13" "pages that were never compared pass no title check"
lacks "$s" "[PASS] TS-32" "pages that were never compared pass no homepage-folding check"
lacks "$s" "[PASS] TS-14" "pages that were never compared pass no canonical check"
has "$s" "[PASS] TS-22 - sampled sitemap URLs answer 200 directly and are crawlable" "the TS-22 pass does not claim the pages are indexable"
out="$(audit_live --ignore-noindex)"; s="$(section "$out")"
has "$s" "[WARN] TS-13 - 2 indexable page(s) with no <title> - Google asks for one on every page: $base/a, $base/b" "--ignore-noindex audits the pages"
has "$s" "[WARN] TS-46 - 3 of 3 analyzed pages carry noindex, ignored by --ignore-noindex; remove it at launch" "--ignore-noindex only warns"
lacks "$s" "[FAIL] TS-46" "--ignore-noindex never fails TS-46"
code=0; "$BASH" "$audit" --no-repo --bogus-flag >/dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "a bad flag exited $code, expected 2"
code=0; audit_live --ignore-noindex >/dev/null || code=$?
[ "$code" = 0 ] || fail "--ignore-noindex exited $code, expected 0"
ok "a site that is noindex everywhere fails TS-46 and compares nothing; --ignore-noindex audits the pages and warns"

serve sample-images-missing; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] MD-01 - 1 image(s) without an alt attribute on 1 page(s): $base/gallery (1)" "an image with no alt; the 1x1 pixel is ignored"
lacks "$s" "[PASS] MD-01" "an image with no alt"
serve sample-images-decorative; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[PASS] MD-01 - every image on the sampled indexable pages has an alt attribute" "alt=\"\" marks a decorative image"
lacks "$s" "[WARN] MD-01" "alt=\"\" is present"
serve sample-good; out="$(audit_live --sample 6)"
lacks "$(section "$out")" "MD-01" "no line when no image was seen"
ok "an image without alt warns, alt=\"\" and a 1x1 pixel do not, and a site with no images prints no MD-01 line"

serve sample-canonicals; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] TS-14 - 1 page(s) whose canonical names another host" "a canonical on another host"
has "$s" "$base/syndicated -> https://origin.example.org/story" "the page and the other host are named"
has "$s" "[WARN] TS-14 - 1 canonical(s) with a query string" "a canonical with ?ref=1"
has "$s" "$base/tracked ($base/tracked?ref=1)" "the query canonical's page is named"
ok "a canonical on another host or with a query string warns"

serve sample-hosts; out="$(audit_live)"; s="$(section "$out")"
has "$out" "[PASS] TS-01 - live urlset sitemap with 3 URLs: $base/sm/pages.xml; 1 named on another host, not fetched" "the sitemap robots.txt names is found where /sitemap.xml is missing"
lacks "$out" "[FAIL] TS-01" "a sitemap named in robots.txt outside /sitemap.xml"
has "$s" "[PASS] SAMPLE - sampled 3 page(s) across 3 URL families" "pages from the robots.txt sitemap"
lacks "$(cat "$scratch/requests")" " localhost:" "nothing is requested from the canonical's other host"
ok "a sitemap named in robots.txt is read and sampled when /sitemap.xml is missing; links and sitemaps stay on the audited host"

serve sample-nositemap; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] SAMPLE - no usable sitemap URLs - sampling the homepage's 4 internal link(s) instead, up to --sample (no sitemap lists them, so TS-22 does not apply)" "the homepage's links replace a missing sitemap"
has "$s" "[PASS] SAMPLE - sampled 4 page(s) across 4 URL families" "the homepage and its three linked pages"
lacks "$s" "] TS-22 -" "with no sitemap there is no TS-22 verdict, though the homepage links to itself"
has "$s" "[FAIL] TS-43 - every favicon the homepage declares answers 404/410/5xx: $base/favicon.ico (404)" "a declared favicon that 404s"
out="$(audit_live --sample 2)"; s="$(section "$out")"
has "$s" "[PASS] SAMPLE - sampled 2 page(s)" "the fallback keeps the --sample cap"
ok "with no sitemap the homepage's internal links are sampled, capped, and never judged as sitemap URLs"

serve sample-offhost; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] TS-22 - 2 sitemap URL(s) on other hosts or non-http(s) schemes - a sitemap lists only URLs on its own host" "a sitemap of another host's URLs is reported"
has "$s" "no usable sitemap URLs - sampling the homepage's" "and the homepage's links are sampled instead"
lacks "$(cat "$scratch/requests")" "staging.other.test" "the other host is never fetched"
ok "a sitemap that lists only another host is reported before the fallback samples the homepage's links"

serve sample-favicons; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] TS-43 - no verified favicon is a file Google can show (BMP, GIF, ICO, PNG, JPEG, PPM, TIFF, crawlable): $base/blocked.ico (ICO, disallowed by robots.txt), $base/spa-icon.png (an HTML page), $base/fav.webp (a format Google does not list), data:image/png;base64,iVBORw0KGgo (not an http(s) URL Google can crawl); not verified: https://cdn.other.test/i.png (on another host - not fetched)" \
  "a robots-blocked ICO, a catch-all HTML answer, a WebP icon, a data: URL, and an unfetched CDN icon"
has "$s" "[WARN] TS-43 - favicon URL(s) disallowed by robots.txt for Googlebot's group (the file needs Googlebot-Image): $base/blocked.ico" "the blocked icon named"
lacks "$s" "[PASS] TS-43" "no favicon pass without a supported file"
lacks "$s" "[PASS] TS-13" "a homepage-only sample checks no per-page title or description"
lacks "$s" "[PASS] TS-14" "a homepage-only sample checks no per-page canonical"
ok "a favicon is judged by its bytes: WebP and an app's catch-all page are not favicons Google can show"

serve sample-blocked; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[SKIP] SAMPLE - blocked to the audit client (homepage: 403, cf-mitigated, challenge title)" "a bot wall on the homepage"
[ "$(grep -c '^\[' <<<"$s")" = 1 ] || fail "a bot wall yields exactly one sample line:"$'\n'"$s"
serve sample-mixed; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[SKIP] SAMPLE - blocked to the audit client (4 of the first 8 pages answered with a bot wall)" "half the first pages walled"
[ "$(grep -c '^\[' <<<"$s")" = 1 ] || fail "a half-walled sample yields exactly one sample line:"$'\n'"$s"
serve sample-429; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] SAMPLE - rate limited (429) at $base/p5 - stopped issuing requests" "a 429 stops the sample"
has "$s" "[SKIP] TS-40 - 1 internal links not probed - the site rate-limited the audit (429)" "a 429 stops the link probes"
for i in 8 9 10 11 12; do lacks "$(cat "$scratch/requests")" "GET /p$i " "no page is requested after a 429"; done
lacks "$(cat "$scratch/requests")" "GET /favicon.ico " "no favicon is requested after a 429"
has "$s" "[SKIP] TS-43 - favicon not checked - the site rate-limited the audit (429)" "a 429 stops the favicon check"
ok "a site that walls off the audit client or rate-limits it yields a SKIP or WARN, and requests stop"

serve sample-truncated; out="$(audit_live)"; s="$(section "$out")"
has "$s" "[WARN] SAMPLE - 2 page(s) not fully fetched (timeout, size cap, or transfer error) - not analyzed: $base/slow (curl exit 28), $base/huge (curl exit 63)" "a stalled page and one over the size cap"
has "$out" "[WARN] GE-01 - live /llms.txt declares a body over the 5 MB audit cap - not read" "a file over the size cap"
lacks "$s" "SD-10" "a truncated JSON-LD block is not a parse failure"
lacks "$s" "[PASS] TS-22" "no TS-22 pass when every sitemapped URL failed to transfer"
has "$s" "[SKIP] TS-40 - 1 link(s) not checked: 1 blocked to the audit client" "a walled link"
lacks "$s" "[PASS] TS-40" "no TS-40 pass when no link was verified"
ok "a page that stalls mid-body or declares more than 5 MB is a transfer error, not a finding"

serve sample-good
nopy="$scratch/nopy-bin"; mkdir -p "$nopy"
ln -s "$BASH" "$nopy/bash"
for t in env curl sed awk grep tr head tail cat cut mktemp rm mkdir mv wc sort od gzip date dirname find ls basename seq; do
  ln -s "$(command -v "$t")" "$nopy/$t"
done
out="$(env -u PYTHON PATH="$nopy" "$BASH" "$audit" "$empty_repo" "$base" --timeout 3)" || fail "audit without python3 exited $?"
has "$(section "$out")" "[SKIP] SAMPLE - python3 >= 3.8 unavailable" "no python3 on PATH"
printf '#!/bin/sh\n[ "$1" = -c ] && exec "%s" "$@"\na=$1 b=$2; shift 3; exec "%s" "$a" "$b" "%s/missing.tsv" "$@"\n' \
  "$(command -v "$py")" "$(command -v "$py")" "$scratch" >"$scratch/crashpy"
chmod +x "$scratch/crashpy"
out="$(PYTHON="$scratch/crashpy" audit_live)"; s="$(section "$out")"
has "$s" "[SKIP] SAMPLE - page analyzer failed: FileNotFoundError" "an analyzer that crashes"
lacks "$s" "[PASS]" "a crashed analyzer reports no pass"
serve sample-nositemap
out="$(PYTHON="$scratch/crashpy" audit_live)"; s="$(section "$out")"
has "$s" "[SKIP] SAMPLE - page analyzer failed: FileNotFoundError" "the fallback's homepage pass crashes"
lacks "$s" "[PASS]" "a crashed fallback pass reports no pass"
lacks "$s" "no usable sitemap URLs - sampling" "a crashed fallback pass is not read as a list of links"
ok "a missing interpreter or a crashed analyzer is a SKIP with its reason"

out="$(audit_live --sample 0)"
has "$(section "$out")" "[SKIP] SAMPLE - --sample 0" "--sample 0 disables the section"
code=0; "$BASH" "$audit" --sample abc >/dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "non-numeric --sample exited $code, expected 2"
code=0; "$BASH" "$audit" --max-links -1 >/dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "negative --max-links exited $code, expected 2"
mkdir -p "$scratch/pkg-repo"; printf '{"dependencies":{"next":"15"}}\n' >"$scratch/pkg-repo/package.json"
out="$(cd "$scratch/pkg-repo" && "$BASH" "$audit" --no-repo)"
has "$out" "FRAMEWORK=n/a" "--no-repo skips the fingerprint"
has "$out" "[SKIP] STATIC - --no-repo" "--no-repo skips static checks"
lacks "$out" "TS-21" "--no-repo runs no static check"
stop_server
ok "--sample 0 and --no-repo skip their sections; a malformed count is a usage error"
