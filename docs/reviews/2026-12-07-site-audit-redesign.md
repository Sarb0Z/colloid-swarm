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
