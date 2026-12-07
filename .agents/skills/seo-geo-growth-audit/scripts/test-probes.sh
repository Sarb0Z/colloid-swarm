#!/usr/bin/env bash
# Rows for the probes collect.py runs: hosts.py against a local server, and the parts of hosts.py and
# dns_email.py that read the certificate log and DNS, fed recorded answers in-process; index_status.mjs's
# judging from recorded page readings; third_parties.mjs in a local Chrome against three loopback servers.
# No outside network. PYTHON selects the interpreter under test.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
pids=()
stop() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done; }
trap 'stop; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }
serve() {  # serve <folder> <bind address> <name> -> sets port_<name>
  "$py" -u -I -m http.server 0 --bind "$2" --directory "$1" >"$scratch/$3.log" 2>&1 &
  pids+=($!)
  local p=""
  for _ in $(seq 50); do p="$(grep -oE 'port [0-9]+' "$scratch/$3.log" | grep -oE '[0-9]+' || true)"; [ -n "$p" ] && break; sleep 0.1; done
  [ -n "$p" ] || fail "local server $3 did not start"
  printf -v "port_$3" '%s' "$p"
}

mkdir -p "$scratch/site/login" "$scratch/run"
printf '<html><head><meta name="robots" content="noindex, nofollow"></head><body>home</body></html>' >"$scratch/site/index.html"
printf 'User-agent: *\nDisallow: /\n' >"$scratch/site/robots.txt"
serve "$scratch/site" 127.0.0.1 site
port="$port_site"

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
import importlib.util, json, re, sys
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
assert found == ["api.claims-org.example", "app.claims-org.example", "claims-org.example", "dev.claims-org.example",
                 "staging.claims-org.example", "www.claims-org.example"], found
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
error = json.loads((run / "hosts.json").read_text())["certificateLogs"][0]["error"]
assert "larger than" in error and "cut" in error, error
print("ok    an answer from crt.sh cut at the read limit is named as too large, not as a broken answer")

SPOTTER = "https://api.certspotter.com/v1/issuances?domain=claims-org.example&include_subdomains=true&expand=dns_names"
pages[CRT] = (503, {}, b"busy")
pages[SPOTTER] = (200, {}, json.dumps([{"dns_names": ["claims-org.example", "docs.claims-org.example", "other.test"]}]).encode())
asked.clear()
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50", "--other-budget", "200"], get, PUBLIC)
data = json.loads((run / "hosts.json").read_text())
assert [l["answered"] for l in data["certificateLogs"]] == [False, True] and "docs.claims-org.example" in [h["host"] for h in data["hosts"]], data
assert data["coverage"][0]["state"] == "ran", data["coverage"]
print("ok    when crt.sh fails, Cert Spotter's names are read, and TS-54 runs on them")

pages[CRT] = (200, {}, json.dumps([{"name_value": "www.claims-org.example"}]).encode())
pages[SPOTTER] = (200, {}, json.dumps([{"dns_names": ["app.claims-org.example", "staging.claims-org.example",
                                                      "api.staging.claims-org.example"]}]).encode())
asked.clear()
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50", "--other-budget", "200"], get, PUBLIC)
data = json.loads((run / "hosts.json").read_text())
assert CRT in asked and SPOTTER in asked, asked
assert {"app.claims-org.example", "staging.claims-org.example", "api.staging.claims-org.example", "www.claims-org.example"} <= {h["host"] for h in data["hosts"]}, data["hosts"]
assert [(l["source"], l["answered"]) for l in data["certificateLogs"]] == [("crt.sh", True), ("Cert Spotter", True)], data["certificateLogs"]
pages[CRT] = (503, {}, b"busy")
print("ok    both certificate logs are asked every time and their names united, so a host only Cert Spotter lists is read")

pages[SPOTTER] = (500, {}, b"down")
asked.clear()
looked = []
hosts.main(["--site", "https://claims-org.example/", "--out-dir", str(run), "--budget", "50", "--other-budget", "200"], get,
           lambda h: (looked.append(h), ("dig +short A " + h, ["93.184.215.14"]))[1])
item = json.loads((run / "hosts.json").read_text())["coverage"][0]
assert {"app.claims-org.example", "staging.claims-org.example", "api.claims-org.example", "dev.claims-org.example"} <= set(looked), looked
assert item["state"] == "not-obtained" and item["needs"].startswith("vantage:"), item
assert [t.split("`")[1].split(" ")[0] for t in item["tried"]] == ["curl", "curl", "dig"], item["tried"]
assert all(re.match(r"^`[^`]+` → ", t) for t in item["tried"]), "item 11: tried reads `<command>` → <result>: %r" % item["tried"]
pages[CRT] = (200, {}, crt)
pages.pop(SPOTTER)
print("ok    when every certificate source fails, the common names are asked of DNS and TS-54 is not-obtained listing each way tried, never ran")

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
node --input-type=module - "$here" <<'JS' || fail "index_status.mjs rows"
import assert from "node:assert/strict";
const { judge, unwrap, coverageByHost, hostsToAsk } = await import(process.argv[2] + "/index_status.mjs");
const seen = o => ({ href: "https://www.bing.com/search?q=x", title: "", results: [], count: null, none: false, text: "", ...o });
assert.equal(judge(seen({ results: ["https://claims-org.example/a"] })).state, "results");
assert.equal(judge(seen({ none: true, text: "There are no results" })).state, "none");
assert.equal(judge(seen({ title: "Before you continue to Google", href: "https://consent.google.com/m?x" })).state, "blocked");
assert.equal(judge(seen({ href: "https://www.google.com/sorry/index?continue=x", text: "Our systems have detected unusual traffic" })).state, "blocked");
assert.equal(judge(seen({ title: "site:claims-org.example - Search", text: "a page with neither results nor a no-results message" })).state, "unreadable");
const target = "https://claims-org.example/pricing?a=1";
const ck = `https://www.bing.com/ck/a?!&&p=abc&u=a1${Buffer.from(target).toString("base64url")}&ntb=1`;
assert.deepEqual(judge(seen({ results: [ck] })).results, [target]);
assert.equal(unwrap("https://www.google.com/url?q=https://claims-org.example/&sa=U"), "https://claims-org.example/");
console.log("ok    index_status.mjs judges results, none, blocked (challenge or consent) and unreadable, and unwraps Bing's click links");

const q = (engine, state, extra = {}) => ({ host: "claims-org.example", engine, query: "site:claims-org.example", state, ...extra });
const ran = coverageByHost([q("google", "blocked", { title: "Before you continue" }), q("bing", "none"), q("duckduckgo", "unreadable")], "node index_status.mjs --site https://claims-org.example/", null);
assert.equal(ran[0].state, "ran");
assert.match(ran[0].evidence, /google: blocked 1; bing: none 1; duckduckgo: unreadable 1/);
const none = coverageByHost([q("google", "blocked", { title: "Before you continue" }), q("bing", "unreadable"), q("duckduckgo", "blocked")], "node index_status.mjs --site https://claims-org.example/", null);
assert.equal(none[0].state, "not-obtained");
assert.deepEqual(none[0].tried.map(t => t.split(" → ")[1].split(" ")[0]), ["google", "bing", "duckduckgo"]);
console.log("ok    TS-54 ran when one engine answered readably, its evidence naming each engine's state; else not-obtained with each engine tried");

const listed = [{ host: "docs.claims-org.example", home: {} }, { host: "app.claims-org.example", home: { login: true } },
  { host: "claims-org.example", home: {} }, { host: "www.claims-org.example", home: {} }];
assert.deepEqual(hostsToAsk("www.claims-org.example", listed),
  ["www.claims-org.example", "claims-org.example", "app.claims-org.example", "docs.claims-org.example"]);
assert.equal(hostsToAsk("claims-org.example", Array.from({ length: 30 }, (_, i) => ({ host: `h${i}.claims-org.example` }))).length, 10);
console.log("ok    index_status.mjs asks about the apex and www first, then login-serving hosts, then every other host in hosts.json, ten at most");

// Review item 6: one not-obtained TS-54 per host with no readable answer and per host past MAX_HOSTS.
assert.equal(typeof coverageByHost, "function", "item 6: index_status.mjs has coverageByHost(queries, command, why, past)");
const qh = (host, engine, state) => ({ host, engine, query: `site:${host}`, state });
const per = coverageByHost([qh("claims-org.example", "google", "results"), qh("claims-org.example", "bing", "blocked"),
  qh("app.claims-org.example", "google", "blocked"), qh("app.claims-org.example", "bing", "unreadable"), qh("app.claims-org.example", "duckduckgo", "blocked")],
  "node index_status.mjs --site https://claims-org.example/", null, ["h11.claims-org.example"]);
assert.deepEqual(per.map(i => i.state), ["ran", "not-obtained", "not-obtained"]);
assert.match(per[0].evidence, /claims-org\.example/);
assert.doesNotMatch(per[0].evidence, /app\.claims-org/);
assert.deepEqual(per[1].tried.map(t => t.split(" → ")[1].split(" ")[0]), ["google", "bing", "duckduckgo"]);
assert.match(per[1].tried.join("\n"), /app\.claims-org\.example/);
assert.match(per[2].tried[0], /h11\.claims-org\.example/);
console.log("ok    item 6: TS-54 ran for hosts with a readable answer, and is not-obtained per host without one or past the ten asked");
JS
ln -s "$here/index_status.mjs" "$scratch/index-link.mjs"
set +e; node "$scratch/index-link.mjs" >/dev/null 2>"$scratch/link.err"; code=$?; set -e
[ "$code" = 2 ] && grep -q "Usage: node index_status.mjs --site URL --out-dir DIR \[--local\]" "$scratch/link.err" \
  || fail "index_status.mjs run through a symlink did not reach its usage check (exit $code)"
ok "index_status.mjs runs its main through a symlinked path, and its usage line names no --budget"

# third_parties.mjs: the site on 127.0.0.1 has a lead page, a plain page and a contact page with a form; the contact
# page frames a page on localhost (another site, so Chrome gives the frame its own process), which loads an image
# from [::1] (a third). Run through a symlink, with room for two pages.
mkdir -p "$scratch/tp/site/about" "$scratch/tp/site/contact" "$scratch/tp/site/lead" "$scratch/tp/frame" "$scratch/tp/pixel" "$scratch/tp/run"
printf '<html><body><p>about</p></body></html>' >"$scratch/tp/site/about/index.html"
printf '<html><body><p>home</p></body></html>' >"$scratch/tp/site/index.html"
printf 'GIF89a' >"$scratch/tp/pixel/p.gif"
serve "$scratch/tp/pixel" ::1 pixel
# The lead page asks a third host for an image 6 s after it loads, as a late payment or form script would.
printf '<html><body><p>lead</p><script>onload = () => setTimeout(() => { new Image().src = "http://[::1]:%s/late.gif"; }, 6000);</script></body></html>' \
  "$port_pixel" >"$scratch/tp/site/lead/index.html"
printf '<html><body><img src="http://[::1]:%s/p.gif"></body></html>' "$port_pixel" >"$scratch/tp/frame/f.html"
serve "$scratch/tp/frame" 127.0.0.1 frame
serve "$scratch/tp/site" 127.0.0.1 tpsite
printf '<html><body><form action="/x"><input name="email"></form><iframe src="http://localhost:%s/f.html"></iframe></body></html>' \
  "$port_frame" >"$scratch/tp/site/contact/index.html"
site="http://127.0.0.1:$port_tpsite"
printf '{"pages": [{"url": "%s/", "status": 200}, {"url": "%s/about/", "status": 200}, {"url": "%s/contact/", "status": 200}]}\n' \
  "$site" "$site" "$site" >"$scratch/tp/run/seo-crawl.json"
ln -s "$here/third_parties.mjs" "$scratch/tp-link.mjs"
node "$scratch/tp-link.mjs" --site "$site/" --out-dir "$scratch/tp/run" --budget 2 --page "$site/lead/" --page "https://elsewhere.example/" --local \
  || fail "third_parties.mjs through a symlink exited non-zero"
node --input-type=module - "$scratch/tp/run/third-parties.json" "$site" "$port_frame" "$port_pixel" <<'JS' || fail "third_parties.mjs rows"
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const [file, site, framePort, pixelPort] = process.argv.slice(2);
const data = JSON.parse(readFileSync(file, "utf8"));
assert.deepEqual(data.pages.map(p => p.url), [`${site}/lead/`, `${site}/contact/`], "the lead page, then the page with a form");
assert.deepEqual(data.ignoredPages, ["https://elsewhere.example/"]);
assert.ok(data.pages[0].hosts.some(h => h.host === "[::1]"), `a lead page's request 6 s after load is recorded: ${JSON.stringify(data.pages[0])}`);
const contact = data.pages[1];
assert.equal(contact.form, true);
const pixel = contact.hosts.find(h => h.host === "[::1]");
assert.ok(pixel, `the image the cross-site frame loaded is recorded: ${JSON.stringify(contact.hosts)}`);
assert.deepEqual(pixel.frames, [`http://localhost:${framePort}/f.html`]);
assert.ok(contact.hosts.some(h => h.host === "localhost" && h.frames.includes(`${site}/contact/`)), JSON.stringify(contact.hosts));
assert.equal(data.coverage[0].state, "ran");
JS
ok "third_parties.mjs samples the lead page, then the page with a form, records the requests a cross-site frame makes with the frame's address, and runs through a symlink"

node "$here/third_parties.mjs" --site "$site/" --out-dir "$scratch/tp/run" --budget 0 --local
"$py" -I - "$scratch/tp/run/third-parties.json" <<'PY' || fail "third_parties.mjs with no budget"
import json, sys
item = json.load(open(sys.argv[1]))["coverage"][0]
assert item["state"] == "not-obtained" and "budget" in item["tried"][0], item
assert item["needs"] == "operator: a new task to read past the page budget", item
PY
ok "third_parties.mjs with no own-site budget left reads nothing, and AA-30 is not-obtained naming the budget"
printf 'all probe rows pass\n'
