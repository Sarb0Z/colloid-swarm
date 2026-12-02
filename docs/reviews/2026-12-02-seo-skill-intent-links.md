# Hostile review: seo-geo-growth-audit — Google-contradicting rules, tool defects, search intent and off-site links

Two rounds: one over the plan for the search-intent and off-site-links layers,
one over the delivered code. Base `37b1579`.

Covers: 37b1579..cef724f

## Plan round

Reviewer: `reviewer` on opus. CONFORMANCE: no. EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | No license record for the MIT-licensed seo-supervisor text adapted | Fix: `.agents/licenses/seo-supervisor-MIT.md` and a pointer in the skill's AGENTS.md |
| 2 | P1 | "Recorded target phrase" had no store, so SI-01/SI-06 would fire on invented phrases or never | Fix: a Target phrases table in the report with a source per row; without it SI-01 and SI-06 are not run |
| 3 | P1 | SI-01 assumed the search tool names its engine and shows every feature | Fix: "engine not disclosed", result count, "not visible in this tool", capped at P2 |
| 4 | P1 | Thresholds not executable: decimal positions fell between bands, qualifiers unstated | Fix: `scripts/gsc-intent.py` with explicit bands and boundary fixtures |
| 5 | P1 | SKILL.md description already at 991 of 1,024 characters | Fix: description rewritten within the limit, every trigger kept |
| 6 | P2 | No-invented-numbers rule lived only in late-loaded files | Fix: SKILL.md principle 4 |
| 7 | P2 | Three claims stated as fact without a source | Fix: each reworded to what Google documents, or labelled a working judgement |
| 8 | P2 | OL-03 and SI-01 had no request caps | Fix: 50 rows, one at a time, stop on 429; 10 phrases per audit |
| 9 | P2 | Performance export limits unstated | Fix: stated from Google's help; no documented row cap, so totals are compared |
| 10 | P2 | `rel="ugc"` missing from OL-02 | Fix |
| 11 | P2 | Pass 7e skip condition depended on the check's own result | Fix: OL-02 always runs |
| 12 | P2 | Owner decisions and briefs had no place in the report | Fix: Owner decisions and Briefs sections; closing rule for SI-03/04 |
| 13 | P2 | Acceptance mislabelled Google's own numbers; one QA run; no disavow test | Fix: reworded; two headless runs each for acceptance 7 and 8. Declined: the full repository suite per change, by `.agents/decisions.md` `full-suite-before-push-only` |
| 14 | P2 | The prefix invariant demanded quick-audit.sh entries no script emits | Fix: AGENTS.md reworded |

## Code round

Reviewer: `reviewer` on opus. CONFORMANCE: no. EFFECTS: none. QA (`qa-verifier`):
acceptance 7 and 8 passed twice each in headless `claude -p` sessions on opus.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | `gsc-intent.py` printed SI-02 PASS with fewer than two page exports compared | Fix: SKIP below two, count in the PASS and WARN lines, empty and one-page fixtures |
| 2 | P2 | GE-05 called vendor-UA traffic from undeclared addresses an impostor | Fix: reported as unattributed, never as compliance |
| 3 | P2 | SI-02 keyed pages by raw URL, so http/www exports of one page competed | Fix: `page_key` identity, impressions summed, fixture |
| 4 | P2 | Owner-decisions paragraph split the priority list | Fix: moved below P3 |
| 5 | P2 | Pass 7e ran on private surfaces that Step 0 exempts | Fix |
| 6 | P2 | TS-15 example read `params` synchronously, so `notFound()` would answer every slug 404 on Next.js 16 | Fix, confirmed in Next.js upgrade docs; the same defect in pseo.md's quality gate fixed in its own commit |
| 7 | P2 | One Links-report quote did not match Google's wording | Fix |
| 8 | P2 | TS-32 app-shell message asserted an empty page for a sparse page with analytics | Fix: message states what was measured; rule kept as upstream's |
