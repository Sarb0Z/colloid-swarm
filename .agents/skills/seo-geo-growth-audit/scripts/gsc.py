#!/usr/bin/env python3
"""gsc.py: Search Console search analytics and URL Inspection for an audit run, with a service account.

Usage: uv run --no-project --with google-auth,requests python -I gsc.py --property PROPERTY --run-dir DIR
           [--repo DIR] [--days N] [--inspect URL ...]

(--no-project: a product repository's own pyproject.toml is not synced for this.)

PROPERTY is the Search Console property the service account was added to: `sc-domain:example.com`
or a URL prefix such as `https://www.example.com/`. The key is the JSON file named by
GSC_SERVICE_ACCOUNT_JSON in <repo>/seo-audit/.env; it is read here and goes nowhere else. Reads the
last --days days of clicks, impressions, CTR and position by query and page (final data, up to
ROW_CAP rows), and inspects each --inspect URL (at most MAX_INSPECT; Google allows 2,000 a day per
property). Writes DIR/gsc.json with a `coverage` list: SI-01 (search analytics) and TS-54 (index
state of the inspected URLs). Without the key, or when Google refuses, the items are not-obtained
with what was tried. Read-only scope. Exit 0 when it ran, 2 on a usage error.
"""
import argparse
import datetime
import importlib.util
import json
import sys
from pathlib import Path
from urllib.parse import quote

HERE = Path(__file__).resolve().parent
SCOPE = "https://www.googleapis.com/auth/webmasters.readonly"
ANALYTICS = "https://www.googleapis.com/webmasters/v3/sites/%s/searchAnalytics/query"
INSPECT = "https://searchconsole.googleapis.com/v1/urlInspection/index:inspect"
ROW_CAP = 25000
MAX_INSPECT = 50
COMMAND = "uv run --no-project --with google-auth,requests python -I gsc.py"


def _sibling(name):
    spec = importlib.util.spec_from_file_location("site_audit_" + name, str(HERE / (name + ".py")))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def google_session(key_file):
    """Real effect: an HTTP session authorised as the service account, read-only scope."""
    from google.auth.exceptions import GoogleAuthError
    from google.auth.transport.requests import AuthorizedSession
    from google.oauth2 import service_account
    credentials = service_account.Credentials.from_service_account_file(str(key_file), scopes=[SCOPE])
    session = AuthorizedSession(credentials)
    session.failures = (GoogleAuthError,)  # a refused token refresh (a wrong or revoked key) surfaces on a request
    return session


def post(session, url, body):
    """(status, parsed JSON or None, text) for one POST; a transport or sign-in failure is status 0."""
    try:
        response = session.post(url, json=body, timeout=60)
    except (OSError,) + getattr(session, "failures", ()) as err:
        return 0, None, str(err)[:300]
    try:
        return response.status_code, response.json(), response.text[:300]
    except ValueError:
        return response.status_code, None, response.text[:300]


def item(check, ok, evidence, tried, needs):
    if ok:
        return {"check": check, "source": "probe:gsc", "state": "ran", "evidence": evidence}
    return {"check": check, "source": "probe:gsc", "state": "not-obtained", "tried": tried, "needs": needs}


def refused(status, data, text):
    message = (data or {}).get("error", {}).get("message") if isinstance(data, dict) else None
    return "HTTP %s: %s" % (status, message or text or "no answer")


def analytics(session, prop, days, today):
    end = today - datetime.timedelta(days=3)  # Search Console's final data lags about two to three days
    start = end - datetime.timedelta(days=days - 1)
    body = {"startDate": start.isoformat(), "endDate": end.isoformat(), "dimensions": ["query", "page"],
            "rowLimit": ROW_CAP, "dataState": "final"}
    status, data, text = post(session, ANALYTICS % quote(prop, safe=""), body)
    if status != 200 or not isinstance(data, dict):
        return {"window": [body["startDate"], body["endDate"]], "error": refused(status, data, text)}
    rows = [{"query": r["keys"][0], "page": r["keys"][1], "clicks": r.get("clicks", 0),
             "impressions": r.get("impressions", 0), "ctr": r.get("ctr", 0), "position": r.get("position")}
            for r in data.get("rows") or [] if isinstance(r, dict) and len(r.get("keys") or []) == 2]
    return {"window": [body["startDate"], body["endDate"]], "rows": rows, "capped": len(rows) >= ROW_CAP}


def inspect(session, prop, urls):
    found = []
    for url in urls[:MAX_INSPECT]:
        status, data, text = post(session, INSPECT, {"inspectionUrl": url, "siteUrl": prop})
        result = ((data or {}).get("inspectionResult") or {}) if isinstance(data, dict) else {}
        index = result.get("indexStatusResult") or {}
        if status != 200:
            found.append({"url": url, "error": refused(status, data, text)})
            continue
        found.append({"url": url, "verdict": index.get("verdict"), "coverageState": index.get("coverageState"),
                      "indexingState": index.get("indexingState"), "robotsTxtState": index.get("robotsTxtState"),
                      "pageFetchState": index.get("pageFetchState"), "lastCrawlTime": index.get("lastCrawlTime"),
                      "googleCanonical": index.get("googleCanonical"), "userCanonical": index.get("userCanonical"),
                      "link": result.get("inspectionResultLink")})
    return found


def collect(prop, run_dir, key_file, days, urls, session_for, today):
    cmd = "`%s --property %s --run-dir %s`" % (COMMAND, prop, run_dir.name)
    if not key_file:
        need = "operator: a Search Console service account JSON file, its path as GSC_SERVICE_ACCOUNT_JSON in seo-audit/.env, the account added to %s as a user" % prop
        tried = ["%s → GSC_SERVICE_ACCOUNT_JSON is not set in seo-audit/.env" % cmd]
        return {"property": prop, "coverage": [item("SI-01", False, None, tried, need)]
                + ([item("TS-54", False, None, tried, need)] if urls else [])}
    if not Path(key_file).is_file():
        need = "operator: the service account file at the path GSC_SERVICE_ACCOUNT_JSON names"
        tried = ["%s → %s is not a readable file" % (cmd, key_file)]
        return {"property": prop, "coverage": [item("SI-01", False, None, tried, need)]}
    try:
        session = session_for(key_file)
    except (OSError, ValueError, KeyError) as err:
        need = "operator: a service account key file Google issued (JSON, with client_email and private_key) at the path GSC_SERVICE_ACCOUNT_JSON names"
        tried = ["%s → %s could not be read as a service account key: %s" % (cmd, key_file, str(err)[:200])]
        return {"property": prop, "coverage": [item("SI-01", False, None, tried, need)]
                + ([item("TS-54", False, None, tried, need)] if urls else [])}
    data ={"property": prop, "searchAnalytics": analytics(session, prop, days, today)}
    data["inspections"] = inspect(session, prop, urls) if urls else []
    sa_error = data["searchAnalytics"].get("error")
    need = "operator: the service account added to the Search Console property %s (Settings > Users and permissions)" % prop
    cover = [item("SI-01", not sa_error, "gsc.json#/searchAnalytics (%d rows)" % len(data["searchAnalytics"].get("rows") or []),
                  ["%s → %s" % (cmd, sa_error)], need)]
    if urls:
        bad = [i for i in data["inspections"] if i.get("error")]
        cover.append(item("TS-54", len(bad) < len(data["inspections"]), "gsc.json#/inspections",
                          ["%s → %s" % (cmd, bad[0]["error"] if bad else "no inspection ran")], need))
    data["coverage"] = cover
    return data


def main(argv, session_for, today):
    parser = argparse.ArgumentParser(prog="gsc.py")
    parser.add_argument("--property", required=True)
    parser.add_argument("--run-dir", required=True, type=Path)
    parser.add_argument("--repo", type=Path)
    parser.add_argument("--days", type=int, default=28)
    parser.add_argument("--inspect", action="append", default=[], metavar="URL")
    args = parser.parse_args(argv)
    if not (args.property.startswith("sc-domain:") or args.property.startswith(("http://", "https://"))):
        parser.error("--property is sc-domain:<domain> or a URL prefix")
    if not args.run_dir.is_dir() or not 1 <= args.days <= 480:
        parser.error("--run-dir must exist, and --days be 1 to 480 (Search Console keeps 16 months)")
    repo_io = _sibling("audit_repo")
    root = repo_io.git(args.repo or args.run_dir, "rev-parse", "--show-toplevel")
    if not root:
        parser.error("no git repository at %s; pass --repo" % (args.repo or args.run_dir))
    keys = repo_io.prepare(Path(root))
    data = collect(args.property, args.run_dir, keys.get("GSC_SERVICE_ACCOUNT_JSON"), args.days, args.inspect,
                   session_for, today)
    (args.run_dir / "gsc.json").write_text(json.dumps(data, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], google_session, datetime.date.today()))
