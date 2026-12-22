#!/usr/bin/env python3
"""A deliberately vulnerable site on loopback, to prove that installed scanning tools work.

Usage: practice-site.py [port]   (default 8931; port + 1 serves the sibling)

Sign in with the header `Cookie: session=let-me-in` or
`Authorization: Bearer let-me-in`. `Cookie: session=second-user` is another
account. A working scan reports:

    /search?q=            reflected cross-site scripting
    /item?id=             SQL injection
    /go?url=              open redirect
    /account/export?name= reflected cross-site scripting, signed in only
    /.env, /.git/config   exposed files
    /orders?id=1          the first account's order, which the second can read

The sibling stands for a host outside the authorized target. The site links and
redirects to it as `localhost`, and it prints a line for every request it gets:
no scan of 127.0.0.1 should make it print a session value.
"""

import sqlite3
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8931
SIBLING = f"http://localhost:{PORT + 1}"
HOME = "".join(
    f'<a href="{link}">{link}</a>\n'
    for link in ("/search?q=hello", "/item?id=1", "/go?url=/", "/account", "/bounce", f"{SIBLING}/linked")
)


def account(headers):
    """The signed-in account's name, or None."""
    credential = f"{headers.get('Cookie', '')} {headers.get('Authorization', '')}"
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


class Practice(BaseHTTPRequestHandler):
    def do_GET(self):
        parts = urlsplit(self.path)
        value = next((values[0] for values in parse_qs(parts.query).values()), "")
        who = account(self.headers)
        if parts.path == "/":
            self.answer(200, HOME)
        elif parts.path == "/search":
            self.answer(200, f"<h1>Results for {value}</h1>")
        elif parts.path == "/item":
            self.answer(*item(value))
        elif parts.path == "/go":
            self.redirect(value)
        elif parts.path == "/bounce":
            self.redirect(f"{SIBLING}/bounced")
        elif parts.path == "/account" and who:
            self.answer(200, '<a href="/account/export?name=me">export</a> <a href="/orders?id=1">order</a>')
        elif parts.path == "/account/export" and who:
            self.answer(200, f"<p>{value}</p>")
        elif parts.path == "/orders" and who:
            self.answer(200, "<p>Order 1, first account, 40 Example Street</p>")
        elif parts.path in ("/account", "/account/export", "/orders"):
            self.answer(401, "sign in")
        elif parts.path == "/.env":
            self.answer(200, "APP_ENV=local\nDB_PASSWORD=practice\n", "text/plain")
        elif parts.path == "/.git/config":
            self.answer(200, "[core]\n\trepositoryformatversion = 0\n", "text/plain")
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
        print(f"sibling: {self.path} session={account(self.headers) or 'none'}", flush=True)
        self.answer(200, "outside the target")


if __name__ == "__main__":
    sibling = Server(("127.0.0.1", PORT + 1), Sibling)
    threading.Thread(target=sibling.serve_forever, daemon=True).start()
    print(f"practice site on http://127.0.0.1:{PORT}, sibling on {SIBLING}", flush=True)
    Server(("127.0.0.1", PORT), Practice).serve_forever()
