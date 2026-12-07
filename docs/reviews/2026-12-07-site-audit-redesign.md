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
