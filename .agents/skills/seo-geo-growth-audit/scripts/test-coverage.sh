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
    "findings": [{"rule": "REND-01", "id": "C-001", "title": "1 page(s) have almost no content in the server HTML"},
                 {"rule": "REND-01", "id": "C-002", "title": "2 page(s) render other links"}],
    "passed": [{"rule": "AI-03"}],
    "notes": ["PERF-01: PageSpeed was asked for 5 pages.", "Public origin https://claims-org.example was mapped."],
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
row("a finding is not ran by itself: each is pending with its id and title, and its rule's notChecked adds no item",
    ([i for i in items if i.get("engineRule") == "REND-01"],
     [(p["engineFinding"], p["engineRule"], p["reason"]) for p in pending if p.get("engineFinding")]),
    ([], [("C-001", "REND-01", "1 page(s) have almost no content in the server HTML"),
          ("C-002", "REND-01", "2 page(s) render other links")]))
row("each crawl note is pending, under the mapped ID of the engine rule it names, else none",
    [(p["check"], p["source"]) for p in pending if p["source"] == "engine-note"],
    [("PF-17", "engine-note"), (None, "engine-note")])
row("a pass ran", by["AI-03"]["state"], "ran")
row("\"Doesn't apply\" is not-applicable", by["SHOP-01"]["state"], "not-applicable")
row("an owner ruling in the reason is ruled-out", by["GEO-01"]["state"], "ruled-out")
row("a profile ruling on our mapped ID is ruled-out, whatever the reason says",
    (by["META-07"]["state"], by["META-07"]["check"]), ("ruled-out", "GE-16"))
row("a missing key is not-obtained, needs the operator, under our mapped ID",
    (by["PERF-01"]["state"], by["PERF-01"]["check"], by["PERF-01"]["needs"].split(":")[0]), ("not-obtained", "PF-17", "operator"))
row("each not-obtained `tried` quotes the command in a code span",
    by["PERF-01"]["tried"][0].startswith("`%s` → " % CMD), True)
row("Googlebot's own addresses are a vantage point", by["CRAWL-09"]["needs"].split(":")[0], "vantage")
row("outside checks left off for a local site need the deployed site, not a PageSpeed key",
    cov.classify("Outside checks are off. With the owner's go-ahead, --outside fetches real-user speed data from Google PageSpeed Insights", None),
    ("not-obtained", "vantage: the deployed site: outside checks run only against a public address"))
row("a judgement from evidence already held waits for a helper",
    [p["engineRule"] for p in pending if p["source"] == "engine" and not p.get("engineFinding")], ["LINK-03"])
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
op = {"check": "PF-19", "source": "engine", "state": "not-obtained", "tried": ["`x` → 429"], "needs": "operator: a key"}
vp = {"check": "TS-54", "source": "probe:index-status", "state": "not-obtained", "tried": ["`y` → wall"], "needs": "vantage: a US address"}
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

two = {"passed": [{"rule": "PERF-03"}], "notChecked": [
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

step = cov.failed_step(["PF-17", "TS-01"], "engine", CMD, "exit 3", "operator: the crawl rerun", {"PF-17": "PERF-01"})
row("a failed step gives one not-obtained item per check, naming the command and its exit",
    [(i["check"], i["tried"][0], i.get("engineRule")) for i in step],
    [("PF-17", "`%s` → exit 3" % CMD, "PERF-01"), ("TS-01", "`%s` → exit 3" % CMD, None)])
for item in step:
    cov.check_item(item)

import json, subprocess, tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as tmp:
    run = Path(tmp)
    helpers_md = run / "helpers.md"
    helpers_md.write_text("# Helpers\n\n## Area 1: crawl\n\n```\nReference files: references/technical-seo.md (TS-01 to TS-02).\n```\n\n"
                          "## Area 2: render\n\nReference files: none.\n\n"
                          "## Area 3: content\n\n```\nReference files: references/technical-seo.md (TS-61); references/content-systems.md (CS-17); engine-map.md rows LINK and TOOL-06 to TOOL-12.\n```\n")
    row("each area's checks come from its Reference files line, ranges expanded, engine rule names left out",
        cov.area_checks(helpers_md.read_text()), {"crawl": ["TS-01", "TS-02"], "render": [], "content": ["TS-61", "CS-17"]})
    base = [{"check": "TS-13", "source": "engine", "state": "ran", "evidence": "seo-crawl.json#/pages"}]
    pend = [{"check": "LINK-03", "source": "engine", "reason": "Needs a read of the related-content code.", "engineRule": "LINK-03"},
            {"check": "TS-43", "source": "quick-audit", "reason": "favicon not checked"},
            {"check": "TS-61", "source": "engine", "engineFinding": "C-011", "engineRule": "LINK-02", "reason": "Orphan pages"},
            {"check": None, "source": "engine-note", "note": "Public origin was mapped."}]
    (run / "coverage.json").write_text(json.dumps({"run": {}, "areas": ["content"], "items": base, "pending": pend,
                                                    "totals": cov.totals(base), "line": cov.coverage_line(base)}))
    ret = {"area": "content",
           "findings": [{"check": "TS-61", "engineRule": "LINK-03", "engineFinding": "C-011", "severity": "Marginal", "owner": "agent",
                         "title": "t", "evidence": [{"file": "app/related.ts", "line": 4}]}],
           "passes": [], "notApplicable": [], "ruledOut": [], "acceptedExceptions": [],
           "rejected": [{"note": "Public origin was mapped.", "check": "TS-61", "evidence": "seo-crawl.json#/notes: a local build"}],
           "notObtained": [{"check": "CS-17", "what": "w", "tried": ["`jq .pages seo-crawl.json` → no cost text"], "needs": "operator: the price list"}],
           "pagesFetched": 0}
    merge = lambda *paths: subprocess.run([sys.executable, "-I", sys.argv[1] + "/coverage.py", "merge", str(run)]
                                          + [str(p) for p in paths] + ["--helpers", str(helpers_md)], capture_output=True, text=True)
    short = dict(ret, findings=[], notObtained=[])
    (run / "short.json").write_text(json.dumps(short))
    before = (run / "coverage.json").read_text()
    gaps = merge(run / "short.json")
    row("merge fails naming a pending engine finding no return names and each area check the area's return leaves out, writing nothing",
        (gaps.returncode, gaps.stdout.strip().splitlines(), (run / "coverage.json").read_text() == before),
        (1, ["engine finding C-011 (LINK-02, Orphan pages) is in no helper's return",
             "helper content leaves out 1 of its area's checks: CS-17"], True))
    (run / "ret.json").write_text(json.dumps(ret))
    done = merge(run / "ret.json")
    merged = json.loads((run / "coverage.json").read_text())
    row("merge folds a complete return in, settles the finding, the note and the judgement it answered, and prints the new line last",
        (done.returncode, done.stdout.strip().splitlines()[-1] if done.stdout.strip() else done.stderr,
         [p["check"] for p in merged["pending"]],
         [(i["check"], i["source"], i["state"], i.get("outcome")) for i in merged["items"][1:]],
         (run / "coverage.txt").read_text().strip().splitlines()[-1] == merged["line"]),
        (0, "Coverage: 2 of 3 checks ran; 1 need you (CS-17); 0 need a resource this machine lacks (none).", ["TS-43"],
         [("TS-61", "helper:content", "ran", "finding"), ("TS-61", "helper:content", "ran", "rejected"),
          ("CS-17", "helper:content", "not-obtained", None)], True))
    (run / "bad.json").write_text(json.dumps({"area": "content", "notObtained": [{"check": "CS-17", "tried": [], "needs": "operator: y"}]}))
    before = (run / "coverage.json").read_text()
    bad = merge(run / "bad.json")
    row("merge refuses a malformed return with exit 2 and leaves coverage.json as it was",
        (bad.returncode, (run / "coverage.json").read_text() == before), (2, True))

    exc = cov.helper_items({"area": "trust", "acceptedExceptions": [
        {"check": "TS-28", "engineFinding": None, "ruling": "inline scripts allowed", "source": "next.config.ts:28", "sourceKind": "code-comment"},
        {"check": "TS-53", "engineFinding": None, "ruling": "no security.txt", "source": "owner, 2026-12-01", "sourceKind": "owner-ruling"}]})
    row("an accepted exception resting on a code comment is a finding; one on the owner's ruling is an accepted exception",
        [i["outcome"] for i in exc], ["finding", "accepted-exception"])
    row("a not-obtained SI-01 also names the lead's web search of the picked target phrases",
        cov.with_lead_steps([{"check": "SI-01", "source": "probe:gsc", "state": "not-obtained", "tried": ["`x` → y"],
                              "needs": "operator: a Search Console key"}])[0]["needs"],
        "operator: a Search Console key; or the lead's web search of each picked target phrase (search-intent.md SI-01)")

    (run / "helpers").mkdir()
    (run / "helpers" / "content.json").write_text(json.dumps(dict(ret, notObtained=[
        {"check": "CS-17", "tried": ["`x` → y"], "needs": "operator: the price list"},
        {"check": "PF-23", "tried": ["`x` → y"], "needs": "vantage: a browser in the US"}])))
    (run / "seo-crawl.json").write_text(json.dumps({"findings": [{"id": "C-011", "rule": "LINK-02"}, {"id": "C-012", "rule": "META-01"}]}))
    report = run / "report.md"
    report.write_text("# Audit\n\n## Orphan pages\n\nC-011, TS-61 ...\n\n## What is healthy\n\n- TS-61 links are fine\n\n## Not obtained\n\n- CS-17\n")
    (run / "merge.json").write_text(json.dumps({"entries": [
        {"from": "engine:C-011", "to": "report:Orphan pages"},
        {"from": "helper:content:finding:TS-61", "to": "merged:engine:C-011"},
        {"from": "helper:content:notObtained:CS-17", "to": "report:Not obtained"},
        {"from": "helper:content:notObtained:PF-23", "to": "report:Speed in the US"}]}))
    check = lambda: subprocess.run([sys.executable, "-I", sys.argv[1] + "/coverage.py", "check", str(run), str(report)],
                                   capture_output=True, text=True)
    refused = check()
    row("check names every unmerged engine finding, missing heading, finding called healthy and vantage need left out",
        (refused.returncode, sorted(refused.stdout.strip().splitlines())),
        (1, sorted(["no merge entry for engine:C-012",
                    "merge entry helper:content:notObtained:PF-23 names a heading the report lacks: Speed in the US",
                    "\"What is healthy\" names TS-61, which a helper returned as a finding",
                    "PF-23 is not-obtained and is not in \"Not obtained\""])))
    report.write_text("# Audit\n\n## Orphan pages\n\nC-011, TS-61 ...\n\n## Titles\n\nC-012 ...\n\n## What is healthy\n\n- TS-13 fine\n\n"
                      "## Not obtained\n\n- CS-17\n- PF-23\n\n### Speed in the US\n\nPF-23 ...\n")
    entries = json.loads((run / "merge.json").read_text())["entries"] + [{"from": "engine:C-012", "to": "report:Titles"}]
    (run / "merge.json").write_text(json.dumps({"entries": entries}))
    passed = check()
    row("check prints `merge check: ok` when every item is accounted for", (passed.returncode, passed.stdout.strip()), (0, "merge check: ok"))

# Final review rows: each names its review item.
with tempfile.TemporaryDirectory() as tmp:
    run = Path(tmp)
    helpers_md = run / "helpers.md"
    helpers_md.write_text("## Area 1: crawl\n\nReference files: x (TS-01).\n\n## Area 2: render\n\nReference files: none.\n\n"
                          "## Area 3: content\n\nReference files: x (TS-61).\n")
    content = {"area": "content", "passes": [{"check": "TS-61", "evidence": [{"url": "https://claims-org.example/"}]}]}
    (run / "content.json").write_text(json.dumps(content))
    merge_run = lambda data: ((run / "coverage.json").write_text(json.dumps(data)), subprocess.run(
        [sys.executable, "-I", sys.argv[1] + "/coverage.py", "merge", str(run), str(run / "content.json"), "--helpers", str(helpers_md)],
        capture_output=True, text=True))[1]
    done = merge_run({"run": {"mode": "audit"}, "areas": ["crawl", "content"], "items": [], "pending": []})
    row("item 1: merge fails naming each area the run requires that sent no return",
        (done.returncode, done.stdout.strip().splitlines()), (1, ["helper area crawl sent no return"]))
    done = merge_run({"run": {"mode": "audit"}, "items": [], "pending": []})
    row("item 1: a coverage.json that names no areas requires the seven website areas",
        (done.returncode, done.stdout.strip().splitlines()),
        (1, ["helper area %s sent no return" % a for a in ("crawl", "render", "schema", "ai", "analytics", "trust")]))

def check_problems(entries, report, returns=(), findings=(), items=(), run_info=None, pending=()):
    with tempfile.TemporaryDirectory() as tmp:
        run = Path(tmp)
        (run / "helpers").mkdir()
        for ret in returns:
            (run / "helpers" / (ret["area"] + ".json")).write_text(json.dumps(ret))
        (run / "seo-crawl.json").write_text(json.dumps({"findings": list(findings)}))
        (run / "coverage.json").write_text(json.dumps({"run": run_info or {"mode": "audit"}, "items": list(items), "pending": list(pending)}))
        (run / "merge.json").write_text(json.dumps({"entries": entries}))
        (run / "report.md").write_text(report)
        done = subprocess.run([sys.executable, "-I", sys.argv[1] + "/coverage.py", "check", str(run), str(run / "report.md")],
                              capture_output=True, text=True)
        return done.returncode, sorted(done.stdout.strip().splitlines())

REPORT = "# Audit\n\n## Orphan pages\n\nNo check named here.\n\n## Titles\n\nC-002: titles repeat.\n\n## Not obtained\n\n- none\n"
row("item 2: a report: entry needs its check or engine finding id inside that heading's section",
    check_problems([{"from": "engine:C-001", "to": "report:Orphan pages"}, {"from": "engine:C-002", "to": "report:Titles"}],
                   REPORT, findings=[{"id": "C-001", "rule": "LINK-02"}, {"id": "C-002", "rule": "META-01"}]),
    (1, ["merge entry engine:C-001 goes to \"Orphan pages\", whose section does not name C-001"]))
row("item 2: a merged: entry must name another entry's from that resolves to report:",
    check_problems([{"from": "engine:C-002", "to": "report:Titles"}, {"from": "engine:C-001", "to": "merged:engine:C-009"},
                    {"from": "engine:C-003", "to": "merged:engine:C-003"}],
                   REPORT, findings=[{"id": "C-001", "rule": "META-01"}, {"id": "C-002", "rule": "META-01"}, {"id": "C-003", "rule": "META-01"}]),
    (1, sorted(["merge entry engine:C-001 is merged into engine:C-009, which does not reach a report heading",
                "merge entry engine:C-003 is merged into engine:C-003, which does not reach a report heading"])))
vantage_item = {"check": "PF-15", "source": "probe:vantage", "state": "not-obtained", "tried": ["`GET x` → PK"], "needs": "vantage: a browser in US"}
bing_item = {"check": "OL-01", "source": "probe:bing", "state": "not-obtained", "tried": ["`x` → none"], "needs": "operator: exports"}
row("item 3: check requires every not-obtained check in coverage.json under \"Not obtained\"",
    check_problems([], "# Audit\n\n## Not obtained\n\n- PF-15 needs a browser in the US\n", items=[vantage_item, bing_item]),
    (1, ["OL-01 is not-obtained and is not in \"Not obtained\""]))
row("item 10: the TOOL-06 to TOOL-12 rules are the analytics area's, not content's",
    ([r for r in ("TOOL-06", "TOOL-09", "TOOL-12") if cov.in_topic(r, "content")],
     [r for r in ("TOOL-06", "TOOL-09", "TOOL-12") if cov.in_topic(r, "analytics")]),
    ([], ["TOOL-06", "TOOL-09", "TOOL-12"]))
row("item 10: check in a topic run requires entries only for that topic's engine findings",
    check_problems([], "# Audit\n\n## Not obtained\n", findings=[{"id": "C-001", "rule": "SCHEMA-01"}, {"id": "C-002", "rule": "META-01"}],
                   run_info={"mode": "topic", "topic": "schema"}),
    (1, ["no merge entry for engine:C-001"]))
for tried in ("`x` — y", "`x`"):
    try:
        cov.check_item({"check": "TS-01", "source": "engine", "state": "not-obtained", "tried": [tried], "needs": "operator: y"})
        row("item 11: a tried entry not in the form `<command>` → <result> is refused: %r" % tried, "accepted", "refused")
    except ValueError:
        row("item 11: a tried entry not in the form `<command>` → <result> is refused: %r" % tried, "refused", "refused")
row("item 11: the engine's tried reads `<command>` → <reason>",
    cov.engine_items({"notChecked": [{"rule": "PERF-01", "reason": "PageSpeed answered 429 without a key; set PSI_API_KEY."}]},
                     {}, {}, "node seo-crawl.mjs", False)[0][0]["tried"],
    ["`node seo-crawl.mjs` → PageSpeed answered 429 without a key; set PSI_API_KEY."])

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
