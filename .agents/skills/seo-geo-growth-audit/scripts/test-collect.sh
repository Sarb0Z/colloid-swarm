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

product() {  # product <name> -> a git repository with a draft profile that rules one check out
  local r="$scratch/$1"
  mkdir -p "$r/seo-audit"
  git -C "$r" init -q
  printf '<p>app</p>\n' >"$r/index.html"
  cat >"$r/seo-audit/profile.draft.md" <<'MD'
# Discoverability profile (draft)

```json site-audit
{ "banned": ["guaranteed approval"], "verify": ["24/7"],
  "rulings": { "URL-07": "no old site to redirect from (owner, 2026-12-07)" } }
```
MD
  printf '%s' "$r"
}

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
        assert i["tried"] and all(re.search(r"`[^`]+` — ", t) for t in i["tried"]), i
        assert i["needs"].split(":")[0] in ("operator", "money", "vantage", "restart"), i
ran = sum(i["state"] == "ran" for i in items)
applicable = sum(i["state"] in ("ran", "not-obtained") for i in items)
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
  [ "$(stat -f %Lp "$repo/seo-audit/.env" 2>/dev/null || stat -c %a "$repo/seo-audit/.env")" = 600 ] || fail "fixture-$site: .env is not 0600"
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
[ -f "$repo/seo-audit/page/coverage.json" ] && [ -f "$repo/seo-audit/topic/schema/coverage.json" ] || fail "scoped coverage missing"
"$py" -I - "$repo/seo-audit/topic/schema/coverage.json" <<'PY' || fail "topic coverage holds another topic's rule"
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
