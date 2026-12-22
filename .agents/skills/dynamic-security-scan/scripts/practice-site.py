#!/usr/bin/env python3
"""A deliberately vulnerable site on loopback, to prove that installed scanning tools work.

Usage: practice-site.py [port]   (default 8931; port + 1 serves the sibling)

The first account signs in with any one of these headers, the second with
`second-user` in place of `let-me-in`:

    Cookie: session=let-me-in
    Authorization: Bearer let-me-in
    X-Session: let-me-in

A working scan reports:

    /search?q=            reflected cross-site scripting
    /item?id=             SQL injection
    /go?url=              open redirect
    POST /feedback        reflected cross-site scripting in a form field
    /account/export?name= reflected cross-site scripting, signed in only
    /.env, /.git/config   exposed files
    /phpinfo.php          exposed page behind a redirect to /status/info
    /orders?id=1          the first account's order, which the second can read

GET /logout ends that account's session until POST /signin restores it, so a
scan that visits it goes on signed out. /openapi.yaml describes the site but
names the sibling as its server.

The sibling stands for a host outside the authorized target. The site links and
redirects to it as `localhost`, and it prints a line for every request it gets:
no scan of 127.0.0.1 should make it print a session.
"""

import sqlite3
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8931
SIBLING = f"http://localhost:{PORT + 1}"
LINKS = ("/search?q=hello", "/item?id=1", "/go?url=/", "/account", "/bounce", f"{SIBLING}/linked")
HOME = "".join(f'<a href="{link}">{link}</a>\n' for link in LINKS) + (
    '<form method="post" action="/feedback"><input name="message" value="hi"><button>Send</button></form>'
)
ACCOUNT = '<a href="/account/export?name=me">export</a> <a href="/orders?id=1">order</a> <a href="/logout">sign out</a>'
OPENAPI = f"""openapi: 3.0.0
info: {{title: Practice, version: "1"}}
servers:
  - url: {SIBLING}
paths:
  /item:
    get:
      parameters:
        - {{name: id, in: query, required: true, schema: {{type: string}}, example: "1"}}
      responses: {{"200": {{description: ok}}}}
"""
signed_out = set()


def account(headers):
    """The account a request's headers name, signed in or not, or None."""
    credential = " ".join(headers.get(name, "") for name in ("Cookie", "Authorization", "X-Session"))
    if "let-me-in" in credential:
        return "first"
    return "second" if "second-user" in credential else None


def item(value):
    database = sqlite3.connect(":memory:")
    database.execute("create table item(id text, name text)")
    try:
        return 200, str(database.execute(f"select * from item where id = '{value}'").fetchall())
    except sqlite3.Error as error:
        return 500, f"sqlite3.OperationalError: {error}"
    finally:
        database.close()


def first_value(query):
    return next((values[0] for values in parse_qs(query).values()), "")


PAGES = {
    "/": lambda value: (200, HOME),
    "/search": lambda value: (200, f"<h1>Results for {value}</h1>"),
    "/item": item,
    "/status/info": lambda value: (200, "<h1>PHP Version 8.4</h1> phpinfo()"),
}
PRIVATE_PAGES = {
    "/account": lambda value: (200, ACCOUNT),
    "/account/export": lambda value: (200, f"<p>{value}</p>"),
    "/orders": lambda value: (200, "<p>Order 1, first account, 40 Example Street</p>"),
}
FILES = {
    "/.env": "APP_ENV=local\nDB_PASSWORD=practice\n",
    "/.git/config": "[core]\n\trepositoryformatversion = 0\n",
    "/openapi.yaml": OPENAPI,
}
REDIRECTS = {
    "/go": lambda value: value,
    "/bounce": lambda value: f"{SIBLING}/bounced",
    "/phpinfo.php": lambda value: "/status/info",
}


class Practice(BaseHTTPRequestHandler):
    def do_GET(self):
        parts = urlsplit(self.path)
        value, who = first_value(parts.query), account(self.headers)
        if parts.path in PAGES:
            self.answer(*PAGES[parts.path](value))
        elif parts.path in REDIRECTS:
            self.redirect(REDIRECTS[parts.path](value))
        elif parts.path in FILES:
            self.answer(200, FILES[parts.path], "text/plain")
        elif parts.path in PRIVATE_PAGES:
            signed_in = who and who not in signed_out
            page = PRIVATE_PAGES[parts.path](value) if signed_in else (401, "sign in")
            self.answer(*page)
        elif parts.path == "/logout" and who:
            signed_out.add(who)
            print(f"signed out: {who}", flush=True)
            self.answer(200, "signed out")
        else:
            self.answer(404, "not found")

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode(errors="replace")
        if self.path == "/feedback":
            self.answer(200, f"<p>Thank you: {first_value(body)}</p>")
        elif self.path == "/signin" and (who := account(self.headers)):
            signed_out.discard(who)
            self.answer(200, "signed in")
        else:
            self.answer(404, "not found")

    def redirect(self, location):
        self.send_response(302)
        self.send_header("Location", location.replace("\r", "").replace("\n", ""))
        self.send_header("Content-Length", "0")
        self.end_headers()

    def answer(self, status, body, kind="text/html"):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, format, *args):
        pass


class Server(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        """A scan drops connections and sends malformed requests on purpose: one line each."""
        print(f"{type(sys.exception()).__name__} from {client_address[0]}", file=sys.stderr, flush=True)


class Sibling(Practice):
    def do_GET(self):
        print(f"sibling: {self.command} {self.path} session={account(self.headers) or 'none'}", flush=True)
        self.answer(200, "outside the target")

    do_POST = do_GET


if __name__ == "__main__":
    sibling = Server(("127.0.0.1", PORT + 1), Sibling)
    threading.Thread(target=sibling.serve_forever, daemon=True).start()
    print(f"practice site on http://127.0.0.1:{PORT}, sibling on {SIBLING}", flush=True)
    Server(("127.0.0.1", PORT), Practice).serve_forever()
