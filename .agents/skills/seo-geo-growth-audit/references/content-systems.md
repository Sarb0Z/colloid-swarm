# Layer 6b — Content Systems

The engines that produce, maintain, and interlink content. Audit for existence, freshness automation, and credibility (E-E-A-T) — stale or anonymous content underperforms regardless of technical SEO.

## Contents

- Content engine checks (CS-01 to CS-07)
- Pipeline and freshness checks (CS-08 to CS-13)
- Credibility checks (CS-14 to CS-16)
- Answer and tool-page checks (CS-17 to CS-21; source: https://developers.google.com/search/docs/fundamentals/creating-helpful-content, named here and not re-read on 2026-12-07)
- Adaptable pattern: stale-content regeneration script
- Anti-patterns

## Content engine checks

Absence of an engine is only a finding when the business has a use for it.

| ID | Check | Verify by |
|----|-------|-----------|
| CS-01 | Blog: multi-level categories, TOC, reading-progress, comments, related/recent posts | Route structure + components |
| CS-02 | FAQ hub: multi-tier routes for long-tail queries (`/faqs` -> `/faqs/topic` -> `/faqs/topic/question`), each tier answering one question in its own words (FAQPage markup is optional and earns no Google rich result; see SD-11) | Route tree |
| CS-03 | Guides/roadmaps: step-by-step content with an `Article` or `LearningResource` builder; `HowTo` markup earns no Google rich result (SD-11) | Templates |
| CS-04 | Podcast/media pages: transcript on-page (indexable), timestamps, ISO 8601 durations in schema | Episode template |
| CS-05 | Case studies with concrete outcomes (before/after, numbers) | Templates + content sample |
| CS-06 | Resource library (templates, checklists, downloadables) as lead-magnet inventory | Routes |
| CS-07 | Free tools as top-of-funnel: utilities that earn links and funnel to conversion CTAs | tools/ routes |

## Pipeline and freshness checks

| ID | Check | Verify by |
|----|-------|-----------|
| CS-08 | AI-assisted generation (if used) has a deduplication pass — batch generation converges on repeated phrasing; post-generation prose dedup scripts are a validated approach | Find dedupe/patch scripts; sample openings of 5 generated pieces |
| CS-09 | Batch generation uses the provider's batch API for cost (roughly half price) when volume justifies it | Read the generation service |
| CS-10 | Stale-content regeneration: scripts or crons refresh content older than N days, with dry-run, concurrency, and retry controls (pattern below) | scripts/ directory |
| CS-11 | CMS sync direction verified, not assumed: inbound webhooks OR script/endpoint-triggered sync — either is fine, but the audit must state which exists, and every sync path must end in a cache purge | Trace one content update from CMS to live page |
| CS-12 | Draft/preview mode for editors (covered as TS-20; confirm it spans all content types) | Grep draft-mode usage per content route |
| CS-13 | Internal linking engine: related content, breadcrumbs, and contextual in-body links to the pages that acquire customers, not only to other articles; related lists link both ways, and every money page gets at least one contextual link (link injection scripts are a validated approach). Link targets come from the live URL inventory, not a hand-kept list that covers a fraction of the pages; when a URL changes, a script rewrites every stored link to it rather than leaving a redirect hop in the content (TS-40) | Components + any link-injection scripts. Count, across a sample of articles, how many of the acquisition pages receive any in-body link; compare the generator's target list with the sitemap |

## Credibility checks

| ID | Check | Verify by |
|----|-------|-----------|
| CS-14 | Real authors with verifiable credentials: linked profiles, external presence (GitHub, Stack Overflow, LinkedIn) | Author selection logic + rendered bylines |
| CS-15 | Reviewer/fact-checker layer on top of authorship — a second credible name reviewing content is an E-E-A-T signal most sites skip | Reviewer badge/data model |
| CS-16 | Author-content fit: authors are matched to topics they plausibly know (skill match), not rotated randomly | Read the assignment logic |

## Answer and tool-page checks

| ID | Check | Verify by |
|----|-------|-----------|
| CS-17 | Each product, service or feature page answers what a buyer asks before buying: what it costs (a price, a range or how the price is set), how it works step by step, and how long it takes to start and to get a result. Google's helpful-content page asks whether the content gives a substantial, complete or comprehensive description of the topic and leaves the reader with what they came for. Where the owner will not publish a price, the page says how to get one | For each money page the profile lists, find the three answers in the page text; a missing one is a finding with the question it leaves open |
| CS-18 | Copy is plain language: short sentences, the reader's words for the thing, terms explained once. Google's page asks for people-first content. The US plain-language guidelines (https://www.plainlanguage.gov/guidelines/) give the method. Working rule for what counts as a finding: a page whose first screen a reader outside the trade cannot restate | Read the first screen of each sampled money page; list the unexplained terms |
| CS-19 | A tool or calculator page is plain HTML a crawler can read: its fields are labelled form controls, its result appears as text in the page (or on a linkable result page), and it opens with the answer to the question people search (what it does, for whom), then the tool, then the explanation. A result held only in script state, or fields without labels, is invisible to both people using assistive tools and crawlers (CS-07, TS-39). Working rule for the order | Render the page; compare the HTML with the screen; inspect each field's label |
| CS-20 | A tool family publishes its method and its acceptable use: a page that says how the numbers are made, with sources and the date, and a page that says what the tool may not be used for and how that is enforced. A scan or lookup tool that can be abused for attack or scraping (LC-31) carries both. Working rule; the helpful-content page asks that readers can tell how content was produced | The methodology and acceptable-use links from each tool page |
| CS-21 | One registry drives everything a tool or content type needs: the sitemap, the navigation, the schema, the related links and the page itself come from one record per tool, so a new tool cannot be left out of one of them. Working rule | The code that builds each; add a test entry in a copy and see where it appears |

## Adaptable pattern: stale-content regeneration script

Validated shape (per-content-type scripts beat one generic script — different content types need different prompts, thresholds, and sync endpoints):

```
node scripts/regenerate-stale-<type>.mjs [flags]

--dry-run          list what would regenerate, change nothing
--days=N           staleness threshold (default 10; tune per type to how fast its
                   facts change: a regeneration that changes nothing substantial
                   keeps the old date, TS-19)
--slug=<slug>      target one item
--concurrency=N    parallel regenerations (default 2; cap ~10 to protect the API)
--retries=N        per-item retries with backoff (default 2)
--timeout-ms=N     per-request timeout (default 15000)
--batch-size=N     max items this run
--offset=N         skip first N (resumable batches)
--api-base=<url>   target environment
```

Implementation notes: authenticate to the internal sync endpoint with a server-side token (e.g. `INTERNAL_SYNC_TOKEN` header); POST `{ slug, contentType }` to a sync route that regenerates, persists, and purges caches; log per-item outcomes so a failed batch is resumable via `--offset`.

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| Fake E-E-A-T (invented authors, stock-photo bylines, fabricated credentials) | Helpful-content systems demote it; destroys trust if discovered | Real people with verifiable external presence (CS-14) |
| AI generation without dedup | Hundreds of pages opening with the same three phrasings read as spam at scale | Post-generation dedup pass (CS-08) |
| Freshness theater (updating dates without updating content) | Crawlers compare content hashes; users bounce | Regenerate substance on a threshold (CS-10) |
| Assuming CMS webhooks exist | Stale pages ship silently when sync is actually manual | Trace the real sync path once (CS-11) |
