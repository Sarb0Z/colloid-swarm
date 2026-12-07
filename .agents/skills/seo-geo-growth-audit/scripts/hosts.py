#!/usr/bin/env python3
"""hosts.py: every host found for the site's domain, and how each one presents itself to search engines.

Usage: python3 -I hosts.py --site URL --out-dir DIR --budget N [--local]

Finds hosts in the certificate-transparency log (crt.sh's JSON) and DNS (`dig`), then for each host,
at most MAX_HOSTS, reads its home page (status after up to 5 redirects, X-Robots-Tag, robots meta,
whether it lands on a login page) and its robots.txt. GET only, 15-second timeout, 1 MB read. Every
address read goes to DIR/addresses.txt; hosts stop once --budget addresses are spent. --local (a
loopback site) reads only the site's own host. Writes DIR/hosts.json with a `coverage` list (TS-54).
Exit 0 when it ran, 2 on a usage error.
"""
import argparse
import http.client
import json
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import quote, urljoin, urlsplit

USER_AGENT = "site-audit/1.0 (+hosts.py)"
TIMEOUT = 15
MAX_BYTES = 1024 * 1024
MAX_HOSTS = 40
MAX_HOPS = 5
LOGIN_PATH = re.compile(r"/(log-?in|sign-?in|auth|sso|account/login)(/|$|\?)", re.I)
PASSWORD_INPUT = re.compile(r"<input[^>]+type=[\"']?password", re.I)
ROBOTS_META = re.compile(r"<meta[^>]+name=[\"']?(robots|googlebot)[\"']?[^>]*>", re.I)
CONTENT = re.compile(r"content=[\"']([^\"']*)", re.I)


def fetch(url):
    """Real effect: one GET without following redirects. Returns (status, headers, body) or raises."""
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None

    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        response = urllib.request.build_opener(NoRedirect).open(request, timeout=TIMEOUT)
    except urllib.error.HTTPError as err:
        response = err
    try:
        headers = {k.lower(): v for k, v in response.headers.items()}
        return response.status if hasattr(response, "status") else response.code, headers, response.read(MAX_BYTES)
    finally:
        response.close()


def dig_a(host):
    """Real effect: `dig +short A host`. Returns (command, addresses or None)."""
    cmd = ["dig", "+short", "+time=5", "+tries=2", "A", host]
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=TIMEOUT)
    except (OSError, subprocess.TimeoutExpired):
        return " ".join(cmd), None
    return " ".join(cmd), [ln.strip() for ln in done.stdout.splitlines() if ln.strip()] if done.returncode == 0 else None


class Reader:
    """Every GET goes through read(), which logs the address and stops at the budget."""

    def __init__(self, get, log, budget):
        self.get, self.log, self.left = get, log, budget

    def read(self, url):
        if self.left <= 0:
            return None, "the page budget is spent"
        self.left -= 1
        with self.log.open("a") as handle:
            handle.write(url + "\n")
        try:
            return self.get(url), None
        except (OSError, ValueError, http.client.HTTPException) as err:
            return None, str(err)[:200]

    def follow(self, url):
        """(final url, (status, headers, body) or None, error) after at most MAX_HOPS redirects."""
        for _ in range(MAX_HOPS + 1):
            got, err = self.read(url)
            if got is None:
                return url, None, err
            status, headers, _body = got
            if status in (301, 302, 303, 307, 308) and headers.get("location"):
                url = urljoin(url, headers["location"])
                if urlsplit(url).scheme not in ("http", "https"):
                    return url, None, "redirects to a non-web address"
                continue
            return url, got, None
        return url, None, "more than %d redirects" % MAX_HOPS


def zone_of(host):
    host = host.lower().rstrip(".")
    return host[4:] if host.startswith("www.") else host


def ct_hosts(reader, zone):
    """Host names the certificate log holds for the zone; (names, wildcards, error)."""
    got, err = reader.read("https://crt.sh/?q=%s&output=json" % quote("%." + zone))
    if got is None or got[0] != 200:
        return [], [], err or "crt.sh answered %s" % got[0]
    try:
        rows = json.loads(got[2].decode("utf-8", "replace"))
    except ValueError:
        return [], [], "crt.sh's answer was not JSON (cut at %d bytes or an error page)" % MAX_BYTES
    names, wild = set(), set()
    for row in rows if isinstance(rows, list) else []:
        for name in str(row.get("name_value", "")).lower().split("\n"):
            name = name.strip().rstrip(".")
            if name == zone or name.endswith("." + zone):
                (wild if name.startswith("*.") else names).add(name)
    return sorted(names), sorted(wild), None


def describe(reader, host, scheme):
    final, got, err = reader.follow("%s://%s/" % (scheme, host))
    entry = {"host": host, "home": {"url": final, "error": err}}
    if got:
        status, headers, body = got
        text = body.decode("utf-8", "replace")
        metas = [m.group(0) for m in ROBOTS_META.finditer(text)]
        entry["home"].update({
            "status": status, "xRobotsTag": headers.get("x-robots-tag"),
            "robotsMeta": [CONTENT.search(m).group(1) for m in metas if CONTENT.search(m)],
            "login": bool(LOGIN_PATH.search(urlsplit(final).path + "?") or PASSWORD_INPUT.search(text)),
        })
    _final, robots, rerr = reader.follow("%s://%s/robots.txt" % (scheme, host))
    entry["robots"] = {"error": rerr}
    if robots:
        text = robots[2].decode("utf-8", "replace")
        entry["robots"].update({"status": robots[0],
                                "disallowAll": bool(re.search(r"(?im)^\s*disallow:\s*/\s*$", text))})
    return entry


def main(argv, get, resolve):
    parser = argparse.ArgumentParser(prog="hosts.py")
    parser.add_argument("--site", required=True)
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--budget", type=int, required=True)
    parser.add_argument("--local", action="store_true")
    args = parser.parse_args(argv)
    parts = urlsplit(args.site)
    if parts.scheme not in ("http", "https") or not parts.hostname or not args.out_dir.is_dir():
        parser.error("--site must be an http(s) URL and --out-dir an existing folder")
    reader = Reader(get, args.out_dir / "addresses.txt", args.budget)
    site_host = parts.netloc.lower()
    zone = zone_of(parts.hostname)
    data = {"zone": zone, "certificateLog": None, "dns": {}, "wildcards": [], "hosts": []}
    if args.local:
        data["hosts"].append(describe(reader, site_host, parts.scheme))
        why = "%s is a loopback address: no certificate log or DNS lists other hosts" % parts.hostname
        data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "not-applicable", "evidence": why}]
    else:
        names, wild, ct_error = ct_hosts(reader, zone)
        data["certificateLog"] = {"query": "https://crt.sh/?q=%25." + zone + "&output=json", "error": ct_error}
        data["wildcards"] = wild
        candidates = sorted(set(names) | {parts.hostname.lower(), zone, "www." + zone})
        for host in candidates[:MAX_HOSTS]:
            cmd, addrs = resolve(host) if shutil.which("dig") else ("dig (not on PATH)", None)
            data["dns"][host] = {"command": cmd, "a": addrs}
            if addrs:
                data["hosts"].append(describe(reader, host, "https"))
        data["skipped"] = candidates[MAX_HOSTS:]
        tried = []
        if ct_error:
            tried.append("`curl 'https://crt.sh/?q=%%25.%s&output=json'` — %s" % (zone, ct_error))
        if ct_error and len(data["hosts"]) <= 2:
            data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "not-obtained", "tried": tried,
                                 "needs": "vantage: crt.sh answering from this machine (rerun later)"}]
        else:
            data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "ran",
                                 "evidence": "hosts.json#/hosts (%d host(s) read)" % len(data["hosts"])}]
    data["budgetLeft"] = reader.left
    (args.out_dir / "hosts.json").write_text(json.dumps(data, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], fetch, dig_a))
