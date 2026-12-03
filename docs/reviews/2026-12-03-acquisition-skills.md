# Hostile review: three audit skills (site, app stores, acquisition)

Plan round and code round over the wave that fixes the site audit scripts'
verdicts, adds `app-store-audit` and `acquisition-audit`, and gives each skill
keyless scripts and a tool registry. Base `43d5f05`. Three workloop lanes
(`site`, `store`, `lanes`) and the lead's commits on `main`.

Covers: 43d5f05..7e6f8ec
Covers: 43d5f05..6a3700e
Covers: 43d5f05..f2c796e
Covers: 43d5f05..5f0dc52

## Plan round

Reviewer: `reviewer` on opus over the plan at sha256 `caa7869f…e903`.
CONFORMANCE: no. EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | The plan changed statuses that the skill's `AGENTS.md` fixed (a 403 robots.txt, the sitemap lookup order), sat in a gitignored folder no lane could read, and left the contract unwritten at `init` | Fix: the `site` lane owns `AGENTS.md` and rewrites those lines with the code; each lane got a written contract by path; 403 and 429 rows added; 401, 403 and 429 are WARN "not read" |
| 2 | P1 | Script verdicts rested on facts marked inferred: store field limits, "unused budget" called Apple's rule, export file headers, unlabelled cross-link rules, the status feed's `end` key | Fix: the lead re-read every store limit and rule as raw page text and probed the feed; bytes used is detail, not a rule; `segments.py` reads any CSV with `Clicks` and `Impressions`; own-rule warnings end "(working rule)" |
| 3 | P1 | No acceptance for the certificate and canonical changes, the request bounds, the ask's lanes in the references, the seven corrected lines, or an end-to-end run | Fix: lines added to each lane contract and to the lead's acceptance |
| 4 | P2 | Existing test rows that change were not listed; an HTML or empty robots.txt graded unlike a 404 | Fix: rows listed; HTML and empty graded like a 4xx, FAIL only when the repository ships a source the site does not serve |
| 5 | P2 | Private surfaces not addressed by the new FAILs | Fix: `SKILL.md` reads a blocked or noindex state as the expected one on a private surface |
| 6 | P2 | Indexing state undefined across TS-22, TS-15, the flag and `--sample 0` | Fix: one state table in the `site` contract |
| 7 | P2 | Several, broken or off-host sitemaps undefined; LIVE and the sample each deciding | Fix: one table; LIVE decides and hands its list to the sample |
| 8 | P2 | Three copies of measurement and tool text and of detection code; no owner of a combined report | Fix: one owner per fact, `acquisition-audit` owns the combined report; code duplication accepted as debt `audit-skills-duplicate-detection` |
| 9 | P2 | Brand share over the listed queries overstates brand | Fix: SG-03 prints what the listed queries do not cover |
| 10 | P2 | Own rules presented without a label | Fix: "(working rule)" in output and reference rows |
| 11 | P2 | Google Play fetched with a browser user agent; terms not named; no spacing | Fix: an honest user agent works; 3 seconds between requests, 25 pages a run; the terms set aside are named in the final report |
| 12 | P2 | Lane `site` too large; four writers; no token estimate | Partly: the two new tools moved to the lead; the verdict changes stay one lane because they share three files and one suite; reason and budget stated |
| 13 | P2 | `compare-audits.sh` status order and `search-status.py` exit undefined | Fix: order and lists defined; a failed fetch is a SKIP and exit 0 |
| — | AMBIGUITY | "all the third party tools": documented, or wired in | To the operator: documented with endpoints now; registering chosen vendors' MCP servers waits on which accounts the operator holds |
| — | AMBIGUITY | "market segmentation": observed make-up, or target segments | Both: observed from exports, target as stated by the owner or sized by `market-researcher` |
| — | AMBIGUITY | Demo cards for the new skills: functional text or the operator's copy | Written as functional text from each skill's description; named in the final report for rewording |

## Code round

Reviewer: `reviewer` on opus over the three lane tips and `main` at `3830dbe`.
CONFORMANCE: no. EFFECTS: none irreversible (the lane suites, the lead's test,
and about 30 single-page reads of public documentation, of which about 35
quoted statements were checked and two failed).

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | The three new test files are in neither `check-all.sh` nor CI and are not executable, so `lint-suite.py` and the suite fail once the lanes land | Fix in `29306f1`: one line each in `check-all.sh`, one CI step each, the files executable; `lint-suite.py` reports script and CI in agreement |
| 2 | P1 | `lanes.md` LN-11 and `geo.md` said Google's AI features need only ordinary indexing; Google also requires the site's inclusion in Search Console's generative AI setting | Fix in `8645857`: both lines quote Google's sentence |
| 3 | P1 | A robots.txt or named sitemap reached through a redirect is a FAIL, against the Google page the lane cites | Fix in `14c0042` (the lane's worker, resumed after the account's usage limit): up to 5 redirects followed on the audited host pair and the final answer graded, rows added. The lead's `7e6f8ec` makes a redirect off the pair a WARN naming its target, never a FAIL, because Google's page (updated 2026-12-02) states only that after five hops it "treats it as a 404 for the robots.txt file" |
| 4 | P1 | AS-01 said the name is "the first thing matched"; AS-03 and AK-04 made filling the keyword field a rule | Fix in `8645857`: the ordering clause is gone; fill is a working rule and the lint prints bytes used as detail |
| 5 | P1 | Rows quoted from a researcher's report carried no "reported" mark, against the new skills' own rule | Fix in `8645857`: the rule now says where the mark lives (each Sources section names the rows the lead read and those a researcher read; a summarising-fetch line or column says "reported" where it stands); LN-18, LN-19, SG-12 and the site registry's quote column marked |
| 6 | P2 | AS-06's quote cut Apple's qualifier on orientation and previews | Fix: the reference quotes it whole (`8645857`); the script's line states Apple's conditions (`6a3700e`) |
| 7 | P2 | A misquoted spam-policy phrase (XL-13); TS-50 asked for an exact threshold Google calls inexact | Fix in `8645857` |
| 8 | P2 | A robots.txt or sitemap fetch that did not complete is a FAIL | Fix in `14c0042`: WARN "not read" with curl's exit code |
| 9 | P2 | A relative `Sitemap:` value is reported as "another host" and `/sitemap.xml` is never tried | Fix in `14c0042`: its own WARN quoting Google's "must be a fully qualified URL"; `/sitemap.xml` is still probed |
| 10 | P2 | `surfaces.py` counts a `SoftwareApplication` node as the organization and misses a nested one | Filed as a breadcrumb |
| 11 | P2 | `surfaces.py` and `search-status.py` do not catch `http.client` errors or a malformed feed URL; the `FETCH` id was undocumented | `FETCH` documented in `8645857`; the exception handling filed as a breadcrumb |
| 12 | P2 | `compare-audits.sh`: a check that stops running lands under GONE CHECKS, which the verify step did not read; the SAMPLE anchor takes the first line; an empty file exits 0 | The verify step reads GONE CHECKS (`8645857`); the anchor, the empty file and a fixture built from real output filed as a breadcrumb |
| 13 | P2 | `AGENTS.md`, `sample.sh`'s header and one test label no longer match the code; the prefix list lacks LO and EC | Fix in `14c0042` and `6dc38bc` |
| 14 | P2 | The Bingbot warning speaks for other engines; the lint adds filler words beyond Apple's examples without a label; the emoji ranges include star and tick symbols | The Bingbot sentence names Bing only (`14c0042`); the filler list keeps Apple's two examples and labels the rest "(working rule)" (`6a3700e`); the emoji ranges filed as a breadcrumb |
| — | AMBIGUITY | A 503 robots.txt: always a wall, or only with other wall evidence | (a) kept, as `page_blocked` defines it; the WARN states that Google stops crawling if Googlebot receives the same 503 (`14c0042`) |
| — | HANDOFF | No execution evidence for the end-to-end skill runs or the pre-launch fixture outputs | A `qa-verifier` run on the composed tree (below) |

## Lead follow-ups after the code round

Not re-reviewed by a second reviewer; each carries its suite run and one
mutation that fails it.

- `7e6f8ec` (site lane): a robots.txt or sitemap redirect off the audited host
  pair is a WARN naming its target; more than five hops keeps Google's rule.
- `6a3700e` (store lane): the filler-word and AS-06 lines above.
- `006a62b` (main): a raw re-read of the vendors' pages; each tool-registry
  cell is marked by how it was read, and five claims no page confirmed are
  reworded or marked unconfirmed (`.agents/knowledge/research/2026-12-03-tool-vendor-reread.md`).
- `5f0dc52` (main): the two QA findings below.

## QA

`qa-verifier` on the composed tree (main `006a62b` with the three lane tips),
briefed with the ask, the plan's acceptance and the lane contracts, never the
diff. Plan acceptance lines 1 to 5 and 7 to 9 passed; the five suites exit 0
under Python 3 and 3.8; the pre-launch fixture's three states gave the
expected verdicts; the three changes after the contracts held live.

| Finding | Disposition |
|---|---|
| Line 6: `demo/check-inventory.py` exits 1, the showcase panel stale against the site skill's `SKILL.md` | Fix in `1ab3343` (panels regenerated); `check-inventory.py` exits 0 |
| `store-listing.py apple` prints no app name or seller, so a run cannot show it read the intended app | Fix in `5f0dc52`: AS-09 prints name, seller and bundle ID; rerun live, it reads "Wikipedia" by Wikimedia Foundation (bundle org.wikimedia.wikipedia) |
| SD-11 gives one shared URL for its retired features, where line 4 asks for each one's | Fix in `5f0dc52`: each retirement names its dated changelog entry or blog post |
