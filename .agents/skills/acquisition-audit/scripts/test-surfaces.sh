#!/usr/bin/env bash
# Firing tests for surfaces.py. Fixture pages are served by a local http.server that logs each
# request; no outside network. PYTHON selects the interpreter under test (run with -I).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
server_pid=""
stop_server() { [ -z "$server_pid" ] || { kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; server_pid=""; }; }
trap 'stop_server; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

site="$scratch/site"
mkdir -p "$site/a" "$site/b" "$site/c" "$site/d" "$site/p"

cat >"$scratch/server.py" <<'PY'
import http.server
import mimetypes
import os
import sys

ROOT, LOG, PORT_FILE = sys.argv[1], sys.argv[2], sys.argv[3]


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def record(self):
        with open(LOG, "a") as handle:
            handle.write("%s %s\n" % (self.command, self.path))

    def do_GET(self):
        self.record()
        path = self.path.split("?")[0]
        if path.startswith("/blocked"):
            self.send_response(403)
            self.end_headers()
            self.wfile.write(b"<html><title>Access denied</title></html>")
            return
        if path.startswith("/short"):
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            self.wfile.write(b"400\r\n<html><title>Cut</title>")
            self.wfile.flush()
            self.close_connection = True
            return
        if path.endswith("/"):
            path += "index.html"
        full = os.path.join(ROOT, path.lstrip("/"))
        if not os.path.isfile(full):
            self.send_response(404)
            self.end_headers()
            return
        with open(full, "rb") as handle:
            body = handle.read()
        self.send_response(200)
        self.send_header("Content-Type", mimetypes.guess_type(full)[0] or "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        self.record()
        self.send_response(405)
        self.end_headers()


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(PORT_FILE, "w") as handle:
    handle.write(str(server.server_address[1]))
server.serve_forever()
PY

STORE='https://apps.apple.com/us/app/x/id123'
cat >"$site/a/index.html" <<HTML
<!doctype html><html><head><title>Acme</title>
<script type="application/ld+json">{"@context":"https://schema.org","@type":"Organization","name":"Acme","sameAs":["https://x.com/acme"]}</script>
</head><body><h1>Acme</h1>
<footer><a href="$STORE">App</a> <a href="https://www.linkedin.com/company/acme">LinkedIn</a></footer>
</body></html>
HTML
sed "s#$STORE#$STORE?pt=1\&ct=site#" "$site/a/index.html" >"$site/b/index.html"
cat >"$site/c/index.html" <<HTML
<!doctype html><html><head><title>Banner</title><meta name="apple-itunes-app" content="app-id=999"></head>
<body><a href="$STORE?pt=1&ct=s">App</a></body></html>
HTML
cat >"$site/d/index.html" <<'HTML'
<!doctype html><html><head><title>Manifest</title><link rel="manifest" href="/d/manifest.json"></head>
<body><a href="https://play.google.com/store/apps/details?id=com.acme&amp;referrer=utm_source%3Dsite">Play</a></body></html>
HTML
cat >"$site/d/manifest.json" <<'JSON'
{"name":"Acme","related_applications":[{"platform":"play","id":"com.acme"}],"prefer_related_applications":false}
JSON
mkdir -p "$site/e" "$site/f" "$site/g"
for page in index 2; do
  cat >"$site/e/$page.html" <<'HTML'
<!doctype html><html><head><title>Twice</title>
<script type="application/ld+json">{"@context":"https://schema.org","@type":"Organization","name":"Acme","sameAs":["https://x.com/acme"]}</script>
</head><body>no profile links</body></html>
HTML
done
cat >"$site/f/index.html" <<'HTML'
<!doctype html><html><head><title>App only</title>
<script type="application/ld+json">{"@context":"https://schema.org","@type":"SoftwareApplication","name":"Acme App","sameAs":["https://x.com/acmeapp"]}</script>
</head><body><footer><a href="https://x.com/acme">X</a></footer></body></html>
HTML
cat >"$site/g/index.html" <<'HTML'
<!doctype html><html><head><title>Nested</title>
<script type="application/ld+json">{"@context":"https://schema.org","@type":"WebSite","name":"Acme","publisher":{"@type":"Organization","name":"Acme","sameAs":["https://www.linkedin.com/company/acme"]}}</script>
</head><body><footer><a href="https://www.linkedin.com/company/acme">LinkedIn</a></footer></body></html>
HTML
mkdir -p "$site/h"
cat >"$site/h/index.html" <<'HTML'
<!doctype html><html><head><title>Product</title>
<script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"Product","name":"Widget","brand":{"@type":"Organization","name":"BrandCo","sameAs":["https://x.com/brandco"]},"review":{"@type":"Review","author":{"@type":"Organization","name":"Reviewer","sameAs":["https://x.com/reviewer"]}}}]}</script>
</head><body><footer><a href="https://x.com/acme">X</a></footer></body></html>
HTML
echo '<html><head><title>Plain</title></head><body>home</body></html>' >"$site/p/index.html"
for n in 1 2 3 4 5 6 7 8 9 10 11 12; do
  echo "<html><head><title>P$n</title></head><body>page $n<form><input type=\"email\"></form></body></html>" >"$site/p/$n.html"
done

log="$scratch/requests.log"
: >"$log"
"$py" -I "$scratch/server.py" "$site" "$log" "$scratch/port" &
server_pid=$!
for _ in $(seq 50); do [ -s "$scratch/port" ] && break; sleep 0.1; done
[ -s "$scratch/port" ] || fail "fixture server did not start"
base="http://127.0.0.1:$(cat "$scratch/port")"

out="$scratch/out.txt"
code=0
run() { code=0; "$py" -I "$here/surfaces.py" "$@" >"$out" 2>"$scratch/err.txt" || code=$?; }
has() { grep -qF -- "$1" "$out" || { cat "$out" >&2; fail "missing: $1"; }; }
count() { [ "$(grep -cF -- "$1" "$out")" = "$2" ] || { cat "$out" >&2; fail "expected $2 of: $1"; }; }
line_has() { grep -F -- "$1" "$out" | grep -qF -- "$2" || { cat "$out" >&2; fail "no '$1' line containing: $2"; }; }

# 1. Store link without pt/ct, profile missing from sameAs, sameAs entry nobody links
run "$base/a/"
[ "$code" = 0 ] || fail "row 1 exit $code"
count "[WARN] XL-02" 1
line_has "[WARN] XL-02" "id123"
count "[WARN] XL-06" 2
line_has "[WARN] XL-06" "linkedin.com/company/acme"
line_has "[WARN] XL-06" "x.com/acme"
line_has "[DATA] XL-01" "id123"
line_has "[DATA] XL-05" "linkedin.com/company/acme"
has "SUMMARY PASS=0 WARN=3"
ok "1 store link, sameAs and profile disagreement"

# 2. Campaign parameters present
run "$base/b/"
has "[PASS] XL-02"
ok "2 store link with pt and ct"

# 3. Banner id differs from the store link
run "$base/c/"
line_has "[WARN] XL-03" "999"
ok "3 banner app-id mismatch"

# 4. Manifest related application matches the Play link
run "$base/d/"
has "[DATA] XL-04"
has "[PASS] XL-02"
grep -q "WARN XL-04\|\[WARN\] XL-04" "$out" && fail "unexpected XL-04 WARN"
ok "4 manifest agrees with the Play link"

# 5. Off-host --url is skipped and never requested; twelve --url values are a usage error
: >"$log"
run "$base/p/" --url "http://localhost:$(cat "$scratch/port")/p/1.html"
[ "$code" = 0 ] || fail "row 5 exit $code"
line_has "[SKIP]" "localhost"
[ "$(grep -c '/p/1.html' "$log")" = 0 ] || fail "off-host page was requested"
args=()
for n in 1 2 3 4 5 6 7 8 9 10 11 12; do args+=(--url "$base/p/$n.html"); done
: >"$log"
run "$base/p/" "${args[@]}"
[ "$code" = 2 ] || fail "twelve --url: expected exit 2, got $code"
[ ! -s "$log" ] || fail "usage error still made requests"
ok "5 off-host skip and the --url limit"

# 6. Ten --url pages: eleven page requests, GET only
: >"$log"
run "$base/p/" "${args[@]:0:20}"
[ "$code" = 0 ] || fail "row 6 exit $code"
[ "$(grep -c '^GET ' "$log")" = 11 ] || { cat "$log" >&2; fail "expected 11 GET requests"; }
[ "$(grep -vc '^GET ' "$log" || true)" = 0 ] || fail "non-GET request logged"
count "[DATA] XL-08" 11
ok "6 request budget"

# 7. A blocked homepage is a SKIP, never a WARN
run "$base/blocked/"
[ "$code" = 0 ] || fail "row 7 exit $code"
has "[SKIP]"
grep -qF "[WARN]" "$out" && fail "WARN on a bot wall"
ok "7 bot wall"

# 8. One unlinked sameAs URL declared on two pages is one WARN
run "$base/e/" --url "$base/e/2.html"
[ "$code" = 0 ] || fail "row 8 exit $code"
count "[WARN] XL-06" 1
ok "8 a sameAs URL repeated across pages is reported once"

# 9. A SoftwareApplication is not the organization
run "$base/f/"
has "[SKIP] XL-06 - no Organization JSON-LD node found"
grep -qF "acmeapp" "$out" && { cat "$out" >&2; fail "the app's sameAs was read as the organization's"; }
ok "9 a SoftwareApplication node is not taken for the organization"

# 10. An Organization nested under another node is found
run "$base/g/"
has "[PASS] XL-06 - header/footer profiles and sameAs agree (1)"
ok "10 an Organization nested as a WebSite's publisher is read"

# 10b. A product's brand or a review's author is another organization, not the site's
run "$base/h/"
has "[SKIP] XL-06 - no Organization JSON-LD node found"
grep -qE "brandco|reviewer" "$out" && { cat "$out" >&2; fail "a brand's or a reviewer's sameAs was read as the site's"; }
ok "10b an Organization nested as a product's brand or a review's author is not the site's"

# 11. A connection cut mid-body is a SKIP, not a crash
run "$base/short/"
[ "$code" = 0 ] || { cat "$scratch/err.txt" >&2; fail "row 11 exit $code"; }
line_has "[SKIP] FETCH" "/short/"
ok "11 a body cut short is a SKIP"

# 12. Interpreter under test is the one named; python3.8 runs the same rows when installed
if command -v python3.8 >/dev/null 2>&1 && [ "$py" != python3.8 ]; then
  PYTHON=python3.8 bash "${BASH_SOURCE[0]}" >/dev/null || fail "python3.8 run failed"
  ok "12 python3.8"
fi
printf 'all surfaces rows pass\n'
