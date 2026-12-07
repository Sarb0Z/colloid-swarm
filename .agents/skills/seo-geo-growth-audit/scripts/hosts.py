#!/usr/bin/env python3
"""hosts.py: every host found for the site's domain, and how each one presents itself to search engines.

Usage: python3 -I hosts.py --site URL --out-dir DIR --budget N --other-budget M [--local]

Finds hosts in both certificate-transparency logs, crt.sh's JSON (unexpired certificates, one row each)
and Cert Spotter's issuances API, their names united since either can miss names the other holds, plus
the common names (app, staging, api, dev, www) asked of DNS (`dig`). hosts.json records per log whether
it answered; TS-54 runs only when at least one did, else it is not-obtained. Then for each host, at most MAX_HOSTS, reads its home page (status after up to 5
redirects, X-Robots-Tag, robots meta, whether it lands on a login page) and its robots.txt. A host that
resolves to a private, loopback or reserved address is listed and not read. GET only, 15-second
timeout, 1 MB read. Every address read goes to DIR/addresses.txt; reads of the site's own host pair
stop once --budget are spent, and reads of every other host (crt.sh and the domain's other hosts)
once --other-budget are. A spent budget that leaves TS-54 unread makes it not-obtained, needing a new
task. --local (a loopback site) reads only the site's own host. Writes DIR/hosts.json with a
`coverage` list (TS-54). Exit 0 when it ran, 2 on a usage error.
"""
import argparse
import http.client
import ipaddress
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
BUDGET_SPENT = "not read: the %s-site page budget is spent"
BUDGET_NEED = "operator: a new task to read past the page budget"


def crt_query(zone):
    """crt.sh's JSON for every certificate name under the zone, unexpired and one row per certificate."""
    return "https://crt.sh/?q=%s&output=json&exclude=expired&deduplicate=Y" % quote("%." + zone)


def ip_addresses(lines):
    """The IP addresses among dig's answer lines; a CNAME line names a host and is left out."""
    found = []
    for line in lines:
        try:
            found.append(ipaddress.ip_address(line))
        except ValueError:
            continue
    return found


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
    """Every GET goes through read(), which logs the address and stops at the budget it spends: the site's own
    host pair spends `own`, every other host (crt.sh, the domain's other hosts) spends `other`."""

    def __init__(self, get, log, site_host, own, other):
        self.get, self.log, self.pair = get, log, zone_of(site_host)
        self.left = {"own": own, "other": other}
        self.refused = []

    def read(self, url):
        kind = "own" if zone_of(urlsplit(url).hostname or "") == self.pair else "other"
        if self.left[kind] <= 0:
            self.refused.append(url)
            return None, BUDGET_SPENT % kind
        self.left[kind] -= 1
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


def certspotter_query(zone):
    """Cert Spotter's issuances for the zone and its subdomains, each with its DNS names (no key needed)."""
    return "https://api.certspotter.com/v1/issuances?domain=%s&include_subdomains=true&expand=dns_names" % quote(zone)


# Each certificate source, every one asked on every run and its names united: its name, its query, and the names
# in one row of its answer.
CERT_SOURCES = (
    ("crt.sh", crt_query, lambda row: str(row.get("name_value", "")).split("\n")),
    ("Cert Spotter", certspotter_query, lambda row: [str(n) for n in row.get("dns_names") or []]),
)
# Names asked of DNS on every run beside the certificate logs' names, which can leave a host out.
COMMON_NAMES = ("app", "staging", "api", "dev", "www")


def cert_names(reader, zone, source):
    """(names, wildcards, error) for the zone from one certificate source."""
    name, query, names_of = source
    got, err = reader.read(query(zone))
    if got is None or got[0] != 200:
        return [], [], err or "%s answered %s" % (name, got[0])
    if len(got[2]) >= MAX_BYTES:
        return [], [], ("%s's answer is larger than the %d MB this probe reads, so it was cut and is not whole JSON: "
                        "the domain has more unexpired certificates than one read holds" % (name, MAX_BYTES // (1024 * 1024)))
    try:
        rows = json.loads(got[2].decode("utf-8", "replace"))
    except ValueError:
        return [], [], "%s's answer was not JSON (an error page)" % name
    names, wild = set(), set()
    for row in rows if isinstance(rows, list) else []:
        for host in names_of(row) if isinstance(row, dict) else []:
            host = host.strip().lower().rstrip(".")
            if host == zone or host.endswith("." + zone):
                (wild if host.startswith("*.") else names).add(host)
    return sorted(names), sorted(wild), None


def ct_hosts(reader, zone):
    """(names, wildcards, logs) from every certificate source, their names united: one log can hold names the
    other leaves out. logs is one {source, query, answered, error, names} per source, in order asked."""
    names, wild, logs = set(), set(), []
    for source in CERT_SOURCES:
        found, found_wild, err = cert_names(reader, zone, source)
        names.update(found)
        wild.update(found_wild)
        logs.append({"source": source[0], "query": source[1](zone), "answered": err is None, "error": err,
                     "names": len(found) + len(found_wild)})
    return sorted(names), sorted(wild), logs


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
    parser.add_argument("--budget", type=int, required=True, help="own-site pages this probe may read")
    parser.add_argument("--other-budget", type=int, required=True,
                        help="pages it may read on every other host together (crt.sh, the domain's other hosts)")
    parser.add_argument("--local", action="store_true")
    args = parser.parse_args(argv)
    parts = urlsplit(args.site)
    if parts.scheme not in ("http", "https") or not parts.hostname or not args.out_dir.is_dir():
        parser.error("--site must be an http(s) URL and --out-dir an existing folder")
    reader = Reader(get, args.out_dir / "addresses.txt", parts.hostname, args.budget, args.other_budget)
    site_host = parts.netloc.lower()
    zone = zone_of(parts.hostname)
    data = {"zone": zone, "certificateLogs": [], "dns": {}, "wildcards": [], "hosts": []}
    if args.local:
        data["hosts"].append(describe(reader, site_host, parts.scheme))
        why = "%s is a loopback address: no certificate log or DNS lists other hosts" % parts.hostname
        data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "not-applicable", "evidence": why}]
    else:
        names, wild, logs = ct_hosts(reader, zone)
        data["certificateLogs"] = logs
        data["wildcards"] = wild
        guessed = {"%s.%s" % (n, zone) for n in COMMON_NAMES}
        answered = any(log["answered"] for log in logs)
        failed = [(log["source"], log["query"], log["error"]) for log in logs if not log["answered"]]
        # Certificate names first, so a cut at MAX_HOSTS drops a guessed name before a logged one.
        logged = sorted(set(names) | {parts.hostname.lower(), zone, "www." + zone})
        candidates = logged + sorted(guessed - set(logged))
        for host in candidates[:MAX_HOSTS]:
            cmd, addrs = resolve(host) if shutil.which("dig") else ("dig (not on PATH)", None)
            data["dns"][host] = {"command": cmd, "a": addrs}
            ips = ip_addresses(addrs or [])
            if any(not ip.is_global for ip in ips):
                data["dns"][host]["skipped"] = "resolves to a private, loopback or reserved address, which is not read"
            elif ips:
                data["hosts"].append(describe(reader, host, "https"))
        data["skipped"] = candidates[MAX_HOSTS:]
        tried = ["`curl '%s'` → %s" % (q, e) for _s, q, e in failed]
        read_any = any(h["home"].get("status") for h in data["hosts"])
        unread = any(e.startswith("not read:") for _s, _q, e in failed)
        if reader.refused and (not read_any or unread):
            tried = tried or ["`python3 -I hosts.py --site %s` → %s" % (args.site, BUDGET_SPENT % "own")]
            tried[-1] += " (own-site budget given %d, other-site %d)" % (args.budget, args.other_budget)
            data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "not-obtained", "tried": tried,
                                 "needs": BUDGET_NEED}]
        elif not answered:
            # The common names DNS answered for are listed, but a domain's other hosts are not known without a
            # certificate log, so TS-54 never ran.
            tried.append("`dig +short A <name>.%s` → for %s, %d answered" % (
                zone, ", ".join(COMMON_NAMES), sum(1 for h in guessed if (data["dns"].get(h) or {}).get("a"))))
            data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "not-obtained", "tried": tried,
                                 "needs": "vantage: crt.sh or Cert Spotter answering from this machine (rerun later)"}]
        else:
            said = "; ".join("%s %s" % (log["source"], "answered, %d name(s)" % log["names"] if log["answered"]
                                         else "failed: %s" % log["error"]) for log in logs)
            data["coverage"] = [{"check": "TS-54", "source": "probe:hosts", "state": "ran",
                                 "evidence": "hosts.json#/hosts (%d host(s) read; %s)" % (len(data["hosts"]), said)}]
    data["budgetLeft"] = reader.left
    (args.out_dir / "hosts.json").write_text(json.dumps(data, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], fetch, dig_a))
