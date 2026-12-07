# Review: site audit redesign and the obtain-before-reporting rule

Scope: workloop run `site-audit-redesign`. It vendors seo-supervisor 3.0.0's site engine into `seo-geo-growth-audit`, rebuilds the three audit skills around one evidence run and helpers per area, and adds a harness-wide rule that a session obtains missing evidence before reporting it unchecked, in a `not obtained:` form that a Stop check reads. Plan: the operator-approved plan of 2026-12-07, with rulings D1 to D17 recorded in `.agents/decisions.md` (`vendored-site-engine`, `audit-*`, and the entries lane H adds). Contract: `.agents/playbooks/hostile-review.md`.

## Round 1, plan (2026-12-07)

Reviewer: `reviewer` persona on opus, read-only, over the plan file (sha256 `b852f340…`) at HEAD `8515951`. Conformance: no. No blocking finding, ten serious, thirteen minor. The lead checked the facts behind the serious findings directly instead of a disprove cell: the closure imports (`crawl/page.mjs:63`, `checks/site-hygiene.mjs:16`, `checks/assets.mjs:12`, `deploy-check.mjs:15-16`), the settings folder's refusal of a relative path (`lib/settings-dir.mjs:9-19`), the normalizer's Stop fields (`.agents/claude/normalize-hook.py:226-230`), the engine's render and Lighthouse caps (`checks/render.mjs:427`, `checks/lighthouse.mjs:195`) and the declared systems (`.agents/policy.json`); each held.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The engine subset named in the plan omits modules it imports (`keyword-ideas.mjs`, `gsc-import.mjs`, `links-import.mjs`, `images.mjs`, `update-check.mjs`, `google/search-console.mjs`, `google/session.mjs`), so it fails to load | Adopted: vendor the computed import closure, list it in `engine/FORK.md`, and review the whole closure |
| 2 | serious | Pointing the engine's settings folder at the product's audit folder puts OAuth tokens and add-ons in the working tree, against the engine's own refusal | Adopted: no settings-folder patch; `SEO_SUPERVISOR_HOME` is an absolute per-product folder outside the repository |
| 3 | serious | The rule's ask list omitted "private data to an outside service", which the operator's ruling names | Adopted in both the root rule and the output-style line |
| 4 | serious | The Stop check would bounce sentences the contract requires ("state what remains unverified", "names as unverified", disprove labels) | Adopted: those contract lines move to the `not obtained:` form; disprove labels and qa-verifier's coverage-gaps block are exempt, with firing rows |
| 5 | serious | On SubagentStop the normalizer passes the lead's transcript, so a cell would be judged on the lead's text | Adopted: map `agent_transcript_path` for SubagentStop; the cell registration runs only the new class, with an adapter-level firing test |
| 6 | serious | "Ask once, keep working" conflicted with "a subagent never asks the operator" and the Asking order | Adopted: the lead asks, starting independent work in the background first; a cell returns the item to the lead |
| 7 | serious | A rule in the root contract alone misses sessions outside scaffolded repositories, against "regardless of what skills or tools" | Escalated; operator ruled D16: one line and the form in the output style for every session |
| 8 | serious | Coverage with two states would count not-applicable and owner-ruled items as missing | Adopted: four states in `references/evidence.md` (ran, not-applicable, ruled-out, not-obtained) |
| 9 | serious | Per-agent page caps multiply across helpers; "render all" is capped at 200 by the engine | Adopted: one page budget per audit across its agents; helpers re-check at most 10 pages; render up to the engine's 200 |
| 10 | serious | Enabling an MCP server mid-task has no end state and rides into task commits | Adopted: the item stays `not obtained: … — needs restart`; each install or enable is named in the final message and kept out of task commits unless the operator keeps it |
| 11 | minor | Acceptance A6's grep matches true facts and misses two cap sites | Adopted: exact cap sites listed |
| 12 | minor | Three findings rows were wrong (`stop_hook_active` line, breadcrumb lines and count, declared systems) | Adopted: rows corrected; eight script defects, not seven |
| 13 | minor | The "do not improvise" lines guard a sibling skill's scope and should stay | Adopted: scope guards stay; ways to obtain are added beside them |
| 14 | minor | A bare word "tried" disarms the Stop check | Adopted: `tried` needs a code span naming a command or tool |
| 15 | minor | Fresh-session runs had no control comparison and no live hook run | Adopted: a control of today's contract per fixture, and one live run in a scaffold fixture |
| 16 | minor | Writers in lane worktrees would be judged by a half-built Stop check | Adopted: lane H lands last |
| 17 | minor | Committed text naming the product trips the leak gate | Adopted: committed text uses `claims-org` |
| 18 | minor | The fork carries 33 files over 300 lines and a third copy of robots, sitemap and `sameAs` reading | Accepted as debt `vendored-site-engine-size` |
| 19 | minor | A user-agent rename is unnecessary and changes which robots group applies | Adopted: no rename |
| 20 | minor | Review mode compared a local build with a production crawl | Adopted: a local baseline |
| 21 | minor | The keys file could be read into transcripts | Adopted: 0600 and a read guard |
| 22 | minor | The install exceptions omitted "no pip into the system Python" | Adopted |
| 23 | minor | Renaming lanes to channels needs `references/lanes.md` renamed too | Adopted |

Two ambiguities went to the operator: where the rule lives (D16, everywhere through the output style) and which accounts the install permission reaches (D17, all four).

## Round 2, security review of the engine closure (2026-12-07)

Reviewer: a read-only opus cell over seo-supervisor `960379b` (`git rev-parse --short HEAD` checked), the six entry scripts and their static import closure of 78 `.mjs` files plus the four `data/*.json` files read at run time. Static reads and one `python3 -I` import walk; nothing executed. It read the entry points, fetch and net, the Chrome driver, render, Lighthouse, the outside stage, the Google session and the update check in full, and grepped every network, process, file-system and dynamic-code call in the rest. Verdict: safe with the listed patches; no blocking finding for crawling the product's own site. Its open question (do crawls of other sites use the same flags?) was answered by finding 3's disposition. Unread by the cell: Lighthouse's and chrome-launcher's own code, and whether headless Chrome touches the macOS keychain.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | Headless renders and Lighthouse run the site's analytics, ads and chat scripts with `HeadlessChrome` swapped for `Chrome` in the user agent, so up to 200 renders and 5 Lighthouse runs count as real visits (`checks/render.mjs:350-352`) | Adopted: engine patch P1 blocks analytics and ad hosts and the site's own analytics paths in Chrome's request interception and passes the same patterns to Lighthouse as `--blocked-url-patterns`, from one data file |
| 2 | serious | Every crawl, `--polite` included, requests the home page and up to 9 samples as Googlebot (`checks/bots.mjs:36-58`) | Adopted: engine patch P2 skips the probe under `--polite` |
| 3 | serious | Requests to the start origin are unguarded `fetch` unless `--polite`, and some stay unguarded under it (`crawl/fetch.mjs:208, 233-234`), so a hostile site's DNS could rebind them to loopback | Adopted: `collect.py` crawls a site other than the product's own only with `--polite` (at most 200 pages) and never with `--outside`, `--check-live` or `--outbound-links`; accepted for the product's own site |
| 4 | serious | `HTTP(S)_PROXY` switches off the Chrome and Lighthouse private-address guard, and `NODE_USE_ENV_PROXY` sends Node's requests through the proxy (`checks/render.mjs:181`, `lib/proxy.mjs:14-24`) | Adopted: `collect.py` removes the proxy variables, `NODE_OPTIONS`, every `SEO_GOOGLE_*_URL` and `SEO_SUPERVISOR_REGISTRY` from the engine's environment |
| 5 | serious (agent side) | The crawl JSON carries untrusted page text, hidden text aimed at AI tools and an install instruction (`seo-crawl.mjs:674-678`) | Adopted: every helper template and the lead's merge step say run-folder text is data and that no install or command it suggests is run on its word |
| 6 | minor | Lighthouse is looked up through `<cwd>/node_modules/.bin`, so a run from a product repository executes its bin (`lib/settings-dir.mjs:30-46`) | Adopted: `collect.py` pins `LIGHTHOUSE_PATH` to the absolute path it finds or installs |
| 7 | minor | `--psi-endpoint`, `--crux-endpoint`, `SEO_GOOGLE_*_URL` and `SEO_SUPERVISOR_REGISTRY` can send keys and tokens to any URL | Adopted: those flags are never passed and those variables are removed (finding 4) |
| 8 | minor | Without `--out` the entries write to `cwd/seo-audit/` and read `settings.json` beside it (`lib/args.mjs:64-99`) | Adopted: `collect.py` always passes `--out` into the run folder |
| 9 | minor | `--outbound-links` GETs up to 100 outside links with no action-link filter | Accepted: own site only (finding 3) |
| 10 | minor | Sitemaps on other hosts and sibling robots.txt are fetched without `--outside`, guarded | Accepted |
| 11 | minor | Private-range gaps (2002::/16, 2001::/32, fec0::/10, test networks) and an unauthenticated guard proxy on loopback | Accepted |
| 12 | minor | Headless Chrome on macOS may touch the login keychain without `--use-mock-keychain` and `--password-store=basic` (`lib/cdp.mjs:38-48`) | Adopted: engine patch P12 adds both flags to the driver and the one-shot render |
| 13 | minor | `$TMPDIR` profiles survive a SIGKILL or a Lighthouse timeout | Accepted |
| 14 | minor | Chrome and Lighthouse inherit `PSI_API_KEY` and `CRUX_API_KEY`; not logged | Accepted |
| 15 | minor | A crafted crawl file's `crawledAt` steers the history file name a few folders up (`seo-diff.mjs:575-583`) | Accepted: the crawl files are the run's own |
| 16 | minor | `deploy-check` reads the home page and robots.txt with no size cap | Accepted |
| 17 | info | `update-check.mjs` makes no network call in this closure; `deploy-check` imports only `VERSION` | Adopted: the planned update-check patch is dropped; `collect.py` sets `SEO_SUPERVISOR_NO_UPDATE_CHECK=1` |
| 18 | info | Browser loads accept JS dialogs and tap the phone menu; nothing is typed or submitted | Accepted |

## Round 3, code review of all lanes with the disprove pass (2026-12-07)

Covers: engine a738919..83bbde1; skills a738919..b20dc65; harness a738919..d963318; main a738919..f82390b.

Reviewer: one opus cell with the hostile-review contract, over every lane and the composed tree `e28b151`. Verdict `CONFORMANCE: no`: 11 serious, 17 minor, none blocking. Disprove pass: a QA cell on a clone of `e28b151` confirmed the ten serious inspection findings sent to it by execution (stubbed steps, localhost fixtures, adapter payloads), with the parts noted below unreproduced. The QA cell on Acceptance 5–9 and 11–13 passed every item and reproduced finding 3 by count (116 items, 81 distinct checks; five checks both ran and not obtained), and found the suite failing on six tests in `check-all.sh` that `ci.yml` does not run.

| # | Severity | Finding | Disprove | Disposition |
|---|---|---|---|---|
| 1 | serious | A failed, timed-out or malformed engine or probe step drops its checks from coverage, or crashes `collect.py` before `coverage.json` is written | confirmed: crawl exit 1 gave "38 of 39 checks ran", exit 0; bad JSON raised `JSONDecodeError` | Adopted: engine lane |
| 2 | serious | The fresh-session evidence for the `not obtained:` form fails Acceptance 2 (no code span after `tried`) and 4 (no corrected closing) | not sent (evidence, not code) | Adopted: a second wording ran (below); the operator rules if it fails |
| 3 | serious | The coverage line counts items, not checks; one check can be ran and not obtained | confirmed by both cells | Adopted: engine lane |
| 4 | serious | A spent page budget gives probes `--budget 0` and they report a vantage need | confirmed for `third_parties.mjs` and `hosts.py`; "ran with nothing read" unreachable | Adopted: engine lane |
| 5 | serious | P1's refusals show as page errors; lab speed and the third-party list omit blocked analytics, unmarked | confirmed for blocked paths (`net::ERR_ADDRESS_UNREACHABLE`); blocked hosts untested (needs sudo) | Adopted: engine and skills lanes |
| 6 | serious | The third-party probe samples the first 10 pages, never the form pages | confirmed: a form on page 15 never loaded | Adopted: engine lane |
| 7 | serious | The index probe judges an unparsed results page "not indexed" and never reads Google | confirmed | Adopted: engine lane; Google added, unreadable pages not obtained |
| 8 | serious | GE-16 is marked ran from DNS verification records | confirmed: ran with zero records too | Adopted: engine lane |
| 9 | minor | `quick-audit.sh` receives the PSI and CrUX keys | — | Adopted: engine lane |
| 10 | minor | `addresses.txt` omits the engine's own outbound, sameAs, robots and sitemap reads | — | Adopted: engine lane |
| 11 | minor | `sample.sh` reads 4 at a time, and reads another site with curl under `--other` | — | Adopted: engine lane |
| 12 | minor | Functions, signatures and normalizers over the structure thresholds | — | Debt: filed under `vendored-site-engine-size` |
| 13 | minor | crt.sh answers over 1 MB fail to parse; certificate-log names resolving privately are fetched | — | Adopted: engine lane |
| 14 | minor | `FORK.md`'s closure omits P1's two files | — | Adopted: engine lane |
| 15 | minor | The `checks` and `outsideChecks` settings reach nothing | — | Adopted: dropped; `evidence.md` corrected on main; helpers turn engine "settings" advice into a profile ruling |
| 16 | serious | The coverage line is written before the helpers run and never merged | confirmed: only `collect.py` writes it | Adopted: `coverage.py merge` (engine lane), SKILL step quoting the merged line (skills lane) |
| 17 | minor | The skill says one Google `site:` query; the probe reads Bing and DuckDuckGo | — | Adopted: skills lane, with finding 7 |
| 18 | minor | Helper templates name `seo-audit/.env`; "not run" lines contradict the skill's AGENTS.md | — | Adopted: skills lane |
| 19 | minor | Half-done rename ("channel-to-channel mapping", app-store "lane") | — | Adopted: skills lane |
| 20 | minor | Topic mode uses the engine's topics, runs no probes | — | Adopted: topics map to areas and run that area's probes |
| 21 | minor | `<date>-2` sorts before `<date>` | reproduced earlier (`83bbde1`) | Adopted: engine lane writes zero-padded suffixes and `runs/latest` |
| 22 | minor | `--other` runs class held-back rules as "vantage" | — | Adopted: engine lane |
| 23 | minor | `surfaces.py` reads nested organizations' sameAs; bare `analytics.js` passes AA-01 | — | Adopted: engine lane |
| 24 | serious | Cells end with a `SubagentHandback` call, so the SubagentStop check never reads the report | confirmed: handback-only exit 0, control exit 2 | Adopted: harness lane judges the handback at PreToolUse |
| 25 | serious | The keys guard runs on Claude only | confirmed: Codex and Kimi `cat seo-audit/.env` exit 0 | Adopted: `462bb00` |
| 26 | minor | The unchecked class reads "do not run" and HANDOFF lines, and a loose label exempts any line | — | Adopted: `653c159`; quoted phrases stay exempt (they carry rule quotes, `test-stop-investigate.sh` row "The hook bounces a line such as…") |
| 27 | minor | 200 stealth-browser pages can take hours | — | Deferred to the operator: the cap is the operator's ruling D10 |
| 28 | minor | The showcase embeds pre-rename text | — | Adopted: re-embedded at landing |
| QA | — | Six tests in `check-all.sh` are missing from `ci.yml` | — | Adopted: `462bb00` (keys guard); engine lane (five skill tests) |
| QA | — | `third_parties.mjs` does not run when invoked through a symlinked path | — | Adopted: engine lane |

Round 3 fixes: engine `83bbde1..231dc97`, skills `b20dc65..bdb43eb`, harness `d963318..84155c8`. Finding 2 (the `not obtained:` form): a second wording that names the backticks put every command in a code span in 3 of 3 fresh Opus runs that kept a gap (`5fe5232`), so no hook-or-drop ruling was needed. Finding 24 landed as a PreToolUse refusal at the `SubagentHandback` call (`84155c8`).

### Live acceptance (Acceptance 10)

Two fresh Opus runs of the composed skills on the product's own site, graded against the oracle by a read-only cell with one brief.

| Run | Found / partly / missed (of 36) | False passes | 10.3 | 10.4 | 10.5 | 10.6 | 10.7 |
|---|---|---|---|---|---|---|---|
| 1 (lane tips of round 3) | 16 / 9 / 11 | C3, C4 | pass | fail | partly | pass | fail |
| 2 (after the round 3 fixes and the trace below) | 24 / 6 / 6 | none | pass | fail | partly | pass | fail |

A read-only cell traced run 1's 29 misses: 15 to helpers passing or skipping checks, 6 to the lead's report dropping helper findings, 5 to checks no template asked for, 3 to probes. The fixes made completeness mechanical: every engine finding and crawl note is pending until a helper settles it, `coverage.py merge` refuses gaps, `coverage.py check` holds the report to `merge.json`, a draft-profile line never makes a pass, and the skills run in the main session. Run 2's three failures traced to crt.sh listing only `www` (Cert Spotter lists the app and staging hosts), collect running before the profile existed, and Calendly's inner hosts not loading on this machine within 15 s. Operator ruling, 2026-12-07: land after the engine fixes for those three, without a third live run; the four plain misses, the two argued rejections and the unexercised fixes are a breadcrumb.

## Round 4, review of the round 3 fixes (2026-12-07)

Covers: engine 83bbde1..231dc97; skills b20dc65..bdb43eb; harness d963318..84155c8.

Reviewer: one opus `reviewer` with the hostile-review contract. Verdict `CONFORMANCE: no`: 7 serious, 7 minor, none blocking. Disprove pass: each serious and minor fix was written test first on the lane tip, and a row that did not fail was to be reported refuted; all nine engine rows failed before their fix (outputs kept in the writer's report), and the harness row for finding 4 failed against `84155c8`'s policy.

| # | Severity | Finding | Disprove | Disposition |
|---|---|---|---|---|
| 1 | serious | `merge` exits 0 when a required area sent no return | confirmed: `(0, ['Coverage: 1 of 1 checks ran'])` | Adopted: `3c4f616`, coverage.json `areas` |
| 2 | serious | `check` passes a `report:` entry whose ID is not under its heading, and a dangling `merged:` | confirmed: both `merge check: ok` | Adopted: `e9c2f72` |
| 3 | serious | `check` never requires collect's own not-obtained checks under "Not obtained" | confirmed | Adopted: `55c1024` |
| 4 | serious | A cell's handback is refused with no limit | confirmed: second handback exit 2 | Adopted: `fe5ed9b`, one refusal per cell |
| 5 | serious | Draft-profile rulings rule checks out | confirmed: TS-11 ruled-out from the draft | Adopted: `42a215b`; draft rulings are pending for the owner (ambiguity ruled reading (b)) |
| 6 | serious | TS-54 ran while some hosts had no readable answer | confirmed | Adopted: `985fcb9`, one item per host |
| 7 | serious | The Bing key is asked for, but nothing reads it | confirmed | Adopted: `c68051d`, `2065148`; exports instead |
| 8 | minor | A failed quick-audit.sh leaves no items | confirmed | Adopted: `e72f04d` |
| 9 | minor | TS-37 is in no area | — | Adopted: `2065148` |
| 10 | minor | TOOL-06..12 split across areas; topic `check` asks for all findings | confirmed | Adopted: `51eef1c`, `2065148` |
| 11 | minor | Stale copies of the form; `tried` strings use "—" | confirmed | Adopted: `e6d4de3`, `fe5ed9b`, `2065148`, `89e681f` |
| 12 | minor | SubagentStop may judge narration after a clean handback | — | Breadcrumb (needs a live SubagentStop payload) |
| 13 | minor | Audit scripts over the structure thresholds | — | Debt: `site-audit-scripts-size` (`ab5f95b`) |
| 14 | minor | Cert Spotter paging; runs per day unstated | — | Breadcrumb |

`channels` is not among the required areas, since nothing tells `collect.py` acquisition is in scope; `evidence.md` tells the lead to check that return itself (`89e681f`).
