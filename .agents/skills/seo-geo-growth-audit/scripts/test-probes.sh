#!/usr/bin/env bash
# Rows for the Python probes collect.py runs: hosts.py against a local server, and the parts of hosts.py
# and dns_email.py that read the certificate log and DNS, fed recorded answers in-process. No outside
# network. PYTHON selects the interpreter under test.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
server_pid=""
stop_server() { [ -z "$server_pid" ] || { kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; server_pid=""; }; }
trap 'stop_server; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

mkdir -p "$scratch/site/login" "$scratch/run"
printf '<html><head><meta name="robots" content="noindex, nofollow"></head><body>home</body></html>' >"$scratch/site/index.html"
printf 'User-agent: *\nDisallow: /\n' >"$scratch/site/robots.txt"
"$py" -u -I -m http.server 0 --bind 127.0.0.1 --directory "$scratch/site" >"$scratch/server.log" 2>&1 &
server_pid=$!
port=""
for _ in $(seq 50); do port="$(grep -oE 'port [0-9]+' "$scratch/server.log" | grep -oE '[0-9]+' || true)"; [ -n "$port" ] && break; sleep 0.1; done
[ -n "$port" ] || fail "local server did not start"

"$py" -I "$here/hosts.py" --site "http://127.0.0.1:$port/" --out-dir "$scratch/run" --budget 10 --other-budget 200 --local
"$py" -I - "$scratch/run/hosts.json" "$scratch/run/addresses.txt" "$port" <<'PY' || fail "hosts.py --local rows"
import json, sys
data = json.load(open(sys.argv[1]))
reads = open(sys.argv[2]).read().split()
host = data["hosts"][0]
assert host["home"]["status"] == 200, host
assert host["home"]["robotsMeta"] == ["noindex, nofollow"], host
assert host["robots"]["disallowAll"] is True, host
assert data["coverage"][0]["state"] == "not-applicable", data["coverage"]
assert reads == ["http://127.0.0.1:%s/" % sys.argv[3], "http://127.0.0.1:%s/robots.txt" % sys.argv[3]], reads
PY
ok "hosts.py --local reads only the site's own home page and robots.txt, and records their robots signals"

"$py" -I - "$here" "$scratch/run" <<'PY' || fail "recorded-answer rows"
import importlib.util, json, sys
from pathlib import Path


def load(name):
    spec = importlib.util.spec_from_file_location(name, sys.argv[1] + "/" + name + ".py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


hosts, dns = load("hosts"), load("dns_email")
run = Path(sys.argv[2])
crt = json.dumps([{"name_value": "claims-org.example\nwww.claims-org.example"},
                  {"name_value": "app.claims-org.example\n*.claims-org.example"},
                  {"name_value": "claims-org.example.evil.test"}]).encode()
CRT = "https://crt.sh/?q=%25.claims-org.example&output=json&exclude=expired&deduplicate=Y"
pages = {CRT: (200, {}, crt)}
asked = []


def get(url):
    asked.append(url)
    if url in pages:
        return pages[url]
    if url.endswith("/robots.txt"):
        return (404, {}, b"")
    if url == "https://app.claims-org.example/":
        return (302, {"location": "/login"}, b"")
    return (200, {}, b"<form><input type='password'></form>" if "app." in url else b"<p>home</p>")


PUBLIC = lambda h: ("dig +short A " + h, ["93.184.215.14"])
(run / "addresses.txt").write_text("")
assert hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50",
                   "--other-budget", "200"], get, PUBLIC) == 0
data = json.loads((run / "hosts.json").read_text())
found = sorted(h["host"] for h in data["hosts"])
assert found == ["app.claims-org.example", "claims-org.example", "www.claims-org.example"], found
assert data["wildcards"] == ["*.claims-org.example"], data["wildcards"]
assert asked[0] == CRT, asked[0]
app = [h for h in data["hosts"] if h["host"] == "app.claims-org.example"][0]
assert app["home"]["login"] is True and app["home"]["url"].endswith("/login"), app
assert data["coverage"][0]["state"] == "ran", data["coverage"]
print("ok    hosts.py asks crt.sh for unexpired certificates once each, keeps names inside the zone, lists wildcards apart, and flags a login host")

asked.clear()
(run / "addresses.txt").write_text("")
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "2", "--other-budget", "3"],
           get, PUBLIC)
own = [u for u in asked if "//claims-org.example/" in u or "//www.claims-org.example/" in u]
assert len(own) == 2 and len(asked) - len(own) == 3, asked
assert len((run / "addresses.txt").read_text().split()) == 5, asked
print("ok    hosts.py spends crt.sh and the domain's other hosts from the other-site budget and its own pair from the own-site one, logging each read")

asked.clear()
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50", "--other-budget", "0"],
           get, PUBLIC)
item = json.loads((run / "hosts.json").read_text())["coverage"][0]
assert CRT not in asked, asked
assert item["state"] == "not-obtained" and item["needs"] == "operator: a new task to read past the page budget", item
assert "budget" in item["tried"][0] and item["tried"][0].startswith("`curl '%s'`" % CRT), item
print("ok    with no other-site budget left crt.sh is not asked, and TS-54 is not-obtained naming the budget, needing a new task")

asked.clear()
pages[CRT] = (200, {}, b"[" + b" " * hosts.MAX_BYTES)
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50", "--other-budget", "200"],
           get, PUBLIC)
error = json.loads((run / "hosts.json").read_text())["certificateLog"]["error"]
assert "larger than" in error and "cut" in error, error
pages[CRT] = (200, {}, crt)
print("ok    an answer from crt.sh cut at the read limit is named as too large, not as a broken answer")

asked.clear()
inside = lambda h: ("dig +short A " + h, ["10.0.0.7"] if h.startswith("app.") else ["93.184.215.14"])
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50", "--other-budget", "200"],
           get, inside)
data = json.loads((run / "hosts.json").read_text())
assert "app.claims-org.example" not in [h["host"] for h in data["hosts"]], data["hosts"]
assert "private" in data["dns"]["app.claims-org.example"]["skipped"] and not [u for u in asked if "app." in u], asked
print("ok    a host name resolving to a private address is listed and never read")

answers = {"TXT claims-org.example": ["v=spf1 include:_spf.google.com ~all", "google-site-verification=abc"],
           "TXT _dmarc.claims-org.example": ["v=DMARC1; p=quarantine"],
           "TXT google._domainkey.claims-org.example": ["v=DKIM1; k=rsa; p=MIIB"],
           "MX claims-org.example": ["1 smtp.google.com."], "DS claims-org.example": []}
query = lambda args: ("dig +short " + " ".join(args), answers.get(" ".join(args), []), "")
records, commands = dns.read_records("claims-org.example", query)
assert records["spf"] == ["v=spf1 include:_spf.google.com ~all"], records
assert records["verification"] == ["google-site-verification=abc"], records
assert records["dmarc"] == ["v=DMARC1; p=quarantine"] and list(records["dkim"]) == ["google"], records
assert records["dnssec"] is False and all(c["command"].startswith("dig +short") for c in commands), records
items = dns.coverage("claims-org.example", records, commands)
assert [(i["check"], i["state"]) for i in items] == [("LC-44", "ran")], items
dead = dns.coverage("claims-org.example", {}, [{"command": "dig +short TXT x", "answer": None, "error": "timed out"}])
assert [i["check"] for i in dead] == ["LC-44"], dead
assert dead[0]["state"] == "not-obtained" and dead[0]["tried"][0].startswith("`dig +short TXT x`"), dead
print("ok    dns_email.py reads SPF, verification, DMARC and DKIM from the answers, emits LC-44 alone (the tokens stay data), and a dead resolver is not-obtained with its command")
PY
printf 'all probe rows pass\n'
