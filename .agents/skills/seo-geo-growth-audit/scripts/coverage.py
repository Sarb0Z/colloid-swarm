"""Coverage for one audit run: every check in one of four states, the totals and the coverage line.

Pure functions over parsed data; collect.py reads the files and writes the results. Run as
`python3 -I coverage.py merge <run folder> <helper-return.json>...` it folds the area helpers' returns
into the run's coverage.json and coverage.txt and prints the new coverage line last. The states and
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
    "content": ["META-", "CONTENT-", "LINK-", "INTENT-", "BLOG-", "SVC-", "TOOL-"],
    "schema": ["SCHEMA-", "MEDIA-", "LOCAL-", "SHOP-"],
    "ai": ["AI-", "MAP-06", "MAP-07"],
    "analytics": ["LAUNCH-04", "TRUST-03"],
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


def engine_items(crawl, mapping, rulings, command, other_site):
    """(items, pending) from a seo-crawl.json: a rule with a finding or a pass ran; a notChecked rule
    is classified by its reason. command is the crawl's command line, quoted in each `tried`. On a site
    the operator does not own (other_site), a rule the run holds back by design is ruled out by policy."""
    items, pending, ran = [], [], set()
    for key, where in (("findings", "seo-crawl.json#/findings"), ("passed", "seo-crawl.json#/passed")):
        for entry in crawl.get(key) or []:
            rule = entry.get("rule") if isinstance(entry, dict) else None
            if rule and rule not in ran:
                ran.add(rule)
                items.append(_item(mapping.get(rule, rule), "engine", "ran", rule, evidence=where))
    for entry in crawl.get("notChecked") or []:
        rule, reason = entry.get("rule"), str(entry.get("reason") or "")
        if not rule or rule in ran:
            continue
        ran.add(rule)
        check = mapping.get(rule, rule)
        if other_site and OTHER_SITE_HELD.search(reason):
            items.append(_item(check, "engine", "ruled-out", rule, ruling=OTHER_SITE_RULING))
            continue
        item, wait = _resolve(check, "engine", reason, "`%s` — %s" % (command, reason),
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
        item, wait = _resolve(check, "quick-audit", detail, "`%s` — SKIP: %s" % (command, detail),
                              rulings.get(check), None, None)
        items.extend([item] if item else [])
        pending.extend([wait] if wait else [])
    return items, pending


def check_item(item):
    """The item itself when it is well formed; ValueError naming what is wrong otherwise."""
    state = item.get("state")
    if state not in STATES or not item.get("check") or not item.get("source"):
        raise ValueError("coverage item needs check, source and one of %s: %r" % (", ".join(STATES), item))
    if state == "not-obtained":
        tried, needs = item.get("tried"), str(item.get("needs") or "")
        if not tried or not all(isinstance(t, str) and re.search(r"`[^`]+`", t) for t in tried):
            raise ValueError("a not-obtained item needs each `tried` entry to name a command in a code span: %r" % item)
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
        rows.append("%-14s %-8s %-20s %s" % ("pending", p["check"], p["source"], p["reason"]))
    rows.append(coverage_line(items))
    return "\n".join(rows) + "\n"


def _evidence_text(entries):
    for entry in entries if isinstance(entries, list) else []:
        if isinstance(entry, dict) and entry.get("url"):
            return str(entry["url"])
        if isinstance(entry, dict) and entry.get("file"):
            return "%s:%s" % (entry["file"], entry.get("line", ""))
    return None


def helper_items(ret):
    """The coverage items of one helper return (references/evidence.md, "Helper return format"): a finding
    or a pass ran its check. ValueError names a malformed entry."""
    area = ret.get("area") if isinstance(ret, dict) else None
    if not area:
        raise ValueError("a helper return needs its area: %r" % (ret,))
    source, items = "helper:%s" % area, []

    def add(entry, state, **fields):
        if not isinstance(entry, dict) or not entry.get("check"):
            raise ValueError("helper %s: an entry needs its check: %r" % (area, entry))
        rule = entry.get("engineRule")
        items.append(check_item(_item(entry["check"], source, state, rule, **fields)))

    for key in ("findings", "passes"):
        for entry in ret.get(key) or []:
            add(entry, "ran", evidence=_evidence_text(entry.get("evidence") if isinstance(entry, dict) else None))
    for entry in ret.get("notApplicable") or []:
        add(entry, "not-applicable", evidence=entry.get("evidence") if isinstance(entry, dict) else None)
    for entry in ret.get("ruledOut") or []:
        add(entry, "ruled-out", ruling=entry.get("ruling") if isinstance(entry, dict) else None)
    for entry in ret.get("notObtained") or []:
        add(entry, "not-obtained", tried=entry.get("tried") if isinstance(entry, dict) else None,
            needs=entry.get("needs") if isinstance(entry, dict) else None)
    return items


def merge(data, returns):
    """coverage.json's data with every helper return folded in: their items added, and each pending item whose
    check or engine rule a helper returned settled (removed). Returns the new data."""
    added = [i for ret in returns for i in helper_items(ret)]
    checks = {i["check"] for i in added}
    rules = {i["engineRule"] for i in added if i.get("engineRule")}
    items = list(data.get("items") or []) + added
    pending = [p for p in data.get("pending") or []
               if p.get("check") not in checks and not (p.get("engineRule") and p["engineRule"] in rules)]
    return dict(data, items=items, pending=pending, totals=totals(items), line=coverage_line(items))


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


def main(argv):
    """`coverage.py merge <run folder> <helper-return.json>...`: fold the helpers' returns into the run's
    coverage.json and coverage.txt and print the new coverage line last. Exit 0 when merged, 2 on a usage
    error or a return that is not the helper format (nothing is written then)."""
    if len(argv) < 3 or argv[0] != "merge":
        sys.stderr.write("usage: coverage.py merge <run folder> <helper-return.json>...\n")
        return 2
    folder = Path(argv[1])
    target = folder / "coverage.json"
    try:
        data = json.loads(target.read_text())
        returns = [json.loads(Path(p).read_text()) for p in argv[2:]]
        merged = merge(data, returns)
    except (OSError, ValueError) as err:
        sys.stderr.write("coverage.py merge: %s\n" % err)
        return 2
    target.write_text(json.dumps(merged, indent=2) + "\n")
    (folder / "coverage.txt").write_text(coverage_text(merged["items"], merged["pending"]))
    print(merged["line"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
