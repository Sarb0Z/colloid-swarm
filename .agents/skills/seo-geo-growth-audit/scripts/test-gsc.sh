#!/usr/bin/env bash
# Rows for gsc.py: the Search Console reader against recorded API responses (only the outgoing HTTP is
# replaced), and the not-obtained items without a key. No network, no google-auth needed.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
py="${PYTHON:-python3}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

repo="$scratch/product"
mkdir -p "$repo/seo-audit/runs/2026-12-07"
git -C "$repo" init -q
"$py" -I - "$here" "$repo" <<'PY'
import datetime, importlib.util, json, os, stat, sys
from pathlib import Path

spec = importlib.util.spec_from_file_location("gsc", sys.argv[1] + "/gsc.py")
gsc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gsc)
repo = Path(sys.argv[2])
run = repo / "seo-audit" / "runs" / "2026-12-07"
today = datetime.date(2026, 12, 7)
PROP = "sc-domain:claims-org.example"


def fail(msg):
    print("FAIL  " + msg)
    sys.exit(1)


# 1. No key yet: .env is created 0600, the run folder gets the not-obtained items, nothing is sent.
sent = []
assert gsc.main(["--property", PROP, "--run-dir", str(run), "--inspect", "https://app.claims-org.example/login"],
                lambda key: sent.append(key), today) == 0
env = repo / "seo-audit" / ".env"
if stat.S_IMODE(os.stat(env).st_mode) != 0o600:
    fail(".env was not created with mode 0600")
data = json.loads((run / "gsc.json").read_text())
states = [(i["check"], i["state"], i["needs"].split(":")[0]) for i in data["coverage"]]
if sent or states != [("SI-01", "not-obtained", "operator"), ("TS-54", "not-obtained", "operator")]:
    fail("without a key: %r, sent %r" % (states, sent))
if not data["coverage"][0]["tried"][0].startswith("`uv run --no-project --with google-auth,requests python -I gsc.py"):
    fail("tried does not quote the command: %r" % data["coverage"][0]["tried"])
print("ok    without a key both items are not-obtained, need the operator, and no request is made")

# 2. With a key: the recorded answers of searchAnalytics.query and urlInspection.index.inspect.
key = repo / "seo-audit" / "service-account.json"
key.write_text("{}")
env.write_text(env.read_text() + "GSC_SERVICE_ACCOUNT_JSON=%s\n" % key)
ANALYTICS = {"rows": [{"keys": ["claims software", "https://claims-org.example/"], "clicks": 12, "impressions": 340,
                       "ctr": 0.0353, "position": 8.2}], "responseAggregationType": "byPage"}
INSPECTION = {"inspectionResult": {"inspectionResultLink": "https://search.google.com/search-console/inspect?resource_id=x",
                                   "indexStatusResult": {"verdict": "NEUTRAL", "coverageState": "Excluded by 'noindex' tag",
                                                         "robotsTxtState": "ALLOWED", "indexingState": "BLOCKED_BY_META_TAG",
                                                         "pageFetchState": "SUCCESSFUL", "lastCrawlTime": "2026-11-30T10:00:00Z"}}}


class Response:
    def __init__(self, status, body):
        self.status_code, self._body, self.text = status, body, json.dumps(body)

    def json(self):
        return self._body


class Session:
    def __init__(self):
        self.calls = []

    def post(self, url, json=None, timeout=None):
        self.calls.append((url, json))
        if "searchAnalytics" in url:
            return Response(200, ANALYTICS)
        return Response(200, INSPECTION)


session = Session()
gsc.main(["--property", PROP, "--run-dir", str(run), "--inspect", "https://app.claims-org.example/login"],
         lambda k: session, today)
data = json.loads((run / "gsc.json").read_text())
url, body = session.calls[0]
if url != "https://www.googleapis.com/webmasters/v3/sites/sc-domain%3Aclaims-org.example/searchAnalytics/query":
    fail("analytics URL: %s" % url)
if (body["startDate"], body["endDate"], body["dataState"]) != ("2026-11-07", "2026-12-04", "final"):
    fail("analytics window: %r" % body)
if data["searchAnalytics"]["rows"][0] != {"query": "claims software", "page": "https://claims-org.example/", "clicks": 12,
                                          "impressions": 340, "ctr": 0.0353, "position": 8.2}:
    fail("rows: %r" % data["searchAnalytics"]["rows"])
if session.calls[1][1] != {"inspectionUrl": "https://app.claims-org.example/login", "siteUrl": PROP}:
    fail("inspection body: %r" % (session.calls[1],))
if data["inspections"][0]["indexingState"] != "BLOCKED_BY_META_TAG":
    fail("inspection: %r" % data["inspections"])
if [i["state"] for i in data["coverage"]] != ["ran", "ran"]:
    fail("coverage with answers: %r" % data["coverage"])
print("ok    with a key the last 28 days of final data and each inspected URL's index state are read, and both items ran")


# 2b. A key file that is not a service account key: the items are not-obtained naming the parse error, no crash.
def unreadable(key_file):
    raise ValueError("Service account info was not in the expected format, missing fields client_email")


assert gsc.main(["--property", PROP, "--run-dir", str(run), "--inspect", "https://app.claims-org.example/login"],
                unreadable, today) == 0
data = json.loads((run / "gsc.json").read_text())
if [(i["check"], i["state"]) for i in data["coverage"]] != [("SI-01", "not-obtained"), ("TS-54", "not-obtained")] \
        or "missing fields client_email" not in data["coverage"][0]["tried"][0]:
    fail("an unreadable key: %r" % data["coverage"])
print("ok    a key file that is not a service account key makes both items not-obtained, quoting why, without a crash")


# 3. The account is not a user on the property: Google's 403 becomes a not-obtained item naming it.
class Refusing(Session):
    def post(self, url, json=None, timeout=None):
        return Response(403, {"error": {"code": 403, "message": "User does not have sufficient permission for site"}})


gsc.main(["--property", PROP, "--run-dir", str(run)], lambda k: Refusing(), today)
data = json.loads((run / "gsc.json").read_text())
first = data["coverage"][0]
if first["state"] != "not-obtained" or "sufficient permission" not in first["tried"][0] or "Users and permissions" not in first["needs"]:
    fail("a refusal: %r" % first)
print("ok    a 403 from Search Console is not-obtained, quoting Google's message, and says how to add the account")
PY
echo "all gsc rows pass"
