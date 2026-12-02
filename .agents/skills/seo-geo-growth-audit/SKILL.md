---
name: seo-geo-growth-audit
description: "Audits and improves the discoverability of the deployed site a codebase drives: technical SEO (crawlability, sitemaps, robots, canonicals, metadata), structured data, GEO and AI-search visibility (llms.txt, entity signals, AI-crawler policy), Core Web Vitals, analytics and UTM attribution, search intent and keyword cannibalization from Search Console, backlinks without toxicity scores, and growth systems (content engines, programmatic SEO, lead capture, conversion). Audits code and the live site together and delivers a scored, evidenced report, a P0-P3 fix plan, fixes, and their verification. Use for an SEO, GEO, or growth audit or a pre-launch checklist; when organic traffic is flat or conversions underperform; for attribution setup, content briefs, a backlink review, or AI search visibility in ChatGPT, Perplexity, or Gemini. Trigger phrases: SEO audit, why is organic traffic flat, keyword cannibalization, llms.txt, structured data, sitemap problems, Core Web Vitals."
metadata:
  version: "2.0"
context: fork
---

# SEO, GEO, analytics and organic growth audit

Run a full audit-and-improve loop on the discoverability of the deployed site this codebase drives, on any web stack: onboarding a codebase, pre-launch checks for marketing sites, landing pages, and content platforms, flat organic traffic or underperforming conversions, attribution set up from scratch, or AI-search visibility (ChatGPT, Perplexity, Gemini). Code snippets are adaptable patterns in Next.js App Router flavor; translate them for other frameworks. Every concrete value here (timeouts, chunk sizes, thresholds) is a validated example from a production system, not a requirement: adapt to the target.

## Operating principles

1. **Audit the live site, not only the repository.** Redirects, bot rules, and caching often live at the CDN, invisible in code; sitemap wiring often breaks only in production.
2. **Distinguish built from live.** Shipped code may be kill-switched, commented out, or unmounted. Dormant instrumentation and dead database models count as absent.
3. **Every finding carries evidence:** a `file:line` reference, or a URL with the observed value. No evidence, no finding.
4. **Never fabricate signals.** No invented ratings, authors, review counts, or freshness stamps: a fix must use real data or omit the markup. No search volume, difficulty, ranking, or link score unless it was observed or read from a source the owner connected, named with its date; no automated access to Google Search (its spam policies forbid scraping results for rank checks).
5. **Defer to existing docs.** In step 0, inventory the SEO checklists and docs already in the target repository; page-type-specific ones override this skill's generic checks for their pages.

## Audit workflow

Copy this checklist and tick it off as you go:

```
Audit progress:
- [ ] 0. Fingerprint stack + inventory existing SEO docs
- [ ] 0b. Classify the go-to-market motion per template
- [ ] 1. Run scripts/quick-audit.sh (evidence baseline)
- [ ] 2. Layer 1: technical SEO foundation
- [ ] 3. Layer 2: structured data
- [ ] 4. Layer 3: GEO / AI-search visibility
- [ ] 5. Layer 4: performance and Core Web Vitals
- [ ] 6. Layer 5: analytics and attribution
- [ ] 7. Layer 6: growth systems (content / PSEO / leads / search intent / links from other sites)
- [ ] 8. Write the report (template below)
- [ ] 9. Confirm the fix plan with the user
- [ ] 10. Implement P0-first, verify each fix live
```

**Step 0 — Fingerprint.** Identify the framework and router, rendering model (SSG, ISR, or SSR), hosting and CDN (which decide where redirects and bot rules live), and the production BASE_URL, asking the user when it is not obvious. Then search the repository for existing SEO documentation (`grep -ril "seo\|checklist" --include="*.md" .`), read everything it finds, and defer to its page-type-specific rules. Ask the owner for Search Console's Performance and Links exports and for the phrase each key page should answer, and start the report's Target phrases table with each phrase's source (`references/search-intent.md`, Inputs).

Then settle two questions before scoring anything. **Purpose:** a public site that wants to be found, a private app, or a mixed product with a public front. For a private surface the audit confirms it stays out of the index (TS-34) and its crawler files still serve; mark the growth layers not applicable rather than failing them. **Serving platform:** read it from live response headers (`server`, `via`, platform request-ID headers), not from config files. A `vercel.json` or `_headers` file in a repository served by something else is dead evidence, and every redirect, header, and rewrite claim must be re-tested live.

**Step 0b — Go-to-market motion.** Load [references/gtm-motions.md](references/gtm-motions.md) and classify each page template by how the business wins customers through it: product-led signup, sales-led demo, local lead generation, marketplace, store, app install, content, developer tools, programmatic data, partner channel, or regulated advice. The motion decides which checks carry weight, what the conversion is, and which failures are fatal (GM-01 to GM-04). Where the site mixes motions, ask the owner for the revenue split and record both in the report header.

**Step 1 — Baseline.** Run:

```bash
bash scripts/quick-audit.sh <repo-dir> <base-url> [--sample N] [--max-links N]
bash scripts/quick-audit.sh --no-repo <base-url>   # live site only, no repository checks
```

`--sample N` fetches up to N sitemap pages — 3 per URL family before any family gets a fourth, without following redirects; with no usable sitemap, the homepage's internal links instead — and checks each one's status, indexability, title, description, canonical, hreflang, language, H1, security headers, JSON-LD, inline scripts, and head resources, plus the homepage's favicon (default 40; `0` turns it off). `--max-links N` probes that many of their internal links (default 60). With the defaults the sample adds at most 174 requests (10 index children, 39 pages, 2 per probed link when HEAD is refused, 2 app-association files, 3 favicon files) to the live checks' at most 217 (2 per sitemap-index child, capped by `--max-children`), plus the redirect hops the live checks follow. At most 4 requests run at once, each bounded by `--timeout`.

Capture the output: its `[FAIL]` and `[WARN]` lines with check IDs are the first evidence, and SUMMARY maps failed IDs to the reference file to load. The script degrades gracefully: without a BASE_URL or network it runs static checks only, and findings never affect its exit code.

**Steps 2-7 — Layer passes.** Work the layers in order, each building on the last. Load one reference file at a time, run its checks against repository and live site, and record each finding with evidence and a P0-P3 tier.

| Pass | Layer | Key question | Load | Skip when |
|------|-------|--------------|------|-----------|
| 2 | Technical SEO | Can crawlers find, fetch, and index the right URLs? | [references/technical-seo.md](references/technical-seo.md) | Never |
| 3 | Structured data | Do machines get accurate entity/content markup? | [references/structured-data.md](references/structured-data.md) | Never |
| 4 | GEO | Will AI engines discover and cite this site correctly? | [references/geo.md](references/geo.md) | Never |
| 5 | Performance | Do CWV meet targets, and is anyone measuring them? | [references/performance.md](references/performance.md) | Never; for a blank or stalled page, use the `page-load-audit` skill where the repository carries it |
| 6 | Analytics | Does measurement fire, and does attribution survive to the CRM? | [references/analytics-attribution.md](references/analytics-attribution.md) | Site has no conversion goal |
| 7a | Content systems | Do engines produce, refresh, and interlink credible content? | [references/content-systems.md](references/content-systems.md) | Pure product/app site with no content play |
| 7b | Programmatic SEO | Are combination pages worth indexing — and actually live? | [references/pseo.md](references/pseo.md) | No repeatable location/category combinations |
| 7c | Leads and conversion | Do visitors become recorded, attributed leads? | [references/leads-conversion.md](references/leads-conversion.md) | Site has no lead capture |
| 7d | Search intent | Does each search land on the page that answers it? | [references/search-intent.md](references/search-intent.md) | No Search Console export and no picked target phrase: list SI-01 to SI-06 as not run |
| 7e | Links from other sites | Are links earned and kept, and does the site avoid link spam? | [references/off-site-links.md](references/off-site-links.md) | A private surface (Step 0); otherwise never wholly: OL-02's repository check always runs, OL-01 and OL-03 need the Links exports |

**Step 8 — Report.** Fill the template below; every finding cites a check ID and its evidence.

**Step 9 — Approval.** Present the prioritized fix plan, and change no code before the user approves its scope.

**Step 10 — Implement and verify.** Fix in priority order. Close a finding only as "Verify fixes" prescribes.

## Priority matrix

Assign every finding one tier, by criterion, not by category:

- **P0 — blocks indexing or measurement entirely.** Fix immediately. Examples: missing/broken robots.txt or sitemap; site-wide noindex mistakes; no HTTPS; analytics not firing at all; lead form not persisting leads; soft-404s on real pages.
- **P1 — indexed but underperforming.** Fix this sprint. Examples: no structured data on key templates; missing or unresolvable OG images; LCP > 4s; zero funnel events behind a loaded analytics vendor; thin pages indexed without quality gates; client-rendered public routes that serve one shared title and canonical; a page other sites link to answering 404 (OL-03); paid links without `rel="sponsored"` (OL-02).
- **P2 — compounding growth infrastructure.** Fix this quarter. Examples: no content freshness pipeline; no RUM/CWV monitoring; attribution not persisted to the datastore; missing PSEO layer where combinations exist; no partial-lead capture; low click rates and near-page-one pages left unworked (SI-03, SI-04).
- **P3 — marginal or speculative.** Backlog. Examples: llms.txt and llms-full.txt (Google Search ignores them; useful only for other consumers); dynamic OG image generation; server-side tag manager.

A question only the owner can settle — a content gap (SI-05), which of two competing pages to keep (SI-02), whether to disavow (OL-04) — takes no tier: it goes under "Owner decisions" with its evidence.

## Report template

```markdown
# Discoverability audit — <site> (<date>)
Stack: <framework/router/CDN> | Base URL: <url> | Quick-audit: <PASS/FAIL/WARN counts>
Motion: <M-id per template, e.g. M3 location pages + M5 checkout> | Revenue split: <share per motion, from the owner>

## Scorecard
| Layer | Verdict | P0 | P1 | Top issue |
|-------|---------|----|----|-----------|
| Technical SEO | red/amber/green | n | n | <one line> |
| Structured data | ... | | | |
| GEO | ... | | | |
| Performance | ... | | | |
| Analytics | ... | | | |
| Growth systems | ... | | | |
| Search intent | ... | | | |
| Links from other sites | ... | | | |

## Target phrases
| Page | Phrase | Source (owner · Search Console export and period · tool, engine, date · doc path) | Status (proposed/picked) |
|------|--------|------|--------|

## Findings
### [P0] <CHECK-ID> <title>
- Evidence: <file:line or URL + observed value>
- Impact: <what it costs while broken>
- Fix: <specific change>
- Verify: <command or URL that proves the fix>

(repeat per finding, ordered P0 -> P3)

## Owner decisions
(one per question only the owner can settle: the check ID, the evidence with its source and date, the options)

## Fix plan
| # | Priority | Findings | Effort (S/M/L) | Sequence rationale |
|---|----------|----------|----------------|--------------------|

## Briefs
(only those the owner asked for, in the format of references/search-intent.md)

## Verification log
(appended as fixes land: finding ID -> verification evidence -> closed date)
```

## Reference index

| File | Covers | Load when |
|------|--------|-----------|
| [references/gtm-motions.md](references/gtm-motions.md) | Go-to-market motions, how to detect each, what each weights, documented AI-answer and spam-policy facts (GM-*) | Step 0b, always |
| [references/technical-seo.md](references/technical-seo.md) | Sitemaps, metadata, canonicals, robots, URL hygiene, client rendering and script-only fixes, internal link graph, injected code, private surfaces, companion-app files, serving platforms, hreflang, favicon, page language, H1 (TS-*) | Pass 2, always |
| [references/structured-data.md](references/structured-data.md) | JSON-LD types, retired rich results, quality rules (hosts, empty values, dates), injection (SD-*) | Pass 3, always |
| [references/geo.md](references/geo.md) | Crawler classes and AI-feature controls, llms.txt, entity signals, AI-visibility measurement (GE-*) | Pass 4, always |
| [references/performance.md](references/performance.md) | CWV targets, build/rendering, RUM, third-party and asset weight (PF-*) | Pass 5, always |
| [references/analytics-attribution.md](references/analytics-attribution.md) | Tag loading, events, UTM, lead data model, conversion integrity, cross-origin hand-offs, tag inventory (AA-*) | Pass 6, if conversions matter |
| [references/content-systems.md](references/content-systems.md) | Content engines, freshness, E-E-A-T (CS-*) | Pass 7a, if content play exists |
| [references/pseo.md](references/pseo.md) | Programmatic pages, quality gates, kill-switches (PS-*) | Pass 7b, only if combination pages apply |
| [references/leads-conversion.md](references/leads-conversion.md) | Forms, capture, abuse protection, list and mailing hygiene, claim and CTA integrity, referral and comparison pages (LC-*) | Pass 7c, if lead capture exists |
| [references/search-intent.md](references/search-intent.md) | Target phrases, page type against observed results, competing pages, click rate, near page one, content gaps, topic clusters, the content brief; `scripts/gsc-intent.py` (SI-*) | Pass 7d, with a Search Console export or a picked target phrase |
| [references/off-site-links.md](references/off-site-links.md) | Links from other sites read as a sample, link spam the site controls, linked pages that broke, no link scores, disavow conditions (OL-*) | Pass 7e, always for OL-02 |

## Verify fixes

A finding closes only when live behavior changes:

1. Re-run the relevant quick-audit section or its specific `curl`, and observe the check flip.
2. Validate a structured-data fix on the rendered page in Google's Rich Results Test for types Google supports, and in validator.schema.org for the rest.
3. Verify an indexation directive in the live HTML or headers, then request reindexing in Search Console.
4. Re-measure a performance fix in PageSpeed Insights: lab data first, then watch field data over the following weeks.
5. Watch an AI-visibility fix over the following weeks in Search Console's generative AI performance report and in Bing Webmaster Tools' AI Performance report (GE-16).
6. Close a click-rate or near-page-one fix (SI-03, SI-04) by re-running `gsc-intent.py` on an export of the same length after the change has been live that long; a new title showing in curl only proves the change shipped.
7. Append each closure to the report's verification log with its evidence.

## Scope boundaries

Keyword research, content strategy, and links from other sites are covered only as evidence-bound checks (SI-*, OL-*): no invented volumes or difficulty, no link scores, no outreach, and no page created or merged without the owner. Out of scope: paid acquisition, and retention mechanics (push notifications, personalization). Recommend those separately when asked; do not fold them into this audit's matrix.
