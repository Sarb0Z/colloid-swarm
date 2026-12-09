#!/usr/bin/env bash
# End-to-end check of collect.py and the engine's modes against the engine's two fixture sites served on
# 127.0.0.1: the run folder's files, the four coverage states, the shape of every not-obtained item, the
# coverage line's arithmetic, that only the local host was read, review against its own baseline, the
# page and topic modes' scoped folders, and deploy-check's exit codes. No outside network: a loopback
# site gets no outside check. Needs node 22+, python3 and git. PYTHON selects the interpreter.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
engine="$here/../engine"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
pids=()
stop() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done; }
trap 'stop; rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }
export HOME="$scratch/home"   # the engine's settings folder goes under here, never the real home
mkdir -p "$HOME"

serve() {  # serve <folder> <name> -> sets port_<name>
  "$py" -u -I -m http.server 0 --bind 127.0.0.1 --directory "$1" >"$scratch/$2.log" 2>&1 &
  pids+=($!)
  local p=""
  for _ in $(seq 50); do p="$(grep -oE 'port [0-9]+' "$scratch/$2.log" | grep -oE '[0-9]+' || true)"; [ -n "$p" ] && break; sleep 0.1; done
  [ -n "$p" ] || fail "server for $2 did not start"
  printf -v "port_$2" '%s' "$p"
}
serve "$engine/test/fixture-site" site
serve "$engine/test/fixture-zero" zero

product() {  # product <name> -> a git repository with an approved profile that rules one check out
  local r="$scratch/$1"
  mkdir -p "$r/seo-audit" "$r/docs"
  git -C "$r" init -q
  printf '<p>app</p>\n' >"$r/index.html"
  cat >"$r/docs/discoverability-profile.md" <<'MD'
# Discoverability profile (approved by the owner, 2026-12-07)

```json site-audit
{ "banned": ["guaranteed approval"], "verify": ["24/7"],
  "rulings": { "URL-07": "no old site to redirect from (owner, 2026-12-07)" } }
```
MD
  printf '%s' "$r"
}

# collect.py's own decisions, in-process with every step replaced by a recorded answer (no process, no network):
# what a failed, unreadable or malformed step leaves, the page budget, the environments, run folders, --other.
repo="$(product repo-steps)"
printf '# Profile\n\n```json site-audit\n{ "leadPages": ["/contact/"], "market": "US", "checks": {"META-01": "off"} }\n```\n' \
  >"$repo/docs/discoverability-profile.md"
"$py" -I - "$here" "$repo" <<'PY' || fail "collect.py step rows"
import datetime, importlib.util, json, sys
from pathlib import Path

spec = importlib.util.spec_from_file_location("collect", sys.argv[1] + "/collect.py")
collect = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collect)
repo = Path(sys.argv[2])
refs = repo / "refs"
refs.mkdir()
(refs / "engine-map.md").write_text("| PERF-01 | Speed | PF-17 |\n| TRUST-01 | Headers | TS-28 |\n| CRAWL-09 | Bot protection | TS-30 |\n")
collect.REFERENCES = refs  # the map this run reads; the skill's own lives in references/
(repo / "seo-audit" / ".env").write_text("PSI_API_KEY=k-psi\n")
SITE = "https://claims-org.example/"
TODAY = datetime.date(2026, 12, 7)
calls, crawl_exit = [], [0]
CRAWL = {"startUrl": SITE, "pages": [{"url": SITE, "status": 200}],
         "stats": {"sitemapFiles": [{"url": "https://claims-org.example/sitemap.xml", "status": 200}]},
         "outboundLinks": {"asked": ["https://partner.example/guide"]}, "sameAsAsked": ["https://x.com/claims"],
         "aiBotProbe": {"asked": [SITE]}, "passed": [{"rule": "PERF-01"}],
         "findings": [{"rule": "TRUST-01", "id": "C-001", "title": "Headers"}], "notes": ["A note."],
         "notChecked": [{"rule": "CRAWL-09", "reason": "A local crawl can't see CDN or WAF behaviour toward Googlebot."}]}


def runner(cmd, env, cwd):
    calls.append((cmd, env))
    line = " ".join(cmd)
    out_dir = Path(cmd[cmd.index("--out-dir") + 1]) if "--out-dir" in cmd else Path(cwd)
    if "seo-crawl.mjs" in line:
        if crawl_exit[0]:
            return crawl_exit[0], "", "Error: crawl died\n"
        Path(cmd[cmd.index("--out") + 1]).write_text(json.dumps(CRAWL))
    elif "seo-diff.mjs" in line:
        Path(cmd[cmd.index("--out") + 1]).write_text("{}")
    elif "quick-audit.sh" in line:
        return 0, "[PASS] TS-21 - robots source found\n", ""
    elif "dns_email.py" in line:
        (out_dir / "dns-email.json").write_text(json.dumps({"coverage": [{"check": "LC-44", "source": "probe:dns-email", "state": "ran"}]}))
    elif "hosts.py" in line:
        (out_dir / "hosts.json").write_text("{ not json")
    elif "index_status.mjs" in line:
        return 1, "", "TypeError: boom\n"
    elif "third_parties.mjs" in line:
        (out_dir / "third-parties.json").write_text(json.dumps({"coverage": [
            {"check": "AA-30", "source": "probe:third-parties", "state": "ran", "evidence": "third-parties.json#/pages"}]}))
    elif "gsc.py" in line:
        (Path(cmd[cmd.index("--run-dir") + 1]) / "gsc.json").write_text(json.dumps({"coverage": [
            {"check": "SI-01", "source": "probe:gsc", "state": "not-obtained", "tried": ["`gsc.py` → no key"], "needs": "operator: a key"}]}))
    elif "search-status.py" in line:
        return 0, "[DATA] TS-52 - no incident in the window\n", ""
    return 0, "", ""


def run(*extra):
    calls.clear()
    collect.main(["--url", SITE, "--repo", str(repo)] + list(extra), runner, lambda url: "PK\n", TODAY)
    folder = (repo / "seo-audit" / "runs" / "latest").resolve()
    return folder, json.loads((folder / "coverage.json").read_text())


def by(data, check):
    return [i for i in data["items"] if i["check"] == check]


def command(word):
    return next((c, e) for c, e in calls if any(word in part for part in c))


folder, data = run()
crawl_cmd, crawl_env = command("seo-crawl.mjs")
assert crawl_cmd[crawl_cmd.index("--max") + 1] == str(1000 - collect.PROBE_RESERVE), crawl_cmd
print("ok    the crawl's --max leaves the named probe reserve of the 1,000-page budget")
qa_cmd, qa_env = command("quick-audit.sh")
assert crawl_env.get("PSI_API_KEY") == "k-psi" and "PSI_API_KEY" not in qa_env and qa_env["QA_ADDRESS_LOG"], qa_env.keys()
print("ok    quick-audit.sh runs in the probes' scrubbed environment: the engine has the PageSpeed key, quick-audit.sh does not")
lc, hosts, ts54 = by(data, "LC-44"), [i for i in by(data, "TS-54") if i["source"] == "probe:hosts"], [i for i in by(data, "TS-54") if i["source"] == "probe:index-status"]
assert lc[0]["state"] == "not-obtained" and "→ malformed coverage item" in lc[0]["tried"][0], lc
assert hosts[0]["state"] == "not-obtained" and "→ unreadable hosts.json" in hosts[0]["tried"][0], hosts
assert ts54[0]["state"] == "not-obtained" and ts54[0]["tried"][0].endswith("→ exit 1: TypeError: boom") and ts54[0]["needs"].startswith("operator:"), ts54
assert ts54[0]["tried"][0].startswith("`node "), ts54
print("ok    a malformed probe item, an unreadable probe file and a probe that exited 1 each leave a not-obtained item naming the command and what went wrong")
tp_cmd, _ = command("third_parties.mjs")
assert tp_cmd[tp_cmd.index("--page") + 1] == "https://claims-org.example/contact/", tp_cmd
print("ok    the profile's lead pages go to third_parties.mjs as --page")
reads = (folder / "addresses.txt").read_text().split()
for url in ("https://claims-org.example/robots.txt", "https://claims-org.example/sitemap.xml", "https://partner.example/guide",
            "https://x.com/claims", collect.GEO_IP, collect.SEARCH_STATUS_FEED):
    assert url in reads, (url, reads)
print("ok    addresses.txt lists the engine's robots.txt, sitemap, outbound, sameAs and AI-probe reads, the geo-IP and search-status reads")
market = [i for i in data["items"] if i["source"] == "probe:vantage"]
assert sorted(i["check"] for i in market) == ["AA-30", "PF-15", "PF-18"] and market[0]["needs"] == "vantage: a browser in US", market
assert "this machine's address is in PK" in market[0]["tried"][0], market
print("ok    a machine outside the profile's market leaves PF-15, PF-18 and AA-30 needing a browser there")
status = json.loads((folder / "search-status.json").read_text())
assert (status["from"], status["to"], status["lines"]) == ("2026-09-08", "2026-12-07", ["[DATA] TS-52 - no incident in the window"]), status
assert [p["check"] for p in data["pending"] if p["source"] == "probe:search-status"] == ["TS-52"], data["pending"]
print("ok    the first run reads 90 days of Search Status incidents into search-status.json, and TS-52 waits for the crawl helper")
assert json.loads((folder / "settings.json").read_text()) == {"profile": {}}, (folder / "settings.json").read_text()
assert any(s["step"] == "analytics block" and "BlockedByClient" in s["note"] and "googletagmanager.com" in s["note"] for s in data["steps"]), data["steps"]
print("ok    settings.json carries no checks or outsideChecks, and the run records what the engine's browser refused")
assert any(p.get("engineFinding") == "C-001" for p in data["pending"]) and any(p["source"] == "engine-note" for p in data["pending"]), data["pending"]
si = by(data, "SI-01")[0]
assert "web search of each picked target phrase" in si["needs"], si
print("ok    engine findings and notes wait for a helper, and SI-01's need names the lead's web search")
bing = [i for i in data["items"] if i["source"] == "probe:bing"]
assert sorted(i["check"] for i in bing) == ["GE-16", "OL-01"] and all("seo-audit/exports/" in i["needs"] for i in bing), bing
print("ok    with no Bing Webmaster export, GE-16 and OL-01 are not-obtained, needing the exports")

crawl_exit[0] = 3
second, data = run()
assert second.name == "2026-12-07-02" and (repo / "seo-audit" / "runs" / "latest").resolve() == second, second
status = json.loads((second / "search-status.json").read_text())
assert status["from"] == "2026-12-07", status
engine = [i for i in data["items"] if i["source"] == "engine"]
assert sorted((i["check"], i["engineRule"]) for i in engine) == [("PF-17", "PERF-01"), ("TS-28", "TRUST-01"), ("TS-30", "CRAWL-09")], engine
assert all(i["state"] == "not-obtained" and i["tried"][0].endswith("→ exit 3: Error: crawl died") for i in engine), engine
print("ok    a second run the same day is <date>-02 and latest points at it, Search Status reads from the last run, and a crawl that exited 3 leaves every mapped rule not-obtained")

crawl_exit[0] = 0
CRAWL["notChecked"] = [{"rule": "TRUST-01", "reason": "Outside checks are off. With the owner's go-ahead, --outside reads the headers."}]
CRAWL["findings"] = []
third, data = run("--other")
qa_cmd, _ = command("quick-audit.sh")
assert Path(qa_cmd[-1]).resolve() == repo.resolve() and SITE not in qa_cmd, qa_cmd
assert by(data, "TS-28") == [{"check": "TS-28", "source": "engine", "state": "ruled-out", "engineRule": "TRUST-01",
                              "ruling": "policy: not run on a site the operator does not own"}], by(data, "TS-28")
PROBES = {"dns_email.py", "hosts.py", "index_status.mjs", "third_parties.mjs", "gsc.py"}
assert not [Path(p).name for c, _e in calls for p in c if Path(p).name in PROBES], calls
print("ok    on another's site quick-audit.sh reads only the repository, held-back rules are ruled out by policy, and no probe runs")

calls.clear()
collect.main(["--url", SITE, "--repo", str(repo), "--mode", "topic", "--topic", "trust"], runner, lambda url: "US", TODAY)
ran = [Path(p).name for c, _e in calls for p in c if Path(p).name in PROBES]
assert ran == ["dns_email.py"], ran
assert (repo / "seo-audit" / "topic" / "trust" / "latest" / "coverage.json").is_file()
topic_areas = json.loads((repo / "seo-audit" / "topic" / "trust" / "latest" / "coverage.json").read_text())["areas"]
assert topic_areas == ["trust"] and data["areas"] == ["crawl", "render", "content", "schema", "ai", "analytics", "trust"], (topic_areas, data["areas"])
print("ok    item 1: coverage.json names the areas merge needs a return from: the seven website areas, or the topic's one")
print("ok    the trust topic runs dns_email.py and no other probe, into topic/trust/<date> with latest beside it")
PY

# Final review rows (items 5, 7, 8), each reported on its own.
review="$scratch/repo-review-items"; mkdir -p "$review/seo-audit" "$review/docs"; git -C "$review" init -q
"$py" -I - "$here" "$review" <<'PY' || fail "collect.py review-item rows"
import datetime, importlib.util, json, re, sys
from pathlib import Path

spec = importlib.util.spec_from_file_location("collect", sys.argv[1] + "/collect.py")
collect = importlib.util.module_from_spec(spec)
spec.loader.exec_module(collect)
repo = Path(sys.argv[2])
refs = repo / "refs"
refs.mkdir()
(refs / "engine-map.md").write_text("| URL-07 | Old-URL redirects | TS-11 |\n")
collect.REFERENCES = refs
SITE, TODAY = "https://claims-org.example/", datetime.date(2026, 12, 7)
qa = {"code": 0, "out": "[PASS] TS-21 - robots source found\n"}
failed = []


def row(name, ok, detail):
    print(("ok    %s" if ok else "FAIL  %s\n      %r") % ((name,) if ok else (name, detail)))
    if not ok:
        failed.append(name)


def runner(cmd, env, cwd):
    line = " ".join(cmd)
    if "seo-crawl.mjs" in line:
        Path(cmd[cmd.index("--out") + 1]).write_text(json.dumps({"startUrl": SITE, "pages": [], "notChecked": [
            {"rule": "URL-07", "reason": "No redirect list given. Pass --urls (old site URLs)."}]}))
    elif "seo-diff.mjs" in line:
        Path(cmd[cmd.index("--out") + 1]).write_text("{}")
    elif "quick-audit.sh" in line:
        return qa["code"], qa["out"], "" if qa["code"] != 124 else "timed out after 7200 s"
    elif "--out-dir" in cmd:
        name = {"dns_email.py": "dns-email", "hosts.py": "hosts", "index_status.mjs": "index-status", "third_parties.mjs": "third-parties"}
        probe = next(n for k, n in name.items() if k in line)
        check = collect.PROBE_CHECKS[probe][0]
        (Path(cmd[cmd.index("--out-dir") + 1]) / (probe + ".json")).write_text(json.dumps({"coverage": [
            {"check": check, "source": "probe:" + probe, "state": "ran", "evidence": "x"}]}))
    elif "gsc.py" in line:
        (Path(cmd[cmd.index("--run-dir") + 1]) / "gsc.json").write_text(json.dumps({"coverage": [
            {"check": "SI-01", "source": "probe:gsc", "state": "ran", "evidence": "x"}]}))
    return 0, "", ""


def run():
    collect.main(["--url", SITE, "--repo", str(repo)], runner, lambda url: "US", TODAY)
    return json.loads(((repo / "seo-audit" / "runs" / "latest").resolve() / "coverage.json").read_text())


RULING = '```json site-audit\n{ "rulings": { "URL-07": "no old site to redirect from (owner, 2026-12-07)" } }\n```\n'
(repo / "seo-audit" / "profile.draft.md").write_text("# Draft\n\n" + RULING)
data = run()
url07 = [i for i in data["items"] if i.get("engineRule") == "URL-07"]
wait = [p for p in data["pending"] if p.get("source") == "profile:draft"]
row("item 5: a ruling in the draft profile waits for the owner as a pending item, never ruled-out",
    not url07 and [(p["check"], p["reason"]) for p in wait] == [("TS-11", "no old site to redirect from (owner, 2026-12-07)")],
    (url07, wait))
bing =[i for i in data["items"] if i["source"] == "probe:bing"]
row("item 7: the Bing item asks for the exports and says what collect did, naming no key nothing reads",
    bing and all(i["needs"] == "operator: Bing Webmaster AI Performance and inbound links exports in seo-audit/exports/"
                 and i["tried"] == ["`collect.py` → read the run's keys: no Bing Webmaster key; no export in seo-audit/exports/"]
                 for i in bing), bing)
(repo / "seo-audit" / "exports").mkdir()
(repo / "seo-audit" / "exports" / "bing-ai-performance.csv").write_text("Page,Citations\n")
data = run()
row("item 7: a Bing Webmaster export in seo-audit/exports/ leaves no Bing item",
    not [i for i in data["items"] if i["source"] == "probe:bing"], data["items"])
(repo / "docs" / "discoverability-profile.md").write_text("# Profile\n\n" + RULING)
data = run()
url07 = [i for i in data["items"] if i.get("engineRule") == "URL-07"]
row("item 5: a ruling in the approved profile is ruled-out", [i["state"] for i in url07] == ["ruled-out"], url07)

for code in (1, 124):
    qa.update(code=code)
    data = run()
    owed = {i["check"]: i for i in data["items"] if i["source"] == "quick-audit" and i["state"] == "not-obtained"}
    row("item 8: quick-audit.sh exiting %d leaves a failed-step item for each owed check it did not print" % code,
        "TS-01" in owed and "TS-21" not in owed and re.search(r"→ exit %d" % code, owed.get("TS-01", {"tried": [""]})["tried"][0]),
        sorted(owed)[:5])
qa.update(code=0)
sys.exit(1 if failed else 0)
PY

bare="$scratch/repo-bare"; mkdir -p "$bare"; git -C "$bare" init -q
set +e; "$py" -I "$here/collect.py" --url "https://claims-org.example/" --repo "$bare" >/dev/null 2>"$scratch/bare.err"; code=$?; set -e
[ "$code" = 2 ] && [ "$(wc -l <"$scratch/bare.err" | tr -d ' ')" = 1 ] && grep -q "seo-audit/profile.draft.md" "$scratch/bare.err" \
  && grep -q "SKILL.md step 1" "$scratch/bare.err" && [ ! -e "$bare/seo-audit/runs" ] \
  || { cat "$scratch/bare.err" >&2; fail "an own-site audit with no profile did not refuse to start (exit $code)"; }
ok "an audit of the product's own site with no profile refuses to start with one line naming the draft and SKILL.md step 1"

check_run() {  # check_run <run folder> <port> <label>
  "$py" -I - "$1" "$2" "$3" <<'PY' || fail "$3: run folder rows"
import json, re, sys
from pathlib import Path
run, port, label = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
for name in ("settings.json", "seo-crawl.json", "quick-audit.txt", "hosts.json", "coverage.json", "coverage.txt", "addresses.txt"):
    assert (run / name).is_file(), "%s: %s missing" % (label, name)
data = json.loads((run / "coverage.json").read_text())
items = data["items"]
states = {i["state"] for i in items}
assert states == {"ran", "not-applicable", "ruled-out", "not-obtained"}, "%s: states %r" % (label, states)
for i in items:
    if i["state"] == "not-obtained":
        assert i["tried"] and all(re.match(r"`[^`]+` → ", t) for t in i["tried"]), i
        assert i["needs"].split(":")[0] in ("operator", "money", "vantage", "restart"), i
missing = {i["check"] for i in items if i["state"] == "not-obtained"}
ran = len({i["check"] for i in items if i["state"] == "ran"} - missing)
applicable = ran + len(missing)
line = (run / "coverage.txt").read_text().strip().splitlines()[-1]
assert line.startswith("Coverage: %d of %d checks ran;" % (ran, applicable)), (label, line)
assert line == data["line"], (line, data["line"])
assert any(i["state"] == "ruled-out" and i.get("engineRule") == "URL-07" for i in items), "%s: the profile ruling" % label
hosts = {re.sub(r"^https?://(www\.)?", "", u).split("/")[0] for u in (run / "addresses.txt").read_text().split()}
assert hosts == {"127.0.0.1:%s" % port}, "%s: addresses outside the local host: %r" % (label, hosts)
assert data["run"]["pagesRead"] <= 1000 and not data["run"]["overBudget"], data["run"]
PY
}

for site in site zero; do
  repo="$(product "repo-$site")"
  port_var="port_$site"
  "$py" -I "$here/collect.py" --url "http://127.0.0.1:${!port_var}/" --repo "$repo" >"$scratch/collect-$site.out" 2>&1 \
    || { cat "$scratch/collect-$site.out" >&2; fail "collect.py on fixture-$site exited non-zero"; }
  run="$(ls -d "$repo"/seo-audit/runs/*/ | head -1)"
  check_run "$run" "${!port_var}" "fixture-$site"
  grep -qx '/seo-audit/' "$repo/.git/info/exclude" || fail "fixture-$site: seo-audit/ is not in .git/info/exclude"
  # GNU stat first: GNU reads `-f` as "file system status" and succeeds, so a BSD-first
  # fallback never runs on Linux; BSD stat rejects `-c` with no output.
  [ "$(stat -c %a "$repo/seo-audit/.env" 2>/dev/null || stat -f %Lp "$repo/seo-audit/.env")" = 600 ] || fail "fixture-$site: .env is not 0600"
  ok "collect on fixture-$site: the run folder, four coverage states, well-formed not-obtained items, the coverage line, local reads only"
done

repo="$(product repo-review)"
for n in 1 2; do "$py" -I "$here/collect.py" --mode review --dir "$engine/test/fixture-zero" --repo "$repo" >"$scratch/review-$n.out" 2>&1 || fail "review run $n"; done
# The folder collect.py names: a name sort puts `<date>-2` before `<date>`.
second="$(sed -n 's/^run folder: //p' "$scratch/review-2.out")"
[ -n "$second" ] && [ "$second" != "$(sed -n 's/^run folder: //p' "$scratch/review-1.out")" ] || fail "review runs did not name two run folders"
"$py" -I - "$second/seo-diff.json" <<'PY' || fail "review against its own baseline"
import json, sys
d = json.load(open(sys.argv[1]))
assert not d["regressions"] and not d["improvements"] and not d["added"] and not d["removed"], d
PY
ok "review of a local build against its own baseline reports no change"

repo="$(product repo-scoped)"
"$py" -I "$here/collect.py" --url "http://127.0.0.1:$port_site/" --repo "$repo" >/dev/null 2>&1 || fail "audit before the scoped runs"
before="$(cd "$repo/seo-audit" && find . -type f ! -path './page/*' ! -path './topic/*' -exec shasum {} + | sort)"
"$py" -I "$here/collect.py" --mode page --url "http://127.0.0.1:$port_site/about/" --repo "$repo" >/dev/null 2>&1 || fail "page mode"
"$py" -I "$here/collect.py" --mode topic --topic schema --url "http://127.0.0.1:$port_site/" --repo "$repo" >/dev/null 2>&1 || fail "topic mode"
after="$(cd "$repo/seo-audit" && find . -type f ! -path './page/*' ! -path './topic/*' -exec shasum {} + | sort)"
[ "$before" = "$after" ] || fail "page or topic mode changed files outside their folders"
[ -f "$repo/seo-audit/page/latest/coverage.json" ] && [ -f "$repo/seo-audit/topic/schema/latest/coverage.json" ] || fail "scoped coverage missing"
"$py" -I - "$repo/seo-audit/topic/schema/latest/coverage.json" <<'PY' || fail "topic coverage holds another topic's rule"
import json, sys
items = json.load(open(sys.argv[1]))["items"]
area = ("SCHEMA-", "MEDIA-", "LOCAL-", "SHOP-")  # helpers.md Area 4: structured data and media
assert items and all(i.get("engineRule", "SCHEMA-").startswith(area) for i in items), items
assert any(i.get("engineRule", "").startswith("SCHEMA-") for i in items), items
PY
ok "page and topic modes write only their own folders, and topic coverage keeps its topic's rules"

blocked="$scratch/blocked-site"
cp -R "$engine/test/fixture-zero" "$blocked"
sed -i.bak 's#<head>#<head><meta name="robots" content="noindex">#' "$blocked/index.html"
grep -q 'content="noindex"' "$blocked/index.html" || fail "the blocker fixture has no noindex"
serve "$blocked" blocked
set +e
node "$engine/deploy-check.mjs" --site "http://127.0.0.1:$port_zero/" >"$scratch/deploy-clean.txt" 2>&1; clean=$?
node "$engine/deploy-check.mjs" --site "http://127.0.0.1:$port_blocked/" >"$scratch/deploy-blocked.txt" 2>&1; blocker=$?
set -e
[ "$clean" = 0 ] || { cat "$scratch/deploy-clean.txt" >&2; fail "deploy-check on the clean fixture exited $clean"; }
[ "$blocker" = 1 ] || { cat "$scratch/deploy-blocked.txt" >&2; fail "deploy-check on a noindex home page exited $blocker"; }
ok "deploy-check exits 1 on a home page marked noindex and 0 on the clean fixture"

printf 'all collect rows pass\n'
