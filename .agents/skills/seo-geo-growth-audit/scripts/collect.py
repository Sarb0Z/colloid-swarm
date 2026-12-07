#!/usr/bin/env python3
"""collect.py: read a site once into an audit run folder (references/evidence.md).

Usage: python3 -I collect.py --url URL [--mode audit|review|page|topic] [--repo DIR] [--other]
                             [--dir BUILD] [--topic NAME]

  audit   the engine crawl, seo-diff against the last audit, quick-audit.sh and the four probes,
          into <repo>/seo-audit/runs/<date>/
  review  the engine on a local build (--dir) or a local URL, compared with the review baseline in
          seo-audit/review/history (the first review files the baseline), into seo-audit/review/<date>/
  page    one page (--url), into seo-audit/page/, replaced each run
  topic   the engine crawl, coverage kept to one topic's rules, into seo-audit/topic/<topic>/
--other: the site is not the product's own. It is crawled with --polite (at most 200 pages, two at a
time, its robots.txt obeyed) and never with --outside, --check-live or --outbound-links; no probe runs.
A local address (localhost, 127.0.0.1) gets no outside check either, so a fixture run reads only it.

Keys come from <repo>/seo-audit/.env (created 0600 when absent; the whole seo-audit/ folder is kept
in .git/info/exclude) and go only into the engine's and probes' environment. Logins and add-ons live
in ~/.local/share/site-audit/<repo>-<hash>/. Exit 0 when it ran, 2 on a usage error.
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
from pathlib import Path
from urllib.parse import urlsplit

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
SCRUB = ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "NO_PROXY", "no_proxy",
         "NODE_USE_ENV_PROXY", "NODE_OPTIONS", "SEO_SUPERVISOR_REGISTRY")
LOOPBACK = re.compile(r"^(localhost|127(\.\d{1,3}){3}|::1|\[::1\])$", re.I)
STEP_TIMEOUT = 2 * 60 * 60


def run(cmd, env, cwd):
    """Real effect: one process. Returns (exit code, stdout, stderr)."""
    try:
        done = subprocess.run(cmd, env=env, cwd=str(cwd), capture_output=True, text=True, timeout=STEP_TIMEOUT)
    except (OSError, subprocess.TimeoutExpired) as err:
        return 127, "", str(err)
    return done.returncode, done.stdout, done.stderr


def lighthouse(env, steps):
    """An absolute Lighthouse path: found on PATH, else installed once with npm i -g lighthouse@12."""
    found = shutil.which("lighthouse", path=env.get("PATH"))
    if not found:
        code, _out, err = run(["npm", "i", "-g", "lighthouse@12"], env, HERE)
        steps.append({"step": "install lighthouse", "command": "npm i -g lighthouse@12", "exit": code, "note": err[-300:]})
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
    cmd += ["--max", "1" if args.mode == "page" else str(OWN_BUDGET), "--concurrency", "2"]
    if local or args.mode == "review":
        return cmd
    cmd += ["--check-live", "--outside", "--lighthouse", "1" if args.mode == "page" else "5"]
    if args.mode != "page":
        cmd += ["--render", "all", "--outbound-links", "--ai-bot-probe"]
    return cmd + (["--desktop"] if keys.get("PSI_API_KEY") else [])


def run_folder(repo, args):
    base = repo / "seo-audit"
    if args.mode == "page":
        folder = base / "page"
    elif args.mode == "topic":
        folder = base / "topic" / args.topic
    else:
        day = datetime.date.today().isoformat()
        parent = base / ("review" if args.mode == "review" else "runs")
        folder, n = parent / day, 1
        while folder.exists():
            n += 1
            folder = parent / ("%s-%d" % (day, n))
    if args.mode in ("page", "topic") and folder.exists():
        shutil.rmtree(str(folder))
    folder.mkdir(parents=True)
    return folder


def show(cmd):
    return " ".join(c if re.match(r"^[\w./:=@%+,-]+$", c) else "'%s'" % c for c in cmd)


def collect(args, repo, runner):
    keys = repo_io.prepare(repo)
    profile_path, profile = repo_io.read_profile(repo)
    folder = run_folder(repo, args)
    (folder / "settings.json").write_text(json.dumps(repo_io.settings_for(profile), indent=2) + "\n")
    site = args.url or ""
    host = urlsplit(site).hostname or ""
    local = bool(args.dir) or bool(LOOPBACK.match(host))
    steps, items, pending = [], [], []
    extra = {}
    needs_lighthouse = not (local or args.other or args.mode == "review")
    if needs_lighthouse:
        lh = lighthouse(dict(os.environ), steps)
        if lh:
            extra["LIGHTHOUSE_PATH"] = lh
    env = engine_env(keys, repo, extra)
    crawl_file = folder / "seo-crawl.json"
    cmd = crawl_args(args, local, keys, crawl_file)
    code, _out, err = runner(cmd, env, folder)
    steps.append({"step": "engine crawl", "command": show(cmd), "exit": code, "note": err[-500:]})
    mapping_file = REFERENCES / "engine-map.md"
    mapping = cov.engine_map(mapping_file.read_text()) if mapping_file.exists() else {}
    rulings = {str(k): str(v) for k, v in (profile.get("rulings") or {}).items()}
    rulings = {k: "profile: %s (%s)" % (v, profile_path) for k, v in rulings.items()}
    addresses = folder / "addresses.txt"
    if crawl_file.exists():
        crawl = json.loads(crawl_file.read_text())
        got, wait = cov.engine_items(crawl, mapping, rulings, show(cmd), args.other)
        if args.mode == "topic":
            got = [i for i in got if cov.in_topic(i.get("engineRule", ""), args.topic)]
            wait = [p for p in wait if cov.in_topic(p.get("engineRule", ""), args.topic)]
        items += got
        pending += wait
        # The crawl's pages are what counts against the page budget; its sitemap list names URLs as the sitemap
        # wrote them (a public origin on a local build), not the address the crawler asked.
        read = [p.get("url") for p in crawl.get("pages") or [] if isinstance(p, dict) and p.get("url")]
        with addresses.open("a") as handle:
            handle.write("".join("%s\n" % u for u in read))
    if args.mode in ("audit", "review"):
        history = repo / "seo-audit" / ("review/history" if args.mode == "review" else "history")
        diff = ["node", str(ENGINE / "seo-diff.mjs"), "--history", str(history), str(crawl_file),
                "--out", str(folder / "seo-diff.json")]
        if crawl_file.exists():
            code, out, err = runner(diff, env, folder)
            steps.append({"step": "seo-diff", "command": show(diff), "exit": code, "note": (out + err)[-300:]})
    if args.mode == "audit":
        probe_env = dict(env, QA_ADDRESS_LOG=str(addresses))
        qa = ["bash", str(HERE / "quick-audit.sh"), "--no-repo" if args.other else str(repo), site]
        code, out, err = runner(qa, probe_env, folder)
        (folder / "quick-audit.txt").write_text(out)
        steps.append({"step": "quick-audit", "command": show(qa), "exit": code, "note": err[-300:]})
        got, wait = cov.quick_items(out, rulings, show(qa))
        items += got
        pending += wait
        if not args.other:
            probe_env = {k: v for k, v in env.items() if k not in repo_io.KEY_NAMES}
            items += run_probes(site, local, folder, probe_env, runner, steps)
            if not local:
                items += run_gsc(site, folder, keys, profile, probe_env, runner, steps)
    write_coverage(folder, site, args, items, pending, steps)
    return folder


def probe_items(path):
    return [cov.check_item(i) for i in json.loads(path.read_text()).get("coverage") or []] if path.exists() else []


def run_gsc(site, folder, keys, profile, env, runner, steps):
    """gsc.py on the profile's Search Console property (default sc-domain:<the site's domain>), inspecting
    the home page of each host hosts.py found serving a login page. It reads the key file itself."""
    zone = re.sub(r"^www\.", "", urlsplit(site).hostname or "")
    prop = str(profile.get("searchConsoleProperty") or "sc-domain:" + zone)
    hosts_file = folder / "hosts.json"
    hosts = (json.loads(hosts_file.read_text()).get("hosts") or []) if hosts_file.exists() else []
    login = [h["home"]["url"] for h in hosts if (h.get("home") or {}).get("login") and h["home"].get("url")]
    gsc = str(HERE / "gsc.py")
    base = (["uv", "run", "--no-project", "--with", "google-auth,requests", "python", "-I", gsc]
            if keys.get("GSC_SERVICE_ACCOUNT_JSON") else [sys.executable, "-I", gsc])
    cmd = base + ["--property", prop, "--run-dir", str(folder)] + [a for u in login[:20] for a in ("--inspect", u)]
    code, _out, err = runner(cmd, env, folder)
    steps.append({"step": "gsc", "command": show(cmd), "exit": code, "note": err[-300:]})
    return probe_items(folder / "gsc.json")


def run_probes(site, local, folder, probe_env, runner, steps):
    """The four probes, each writing its JSON with a `coverage` list into the run folder."""
    own_used = cov.page_budget(read_lines(folder / "addresses.txt"), urlsplit(site).hostname)[0]
    own_left = ["--budget", str(max(OWN_BUDGET - own_used, 0))]
    common = ["--site", site, "--out-dir", str(folder)] + (["--local"] if local else [])
    py = [sys.executable, "-I"]
    probes = (("dns-email", py + [str(HERE / "dns_email.py")], "dns-email.json"),
              ("hosts", py + [str(HERE / "hosts.py")] + own_left + ["--other-budget", str(OTHER_BUDGET)], "hosts.json"),
              ("index-status", ["node", str(HERE / "index_status.mjs")], "index-status.json"),
              ("third-parties", ["node", str(HERE / "third_parties.mjs")] + own_left, "third-parties.json"))
    items = []
    for name, base, out_name in probes:
        cmd = base + common
        code, _out, err = runner(cmd, probe_env, folder)
        steps.append({"step": "probe " + name, "command": show(cmd), "exit": code, "note": err[-300:]})
        items += probe_items(folder / out_name)
    return items


def read_lines(path):
    return path.read_text().splitlines() if path.exists() else []


def write_coverage(folder, site, args, items, pending, steps):
    for item in items:
        cov.check_item(item)
    own, others = cov.page_budget(read_lines(folder / "addresses.txt"), urlsplit(site).hostname or "")
    budget = OTHER_BUDGET if args.other else OWN_BUDGET
    over = sorted(h for h, n in others.items() if n > OTHER_BUDGET) + (["own site"] if own > budget else [])
    data = {
        "run": {"date": datetime.date.today().isoformat(), "site": site or str(args.dir), "mode": args.mode,
                "scope": "other" if args.other else "own", "pagesRead": own, "budget": budget,
                "otherSites": others, "overBudget": over},
        "items": items, "pending": pending, "totals": cov.totals(items), "steps": steps,
        "line": cov.coverage_line(items),
    }
    (folder / "coverage.json").write_text(json.dumps(data, indent=2) + "\n")
    (folder / "coverage.txt").write_text(cov.coverage_text(items, pending))


def parse(argv):
    parser = argparse.ArgumentParser(prog="collect.py", description=__doc__.split("\n")[0])
    parser.add_argument("--mode", choices=("audit", "review", "page", "topic"), default="audit")
    parser.add_argument("--url", help="the site (audit, review, topic) or the page (page)")
    parser.add_argument("--dir", type=Path, help="review only: a static build folder to crawl")
    parser.add_argument("--repo", type=Path, help="the product repository (default: the git checkout here)")
    parser.add_argument("--other", action="store_true", help="the site is not the product's own")
    parser.add_argument("--topic", choices=sorted(cov.TOPICS), help="topic mode: the area to check")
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


def main(argv, runner):
    args, repo = parse(argv)
    folder = collect(args, repo, runner)
    print(json.loads((folder / "coverage.json").read_text())["line"])
    print("run folder: %s" % folder)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], run))
