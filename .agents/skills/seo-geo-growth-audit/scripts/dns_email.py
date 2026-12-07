#!/usr/bin/env python3
"""dns_email.py: the domain's mail authentication and DNS records, each with the command that read it.

Usage: python3 -I dns_email.py --site URL --out-dir DIR [--budget N] [--local]

Reads SPF, the TXT verification tokens, DMARC, DKIM at common selectors, MX, CAA and DNSSEC (a DS
record at the parent) with `dig`, and writes DIR/dns-email.json with a `coverage` list (LC-44 mail
authentication, GE-16 search-engine verification). DNS answers are not page reads, so nothing goes
to addresses.txt. --local (a loopback site) reads nothing: the checks do not apply. --budget is
accepted for collect.py's common arguments and unused. Exit 0 when it ran, 2 on a usage error.
"""
import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

DKIM_SELECTORS = ("google", "selector1", "selector2", "default", "k1", "k2", "s1", "s2", "mail", "dkim",
                  "smtp", "mandrill", "mxvault", "resend", "sendgrid", "pm", "postmark", "amazonses")
VERIFY_PREFIXES = ("google-site-verification=", "msvalidate.01=", "ms=", "yandex-verification=")
TIMEOUT = 15


def dig(args):
    """Real effect: one dig query. Returns (command text, answer lines or None, error)."""
    cmd = ["dig", "+short", "+time=5", "+tries=2"] + args
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=TIMEOUT)
    except (OSError, subprocess.TimeoutExpired) as err:
        return " ".join(cmd), None, str(err)
    if done.returncode != 0:
        return " ".join(cmd), None, (done.stderr or done.stdout).strip()[-200:]
    lines = [ln.strip().strip('"').replace('" "', "") for ln in done.stdout.splitlines() if ln.strip()]
    return " ".join(cmd), [ln for ln in lines if not ln.startswith(";;")], ""


def zone_of(host):
    host = host.lower().rstrip(".")
    return host[4:] if host.startswith("www.") else host


def read_records(zone, query):
    records, commands = {}, []

    def ask(name, args):
        cmd, answer, err = query(args)
        commands.append({"record": name, "command": cmd, "answer": answer, "error": err or None})
        return answer

    txt = ask("txt", ["TXT", zone]) or []
    records["spf"] = [t for t in txt if t.lower().startswith("v=spf1")]
    records["verification"] = [t for t in txt if t.lower().startswith(VERIFY_PREFIXES)]
    records["dmarc"] = [t for t in ask("dmarc", ["TXT", "_dmarc." + zone]) or [] if t.lower().startswith("v=dmarc1")]
    records["dkim"] = {}
    for selector in DKIM_SELECTORS:
        found = [t for t in ask("dkim:" + selector, ["TXT", "%s._domainkey.%s" % (selector, zone)]) or []
                 if "p=" in t or t.lower().startswith("v=dkim1")]
        if found:
            records["dkim"][selector] = found
    records["mx"] = ask("mx", ["MX", zone]) or []
    records["caa"] = ask("caa", ["CAA", zone]) or []
    records["dnssec"] = bool(ask("ds", ["DS", zone]))
    return records, commands


def coverage(zone, records, commands):
    failed = [c for c in commands if c["answer"] is None]
    if commands and len(failed) == len(commands):
        tried = ["`%s` — %s" % (failed[0]["command"], failed[0]["error"] or "no answer")]
        need = "vantage: a DNS resolver this machine can reach"
        return [{"check": c, "source": "probe:dns-email", "state": "not-obtained", "tried": tried, "needs": need}
                for c in ("LC-44", "GE-16")]
    return [{"check": "LC-44", "source": "probe:dns-email", "state": "ran",
             "evidence": "dns-email.json#/records (SPF, DMARC, DKIM, MX for %s)" % zone},
            {"check": "GE-16", "source": "probe:dns-email", "state": "ran",
             "evidence": "dns-email.json#/records/verification"}]


def main(argv, query):
    parser = argparse.ArgumentParser(prog="dns_email.py")
    parser.add_argument("--site", required=True)
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--budget", type=int, default=0)
    parser.add_argument("--local", action="store_true")
    args = parser.parse_args(argv)
    host = urlsplit(args.site).hostname
    if not host or not args.out_dir.is_dir():
        parser.error("--site must be an http(s) URL and --out-dir an existing folder")
    zone = zone_of(host)
    if args.local:
        why = "%s is a loopback address, which has no public DNS or mail records" % host
        data = {"zone": zone, "records": None, "commands": [],
                "coverage": [{"check": c, "source": "probe:dns-email", "state": "not-applicable", "evidence": why}
                             for c in ("LC-44", "GE-16")]}
    elif not shutil.which("dig"):
        tried = ["`dig` — not on PATH"]
        data = {"zone": zone, "records": None, "commands": [],
                "coverage": [{"check": c, "source": "probe:dns-email", "state": "not-obtained", "tried": tried,
                              "needs": "operator: dig on PATH (brew install bind)"} for c in ("LC-44", "GE-16")]}
    else:
        records, commands = read_records(zone, query)
        data = {"zone": zone, "records": records, "commands": commands, "coverage": coverage(zone, records, commands)}
    (args.out_dir / "dns-email.json").write_text(json.dumps(data, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], dig))
