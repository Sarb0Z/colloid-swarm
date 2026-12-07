# Evidence: the run folder an audit reads

One audit run reads the site once, into one folder, and every later step reads that folder. `scripts/collect.py` writes it; the area helpers and the lead read it; nothing else fetches the site except a helper re-checking a finding.

## Contents

- Run folder
- Coverage
- Helper return format
- Page budget

## Run folder

`<product repository>/seo-audit/runs/<YYYY-MM-DD>/` (a second run that day is `<YYYY-MM-DD>-02`, then `-03`; `runs/latest` is a symlink to the newest, for audit, page and topic runs alike). The crawl reads at most 800 pages (`--max`: 1,000 less a 200-page reserve for the probes). The whole `seo-audit/` folder stays out of git through `.git/info/exclude`.

| File | Written by | Holds |
|---|---|---|
| `settings.json` | `collect.py` | What the engine reads: the profile's banned and verify lists, brand and trailing-slash settings |
| `seo-crawl.json` | engine `seo-crawl.mjs` | Pages, findings, passes, `notChecked`, render sample, lab speed, outbound links, AI-bot probe, robots, redirects (the engine's own schema) |
| `seo-diff.json` | engine `seo-diff.mjs` | Changes since the previous run's crawl |
| `quick-audit.txt` | `quick-audit.sh` | `[PASS\|WARN\|FAIL\|SKIP\|DATA] <ID> - <detail>` lines for repository checks and the live checks the engine lacks |
| `dns-email.json` | probe | SPF, DMARC, DKIM selectors, MX, CAA, DNSSEC, each with the command that read it |
| `hosts.json` | probe | Every host found for the domain (crt.sh and Cert Spotter, both asked every run, plus the common names in DNS): status, `X-Robots-Tag`, robots meta, robots.txt, whether it serves a login page; `certificateLogs` says whether each log answered and how many names it gave |
| `index-status.json` | probe | Each `site:` query, the engine page read, the result count and URLs, or the bot wall met |
| `third-parties.json` | probe | Per sampled page, each outside host it loaded and how many requests |
| `addresses.txt` | `collect.py` and every probe | Every address read, one per line, so the page budget can be counted |
| `search-status.json` | `search-status.py` | Search Console and index status read for TS-52 |
| `helpers/<area>.json` | the lead | Each helper's return, saved as it came |
| `merge.json` | the lead | Where each engine finding, helper finding and lead probe went in the report |
| `coverage.json`, `coverage.txt` | `collect.py`, then `coverage.py merge` | Below |

## Coverage

Every check the run could have made ends in exactly one of four states:

| State | Means | Carries |
|---|---|---|
| `ran` | The evidence was read and judged | `evidence`: a path in the run folder, a URL, or `file:line` |
| `not-applicable` | The check cannot apply to this site | `evidence` that shows why (no video on the site, no paginated list) |
| `ruled-out` | The owner ruled it out | `ruling`: the profile line and its source |
| `not-obtained` | The evidence is missing | `tried`: each way attempted, a command or tool in a code span with its result; `needs`: one of `operator: <what>`, `money: <what>`, `vantage: <what>`, `restart: <server>` |

A `not-obtained` item never has an empty `tried`, and each entry reads ``<command or tool>` → <its result>``; `coverage.py` refuses any other form, in a helper's return too. A way still untried that needs nothing from the operator is tried before the item is written.

`coverage.json` also records the run (`run.mode`, `run.topic`) and `areas`, the helper areas whose returns `merge` requires: the seven website areas for an audit, plus `stores` when the crawl found the site's own app links, or the topic's one area. When acquisition is in scope, the lead also dispatches the `channels` helper; `merge` does not require that return, so the lead checks it is there. A ruling read from the draft profile is a `pending` item with source `profile:draft` and the ruling as its reason, waiting for the owner; only the approved profile rules a check out.

```json
{
  "run": { "date": "2026-12-07", "site": "https://claims-org.example", "scope": "own", "pagesRead": 412, "budget": 1000 },
  "items": [
    { "check": "TS-13", "source": "engine", "state": "ran", "evidence": "seo-crawl.json#/pages" },
    { "check": "MD-05", "source": "engine", "state": "not-applicable", "evidence": "no <video> or video embed on 16 pages" },
    { "check": "GE-01", "source": "quick-audit", "state": "ruled-out", "ruling": "profile: no llms.txt (plans/aeo-plan.md:3)" },
    { "check": "PF-19", "source": "engine", "state": "not-obtained",
      "tried": ["`seo-crawl.mjs --outside` → PageSpeed answered 429 without a key"],
      "needs": "operator: a free PageSpeed Insights API key in seo-audit/.env" }
  ],
  "totals": { "ran": 0, "notApplicable": 0, "ruledOut": 0, "notObtained": { "operator": 0, "money": 0, "vantage": 0, "restart": 0 } }
}
```

`source` is `engine`, `quick-audit`, `probe:<name>` or `helper:<area>`. `check` is our check ID; an engine rule with no mapped ID keeps the engine's rule ID until `engine-map.md` gives it one.

Two more keys sit beside `items`, outside the four states and the coverage line. `pending` lists the engine and quick-audit items whose reason names no outside resource, only a judgement (a link or structured-data finding to weigh): each carries `check`, `source`, `reason` and, from the engine, `engineRule`, and the helper whose area holds the check settles it as a finding, a pass, `notApplicable` or `ruledOut`. `steps` lists each command the run started, with its exit code and the end of its output, so a step that failed shows why.

`coverage.txt` prints one row per item and, last, the coverage line the report quotes:

`Coverage: <ran> of <applicable> checks ran; <n> need you (<items>); <m> need a resource this machine lacks (<items>).`

`applicable` is every item less the `not-applicable` and `ruled-out` ones.

`pending` holds every engine finding (`engineFinding` id such as `C-011`, `check`, `reason`) and every crawl note (`source: "engine-note"`). `python3 -I scripts/coverage.py merge <run> <run>/helpers/*.json` fails, naming each, when a pending finding or note is in no bucket of a helper return, or when a check the area lists is in no bucket of that area's return. An accepted exception whose `sourceKind` is `code-comment` or `draft-profile` counts as a finding, never a pass.

`merge.json` is `{"entries": [{"from": ..., "to": ...}]}`. `from` is `engine:<id>`, `helper:<area>:finding:<check>`, `helper:<area>:notObtained:<check>` or `lead:<probe>`; `to` is `report:<exact heading>`, `merged:<other from>` or `rejected:<evidence>`. `python3 -I scripts/coverage.py check <run> <report.md>` fails on an unmapped entry, a missing heading, a "What is healthy" line naming a check a helper returned as a finding, or a `vantage:` need absent from "Not obtained"; it prints `merge check: ok` when none applies.

`coverage.py merge` exits 1 and lists every gap, writing nothing, when a pending item or a listed check sits in no bucket, and exits 2 on a malformed return. It reads each area's checks from that area's "Reference files:" or "Skill and files:" line in `helpers.md` (ranges expanded; only two-letter-prefix IDs count). Each merged item carries an `outcome`: `finding`, `pass`, `accepted-exception` (an owner ruling only) or `rejected`.

A step that failed appears as a `not-obtained` item whose `tried` entry reads "`<command>` → exit <n>: <stderr line>". TS-52 is pending from `probe:search-status`, which reads `search-status.json`.

## Helper return format

Each area helper returns one JSON block in its reply and writes nothing; `area` is one of the nine slugs `crawl`, `render`, `content`, `schema`, `ai`, `analytics`, `trust`, `channels`, `stores` (the Areas of `helpers.md`, in order), and the lead saves the return as `helpers/<slug>.json`:

```json
{
  "area": "trust",
  "findings": [
    { "check": "TS-28", "engineRule": "TRUST-01", "severity": "Worth doing", "owner": "agent",
      "title": "The Content-Security-Policy allows inline scripts", "what": "…", "fix": "…",
      "evidence": [ { "url": "https://claims-org.example/", "detail": "script-src 'self' 'unsafe-inline'" },
                    { "file": "next.config.ts", "line": 28, "detail": "the header's source" } ] }
  ],
  "passes": [ { "check": "TS-23", "detail": "…", "evidence": [ { "url": "https://claims-org.example/", "detail": "certificate valid to 2027-02-11" } ] } ],
  "notApplicable": [ { "check": "…", "evidence": "…" } ],
  "ruledOut": [ { "check": "…", "ruling": "…" } ],
  "acceptedExceptions": [ { "check": "…", "engineFinding": "C-011 or null", "ruling": "…", "source": "docs/discoverability-profile.md:12", "sourceKind": "owner-ruling | code-comment | draft-profile" } ],
  "rejected": [ { "engineFinding": "C-012", "check": "…", "evidence": "…" } ],
  "notObtained": [ { "check": "…", "what": "…", "tried": ["`<command or tool>` → <its result>"], "needs": "operator: …" } ],
  "pagesFetched": 3
}
```

- `severity` is one of the skill's words: `Blocking`, `Serious`, `Worth doing`, `Marginal`.
- `owner` is `agent` (a code fix the agent can make after approval) or `owner` (content, facts, accounts, business decisions).
- Every finding and every pass carries at least one evidence entry with a `url` (a page or a run-folder file) or a `file` and `line`.
- `engineRule` is set when the evidence came from the engine; a finding or pass may also carry `engineFinding`, the id of the pending finding it settles.
- `rejected` names the engine finding (or, for a crawl note, `note` in its place) the helper found wrong, with the evidence.
- Every pending item in the area, and every check the area lists, appears in exactly one bucket.

## Page budget

One audit reads at most 1,000 pages of the product's own site, two requests at a time, across every agent in it; a site that is not the product's own is read at most 200 pages per task. `collect.py` spends most of the budget; a helper fetches only to re-check a finding, at most 10 pages, and reports them in `pagesFetched`. `addresses.txt` is the count.
