#!/usr/bin/env bash
# Rows for coverage.py: how an engine or quick-audit reason becomes one of the four coverage states,
# and how the shared page budget is counted. Plain values, no network. PYTHON selects the interpreter.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"

"$py" -I - "$here" <<'PY'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("coverage", sys.argv[1] + "/coverage.py")
cov = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cov)
failed = []


def row(name, got, want):
    if got == want:
        print("ok    %s" % name)
    else:
        failed.append(name)
        print("FAIL  %s\n      got:  %r\n      want: %r" % (name, got, want))


CMD = "node engine/seo-crawl.mjs --url https://claims-org.example"
crawl = {
    "findings": [{"rule": "REND-01"}, {"rule": "REND-01"}],
    "passed": [{"rule": "AI-03"}],
    "notChecked": [
        {"rule": "SHOP-01", "reason": "Doesn't apply: no product pages were found."},
        {"rule": "PERF-01", "reason": "PageSpeed answered 429 without a key; set PSI_API_KEY."},
        {"rule": "CRAWL-09", "reason": "A local crawl can't see CDN or WAF behaviour toward Googlebot."},
        {"rule": "META-07", "reason": "Check DNS or ask the owner."},
        {"rule": "LINK-03", "reason": "Needs a read of the related-content code and data."},
        {"rule": "GEO-01", "reason": "Ruled out by the owner: no local presence."},
        {"rule": "REND-01", "reason": "Some pages were not rendered."},
    ],
}
mapping = cov.engine_map("| Engine rule | Rule | Our checks |\n|---|---|---|\n| PERF-01 | Speed | PF-17, PF-19 |\n| META-07 | Verification | GE-16 |\n")
items, pending = cov.engine_items(crawl, mapping, {"GE-16": "profile: verification is the owner's (docs/discoverability-profile.md:12)"}, CMD, False)
by = {i.get("engineRule"): i for i in items}
row("a rule with a finding ran once, and its notChecked entry does not add a second item",
    [i["state"] for i in items if i.get("engineRule") == "REND-01"], ["ran"])
row("a pass ran", by["AI-03"]["state"], "ran")
row("\"Doesn't apply\" is not-applicable", by["SHOP-01"]["state"], "not-applicable")
row("an owner ruling in the reason is ruled-out", by["GEO-01"]["state"], "ruled-out")
row("a profile ruling on our mapped ID is ruled-out, whatever the reason says",
    (by["META-07"]["state"], by["META-07"]["check"]), ("ruled-out", "GE-16"))
row("a missing key is not-obtained, needs the operator, under our mapped ID",
    (by["PERF-01"]["state"], by["PERF-01"]["check"], by["PERF-01"]["needs"].split(":")[0]), ("not-obtained", "PF-17", "operator"))
row("each not-obtained `tried` quotes the command in a code span",
    by["PERF-01"]["tried"][0].startswith("`%s` — " % CMD), True)
row("Googlebot's own addresses are a vantage point", by["CRAWL-09"]["needs"].split(":")[0], "vantage")
row("outside checks left off for a local site need the deployed site, not a PageSpeed key",
    cov.classify("Outside checks are off. With the owner's go-ahead, --outside fetches real-user speed data from Google PageSpeed Insights", None),
    ("not-obtained", "vantage: the deployed site: outside checks run only against a public address"))
row("a judgement from evidence already held waits for a helper", [p["engineRule"] for p in pending], ["LINK-03"])
for item in items:
    cov.check_item(item)
row("every engine item passes the shape check", True, True)

quick = "\n".join([
    "## STATIC",
    "[PASS] TS-21 - robots source found",
    "[SKIP] TS-21 - not this one",
    "[SKIP] LC-14 - no lead/comment/contact write routes detected",
    "[SKIP] GE-03 - /llms-full.txt absent (optional)",
    "[SKIP] TS-43 - 1 favicon not checked - the homepage was not analyzed",
    "[SKIP] SI-02 - no per-page Search Console export given",
    "[WARN] SAMPLE - not an ID",
])
qitems, qpending = cov.quick_items(quick, {}, "quick-audit.sh repo https://claims-org.example")
qby = {i["check"]: i for i in qitems}
row("an ID with a PASS ran, pointing at its line", (qby["TS-21"]["state"], qby["TS-21"]["evidence"]), ("ran", "quick-audit.txt:2"))
row("a SKIP for a feature the site lacks is not-applicable", [qby["LC-14"]["state"], qby["GE-03"]["state"]], ["not-applicable", "not-applicable"])
row("a SKIP for missing Search Console data needs the operator", qby["SI-02"]["needs"].split(":")[0], "operator")
row("a SKIP with no outside cause waits for the lead", [p["check"] for p in qpending], ["TS-43"])
row("a line that is not a check ID is no item", "SAMPLE" in qby, False)

na = {"check": "MD-05", "source": "engine", "state": "not-applicable", "evidence": "no video"}
ro = {"check": "GE-01", "source": "quick-audit", "state": "ruled-out", "ruling": "profile: no llms.txt"}
ran = {"check": "TS-13", "source": "engine", "state": "ran", "evidence": "seo-crawl.json#/pages"}
op = {"check": "PF-19", "source": "engine", "state": "not-obtained", "tried": ["`x` — 429"], "needs": "operator: a key"}
vp = {"check": "TS-54", "source": "probe:index-status", "state": "not-obtained", "tried": ["`y` — wall"], "needs": "vantage: a US address"}
row("the coverage line leaves not-applicable and ruled-out items out of the applicable count",
    cov.coverage_line([na, ro, ran, op, vp]),
    "Coverage: 1 of 3 checks ran; 1 need you (PF-19); 1 need a resource this machine lacks (TS-54).")
row("totals count each state, and not-obtained by what it needs",
    cov.totals([na, ro, ran, op, vp]),
    {"ran": 1, "notApplicable": 1, "ruledOut": 1, "notObtained": {"operator": 1, "money": 0, "vantage": 1, "restart": 0}})
for bad in ({"check": "X-1", "source": "engine", "state": "not-obtained", "tried": [], "needs": "operator: a"},
            {"check": "X-1", "source": "engine", "state": "not-obtained", "tried": ["no code span"], "needs": "operator: a"},
            {"check": "X-1", "source": "engine", "state": "not-obtained", "tried": ["`x`"], "needs": "helper: a"},
            {"check": "X-1", "source": "engine", "state": "skipped"}):
    try:
        cov.check_item(bad)
        row("a malformed item is refused: %r" % bad, "accepted", "refused")
    except ValueError:
        row("a malformed item is refused: %s" % bad.get("needs", bad["state"]), "refused", "refused")

two = {"findings": [{"rule": "PERF-03"}], "notChecked": [
    {"rule": "PERF-01", "reason": "PageSpeed answered 429 without a key; set PSI_API_KEY."}]}
two_map = cov.engine_map("| PERF-01 | Speed | PF-17 |\n| PERF-03 | Lab speed | PF-17 |\n")
two_items, _ = cov.engine_items(two, two_map, {}, CMD, False)
row("two engine rules on one check, one ran and one not obtained: the check is counted once, as not obtained",
    cov.coverage_line(two_items), "Coverage: 0 of 1 checks ran; 1 need you (PF-17); 0 need a resource this machine lacks (none).")
row("totals count distinct checks", cov.totals(two_items)["notObtained"]["operator"] + cov.totals(two_items)["ran"], 1)

held, _ = cov.engine_items({"notChecked": [
    {"rule": "PERF-01", "reason": "Outside checks are off. With the owner's go-ahead, --outside fetches real-user speed data."},
    {"rule": "CRAWL-09", "reason": "A local crawl can't see CDN or WAF behaviour toward Googlebot; check the CDN settings."}]},
    {}, {}, CMD, True)
row("on another's site, rules held back by design are ruled out by policy, never a vantage need",
    [(i["state"], i.get("ruling")) for i in held], [("ruled-out", cov.OTHER_SITE_RULING)] * 2)

failed = cov.failed_step(["PF-17", "TS-01"], "engine", CMD, "exit 3", "operator: the crawl rerun", {"PF-17": "PERF-01"})
row("a failed step gives one not-obtained item per check, naming the command and its exit",
    [(i["check"], i["tried"][0], i.get("engineRule")) for i in failed],
    [("PF-17", "`%s` → exit 3" % CMD, "PERF-01"), ("TS-01", "`%s` → exit 3" % CMD, None)])
for item in failed:
    cov.check_item(item)

import json, subprocess, tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as tmp:
    run = Path(tmp)
    base = [{"check": "TS-13", "source": "engine", "state": "ran", "evidence": "seo-crawl.json#/pages"}]
    pend = [{"check": "LINK-03", "source": "engine", "reason": "Needs a read of the related-content code.", "engineRule": "LINK-03"},
            {"check": "TS-43", "source": "quick-audit", "reason": "favicon not checked"}]
    (run / "coverage.json").write_text(json.dumps({"run": {}, "items": base, "pending": pend,
                                                    "totals": cov.totals(base), "line": cov.coverage_line(base)}))
    ret = {"area": "content", "findings": [{"check": "TS-61", "engineRule": "LINK-03", "severity": "Marginal", "owner": "agent",
                                            "title": "t", "evidence": [{"file": "app/related.ts", "line": 4}]}],
           "passes": [], "notApplicable": [], "ruledOut": [],
           "notObtained": [{"check": "CS-17", "what": "w", "tried": ["`jq .pages seo-crawl.json` — no cost text"], "needs": "operator: the price list"}],
           "pagesFetched": 0}
    (run / "ret.json").write_text(json.dumps(ret))
    done = subprocess.run([sys.executable, "-I", sys.argv[1] + "/coverage.py", "merge", str(run), str(run / "ret.json")],
                          capture_output=True, text=True)
    merged = json.loads((run / "coverage.json").read_text())
    row("merge folds a helper return in, settles the pending item it answered, and prints the new line last",
        (done.returncode, done.stdout.strip().splitlines()[-1] if done.stdout.strip() else done.stderr,
         [p["check"] for p in merged["pending"]], [(i["check"], i["source"], i["state"]) for i in merged["items"][1:]],
         (run / "coverage.txt").read_text().strip().splitlines()[-1] == merged["line"]),
        (0, "Coverage: 2 of 3 checks ran; 1 need you (CS-17); 0 need a resource this machine lacks (none).", ["TS-43"],
         [("TS-61", "helper:content", "ran"), ("CS-17", "helper:content", "not-obtained")], True))
    (run / "bad.json").write_text(json.dumps({"area": "x", "notObtained": [{"check": "CS-17", "tried": [], "needs": "operator: y"}]}))
    before = (run / "coverage.json").read_text()
    bad = subprocess.run([sys.executable, "-I", sys.argv[1] + "/coverage.py", "merge", str(run), str(run / "bad.json")],
                         capture_output=True, text=True)
    row("merge refuses a malformed return with exit 2 and leaves coverage.json as it was",
        (bad.returncode, (run / "coverage.json").read_text() == before), (2, True))

own, others = cov.page_budget([
    "https://claims-org.example/", "https://claims-org.example/", "https://www.claims-org.example/a",
    "https://claims-org.example/b?x=1", "https://www.bing.com/search?q=site%3Aclaims-org.example",
    "https://www.bing.com/search?q=site%3Aapp.claims-org.example", "", "https://app.claims-org.example/",
], "www.claims-org.example")
row("the own-site budget counts each address once across the www/apex pair", own, 3)
row("another host's reads count against that host", others, {"bing.com": 2, "app.claims-org.example": 1})

sys.exit(1 if failed else 0)
PY
echo "all coverage rows pass"
