#!/usr/bin/env bash
# Firing tests for the seo-geo-growth-audit quick-audit.sh file checks. A
# single-page app's catch-all answers every path 200 with its index page, so a
# robots.txt, sitemap, or llms.txt check that reads only the status passes a
# site that serves none of them.
set -euo pipefail

audit="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/quick-audit.sh"
scratch="$(mktemp -d)"
server_pid=""
stop_server() { [ -z "$server_pid" ] || { kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; server_pid=""; }; }
trap 'stop_server; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

cat >"$scratch/server.py" <<'PY'
import http.server
import sys
import time

MODE = sys.argv[1]
INDEX = ("text/html; charset=utf-8", b'<!doctype html>\n<html><head><title>App</title><meta property="og:image" content="/public/preview.png"></head><body></body></html>\n')
PNG = ("image/png", b"\x89PNG\r\n\x1a\n")
POLICY = (
    b"User-agent: GPTBot\nUser-agent: ClaudeBot\nDisallow: /\n\n"
    b"User-agent: *\nDisallow: /\n\n"
    b"User-agent: OAI-SearchBot\nAllow: /\n\n"
    b"Content-Signal: search=yes, ai-train=no\n"
)
POLICY_EDGE = (
    b"\xef\xbb\xbfuser-AGENT: gptbot\nSitemap: /sitemap.xml\nUser-agent: ClaudeBot\nDisallow: /*\n\n"
    b"User-agent: PerplexityBot\n"
)
URLSET = b'<?xml version="1.0"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">%s</urlset>'
TEXT = "text/plain; charset=utf-8"
ROBOTS_MODES = {
    "gbot-block": (TEXT, b"User-agent: Googlebot\nDisallow: /\n\nUser-agent: *\nAllow: /\n"),
    "wild-block": (TEXT, b"User-agent: *\nDisallow: /\n"),
    "wild-block-gbot-allow": (TEXT, b"User-agent: *\nDisallow: /\n\nUser-agent: Googlebot\nAllow: /\n"),
    "bing-block": (TEXT, b"User-agent: Bingbot\nDisallow: /\n\nUser-agent: *\nAllow: /\n"),
    "robots-403": (TEXT, b"no\n", 403),
    "robots-429": (TEXT, b"slow down\n", 429),
    "robots-500": (TEXT, b"oops\n", 500),
    "robots-503": (TEXT, b"down\n", 503),
}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.reply(send_body=True)

    def do_HEAD(self):
        self.reply(send_body=False)

    def reply(self, send_body):
        try:
            self.answer(send_body)
        except (BrokenPipeError, ConnectionResetError):
            pass  # the audit client gave up on a request the "hang" mode stalled

    def answer(self, send_body):
        if MODE == "hang" and self.path in ("/robots.txt", "/sitemap.xml"):
            time.sleep(6)
        base = "http://%s:%d" % self.server.server_address
        routes = {}
        hostpart = base[len("http:"):].encode()
        page = lambda head: ("text/html", b"<!doctype html><html><head><title>Home</title>" + head + b"</head></html>")
        llms = (TEXT, b"# App\n")
        if MODE == "good":
            routes = {
                "/": page(b'<meta property="og:image" content="/og.png"><link rel="describedby" href="/llms.txt">'),
                "/og.png": PNG,
                "/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: " + base.encode() + b"/sitemap.xml\n"),
                "/sitemap.xml": ("application/xml", URLSET % (b"<url><loc>%s/</loc><image:image><image:loc>%s/a.png</image:loc></image:image></url><url><loc>%s/faq</loc></url>" % (base.encode(), base.encode(), base.encode()))),
                "/llms.txt": (TEXT, b"# App\n"),
            }
        elif MODE == "policy":
            routes = {"/robots.txt": (TEXT, POLICY)}
        elif MODE == "policy-edge":
            routes = {"/robots.txt": (TEXT, POLICY_EDGE)}
        elif MODE == "sitemap-elsewhere":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: " + base.encode() + b"/maps/site.xml\n"),
                      "/maps/site.xml": ("application/xml", URLSET % (b"<url><loc>%s/</loc></url>" % base.encode()))}
        elif MODE == "sitemap-named-404":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: " + base.encode() + b"/gone.xml\n")}
        elif MODE == "sitemap-offhost":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: http://localhost:9/off.xml\n")}
        elif MODE == "sitemap-403":
            routes = {"/sitemap.xml": (TEXT, b"no\n", 403)}
        elif MODE == "robots-301":
            routes = {"/robots.txt": (TEXT, b"", 301, {"Location": "/real-robots.txt"}), "/real-robots.txt": (TEXT, b"User-agent: *\nAllow: /\n")}
        elif MODE == "robots-loop":
            routes = {"/robots.txt": (TEXT, b"", 301, {"Location": "/robots.txt"})}
        elif MODE == "robots-offhost-redirect":
            routes = {"/robots.txt": (TEXT, b"", 301, {"Location": "http://localhost:9/robots.txt"})}
        elif MODE == "sitemap-301":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: " + base.encode() + b"/old.xml\n"),
                      "/old.xml": ("application/xml", b"", 301, {"Location": "/new.xml"}),
                      "/new.xml": ("application/xml", URLSET % (b"<url><loc>%s/</loc></url>" % base.encode()))}
        elif MODE == "sitemap-offhost-redirect":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: " + base.encode() + b"/old.xml\n"),
                      "/old.xml": ("application/xml", b"", 301, {"Location": "http://localhost:9/new.xml"})}
        elif MODE == "sitemap-loop":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: " + base.encode() + b"/loop.xml\n"),
                      "/loop.xml": ("application/xml", b"", 301, {"Location": "/loop.xml"})}
        elif MODE == "sitemap-relative":
            routes = {"/robots.txt": (TEXT, b"User-agent: *\nAllow: /\nSitemap: /sitemap.xml\n"),
                      "/sitemap.xml": ("application/xml", URLSET % (b"<url><loc>%s/</loc></url>" % base.encode()))}
        elif MODE in ROBOTS_MODES:
            routes = {"/robots.txt": ROBOTS_MODES[MODE]}
        elif MODE == "og-protocol-relative":
            routes = {"/": page(b'<meta property="og:image" content="' + hostpart + b'/og.png">'), "/og.png": PNG}
        elif MODE == "og-offhost":
            routes = {"/": page(b'<meta property="og:image" content="https://cdn.example.invalid/og.png">')}
        elif MODE == "og-relative":
            routes = {"/": page(b'<meta property="og:image" content="img/og.png">'), "/img/og.png": PNG}
        elif MODE == "og-entity":
            routes = {"/": page(b"<meta content='/og.png?a=1&amp;b=2' property='og:image'>")}
            if self.path == "/og.png?a=1&b=2":
                routes["/og.png"] = PNG
        elif MODE == "og-no-head":
            routes = {"/": page(b'<meta property="og:image" content="/og.png">'), "/og.png": PNG}
            if self.command == "HEAD" and self.path == "/og.png":
                routes["/og.png"] = ("text/plain", b"", 403)
        elif MODE == "typed-html":
            routes = {"/robots.txt": ("text/html", b"User-agent: *\nAllow: /\n")}
        elif MODE == "authors":
            routes = {"/": ("text/plain", b"", 302, {"Location": "/authors"}), "/authors": page(b"")}
        elif MODE == "redirect":
            routes = {"/": ("text/plain", b"", 302, {"Location": "/home"}), "/home": page(b"")}
        elif MODE == "login":
            routes = {"/": ("text/plain", b"", 302, {"Location": "/login"}), "/login": page(b"")}
        elif MODE == "llms-301":
            routes = {"/llms.txt": (TEXT, b"", 301, {"Location": "/docs/llms.txt"}), "/docs/llms.txt": llms}
        elif MODE == "child-301":
            index = b'<?xml version="1.0"?><sitemapindex><sitemap><loc>%s/old-pages.xml</loc></sitemap></sitemapindex>' % base.encode()
            routes = {"/sitemap.xml": ("application/xml", index),
                      "/old-pages.xml": ("application/xml", b"", 301, {"Location": "/pages.xml"}),
                      "/pages.xml": ("application/xml", URLSET % (b"<url><loc>%s/</loc></url>" % base.encode()))}
        elif MODE == "link-header":
            routes = {"/": ("text/html", page(b"")[1], 200, {"Link": '</llms.txt>; rel="describedby"'}), "/llms.txt": llms}
        elif MODE == "wrong-describedby":
            routes = {"/": page(b'<link rel="describedby" href="/schema.json">'), "/llms.txt": llms}
        elif MODE == "empty":
            routes = {"/robots.txt": (TEXT, b""), "/sitemap.xml": ("application/xml", URLSET % b"")}
        elif MODE == "badchild":
            index = b'<?xml version="1.0"?><sitemapindex><sitemap><loc>%s/sitemap-pages.xml</loc></sitemap></sitemapindex>' % base.encode()
            routes = {"/sitemap.xml": ("application/xml", index)}
        elif MODE == "quirks":
            prefixed = (
                b'<?xml version="1.0"?><sm:urlset xmlns:sm="http://www.sitemaps.org/schemas/sitemap/0.9">'
                b"<sm:url><sm:loc><![CDATA[%s/a]]></sm:loc></sm:url><sm:url><sm:loc>\n %s/b \n</sm:loc></sm:url></sm:urlset>"
            ) % (base.encode(), base.encode())
            routes = {
                "/robots.txt": ("TEXT/HTML", b"<!-- c --><div>spa</div>"),
                "/sitemap.xml": ("text/xml", prefixed),
                "/llms.txt": ("text/markdown", b"# App\n<html-like> text\n"),
            }
        path = self.path.split("?")[0]
        headers = {}
        if path in routes:
            route = routes[path]
            ctype, body = route[0], route[1]
            status = route[2] if len(route) > 2 else 200
            headers = route[3] if len(route) > 3 else {}
        elif MODE == "spa" or (MODE == "badchild" and path.endswith(".xml")):
            status, (ctype, body) = 200, INDEX
        else:
            status, ctype, body = 404, TEXT, b"not found\n"
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for name, value in headers.items():
            self.send_header(name, value)
        self.end_headers()
        if send_body:
            self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
PY

# A BASE_URL in the caller's environment would point the static fixtures at a real site.
unset BASE_URL
empty_repo="$scratch/empty-repo"
mkdir -p "$empty_repo"

fixture() {  # <name> <files...> -> fixture repo path holding those files
  local d="$scratch/$1"; shift
  mkdir -p "$d"
  for f in "$@"; do mkdir -p "$d/$(dirname "$f")"; printf 'User-agent: *\nDisallow:\n' >"$d/$f"; done
  printf '%s' "$d"
}

# serve runs in this shell, not in $(...), so the EXIT trap can stop the server.
serve() {  # <mode> -> starts the test server; audit_live then runs against it
  stop_server
  : >"$scratch/port"
  python3 -I "$scratch/server.py" "$1" >"$scratch/port" &
  server_pid=$!
  for _ in $(seq 300); do [ -s "$scratch/port" ] && break; sleep 0.1; done
  [ -s "$scratch/port" ] || fail "test server for '$1' did not start"
}
audit_live() { "$BASH" "$audit" "$empty_repo" "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3; }
has() { [[ "$1" == *"$2"* ]] || fail "$3: expected '$2' in:"$'\n'"$1"; }
lacks() { [[ "$1" != *"$2"* ]] || fail "$3: unexpected '$2' in:"$'\n'"$1"; }

serve spa; out="$(audit_live)"
has "$out" "[WARN] TS-21 - live /robots.txt answers with an HTML page" "catch-all robots.txt with no source shipped"
lacks "$out" "[FAIL] TS-21" "a catch-all robots.txt of a repository that ships none is no failure"
has "$out" "[WARN] TS-01 - live /sitemap.xml answers with an HTML page" "catch-all sitemap of a repository that ships none"
lacks "$out" "[FAIL] TS-01" "a catch-all sitemap of a repository that ships none is no failure"
has "$out" "[WARN] GE-01 - live /llms.txt answers with an HTML page" "catch-all llms.txt"
has "$out" "[FAIL] TS-17 - og:image http://127.0.0.1:$(cat "$scratch/port")/public/preview.png -> 200 text/html" "og:image answered by the catch-all"
has "$out" "[SKIP] GE-03" "catch-all llms-full.txt"
ok "a catch-all that answers every file path with its index page fails robots, sitemap, and og:image, and warns on llms.txt"

serve good; out="$(audit_live)"
has "$out" "[PASS] TS-21 - live robots.txt (1 Sitemap directive(s))" "real robots.txt"
has "$out" "[PASS] TS-01 - live urlset sitemap with 2 URLs" "real sitemap; image locs are not page URLs"
has "$out" "[PASS] GE-01 - live /llms.txt (200" "real llms.txt"
has "$out" "[PASS] TS-17 - og:image resolves" "real og:image"
has "$out" "[PASS] GE-02 - rel=describedby points at llms.txt (link element)" "describedby link element"
lacks "$out" "homepage probe ended" "a 200 homepage raises no probe warning"
has "$out" "[PASS] TS-27" "real 404"
ok "real files pass and a missing page answers 404"

: >"$scratch/addresses.txt"
QA_ADDRESS_LOG="$scratch/addresses.txt" audit_live >/dev/null
log="$(cat "$scratch/addresses.txt")"
has "$log" "http://127.0.0.1:$(cat "$scratch/port")/robots.txt" "the address log lists robots.txt"
has "$log" "http://127.0.0.1:$(cat "$scratch/port")/sitemap.xml" "the address log lists the sitemap"
lacks "$(grep -vE "^https?://(www\.)?127\.0\.0\.1:$(cat "$scratch/port")/" "$scratch/addresses.txt" || true)" "http" "the address log holds only the audited host pair's addresses"
ok "QA_ADDRESS_LOG receives every address the audit requests"

serve og-offhost
: >"$scratch/addresses.txt"
out="$(QA_ADDRESS_LOG="$scratch/addresses.txt" audit_live)"
has "$out" "[SKIP] TS-17 - og:image https://cdn.example.invalid/og.png is off the local site - not fetched" "an off-host og:image of a local site"
has "$out" "[SKIP] TS-23 - a local address has no www/apex pair" "no www pair for a local address"
lacks "$(grep -vE "^http://127\.0\.0\.1:$(cat "$scratch/port")/" "$scratch/addresses.txt" || true)" "http" "a local audit requests only the local site"
ok "a local audit requests nothing off the local address: no www pair, no off-host og:image"

serve empty; out="$(audit_live)"
has "$out" "[WARN] TS-01 - live /sitemap.xml lists no <loc> entries" "empty sitemap of a repository that ships none"
has "$out" "[WARN] TS-21 - live /robots.txt -> 200 with an empty body" "empty robots.txt"
has "$out" "[WARN] GE-01 - live /llms.txt -> 404" "missing llms.txt"
has "$out" "[WARN] TS-13 - homepage probe ended at" "homepage probe that reached a 404"
ok "an empty sitemap, an empty robots.txt and a missing llms.txt warn; a homepage that 404s is reported"

serve badchild; out="$(audit_live)"
has "$out" "[PASS] TS-01 - live sitemap index with 1 children" "sitemap index"
has "$out" "[FAIL] TS-02 - index child http://127.0.0.1:$(cat "$scratch/port")/sitemap-pages.xml answers with an HTML page" "catch-all index child"
has "$out" "[WARN] TS-21 - live /robots.txt -> 404" "missing robots.txt"
lacks "$out" "[FAIL] TS-21" "Google reads a 4xx robots.txt as no crawl restrictions"
ok "a sitemap index child answered by the catch-all fails"

serve child-301; out="$(audit_live)"
has "$out" "[PASS] TS-02 - all 1 index children resolve 200" "an index child behind a 301 on the host pair"
lacks "$out" "[FAIL] TS-02" "an index child behind a 301 on the host pair"
serve llms-301; out="$(audit_live)"
has "$out" "[PASS] GE-01 - live /llms.txt (200" "llms.txt behind a 301 on the host pair"
ok "a sitemap index child and llms.txt are read through a redirect on the host pair, as robots.txt is"

serve policy; out="$(audit_live)"
has "$out" "GPTBot=explicit-block OAI-SearchBot=explicit-allow ClaudeBot=explicit-block" "stacked user-agent group and a named allow"
has "$out" "PerplexityBot=wildcard-block" "a token with no group of its own falls back to *"
has "$out" "| Content-Signal: search=yes, ai-train=no" "content signal reported"
has "$out" "[FAIL] TS-21 - the * group disallows /" "a wildcard block of / with no Googlebot group blocks Googlebot"
ok "crawler policy reads stacked groups, falls back to the wildcard group, and reports content signals"

audit_norepo() { "$BASH" "$audit" --no-repo "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3; }

serve gbot-block; out="$(audit_live)"
has "$out" "[FAIL] TS-21 - the Googlebot group disallows /" "a Googlebot group that disallows /"
serve wild-block; out="$(audit_live)"
has "$out" "[FAIL] TS-21 - the * group disallows /" "the wildcard group disallows /, no Googlebot group"
serve wild-block-gbot-allow; out="$(audit_live)"
has "$out" "[WARN] TS-21 - the * group disallows / - every crawler without a group of its own is blocked" "a Googlebot group that allows"
lacks "$out" "[FAIL] TS-21" "Googlebot's own allowing group beats the wildcard"
serve bing-block; out="$(audit_live)"
has "$out" "[WARN] TS-21 - the Bingbot group disallows /" "Bingbot blocked while Googlebot is not"
lacks "$out" "[FAIL] TS-21" "a blocked Bingbot leaves Googlebot crawling"
ok "a blocked Googlebot, a blocked wildcard, a Googlebot exception, and a blocked Bingbot each read as their own verdict"

serve none; out="$(audit_norepo)"
has "$out" "[WARN] TS-21 - live /robots.txt -> 404 - no robots.txt is deployed" "404 robots.txt without a repository"
lacks "$out" "[FAIL] TS-21" "404 robots.txt without a repository"
out="$("$BASH" "$audit" "$(fixture shipsrobots public/robots.txt)" "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3)"
has "$out" "[FAIL] TS-21 - live /robots.txt -> 404 - the repository ships public/robots.txt but the live site does not serve it" "404 robots.txt of a repository that ships one"
serve spa; out="$(audit_norepo)"
has "$out" "[WARN] TS-21 - live /robots.txt answers with an HTML page" "HTML robots.txt without a repository"
lacks "$out" "[FAIL] TS-21" "HTML robots.txt without a repository"
out="$("$BASH" "$audit" "$(fixture shipsrobots public/robots.txt)" "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3)"
has "$out" "[FAIL] TS-21 - live /robots.txt answers with an HTML page" "HTML robots.txt of a repository that ships one"
serve robots-403; out="$(audit_live)"
has "$out" "[WARN] TS-21 - live /robots.txt answered 403 to the audit client, not read" "403 robots.txt"
lacks "$out" "[FAIL] TS-21" "403 robots.txt"
serve robots-429; out="$(audit_live)"
has "$out" "[WARN] TS-21 - live /robots.txt answered 429 to the audit client, not read" "429 robots.txt"
serve robots-500; out="$(audit_live)"
has "$out" "[FAIL] TS-21 - live /robots.txt -> 500 - Google stops crawling the site" "500 robots.txt"
serve robots-503; out="$(audit_live)"
has "$out" "[WARN] TS-21 - live /robots.txt blocked to the audit client (503), not read; if Googlebot receives the same 503, Google stops crawling the site" "503 robots.txt is a bot wall"
lacks "$out" "[FAIL] TS-21" "503 robots.txt is a bot wall"
ok "robots.txt reads by status: 4xx is a warning unless the repository ships one, 401/403/429 and a walled 5xx are not read, a plain 5xx fails"

serve robots-301; out="$(audit_live)"
has "$out" "[PASS] TS-21 - live robots.txt" "robots.txt behind one 301"
lacks "$out" "[FAIL] TS-21" "robots.txt behind one 301"
serve robots-loop; out="$(audit_norepo)"
has "$out" "[WARN] TS-21 - live /robots.txt redirects more than 5 times - Google follows at least five hops and then treats robots.txt as a 404" "a redirect loop without a repository"
lacks "$out" "[FAIL] TS-21" "a redirect loop without a repository"
out="$("$BASH" "$audit" "$(fixture shipsrobots public/robots.txt)" "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3)"
has "$out" "[FAIL] TS-21 - live /robots.txt redirects more than 5 times" "a redirect loop of a repository that ships robots.txt"
serve robots-offhost-redirect; out="$(audit_norepo)"
has "$out" "[WARN] TS-21 - live /robots.txt redirects to http://localhost:9/robots.txt, off the audited host pair - not followed by this audit" "a redirect that leaves the host pair"
out="$("$BASH" "$audit" "$(fixture shipsrobots public/robots.txt)" "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3)"
has "$out" "[WARN] TS-21 - live /robots.txt redirects to http://localhost:9/robots.txt" "an off-pair redirect of a repository that ships robots.txt"
lacks "$out" "[FAIL] TS-21" "an off-pair redirect is not judged, even when the repository ships robots.txt"
serve sitemap-offhost-redirect; out="$(audit_live)"
has "$out" "[WARN] TS-01 - http://127.0.0.1:$(cat "$scratch/port")/old.xml redirects to http://localhost:9/new.xml, off the audited host pair - not followed by this audit" "a named sitemap redirecting off the pair"
lacks "$out" "[FAIL] TS-01" "a named sitemap redirecting off the pair"
serve sitemap-301; out="$(audit_live)"
has "$out" "[PASS] TS-01 - live urlset sitemap with 1 URLs" "a named sitemap behind a 301"
lacks "$out" "[FAIL] TS-01" "a named sitemap behind a 301"
serve sitemap-loop; out="$(audit_live)"
has "$out" "[FAIL] TS-01 - robots.txt names http://127.0.0.1:$(cat "$scratch/port")/loop.xml but it redirects more than 5 times" "a named sitemap in a redirect loop"
serve sitemap-relative; out="$(audit_live)"
has "$out" "[WARN] TS-01 - robots.txt names /sitemap.xml, which Google ignores: a sitemap in robots.txt \"must be a fully qualified URL, including the protocol and host\"" "a relative Sitemap: value"
has "$out" "[PASS] TS-01 - live urlset sitemap with 1 URLs: http://127.0.0.1:$(cat "$scratch/port")/sitemap.xml" "/sitemap.xml is still probed when robots.txt names only a relative sitemap"
lacks "$out" "another host" "a relative sitemap is not another host"
serve hang; out="$("$BASH" "$audit" --no-repo "http://127.0.0.1:$(cat "$scratch/port")" --timeout 1)"
has "$out" "[WARN] TS-21 - live /robots.txt not read (curl exit 28)" "a robots.txt fetch that times out"
has "$out" "[WARN] TS-01 - http://127.0.0.1:$(cat "$scratch/port")/sitemap.xml not read - could not be fetched (curl exit 28)" "a sitemap fetch that times out"
lacks "$out" "[FAIL] TS-21" "a timed-out robots.txt"
lacks "$out" "[FAIL] TS-01" "a timed-out sitemap"
ok "robots.txt and sitemaps are read through up to 5 redirects on the host pair; a loop or an off-host redirect, a relative Sitemap: value and a timeout each read by their own verdict"

serve sitemap-elsewhere; out="$(audit_live)"
has "$out" "[PASS] TS-01 - live urlset sitemap with 1 URLs: http://127.0.0.1:$(cat "$scratch/port")/maps/site.xml" "a sitemap named in robots.txt outside /sitemap.xml"
lacks "$out" "[FAIL] TS-01" "a sitemap named in robots.txt outside /sitemap.xml"
serve sitemap-named-404; out="$(audit_live)"
has "$out" "[FAIL] TS-01 - robots.txt names http://127.0.0.1:$(cat "$scratch/port")/gone.xml but it answers 404" "a named sitemap that answers 404"
serve sitemap-offhost; out="$(audit_live)"
has "$out" "[WARN] TS-01 - robots.txt names 1 sitemap(s) on another host" "a sitemap on another host"
lacks "$out" "[PASS] TS-01" "a sitemap on another host is no pass"
lacks "$out" "[FAIL] TS-01" "a sitemap on another host is never fetched, so it cannot fail"
serve none; out="$(audit_norepo)"
has "$out" "[WARN] TS-01 - live /sitemap.xml answers 404 and robots.txt names no sitemap" "no sitemap anywhere"
lacks "$out" "[FAIL] TS-01" "no sitemap anywhere"
out="$("$BASH" "$audit" "$(fixture shipssitemap public/sitemap.xml)" "http://127.0.0.1:$(cat "$scratch/port")" --timeout 3)"
has "$out" "[FAIL] TS-01 - live /sitemap.xml answers 404 - the repository ships a sitemap" "no live sitemap while the repository ships one"
serve sitemap-403; out="$(audit_live)"
has "$out" "[WARN] TS-01 - http://127.0.0.1:$(cat "$scratch/port")/sitemap.xml answered 403 to the audit client, not read" "a sitemap that answers 403"
lacks "$out" "[FAIL] TS-01" "a sitemap that answers 403"
ok "a sitemap is found where robots.txt names it; a broken named one fails, an off-host one is never fetched, and a missing one fails only when the repository ships one"

serve policy-edge; out="$(audit_live)"
has "$out" "[WARN] GE-04 - AI crawler policy: GPTBot=explicit-block" "BOM, mixed case, and a Sitemap line inside a stacked group"
has "$out" "ClaudeBot=explicit-block" "Disallow: /* is a full block"
has "$out" "PerplexityBot=explicit-allow" "an empty group allows everything"
has "$out" "CCBot=unspecified" "a token with no group and no wildcard is unspecified"
ok "crawler policy handles a byte-order mark, mixed case, Disallow: /*, interleaved lines, and empty groups"

for mode in og-protocol-relative og-relative og-entity og-no-head; do
  serve "$mode"; out="$(audit_live)"
  has "$out" "[PASS] TS-17 - og:image resolves" "og:image in mode $mode"
done
ok "og:image resolves protocol-relative, relative, entity-encoded, and HEAD-refusing forms"

serve typed-html; out="$(audit_live)"
has "$out" "[WARN] TS-21 - live /robots.txt serves file content labelled text/html" "real robots.txt with an HTML content type"
has "$out" "[PASS] TS-21 - live robots.txt" "real robots.txt with an HTML content type still parses"
lacks "$out" "catch-all route is serving it" "a real file is not reported as the catch-all"
ok "a real file with the wrong content type warns instead of reading as the catch-all"

serve authors; out="$(audit_live)"
lacks "$out" "homepage probe ended" "a redirect to /authors is not a login page"
ok "the login heuristic reads the path, not every URL containing auth"

serve redirect; out="$(audit_live)"
has "$out" "[PASS] TS-13 - homepage <title> (4 chars): Home" "head checks read the redirect target"
lacks "$out" "homepage probe ended" "a redirect to a real page raises no probe warning"
serve login; out="$(audit_live)"
has "$out" "[WARN] TS-13 - homepage probe ended at http://127.0.0.1:$(cat "$scratch/port")/login" "redirect to a login page"
ok "the homepage probe follows redirects and flags a login page"

serve link-header; out="$(audit_live)"
has "$out" "[PASS] GE-02 - rel=describedby points at llms.txt (Link header)" "describedby Link header"
serve wrong-describedby; out="$(audit_live)"
has "$out" "[WARN] GE-02 - llms.txt live but no rel=describedby" "describedby pointing elsewhere"
ok "describedby counts only when it points at llms.txt, in a link element or a Link header"

serve quirks; out="$(audit_live)"
has "$out" "[WARN] TS-21 - live /robots.txt serves file content labelled TEXT/HTML" "upper-case HTML content type on a non-HTML body"
has "$out" "[PASS] TS-01 - live urlset sitemap with 2 URLs" "prefixed sitemap with CDATA and padded locs"
has "$out" "[PASS] GE-01 - live /llms.txt (200, text/markdown)" "markdown llms.txt holding an angle-bracket line"
ok "content types match case-insensitively, prefixed sitemaps parse, and only a leading HTML document counts as HTML"
stop_server

if command -v openssl >/dev/null 2>&1; then
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$scratch/key.pem" -out "$scratch/cert.pem" -days 1 -subj "/CN=selfsigned.test" >/dev/null 2>&1
  cat >"$scratch/tls.py" <<'PY'
import http.server
import ssl
import sys

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"ok")

    def log_message(self, *args):
        pass

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket, server_side=True)
print(server.server_address[1], flush=True)
server.serve_forever()
PY
  : >"$scratch/port"
  python3 -I "$scratch/tls.py" "$scratch/cert.pem" "$scratch/key.pem" >"$scratch/port" &
  server_pid=$!
  for _ in $(seq 300); do [ -s "$scratch/port" ] && break; sleep 0.1; done
  [ -s "$scratch/port" ] || fail "the TLS test server did not start"
  out="$("$BASH" "$audit" --no-repo "https://127.0.0.1:$(cat "$scratch/port")" --timeout 3)"
  has "$out" "[FAIL] TS-23 - the TLS certificate for 127.0.0.1:$(cat "$scratch/port") is not trusted or does not match the host (curl exit 60)" "a self-signed certificate"
  lacks "$out" "network unreachable" "a rejected certificate is not an unreachable network"
  stop_server
  ok "a homepage behind a self-signed certificate fails TS-23 and names the certificate"
else
  echo "skip  certificate row: openssl is not installed"
fi

out="$("$BASH" "$audit" "$(fixture stray public/favicon.ico robots.txt sitemap.xml)")"
has "$out" "[WARN] TS-21 - robots.txt is not under public/" "robots.txt outside public/"
has "$out" "[WARN] TS-01 - sitemap XML not under public/, the directory the build ships: sitemap.xml -" "sitemap outside public/"
ok "robots.txt and sitemap.xml beside a public/ directory warn that the build does not ship them"

out="$("$BASH" "$audit" "$(fixture shipped public/robots.txt public/sitemap.xml)")"
has "$out" "[PASS] TS-21 - robots source found (public/robots.txt)" "robots.txt in public/"
has "$out" "[PASS] TS-01 - sitemap sources: 1 static file(s), 0 route file(s)" "sitemap in public/"
ok "files in public/ pass"

out="$("$BASH" "$audit" "$(fixture monorepo public/favicon.ico apps/web/public/robots.txt apps/web/public/sitemap.xml)")"
has "$out" "[PASS] TS-21 - robots source found (apps/web/public/robots.txt)" "robots.txt in a nested public/"
has "$out" "[PASS] TS-01 - sitemap sources: 1 static file(s)" "sitemap in a nested public/"
ok "files in an app's own public/ pass in a monorepo"

out="$("$BASH" "$audit" "$(fixture routed app/robots.ts app/sitemap.ts)")"
has "$out" "[PASS] TS-21 - robots route found (app/robots.ts)" "robots route"
has "$out" "[PASS] TS-01 - sitemap sources: 0 static file(s), 1 route file(s)" "sitemap route"
ok "framework routes pass"

out="$("$BASH" "$audit" "$(fixture decoys public/favicon.ico public/sitemap.xsl public/sitemap.html app/robots.test.ts app/sitemap.test.ts)")"
has "$out" "[WARN] TS-21 - no robots.txt file or robots route found" "robots decoys"
has "$out" "[WARN] TS-01 - no sitemap files or routes found" "sitemap decoys"
ok "a sitemap stylesheet, an HTML sitemap page, and test files are not robots or sitemap sources"

ln -s "$scratch/shipped" "$scratch/linked"
out="$("$BASH" "$audit" "$scratch/linked")"
has "$out" "[PASS] TS-21 - robots source found (public/robots.txt)" "repository reached through a symlink"
ok "a repository path that is a symlink is searched"

out="$("$BASH" "$audit" "$(fixture build app/robots.ts app/sitemap.ts)")"
has "$out" "[PASS] TS-21 - robots route found" "repo directory named build"
has "$out" "[PASS] TS-01 - sitemap sources: 0 static file(s), 1 route file(s)" "repo directory named build"
ok "a repository whose own directory is named like build output is still searched"

css="$scratch/segmented"; mkdir -p "$css"
printf '<style>/* segmented buttons */ .segment { display: flex }</style>\n' >"$css/index.html"
out="$("$BASH" "$audit" "$css")"
has "$out" "[WARN] AA-01 - no analytics vendor found in source" "the word segment in CSS is no analytics vendor"
lacks "$out" "AA-07" "no instrumentation verdict without a vendor"
ok "a CSS class named segment is not Segment's analytics"

own="$scratch/own-analytics"; mkdir -p "$own"
printf '<script src="/static/analytics.js"></script>\n' >"$own/index.html"
has "$("$BASH" "$audit" "$own")" "[WARN] AA-01 - no analytics vendor found in source" "a site's own file named analytics.js is no vendor"
seg="$scratch/segment-loader"; mkdir -p "$seg"
printf '<script src="https://cdn.segment.com/analytics.js/v1/KEY/analytics.min.js"></script>\n' >"$seg/index.html"
has "$("$BASH" "$audit" "$seg")" "[PASS] AA-01 - analytics vendor code present ($seg/index.html)" "Segment's own loader"
ok "a bare analytics.js is no vendor; Segment's loader on cdn.segment.com is"

bare="$scratch/bare-track"; mkdir -p "$bare"
printf "import { track } from '@vercel/analytics';\nimport posthog from 'posthog-js';\nexport const signup = () => track('signup');\n" >"$bare/events.ts"
out="$("$BASH" "$audit" "$bare")"
has "$out" "[PASS] AA-07 - 1 custom event push(es) found" "a bare track( call is a custom event"
ok "a bare track() call counts as a custom event"

utm="$scratch/utm-excluded"; mkdir -p "$utm"
git -C "$utm" init -q
printf '<a href="/?utm_source=old">old</a>\n' >"$utm/old-report.html"
printf 'old-report.html\n' >>"$utm/.git/info/exclude"
printf '<p>home</p>\n' >"$utm/index.html"
git -C "$utm" add index.html
out="$("$BASH" "$audit" "$utm")"
has "$out" "[WARN] AA-10 - no UTM parameter handling found" "utm_ only in a git-excluded file"
printf "const campaign = new URLSearchParams(location.search).get('utm_source');\n" >"$utm/campaign.js"
git -C "$utm" add campaign.js
out="$("$BASH" "$audit" "$utm")"
has "$out" "[PASS] AA-10 - UTM handling present" "utm_ in a tracked source file"
ok "UTM handling counts only in tracked source when the repository is a git checkout"

root="$(fixture rootserved robots.txt sitemap.xml)"
for arg in "$root" "$root/" "$root//"; do
  out="$("$BASH" "$audit" "$arg")"
  has "$out" "[PASS] TS-21 - robots source found (robots.txt)" "root-served robots.txt via '$arg'"
  has "$out" "[PASS] TS-01 - sitemap file(s) at the served root: sitemap.xml" "root-served sitemap via '$arg'"
  lacks "$(grep "^\[" <<<"$out")" "$root" "absolute path in a finding via '$arg'"
done
ok "with no public directory, files at the root pass, with or without a trailing slash"

# The sampled-page checks carry their own fixture server.
"$BASH" "$(dirname "${BASH_SOURCE[0]}")/test-sample.sh"
# The Search Console intent checks read local CSV fixtures only.
"$BASH" "$(dirname "${BASH_SOURCE[0]}")/test-gsc-intent.sh"
