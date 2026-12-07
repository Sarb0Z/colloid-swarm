"""Coverage for one audit run: every check in one of four states, the totals and the coverage line.

Pure functions over parsed data; collect.py reads the files and writes the results. Run as
`python3 -I coverage.py merge <run folder> <run>/helpers/<area>.json...` it folds the area helpers'
returns into the run's coverage.json and coverage.txt, failing while any engine finding, crawl note or
area check is unaccounted for, and prints the new coverage line last; `coverage.py check <run folder>
<report.md>` holds the report against the lead's <run>/merge.json (see main). The states and
the item shape are references/evidence.md's: `ran`, `not-applicable`, `ruled-out`, and `not-obtained`
with `tried` (each way, a command in a code span with its result) and `needs` (`operator:`, `money:`,
`vantage:` or `restart:`).

A reason that names no outside resource is a judgement a helper or the lead makes from evidence the
run already holds (read the related-content code, put one URL through the Rich Results Test). It is
listed under `pending` with its reason instead of being forced into a state; the lead settles it.
"""
import json
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit

STATES = ("ran", "not-applicable", "ruled-out", "not-obtained")
NEEDS = ("operator", "money", "vantage", "restart")

NOT_APPLICABLE = re.compile(r"^\s*(doesn'?t|does not|do not|don'?t) apply\b|\bnot applicable\b", re.I)
RULED_OUT = re.compile(r"^\s*ruled out by the owner\b", re.I)
# The first pattern that matches a reason names what it needs. The text after the kind is the item's
# `needs`, so it reads as the ask the lead puts to the operator.
NEEDS_RULES = (
    (r"Outside checks are off|outside checks", "vantage", "the deployed site: outside checks run only against a public address"),
    (r"PSI_API_KEY|PageSpeed", "operator", "a free PageSpeed Insights API key as PSI_API_KEY in seo-audit/.env"),
    (r"CRUX_API_KEY|speed trend", "operator", "a free CrUX API key as CRUX_API_KEY in seo-audit/.env"),
    (r"Search Console|URL Inspection|query data", "operator",
     "a Search Console service account file named by GSC_SERVICE_ACCOUNT_JSON in seo-audit/.env"),
    (r"--banned|--verify|claim lists", "operator", "the profile's banned and verify claim lists"),
    (r"--urls|redirect list|old site", "operator", "the old site's URL list, or the host's redirect rules file"),
    (r"ask the owner|content plan", "operator", "the owner's answer or the content plan"),
    (r"Google's IP addresses|CDN or WAF|firewall|isn't visible locally", "vantage",
     "a request from Google's own addresses: Search Console's URL Inspection live test"),
    (r"once the site is live|deployed site|build folder has no", "vantage", "the deployed site"),
    (r"paid|subscription|credits", "money", "a paid plan"),
    (r"restart", "restart", "a session restart"),
)
NEEDS_COMPILED = tuple((re.compile(p, re.I), kind, text) for p, kind, text in NEEDS_RULES)

# What collect.py never runs on another's site (--other: --polite only, no --outside, --check-live,
# --outbound-links or Googlebot comparison): the engine's reason for each of those rules.
OTHER_SITE_HELD = re.compile(r"Outside checks are off|--outside|--check-live|--outbound-links|--ai-bot-probe|"
                             r"behaviou?r toward Googlebot|Googlebot comparison|isn't visible locally", re.I)
OTHER_SITE_RULING = "policy: not run on a site the operator does not own"

QUICK_LINE = re.compile(r"^\[(PASS|FAIL|WARN|SKIP|DATA)\] ([A-Z]{2}-\d+) - (.*)$")
QUICK_NOT_APPLICABLE = re.compile(r"^no .*\b(detected|found)\b|\babsent \(optional\)|\bnothing to compare\b", re.I)

# Topic mode's topics are the nine helper areas (references/helpers.md, Areas 1-9): the engine rule prefixes or
# full rule IDs each area reads, and the probes each area runs. Channels and app stores have no engine rules.
TOPICS = {
    "crawl": ["CRAWL-", "MAP-", "URL-"],
    "render": ["REND-", "PERF-"],
    "content": ["META-", "CONTENT-", "LINK-", "INTENT-", "BLOG-", "SVC-", "TOOL-01", "TOOL-02", "TOOL-03", "TOOL-04", "TOOL-05"],
    "schema": ["SCHEMA-", "MEDIA-", "LOCAL-", "SHOP-"],
    "ai": ["AI-", "MAP-06", "MAP-07"],
    "analytics": ["LAUNCH-04", "TRUST-03"] + ["TOOL-%02d" % n for n in range(6, 13)],
    "trust": ["TRUST-"],
    "channels": [],
    "stores": [],
}
TOPIC_PROBES = {"crawl": ("hosts", "index-status"), "analytics": ("third-parties",), "trust": ("dns-email",)}
APPLICABLE = ("ran", "not-obtained")
YOU, LACK = ("operator", "money"), ("vantage", "restart")


def classify(reason, ruled):
    """(state, needs) for a reason the engine or a script gave for not judging a check.

    ruled: the owner's ruling from the profile for this check, or None. needs is None unless the
    state is not-obtained; state is None for a judgement left to a helper or the lead."""
    if ruled:
        return "ruled-out", None
    if RULED_OUT.search(reason):
        return "ruled-out", None
    if NOT_APPLICABLE.search(reason):
        return "not-applicable", None
    for pattern, kind, text in NEEDS_COMPILED:
        if pattern.search(reason):
            return "not-obtained", "%s: %s" % (kind, text)
    return None, None


def engine_map(markdown):
    """Engine rule -> our first check ID, from references/engine-map.md's tables."""
    found = {}
    for line in markdown.splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) >= 3 and re.match(r"^[A-Z]+-\d+$", cells[0]):
            ours = re.findall(r"\b[A-Z]{2}-\d+\b", cells[2])
            if ours:
                found[cells[0]] = ours[0]
    return found


def _item(check, source, state, engine_rule=None, **fields):
    item = {"check": check, "source": source, "state": state}
    if engine_rule:
        item["engineRule"] = engine_rule
    item.update(fields)
    return item


def _resolve(check, source, reason, tried, ruled, engine_rule, evidence):
    state, needs = classify(reason, ruled)
    if state is None:
        return None, {"check": check, "source": source, "reason": reason, **({"engineRule": engine_rule} if engine_rule else {})}
    if state == "ruled-out":
        return _item(check, source, state, engine_rule, ruling=ruled or reason), None
    if state == "not-applicable":
        return _item(check, source, state, engine_rule, evidence=evidence or reason), None
    return _item(check, source, state, engine_rule, tried=[tried], needs=needs), None


ENGINE_RULE = re.compile(r"\b[A-Z]{2,}-\d{2}\b")


def engine_items(crawl, mapping, rulings, command, other_site):
    """(items, pending) from a seo-crawl.json. A rule with a pass ran. Every finding and every crawl note
    is pending until a helper settles it (`merge`): a finding as {check, source "engine", engineFinding,
    engineRule, reason: its title}, a note as {check: the mapped ID of the first engine rule it names, or
    None; source "engine-note"; note}. A notChecked rule with no finding or pass is classified by its
    reason. command is the crawl's command line, quoted in each `tried`. On a site the operator does not
    own (other_site), a rule the run holds back by design is ruled out by policy."""
    items, pending, judged = [], [], set()
    for entry in crawl.get("passed") or []:
        rule = entry.get("rule") if isinstance(entry, dict) else None
        if rule and rule not in judged:
            judged.add(rule)
            items.append(_item(mapping.get(rule, rule), "engine", "ran", rule, evidence="seo-crawl.json#/passed"))
    for entry in crawl.get("findings") or []:
        rule = entry.get("rule") if isinstance(entry, dict) else None
        if not rule:
            continue
        judged.add(rule)
        pending.append({"check": mapping.get(rule, rule), "source": "engine", "engineFinding": entry.get("id"),
                        "engineRule": rule, "reason": str(entry.get("title") or "")})
    for note in crawl.get("notes") or []:
        named = ENGINE_RULE.search(str(note))
        pending.append({"check": mapping.get(named.group(0)) if named else None, "source": "engine-note",
                        "note": str(note)})
    for entry in crawl.get("notChecked") or []:
        rule, reason = entry.get("rule"), str(entry.get("reason") or "")
        if not rule or rule in judged:
            continue
        judged.add(rule)
        check = mapping.get(rule, rule)
        if other_site and OTHER_SITE_HELD.search(reason):
            items.append(_item(check, "engine", "ruled-out", rule, ruling=OTHER_SITE_RULING))
            continue
        item, wait = _resolve(check, "engine", reason, "`%s` → %s" % (command, reason),
                              rulings.get(check) or rulings.get(rule), rule, None)
        items.extend([item] if item else [])
        pending.extend([wait] if wait else [])
    return items, pending


def quick_items(text, rulings, command):
    """(items, pending) from quick-audit.txt: an ID with any PASS, FAIL, WARN or DATA line ran; an ID
    with only SKIP lines is classified by its first SKIP's detail."""
    lines = {}
    for number, line in enumerate(text.splitlines(), 1):
        m = QUICK_LINE.match(line.strip())
        if m:
            lines.setdefault(m.group(2), []).append((number, m.group(1), m.group(3)))
    items, pending = [], []
    for check, rows in lines.items():
        judged = [r for r in rows if r[1] != "SKIP"]
        if judged:
            items.append(_item(check, "quick-audit", "ran", evidence="quick-audit.txt:%d" % judged[0][0]))
            continue
        number, _status, detail = rows[0]
        if QUICK_NOT_APPLICABLE.search(detail) and not rulings.get(check):
            items.append(_item(check, "quick-audit", "not-applicable", evidence="quick-audit.txt:%d %s" % (number, detail)))
            continue
        item, wait = _resolve(check, "quick-audit", detail, "`%s` → SKIP: %s" % (command, detail),
                              rulings.get(check), None, None)
        items.extend([item] if item else [])
        pending.extend([wait] if wait else [])
    return items, pending


# Each way tried: the command in a code span, an arrow, and what it gave (the contract's not-obtained form).
TRIED_FORM = re.compile(r"^`[^`]+` → \S")


def check_item(item):
    """The item itself when it is well formed; ValueError naming what is wrong otherwise."""
    state = item.get("state")
    if state not in STATES or not item.get("check") or not item.get("source"):
        raise ValueError("coverage item needs check, source and one of %s: %r" % (", ".join(STATES), item))
    if state == "not-obtained":
        tried, needs = item.get("tried"), str(item.get("needs") or "")
        if not tried or not all(isinstance(t, str) and TRIED_FORM.match(t) for t in tried):
            raise ValueError("a not-obtained item needs each `tried` entry in the form `<command>` → <its result>: %r" % item)
        if needs.split(":", 1)[0] not in NEEDS:
            raise ValueError("a not-obtained item's needs starts with one of %s: %r" % (", ".join(NEEDS), item))
    elif state == "ruled-out" and not item.get("ruling"):
        raise ValueError("a ruled-out item carries its ruling: %r" % item)
    elif state in ("ran", "not-applicable") and not item.get("evidence"):
        raise ValueError("a %s item carries its evidence: %r" % (state, item))
    return item


def failed_step(checks, source, command, result, needs, engine_rules=None):
    """One not-obtained item per check a failed step would have produced. result is `exit <n>` or the parse
    error; engine_rules maps each check to its engine rule when the step was the engine crawl."""
    return [_item(check, source, "not-obtained", (engine_rules or {}).get(check),
                  tried=["`%s` → %s" % (command, result)], needs=needs) for check in checks]


def _need_kind(item):
    return item["needs"].split(":", 1)[0]


def check_states(items):
    """{check: (state, needs kind or None)} in first-seen order. A check ran only when every item for it that
    could apply ran; one not-obtained item makes it not-obtained (its kind the operator's or money's when any
    item needs those, so it is asked for once). A check with no applicable item is ruled-out when any item
    rules it out, else not-applicable."""
    grouped = {}
    for item in items:
        grouped.setdefault(item["check"], []).append(item)
    states = {}
    for check, group in grouped.items():
        missing = [i for i in group if i["state"] == "not-obtained"]
        if missing:
            kinds = [_need_kind(i) for i in missing]
            states[check] = ("not-obtained", next((k for k in kinds if k in YOU), kinds[0]))
        elif any(i["state"] == "ran" for i in group):
            states[check] = ("ran", None)
        elif any(i["state"] == "ruled-out" for i in group):
            states[check] = ("ruled-out", None)
        else:
            states[check] = ("not-applicable", None)
    return states


def totals(items):
    """Distinct checks in each state, and the not-obtained ones by what they need."""
    out = {"ran": 0, "notApplicable": 0, "ruledOut": 0, "notObtained": {k: 0 for k in NEEDS}}
    for state, kind in check_states(items).values():
        if state == "not-obtained":
            out["notObtained"][kind] += 1
        else:
            out[{"ran": "ran", "not-applicable": "notApplicable", "ruled-out": "ruledOut"}[state]] += 1
    return out


def coverage_line(items):
    """The line the report quotes, counting distinct checks: ran of applicable; what needs the operator; what
    this machine lacks. Each check ID is listed once."""
    states = check_states(items)
    applicable = [c for c, (state, _k) in states.items() if state in APPLICABLE]
    ran = sum(1 for c in applicable if states[c][0] == "ran")
    you = [c for c in applicable if states[c][0] == "not-obtained" and states[c][1] in YOU]
    lack = [c for c in applicable if states[c][0] == "not-obtained" and states[c][1] in LACK]
    return "Coverage: %d of %d checks ran; %d need you (%s); %d need a resource this machine lacks (%s)." % (
        ran, len(applicable), len(you), ", ".join(you) or "none", len(lack), ", ".join(lack) or "none")


def coverage_text(items, pending):
    rows = []
    for i in items:
        detail = i.get("evidence") or i.get("ruling") or "%s; tried %s" % (i.get("needs"), "; ".join(i.get("tried") or []))
        rows.append("%-14s %-8s %-20s %s" % (i["state"], i["check"], i["source"], detail))
    for p in pending:
        rows.append("%-14s %-8s %-20s %s" % ("pending", p.get("check") or "-", p["source"],
                                             p.get("reason") or p.get("note") or ""))
    rows.append(coverage_line(items))
    return "\n".join(rows) + "\n"


# A not-obtained item for one of these checks also names the lead's own way to obtain it.
LEAD_STEPS = {"SI-01": "or the lead's web search of each picked target phrase (search-intent.md SI-01)"}


def with_lead_steps(items):
    """The items, each not-obtained one for a check in LEAD_STEPS with that step added to its needs once."""
    for item in items:
        step = LEAD_STEPS.get(item["check"])
        if step and item["state"] == "not-obtained" and step not in item["needs"]:
            item["needs"] = "%s; %s" % (item["needs"], step)
    return items


# Helper areas, in references/helpers.md's order (Area 1 is crawl ... Area 9 is stores): a return's `area`.
AREAS = tuple(TOPICS)
# The areas every website audit needs a return from; channels and stores join when collect.py knows they apply.
WEBSITE_AREAS = AREAS[:7]
AREA_HEADING = re.compile(r"^## Area (\d+):", re.M)
AREA_FILES = re.compile(r"^(?:Reference files|Skill and files):(.*)$", re.M)
CHECK_RANGE = re.compile(r"\b([A-Z]{2})-(\d+)(?: to \1-(\d+))?")
ACCEPTED_KINDS = ("owner-ruling", "code-comment", "draft-profile")


def area_checks(markdown):
    """{area slug: [check IDs]} from references/helpers.md: the IDs and ranges each area's "Reference files"
    (or "Skill and files") line names, ranges expanded with their digits' width kept."""
    found = {}
    parts = AREA_HEADING.split(markdown)
    for number, body in zip(parts[1::2], parts[2::2]):
        line = AREA_FILES.search(body)
        ids = []
        for prefix, start, end in CHECK_RANGE.findall(line.group(1) if line else ""):
            width = len(start)
            for n in range(int(start), int(end or start) + 1):
                ids.append("%s-%0*d" % (prefix, width, n))
        found[AREAS[int(number) - 1]] = list(dict.fromkeys(ids))
    return found


def _evidence_text(entries):
    for entry in entries if isinstance(entries, list) else []:
        if isinstance(entry, dict) and entry.get("url"):
            return str(entry["url"])
        if isinstance(entry, dict) and entry.get("file"):
            return "%s:%s" % (entry["file"], entry.get("line", ""))
    return None


BUCKETS = ("findings", "passes", "acceptedExceptions", "rejected", "notApplicable", "ruledOut", "notObtained")


def helper_items(ret):
    """The coverage items of one helper return (references/evidence.md, "Helper return format"). A finding,
    a pass, an accepted exception and a rejected engine finding ran their check, told apart by `outcome`; an
    accepted exception resting on a code comment or the draft profile is a finding, never a pass. ValueError
    names a malformed entry."""
    area = ret.get("area") if isinstance(ret, dict) else None
    if not area:
        raise ValueError("a helper return needs its area: %r" % (ret,))
    source, items = "helper:%s" % area, []

    def add(entry, state, **fields):
        if not isinstance(entry, dict) or not entry.get("check"):
            raise ValueError("helper %s: an entry needs its check: %r" % (area, entry))
        extra = {k: entry[k] for k in ("engineFinding", "note") if entry.get(k)}
        items.append(check_item(_item(entry["check"], source, state, entry.get("engineRule"), **fields, **extra)))

    for entry in ret.get("findings") or []:
        add(entry, "ran", outcome="finding", evidence=_evidence_text(entry.get("evidence") if isinstance(entry, dict) else None))
    for entry in ret.get("passes") or []:
        add(entry, "ran", outcome="pass", evidence=_evidence_text(entry.get("evidence") if isinstance(entry, dict) else None))
    for entry in ret.get("acceptedExceptions") or []:
        kind = entry.get("sourceKind") if isinstance(entry, dict) else None
        if kind not in ACCEPTED_KINDS or not entry.get("ruling"):
            raise ValueError("helper %s: an accepted exception needs a ruling and a sourceKind of %s: %r"
                             % (area, ", ".join(ACCEPTED_KINDS), entry))
        add(entry, "ran", outcome="accepted-exception" if kind == "owner-ruling" else "finding",
            evidence=entry.get("source"), exception=entry["ruling"], sourceKind=kind)
    for entry in ret.get("rejected") or []:
        add(entry, "ran", outcome="rejected", evidence=entry.get("evidence") if isinstance(entry, dict) else None)
    for entry in ret.get("notApplicable") or []:
        add(entry, "not-applicable", evidence=entry.get("evidence") if isinstance(entry, dict) else None)
    for entry in ret.get("ruledOut") or []:
        add(entry, "ruled-out", ruling=entry.get("ruling") if isinstance(entry, dict) else None)
    for entry in ret.get("notObtained") or []:
        add(entry, "not-obtained", tried=entry.get("tried") if isinstance(entry, dict) else None,
            needs=entry.get("needs") if isinstance(entry, dict) else None)
    return items


def merge_gaps(pending, returns, areas, required):
    """Each reason the returns cannot settle the run, as a line: an area the run requires that sent no return,
    a pending engine finding or crawl note that no bucket of any return names, an area return that leaves out
    a check its area lists, an unknown area."""
    sent = {ret.get("area") for ret in returns}
    gaps = ["helper area %s sent no return" % a for a in required if a not in sent]
    named = [e for ret in returns for key in BUCKETS for e in ret.get(key) or [] if isinstance(e, dict)]
    findings = {e["engineFinding"] for e in named if e.get("engineFinding")}
    notes = {str(e["note"]).strip() for e in named if e.get("note")}
    for p in pending:
        if p.get("engineFinding") and p["engineFinding"] not in findings:
            gaps.append("engine finding %s (%s, %s) is in no helper's return" % (p["engineFinding"], p.get("engineRule"), p.get("reason")))
        elif p.get("source") == "engine-note" and str(p.get("note")).strip() not in notes:
            gaps.append("crawl note is in no helper's return: %s" % p.get("note"))
    for ret in returns:
        area = ret.get("area")
        if area not in areas:
            gaps.append("helper return for an unknown area %r (areas: %s)" % (area, ", ".join(AREAS)))
            continue
        given = {e.get("check") for key in BUCKETS for e in ret.get(key) or [] if isinstance(e, dict)}
        missing = [c for c in areas[area] if c not in given]
        if missing:
            gaps.append("helper %s leaves out %d of its area's checks: %s" % (area, len(missing), ", ".join(missing)))
    return gaps


def merge(data, returns, areas):
    """(coverage.json's data with every helper return folded in, gaps). The returns' items are added and every
    pending item they settle is removed: an engine finding or crawl note a bucket names, or a judgement item
    whose check or engine rule a return covers. With any gap (merge_gaps) the data comes back unchanged."""
    pending = data.get("pending") or []
    added = with_lead_steps([i for ret in returns for i in helper_items(ret)])
    gaps = merge_gaps(pending, returns, areas, data.get("areas") or WEBSITE_AREAS)
    if gaps:
        return data, gaps
    checks = {i["check"] for i in added}
    rules = {i["engineRule"] for i in added if i.get("engineRule")}
    items = list(data.get("items") or []) + added
    left = [p for p in pending if not p.get("engineFinding") and p.get("source") != "engine-note"
            and p.get("check") not in checks and not (p.get("engineRule") and p["engineRule"] in rules)]
    return dict(data, items=items, pending=left, totals=totals(items), line=coverage_line(items)), []


def in_topic(rule, topic):
    return any(rule.startswith(p) if p.endswith("-") else rule == p for p in TOPICS[topic])


def host_key(host):
    host = (host or "").lower().rstrip(".")
    return host[4:] if host.startswith("www.") else host


def page_budget(addresses, own_host):
    """(own-site addresses read, {other host: addresses read}): each address counted once, the own
    site being its host and its www/apex pair."""
    own, others, seen = 0, {}, set()
    pair = host_key(own_host)
    for line in addresses:
        url = line.strip()
        if not url or url in seen:
            continue
        seen.add(url)
        host = host_key(urlsplit(url).hostname or "")
        if host == pair:
            own += 1
        elif host:
            others[host] = others.get(host, 0) + 1
    return own, others


HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
MERGE_TO = re.compile(r"^(report|merged|rejected):.+")


def _headings(report):
    return [(len(m.group(1)), m.group(2), n) for n, line in enumerate(report.splitlines())
            for m in [HEADING.match(line)] if m]


def section(report, name):
    """The text under the first heading whose text contains name (any case), up to the next heading of the
    same or a higher level; empty when there is none."""
    lines, heads = report.splitlines(), _headings(report)
    for i, (level, text, start) in enumerate(heads):
        if name.lower() in text.lower():
            end = next((n for lv, _t, n in heads[i + 1:] if lv <= level), len(lines))
            return "\n".join(lines[start + 1:end])
    return ""


def heading_section(report, heading):
    """The text under the heading whose text is exactly heading, up to the next heading of its level or higher."""
    lines, heads = report.splitlines(), _headings(report)
    for i, (level, text, start) in enumerate(heads):
        if text == heading:
            end = next((n for lv, _t, n in heads[i + 1:] if lv <= level), len(lines))
            return "\n".join(lines[start + 1:end])
    return ""


def _named_id(source):
    """The engine finding id or check ID a merge entry's `from` names: engine:<id> or helper:<area>:<kind>:<check>;
    None for lead:<probe>."""
    parts = str(source or "").split(":")
    if parts[0] == "engine" and len(parts) == 2:
        return parts[1]
    if parts[0] == "helper" and len(parts) == 4:
        return parts[3]
    return None


def _reaches_report(source, target, seen):
    """Whether following merged: entries from source ends at a report: heading, without a loop."""
    while source not in seen:
        seen.add(source)
        to = target.get(source)
        if to is None:
            return False
        if to.startswith("report:"):
            return True
        if not to.startswith("merged:"):
            return False
        source = to[len("merged:"):]
    return False


def report_problems(entries, returns, engine_findings, items, report):
    """One line per way the report fails the merge record (`<run>/merge.json`): a helper finding, a helper
    notObtained item or an engine finding with no entry; an entry going nowhere known, to a heading the report
    lacks or whose section does not name its ID, or merged into an entry that reaches no heading; a check a
    helper returned as a finding named under "What is healthy"; a check whose state in coverage.json's items
    (collect's own and the merged helpers') is not-obtained, or a helper returned as not obtained, left out of
    "Not obtained"."""
    problems = []
    froms = {e.get("from") for e in entries if isinstance(e, dict)}
    headings = {text for _lv, text, _n in _headings(report)}
    found, absent, wanted = set(), [], ["engine:%s" % f for f in engine_findings]
    for ret in returns:
        area = ret.get("area")
        exceptions = [e for e in ret.get("acceptedExceptions") or [] if e.get("sourceKind") != "owner-ruling"]
        for entry in (ret.get("findings") or []) + exceptions:
            found.add(entry.get("check"))
            wanted.append("helper:%s:finding:%s" % (area, entry.get("check")))
        for entry in ret.get("notObtained") or []:
            wanted.append("helper:%s:notObtained:%s" % (area, entry.get("check")))
            absent.append(entry.get("check"))
    problems += ["no merge entry for %s" % w for w in dict.fromkeys(wanted) if w not in froms]
    target = {e.get("from"): str(e.get("to") or "") for e in entries if isinstance(e, dict)}
    for entry in entries:
        source, to = entry.get("from"), str(entry.get("to") or "")
        if not MERGE_TO.match(to):
            problems.append("merge entry %s goes to %r, not report:, merged: or rejected:" % (source, to))
        elif to.startswith("report:"):
            heading, named = to[len("report:"):], _named_id(source)
            if heading not in headings:
                problems.append("merge entry %s names a heading the report lacks: %s" % (source, heading))
            elif named and not re.search(r"\b%s\b" % re.escape(named), heading_section(report, heading)):
                problems.append("merge entry %s goes to \"%s\", whose section does not name %s" % (source, heading, named))
        elif to.startswith("merged:") and not _reaches_report(to[len("merged:"):], target, {source}):
            problems.append("merge entry %s is merged into %s, which does not reach a report heading" % (source, to[len("merged:"):]))
    healthy = section(report, "What is healthy")
    problems += ["\"What is healthy\" names %s, which a helper returned as a finding" % c
                 for c in sorted(c for c in found if c and re.search(r"\b%s\b" % re.escape(c), healthy))]
    listed = section(report, "Not obtained")
    owed = [c for c, (state, _kind) in check_states(items).items() if state == "not-obtained"] + absent
    problems += ["%s is not-obtained and is not in \"Not obtained\"" % c
                 for c in dict.fromkeys(owed) if c and not re.search(r"\b%s\b" % re.escape(c), listed)]
    return problems


HELPERS_MD = Path(__file__).resolve().parent.parent / "references" / "helpers.md"
USAGE = ("usage: coverage.py merge <run folder> <helper-return.json>... [--helpers helpers.md]\n"
         "       coverage.py check <run folder> <report.md>\n")


def main(argv):
    """`merge <run folder> <helper.json>... [--helpers PATH]`: fold the helpers' returns into the run's
    coverage.json and coverage.txt and print the new coverage line last; exit 1 naming each gap (merge_gaps),
    nothing written. `check <run folder> <report.md>`: hold the report against <run>/merge.json and the
    returns in <run>/helpers/; exit 1 with one line per problem, else print `merge check: ok`. Exit 2 on a
    usage error or a file that is not the expected format."""
    args = list(argv)
    helpers_md = HELPERS_MD
    if "--helpers" in args:
        at = args.index("--helpers")
        if at + 1 >= len(args):
            sys.stderr.write(USAGE)
            return 2
        helpers_md = Path(args.pop(at + 1))
        args.pop(at)
    if len(args) < 3 or args[0] not in ("merge", "check") or (args[0] == "check" and len(args) != 3):
        sys.stderr.write(USAGE)
        return 2
    folder = Path(args[1])
    try:
        if args[0] == "check":
            entries = json.loads((folder / "merge.json").read_text()).get("entries") or []
            returns = [json.loads(p.read_text()) for p in sorted((folder / "helpers").glob("*.json"))]
            coverage = json.loads((folder / "coverage.json").read_text())
            run = coverage.get("run") or {}
            topic = run.get("topic") if run.get("mode") == "topic" else None
            crawl = folder / "seo-crawl.json"
            findings = (json.loads(crawl.read_text()).get("findings") or []) if crawl.exists() else []
            ids = [f.get("id") for f in findings if isinstance(f, dict) and f.get("id")
                   and (not topic or in_topic(str(f.get("rule") or ""), topic))]
            problems = report_problems(entries, returns, ids, coverage.get("items") or [], Path(args[2]).read_text())
            for line in problems:
                print(line)
            if not problems:
                print("merge check: ok")
            return 1 if problems else 0
        target = folder / "coverage.json"
        data = json.loads(target.read_text())
        returns = [json.loads(Path(p).read_text()) for p in args[2:]]
        merged, gaps = merge(data, returns, area_checks(helpers_md.read_text()))
    except (OSError, ValueError, AttributeError) as err:
        sys.stderr.write("coverage.py %s: %s\n" % (args[0], err))
        return 2
    if gaps:
        for line in gaps:
            print(line)
        return 1
    target.write_text(json.dumps(merged, indent=2) + "\n")
    (folder / "coverage.txt").write_text(coverage_text(merged["items"], merged["pending"]))
    print(merged["line"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
