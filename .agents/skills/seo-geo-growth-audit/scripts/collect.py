#!/usr/bin/env python3
"""collect.py: read a site once into an audit run folder (references/evidence.md).

Usage: python3 -I collect.py --url URL [--mode audit|review|page|topic] [--repo DIR] [--other]
                             [--dir BUILD] [--topic NAME]

  audit   the engine crawl, seo-diff against the last audit, quick-audit.sh, the four probes, gsc.py and
          Google's Search Status Dashboard since the last run, into <repo>/seo-audit/runs/<date>/
  review  the engine on a local build (--dir) or a local URL, compared with the review baseline in
          seo-audit/review/history (the first review files the baseline), into seo-audit/review/<date>/
  page    one page (--url), into seo-audit/page/<date>/
  topic   the engine crawl kept to one helper area's rules, and that area's probes, into
          seo-audit/topic/<topic>/<date>/. Topics are the nine helper areas of references/helpers.md:
          crawl (CRAWL-, MAP-, URL-; runs hosts.py and index_status.mjs), render (REND-, PERF-), content
          (META-, CONTENT-, LINK-, INTENT-, BLOG-, SVC-, TOOL-), schema (SCHEMA-, MEDIA-, LOCAL-, SHOP-),
          ai (AI-, MAP-06, MAP-07), analytics (LAUNCH-04, TRUST-03; runs third_parties.mjs), trust (TRUST-;
          runs dns_email.py), channels and stores (no engine rules).
Run folders: a second run the same day is <date>-02, then -03 and so on, and `latest` beside them is a
symlink to the newest (seo-audit/runs/latest, seo-audit/topic/<topic>/latest, ...).
--other: the site is not the product's own. It is crawled with --polite (at most 200 pages, two at a
time, its robots.txt obeyed) and never with --outside, --check-live or --outbound-links; quick-audit.sh
runs only its repository checks and no probe runs. The rules this holds back are ruled out by policy.
A local address (localhost, 127.0.0.1) gets no outside check either, so a fixture run reads only it.
Page budget: the crawl reads at most 1,000 pages less PROBE_RESERVE, kept for quick-audit.sh and the
probes; every step that fails leaves one not-obtained item per check it would have produced.

Keys come from <repo>/seo-audit/.env (created 0600 when absent; the whole seo-audit/ folder is kept
in .git/info/exclude); PSI_API_KEY and CRUX_API_KEY go only into the engine's environment. Logins and
add-ons live in ~/.local/share/site-audit/<repo>-<hash>/. The profile's run settings may name
`leadPages` (pages third_parties.mjs loads first) and `market` (an ISO country code: when this
machine's public address is elsewhere, PF-15, PF-18 and AA-30 need a browser there). An audit of the
product's own site refuses to start until docs/discoverability-profile.md or seo-audit/profile.draft.md
exists (SKILL.md step 1). Exit 0 when it ran, 2 on a usage error.
"""
import argparse
import datetime
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.request
from pathlib import Path
from urllib.parse import urljoin, urlsplit

HERE = Path(__file__).resolve().parent
ENGINE = HERE.parent / "engine"
REFERENCES = HERE.parent / "references"


def _sibling(name):
    """A module beside this script, loaded by its path: -I keeps the script's folder off sys.path."""
    spec = importlib.util.spec_from_file_location("site_audit_" + name, str(HERE / (name + ".py")))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


cov = _sibling("coverage")
repo_io = _sibling("audit_repo")

OWN_BUDGET, OTHER_BUDGET = 1000, 200
# Own-site pages the crawl leaves for the steps after it: quick-audit.sh's sample (40 pages, 60 link probes and
# its file reads), third_parties.mjs (10 page loads) and hosts.py's reads of the site's own host pair.
PROBE_RESERVE = 200
SCRUB = ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "NO_PROXY", "no_proxy",
         "NODE_USE_ENV_PROXY", "NODE_OPTIONS", "SEO_SUPERVISOR_REGISTRY")
LOOPBACK = re.compile(r"^(localhost|127(\.\d{1,3}){3}|::1|\[::1\])$", re.I)
STEP_TIMEOUT = 2 * 60 * 60
STEP_NEED = "operator: the failed step fixed and the run repeated (its output is in coverage.json's steps)"
DAY_FOLDER = re.compile(r"^(\d{4}-\d{2}-\d{2})(-\d{2,})?$")
GEO_IP = "https://ipapi.co/country/"
MARKET_CHECKS = ("PF-15", "PF-18", "AA-30")
APPROVED_PROFILE = repo_io.PROFILES[0]  # docs/discoverability-profile.md; the other is the draft
# What Bing Webmaster Tools holds for checks the run cannot read without it: GE-16's Bing half (the AI
# Performance report) and OL-01's links from other sites (references/tools.md, "Ways to obtain each source").
BING_CHECKS = ("GE-16", "OL-01")
SEARCH_STATUS_FEED = "https://status.search.google.com/incidents.json"
SEARCH_STATUS_DAYS = 90
# The checks each probe writes, so a probe that fails still leaves one item per check.
PROBE_CHECKS = {"dns-email": ("LC-44",), "hosts": ("TS-54",), "index-status": ("TS-54",), "third-parties": ("AA-30",)}


def run(cmd, env, cwd):
    """Real effect: one process. Returns (exit code, stdout, stderr); 124 when it ran past STEP_TIMEOUT."""
    try:
        done = subprocess.run(cmd, env=env, cwd=str(cwd), capture_output=True, text=True, timeout=STEP_TIMEOUT)
    except subprocess.TimeoutExpired:
        return 124, "", "timed out after %d s" % STEP_TIMEOUT
    except OSError as err:
        return 127, "", str(err)
    return done.returncode, done.stdout, done.stderr


def fetch_text(url):
    """Real effect: one GET. Returns the body as text; raises OSError when there is no answer."""
    request = urllib.request.Request(url, headers={"User-Agent": "site-audit/1.0 (+collect.py)"})
    with urllib.request.urlopen(request, timeout=15) as response:
        return response.read(4096).decode("utf-8", "replace")


def lighthouse(env, steps, runner):
    """An absolute Lighthouse path: found on PATH, else installed once with npm i -g lighthouse@12."""
    found = shutil.which("lighthouse", path=env.get("PATH"))
    if not found:
        cmd = ["npm", "i", "-g", "lighthouse@12"]
        code, _out, err = runner(cmd, env, HERE)
        steps.append({"step": "install lighthouse", "command": show(cmd), "exit": code, "note": err[-300:]})
        found = shutil.which("lighthouse", path=env.get("PATH"))
    return str(Path(found).resolve()) if found else None


def engine_env(keys, repo, extra):
    env = {k: v for k, v in os.environ.items() if k not in SCRUB and not re.match(r"^SEO_GOOGLE_.*_URL$", k)}
    for name in repo_io.KEY_NAMES:
        env.pop(name, None)
    env.update({k: v for k, v in keys.items() if k in ("PSI_API_KEY", "CRUX_API_KEY")})
    slug = re.sub(r"[^a-z0-9_-]+", "-", repo.name.lower()) + "-" + hashlib.sha1(str(repo).encode()).hexdigest()[:8]
    home = Path.home() / ".local" / "share" / "site-audit" / slug
    home.mkdir(parents=True, exist_ok=True, mode=0o700)
    env.update({"SEO_SUPERVISOR_HOME": str(home), "SEO_SUPERVISOR_NO_UPDATE_CHECK": "1"}, **extra)
    return env


def crawl_args(args, local, keys, out):
    """The seo-crawl.mjs command for this mode and site."""
    cmd = ["node", str(ENGINE / "seo-crawl.mjs"), "--out", str(out)]
    cmd += ["--dir", str(args.dir)] if args.dir else ["--url", args.url]
    if args.other:
        return cmd + ["--polite", "--max", str(OTHER_BUDGET)]
    cmd += ["--max", "1" if args.mode == "page" else str(OWN_BUDGET - PROBE_RESERVE), "--concurrency", "2"]
    if local or args.mode == "review":
        return cmd
    cmd += ["--check-live", "--outside", "--lighthouse", "1" if args.mode == "page" else "5"]
    if args.mode != "page":
        cmd += ["--render", "all", "--outbound-links", "--ai-bot-probe"]
    return cmd + (["--desktop"] if keys.get("PSI_API_KEY") else [])


def mode_parent(repo, args):
    base = repo / "seo-audit"
    return {"audit": base / "runs", "review": base / "review", "page": base / "page",
            "topic": base / "topic" / str(args.topic)}[args.mode]


def previous_day(parent):
    """The date of the newest run folder under parent, or None."""
    days = [m.group(1) for p in parent.iterdir() if not p.is_symlink() and p.is_dir()
            for m in [DAY_FOLDER.match(p.name)] if m] if parent.is_dir() else []
    return datetime.date.fromisoformat(max(days)) if days else None


def run_folder(parent, today):
    """parent/<date>, or <date>-02, -03... when taken, and parent/latest pointing at it."""
    parent.mkdir(parents=True, exist_ok=True)
    day = today.isoformat()
    folder, n = parent / day, 1
    while folder.exists():
        n += 1
        folder = parent / ("%s-%02d" % (day, n))
    folder.mkdir()
    latest = parent / "latest"
    if latest.is_symlink() or latest.exists():
        latest.unlink()
    latest.symlink_to(folder.name)
    return folder


def show(cmd):
    return " ".join(c if re.match(r"^[\w./:=@%+,-]+$", c) else "'%s'" % c for c in cmd)


def exit_text(code, err):
    """`exit <n>` and the last line the step wrote to stderr."""
    last = [ln for ln in err.strip().splitlines() if ln.strip()][-1:]
    return "exit %d%s" % (code, (": " + last[0][:200]) if last else "")


def read_step(code, err, path):
    """(parsed JSON, None) when a step exited 0 and wrote readable JSON; else (None, what went wrong)."""
    if code != 0:
        return None, exit_text(code, err)
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError) as err_read:
        return None, "unreadable %s: %s" % (path.name, str(err_read)[:200])
    if not isinstance(data, dict):
        return None, "unreadable %s: not a JSON object" % path.name
    return data, None


def step_items(data, checks, source, command):
    """The coverage items a probe wrote; a malformed one becomes a not-obtained item for its check."""
    items = []
    listed = data.get("coverage")
    if not isinstance(listed, list) or not listed:
        return cov.failed_step(checks, source, command, "no coverage list in its output", STEP_NEED)
    for raw in listed:
        try:
            if not isinstance(raw, dict):
                raise ValueError("not an object: %r" % (raw,))
            items.append(cov.check_item(dict(raw)))
        except ValueError as err:
            named = [raw["check"]] if isinstance(raw, dict) and isinstance(raw.get("check"), str) and raw["check"] else list(checks)
            items += cov.failed_step(named, source, command, "malformed coverage item: %s" % str(err)[:200], STEP_NEED)
    return items


# Where quick-audit.sh, sample.sh and analyze-pages.py name a check they print: `emit <STATUS> <ID>`,
# `live_file <path> <ID>`, a tab-separated `<STATUS>\t<ID>\t` line, and a quoted "<ID>" in the analyzer.
QA_EMIT = re.compile(r"emit (?:PASS|FAIL|WARN|SKIP|DATA) ([A-Z]{2}-\d{2})\b|live_file \S+ ([A-Z]{2}-\d{2})\b|\\t([A-Z]{2}-\d{2})\\t")
QA_ANALYZER = re.compile(r"\"([A-Z]{2}-\d{2})\"")


def quick_audit_checks(repository_only):
    """The checks quick-audit.sh owes a run, read from its sources: with repository_only (another's site, no
    address given), only those its STATIC section prints."""
    source = (HERE / "quick-audit.sh").read_text()
    static = source.split('echo "## STATIC"', 1)[1].split('echo "## LIVE"', 1)[0]
    if repository_only:
        texts, analyzer = [static], ""
    else:
        texts, analyzer = [source, (HERE / "sample.sh").read_text()], (HERE / "analyze-pages.py").read_text()
    found = [g for t in texts for m in QA_EMIT.finditer(t) for g in m.groups() if g] + QA_ANALYZER.findall(analyzer)
    return list(dict.fromkeys(found))


def crawl_reads(crawl, local):
    """Every address the engine read that seo-crawl.json records: its pages, robots.txt, its sitemap files
    (a local build's named on the address the crawler asked), the outbound links and sameAs profiles it
    checked (local patch P15) and the pages it asked again as AI crawlers."""
    start = urlsplit(str(crawl.get("startUrl") or ""))
    origin = "%s://%s" % (start.scheme, start.netloc) if start.scheme and start.netloc else None
    reads = [p.get("url") for p in crawl.get("pages") or [] if isinstance(p, dict) and p.get("url")]
    if origin:
        reads.append(origin + "/robots.txt")
    for entry in (crawl.get("stats") or {}).get("sitemapFiles") or []:
        url = entry.get("url") if isinstance(entry, dict) else None
        if url and local and origin:
            parts = urlsplit(url)
            url = origin + parts.path + ("?" + parts.query if parts.query else "")
        reads += [url] if url else []
    reads += (crawl.get("outboundLinks") or {}).get("asked") or []
    reads += crawl.get("sameAsAsked") or []
    reads += (crawl.get("aiBotProbe") or {}).get("asked") or []
    return [str(u) for u in reads if u]


def log_reads(folder, urls):
    with (folder / "addresses.txt").open("a") as handle:
        handle.write("".join("%s\n" % u for u in urls))


def analytics_block_note(crawl):
    """What the engine's browser and Lighthouse refused (local patches P1 and P13), for coverage.json's steps."""
    data = json.loads((ENGINE / "data" / "analytics-block.json").read_text())
    ran = "Lighthouse ran with them as --blocked-url-patterns" if crawl.get("lighthouse") else "Lighthouse did not run"
    return {"step": "analytics block",
            "note": "Renders and Chrome loads refused, as BlockedByClient, requests to %s and their subdomains, and "
                    "subresources under %s on the site itself; %s." % (
                        ", ".join(data["hosts"]), ", ".join(data["sameOriginPaths"]), ran)}


def run_probe(name, cmd, out_file, ctx):
    code, _out, err = ctx["runner"](cmd, ctx["env"], ctx["folder"])
    ctx["steps"].append({"step": "probe " + name, "command": show(cmd), "exit": code, "note": err[-300:]})
    data, failure = read_step(code, err, ctx["folder"] / out_file)
    source = "probe:" + name
    if failure:
        return cov.failed_step(list(PROBE_CHECKS[name]), source, show(cmd), failure, STEP_NEED)
    return step_items(data, PROBE_CHECKS[name], source, show(cmd))


def run_probes(names, site, local, profile, ctx):
    """The named probes in order, each writing its JSON with a `coverage` list into the run folder."""
    folder = ctx["folder"]
    own_used = cov.page_budget(read_lines(folder / "addresses.txt"), urlsplit(site).hostname)[0]
    own_left = ["--budget", str(max(OWN_BUDGET - own_used, 0))]
    common = ["--site", site, "--out-dir", str(folder)] + (["--local"] if local else [])
    lead = [p for p in profile.get("leadPages") or [] if isinstance(p, str) and p]
    py = [sys.executable, "-I"]
    commands = {
        "dns-email": (py + [str(HERE / "dns_email.py")], "dns-email.json"),
        "hosts": (py + [str(HERE / "hosts.py")] + own_left + ["--other-budget", str(OTHER_BUDGET)], "hosts.json"),
        "index-status": (["node", str(HERE / "index_status.mjs")], "index-status.json"),
        "third-parties": (["node", str(HERE / "third_parties.mjs")] + own_left
                          + [a for p in lead for a in ("--page", urljoin(site, p))], "third-parties.json"),
    }
    items = []
    for name in names:
        base, out_file = commands[name]
        items += run_probe(name, base + common, out_file, ctx)
    return items


def run_gsc(site, keys, profile, ctx):
    """gsc.py on the profile's Search Console property (default sc-domain:<the site's domain>), inspecting
    the home page of each host hosts.py found serving a login page. It reads the key file itself."""
    folder = ctx["folder"]
    zone = re.sub(r"^www\.", "", urlsplit(site).hostname or "")
    prop = str(profile.get("searchConsoleProperty") or "sc-domain:" + zone)
    hosts_file = folder / "hosts.json"
    try:
        hosts = json.loads(hosts_file.read_text()).get("hosts") or [] if hosts_file.exists() else []
    except ValueError:
        hosts = []
    login = [h["home"]["url"] for h in hosts if isinstance(h, dict) and (h.get("home") or {}).get("login") and h["home"].get("url")]
    gsc = str(HERE / "gsc.py")
    base = (["uv", "run", "--no-project", "--with", "google-auth,requests", "python", "-I", gsc]
            if keys.get("GSC_SERVICE_ACCOUNT_JSON") else [sys.executable, "-I", gsc])
    cmd = base + ["--property", prop, "--run-dir", str(folder)] + [a for u in login[:20] for a in ("--inspect", u)]
    code, _out, err = ctx["runner"](cmd, ctx["env"], folder)
    ctx["steps"].append({"step": "gsc", "command": show(cmd), "exit": code, "note": err[-300:]})
    checks = ["SI-01"] + (["TS-54"] if login else [])
    data, failure = read_step(code, err, folder / "gsc.json")
    if failure:
        return cov.failed_step(checks, "probe:gsc", show(cmd), failure, STEP_NEED)
    return step_items(data, checks, "probe:gsc", show(cmd))


def market_items(market, ctx):
    """Not-obtained items for the checks that read the site as a visitor in the profile's market sees it, when
    this machine's public address is in another country (one GET to a keyless geo-IP service)."""
    log_reads(ctx["folder"], [GEO_IP])
    try:
        country = ctx["fetch"](GEO_IP).strip().upper()
        seen = "this machine's address is in %s" % country if re.match(r"^[A-Z]{2}$", country) else "an answer that is no country code: %r" % country[:40]
    except OSError as err:
        country, seen = None, "no answer: %s" % str(err)[:200]
    ctx["steps"].append({"step": "vantage", "command": "GET %s" % GEO_IP, "note": seen})
    if country == market:
        return []
    return [cov.check_item({"check": c, "source": "probe:vantage", "state": "not-obtained",
                            "tried": ["`GET %s` → %s; the profile's market is %s" % (GEO_IP, seen, market)],
                            "needs": "vantage: a browser in %s" % market}) for c in MARKET_CHECKS]


def bing_items(keys, exports):
    """Not-obtained items for the checks Bing Webmaster Tools answers, while seo-audit/exports/ holds no Bing
    export. No script reads a Bing key, so only the exports settle them."""
    if exports.is_dir() and any("bing" in p.name.lower() for p in exports.iterdir()):
        return []
    key = "a Bing Webmaster key nothing reads yet" if keys.get("BING_WEBMASTER_API_KEY") else "no Bing Webmaster key"
    return [cov.check_item({"check": c, "source": "probe:bing", "state": "not-obtained",
                            "tried": ["`collect.py` → read the run's keys: %s; no export in seo-audit/exports/" % key],
                            "needs": "operator: Bing Webmaster AI Performance and inbound links exports in seo-audit/exports/"})
            for c in BING_CHECKS]


def search_status(today, since, ctx):
    """search-status.py for the days since the last run (or SEARCH_STATUS_DAYS), into search-status.json:
    TS-52 waits for the crawl helper (Area 1), or is not-obtained when the script failed."""
    start = since or today - datetime.timedelta(days=SEARCH_STATUS_DAYS)
    cmd = [sys.executable, "-I", str(HERE / "search-status.py"), "--from", start.isoformat(), "--to", today.isoformat()]
    log_reads(ctx["folder"], [SEARCH_STATUS_FEED])
    code, out, err = ctx["runner"](cmd, ctx["env"], ctx["folder"])
    ctx["steps"].append({"step": "search status", "command": show(cmd), "exit": code, "note": err[-300:]})
    (ctx["folder"] / "search-status.json").write_text(json.dumps(
        {"from": start.isoformat(), "to": today.isoformat(), "command": show(cmd), "exit": code,
         "lines": out.splitlines()}, indent=2) + "\n")
    if code != 0:
        return cov.failed_step(["TS-52"], "probe:search-status", show(cmd), exit_text(code, err), STEP_NEED), []
    return [], [{"check": "TS-52", "source": "probe:search-status",
                 "reason": "Google Search Status Dashboard incidents from %s to %s are in search-status.json: weigh them "
                           "against the traffic in that window (helpers.md Area 1)" % (start.isoformat(), today.isoformat())}]


def engine_failed(mapping, topic, command, failure):
    """One not-obtained item per mapped engine rule (the topic's only, in topic mode) when the crawl failed."""
    return [i for rule, check in mapping.items() if not topic or cov.in_topic(rule, topic)
            for i in cov.failed_step([check], "engine", command, failure, STEP_NEED, {check: rule})]


def collect(args, repo, runner, fetch, today):
    keys = repo_io.prepare(repo)
    profile_path, profile = repo_io.read_profile(repo)
    parent = mode_parent(repo, args)
    since = previous_day(parent)
    folder = run_folder(parent, today)
    (folder / "settings.json").write_text(json.dumps(repo_io.settings_for(profile), indent=2) + "\n")
    site = args.url or ""
    host = urlsplit(site).hostname or ""
    local = bool(args.dir) or bool(LOOPBACK.match(host))
    steps, items, pending = [], [], []
    extra = {}
    if not (local or args.other or args.mode == "review"):
        lh = lighthouse(dict(os.environ), steps, runner)
        if lh:
            extra["LIGHTHOUSE_PATH"] = lh
    env = engine_env(keys, repo, extra)
    probe_env = {k: v for k, v in env.items() if k not in repo_io.KEY_NAMES}
    ctx = {"runner": runner, "fetch": fetch, "folder": folder, "steps": steps, "env": probe_env}
    crawl_file = folder / "seo-crawl.json"
    cmd = crawl_args(args, local, keys, crawl_file)
    code, _out, err = runner(cmd, env, folder)
    steps.append({"step": "engine crawl", "command": show(cmd), "exit": code, "note": err[-500:]})
    mapping_file = REFERENCES / "engine-map.md"
    mapping = cov.engine_map(mapping_file.read_text()) if mapping_file.exists() else {}
    stated = {str(k): str(v) for k, v in (profile.get("rulings") or {}).items()}
    # Only the owner's approved profile rules a check out; a draft's ruling is a question for the owner.
    drafted = set()
    if profile_path == APPROVED_PROFILE:
        rulings = {k: "profile: %s (%s)" % (v, profile_path) for k, v in stated.items()}
    else:
        rulings = {}
        drafted = set(stated) | {mapping[k] for k in stated if k in mapping}
        pending += [{"check": mapping.get(k, k), "source": "profile:draft", "reason": v,
                     **({"engineRule": k} if k in mapping else {})} for k, v in stated.items()]
    crawl, failure = read_step(code, err, crawl_file)
    if failure:
        items += engine_failed(mapping, args.topic, show(cmd), failure)
    else:
        got, wait = cov.engine_items(crawl, mapping, rulings, show(cmd), args.other)
        if args.mode == "topic":
            got = [i for i in got if cov.in_topic(i.get("engineRule", ""), args.topic)]
            wait = [p for p in wait if cov.in_topic(p.get("engineRule", ""), args.topic)]
        items += got
        pending += wait
        log_reads(folder, crawl_reads(crawl, local))
        steps.append(analytics_block_note(crawl))
    if args.mode in ("audit", "review") and not failure:
        history = repo / "seo-audit" / ("review/history" if args.mode == "review" else "history")
        diff = ["node", str(ENGINE / "seo-diff.mjs"), "--history", str(history), str(crawl_file),
                "--out", str(folder / "seo-diff.json")]
        code, out, err = runner(diff, env, folder)
        steps.append({"step": "seo-diff", "command": show(diff), "exit": code, "note": (out + err)[-300:]})
    if args.mode == "audit":
        # quick-audit.sh gets no key: the probes' environment. On another's site it reads only the repository.
        qa = ["bash", str(HERE / "quick-audit.sh"), str(repo)] + ([] if args.other else [site])
        code, out, err = runner(qa, dict(probe_env, QA_ADDRESS_LOG=str(folder / "addresses.txt")), folder)
        (folder / "quick-audit.txt").write_text(out)
        steps.append({"step": "quick-audit", "command": show(qa), "exit": code, "note": err[-300:]})
        got, wait = cov.quick_items(out, rulings, show(qa))
        items += got
        pending += wait
        if code != 0:
            printed = {i["check"] for i in got} | {p["check"] for p in wait}
            unprinted = [c for c in quick_audit_checks(args.other) if c not in printed]
            items += cov.failed_step(unprinted, "quick-audit", show(qa), exit_text(code, err), STEP_NEED)
    if not args.other and args.mode in ("audit", "topic"):
        names = list(PROBE_CHECKS) if args.mode == "audit" else list(cov.TOPIC_PROBES.get(args.topic, ()))
        items += run_probes(names, site, local, profile, ctx)
    if args.mode == "audit" and not args.other and not local:
        items += run_gsc(site, keys, profile, ctx)
        items += bing_items(keys, repo / "seo-audit" / "exports")
        market = str(profile.get("market") or "").upper()
        items += market_items(market, ctx) if market else []
        got, wait = search_status(today, since, ctx)
        items += got
        pending += wait
    # A check a draft ruling names waits for the owner's answer: only what ran is kept beside the pending ruling.
    items = [i for i in items if i["state"] == "ran" or not ({i["check"], i.get("engineRule")} & drafted)]
    write_coverage(folder, site, args, cov.with_lead_steps(items), pending, steps, today, required_areas(args, crawl))
    return folder


def required_areas(args, crawl):
    """The helper areas `coverage.py merge` needs a return from: a topic run its one area; otherwise the seven
    website areas, and app stores when the crawl found the site presenting its own app (appLinks)."""
    if args.mode == "topic":
        return [args.topic]
    return list(cov.WEBSITE_AREAS) + (["stores"] if (crawl or {}).get("appLinks") else [])


def read_lines(path):
    return path.read_text().splitlines() if path.exists() else []


def write_coverage(folder, site, args, items, pending, steps, today, areas):
    for item in items:
        cov.check_item(item)
    own, others = cov.page_budget(read_lines(folder / "addresses.txt"), urlsplit(site).hostname or "")
    budget = OTHER_BUDGET if args.other else OWN_BUDGET
    over = sorted(h for h, n in others.items() if n > OTHER_BUDGET) + (["own site"] if own > budget else [])
    data = {
        "run": {"date": today.isoformat(), "site": site or str(args.dir), "mode": args.mode, "topic": args.topic,
                "scope": "other" if args.other else "own", "pagesRead": own, "budget": budget,
                "otherSites": others, "overBudget": over},
        "areas": areas, "items": items, "pending": pending, "totals": cov.totals(items), "steps": steps,
        "line": cov.coverage_line(items),
    }
    (folder / "coverage.json").write_text(json.dumps(data, indent=2) + "\n")
    (folder / "coverage.txt").write_text(cov.coverage_text(items, pending))


def parse(argv):
    parser = argparse.ArgumentParser(prog="collect.py", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mode", choices=("audit", "review", "page", "topic"), default="audit")
    parser.add_argument("--url", help="the site (audit, review, topic) or the page (page)")
    parser.add_argument("--dir", type=Path, help="review only: a static build folder to crawl")
    parser.add_argument("--repo", type=Path, help="the product repository (default: the git checkout here)")
    parser.add_argument("--other", action="store_true", help="the site is not the product's own")
    parser.add_argument("--topic", choices=list(cov.TOPICS), help="topic mode: the helper area to check")
    args = parser.parse_args(argv)
    if args.dir and args.mode != "review":
        parser.error("--dir is for --mode review")
    if not args.url and not args.dir:
        parser.error("--url is required (or --dir for --mode review)")
    if args.url and urlsplit(args.url).scheme not in ("http", "https"):
        parser.error("--url must be an http or https address")
    if (args.mode == "topic") != bool(args.topic):
        parser.error("--topic goes with --mode topic, and --mode topic needs --topic")
    if args.other and args.mode in ("review", "page"):
        parser.error("--other is for audit and topic modes")
    if args.mode == "review" and args.url and not LOOPBACK.match(urlsplit(args.url).hostname or ""):
        parser.error("review reads a local build: --dir, or a --url on localhost")
    root = repo_io.git(args.repo or Path.cwd(), "rev-parse", "--show-toplevel")
    if not root:
        parser.error("no git repository at %s; pass --repo" % (args.repo or Path.cwd()))
    return args, Path(root)


def main(argv, runner, fetch, today):
    args, repo = parse(argv)
    if args.mode == "audit" and not args.other and not any((repo / p).exists() for p in repo_io.PROFILES):
        sys.stderr.write("collect.py: no profile at %s: draft seo-audit/profile.draft.md first (SKILL.md step 1), so its "
                         "market, lead pages and rulings reach this run\n" % repo)
        return 2
    folder = collect(args, repo, runner, fetch, today)
    print(json.loads((folder / "coverage.json").read_text())["line"])
    print("run folder: %s" % folder)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], run, fetch_text, datetime.date.today()))
