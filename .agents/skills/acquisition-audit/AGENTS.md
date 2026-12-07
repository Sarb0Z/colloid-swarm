---
applyTo: '.agents/skills/acquisition-audit/**,.claude/skills/acquisition-audit/**'
paths:
  - '.agents/skills/acquisition-audit/**'
  - '.claude/skills/acquisition-audit/**'
---

# Acquisition-Audit Skill Rules

## Business Invariants
- A reference line that states what a platform allows or does quotes the platform's own page and lists it under Sources with the date read. Each file's Sources section says which rows the lead read as raw page text and which were read by a researcher and quoted from its report. A line or a table column that came through a summarising fetch or an archive copy says "reported" where it stands. A rule that is this skill's own says "working rule". A channel, a segment or a tool is never given a score.
- One owner per fact across the three audit skills: website measurement and website tools belong to `seo-geo-growth-audit`, store measurement and store tools to `app-store-audit`. `references/measurement.md` and `references/tools.md` here name those files and state only what joins channels; they do not copy rows.
- `scripts/surfaces.py` and `scripts/segments.py` are evidence tools, not gates: each exits 0 when it ran and 2 on a usage error or an unreadable input. Neither prints `FAIL`. Their statuses are `PASS`, `WARN`, `SKIP` and `DATA`; `DATA` is evidence with no verdict. A WARN that rests on this skill's own rule ends with "(working rule)".
- `surfaces.py` fetches the homepage, at most 10 pages named with `--url`, and one manifest: GET only, user agent `acquisition-audit/1.0 (+surfaces.py)`, 20-second timeout, at most 4 MB read, only the audited host or its www/apex pair, redirects followed at most 5 hops and only inside that pair. A `READ <url>` line precedes each request. A URL on another host is a `SKIP` and is never fetched; a bot wall (401, 403, 429, 503, a `cf-mitigated` header, a challenge title) is a `SKIP` for that page. A page that could not be read prints its `SKIP` under the ID `FETCH`, the one ID that names no check.
- `surfaces.py` takes as the organization only a JSON-LD node typed Organization or one of its subtypes (a type ending in `Organization`, or one listed in `ORG_TYPES` from schema.org's list), at top level, in `@graph`, or as a WebSite's `publisher`; an Organization nested elsewhere (a product's brand, a review's author) is another organization. A product or app node (`SoftwareApplication`, `WebSite`) never is. Its `sameAs` URLs count once each across the pages read, and an `http.client` error mid-response is a `FETCH` SKIP like any failed request.
- `segments.py` makes no network request. It reads any CSV whose header has `Clicks` and `Impressions` columns and takes the first column as the dimension, so it depends on no export file name. It prints shares and totals, never a threshold or a verdict, and states what the listed queries do not cover (SG-03).
- Both scripts stand alone under `python3 -I`, which drops the script folder from the import path: they import nothing from another skill, and the store-link and CSV reading they share with `seo-geo-growth-audit`'s scripts is duplicated on purpose (`debt: audit-skills-duplicate-detection`).
- Acquisition rows are called channels, never lanes, and the channel IDs are `CH-` (they were `LN-` with the same numbers; `references/channels.md` says so). Where the skill's script output or a saved report still prints `LN-`, read it as the `CH-` row of that number.
- Check IDs (`SG-`, `CH-`, `XL-`, `MS-`, `TL-`) are the join key between the scripts, the reference files and the report template. `segments.py` emits SG-01 to SG-04 and `surfaces.py` XL-01 to XL-10; when an ID is renamed or added, update the script, its reference table and `SKILL.md`. No prefix here is used by another skill.
- `scripts/test-surfaces.sh` and `scripts/test-segments.sh` drive every line from fixtures with no outside network and run again under Python 3.8 where one is installed; run them after any change to the scripts.

## Abnormal Cases and Rationale
- A language subdomain (`en.example.org` beside `www.example.org`) is another host to `surfaces.py`: it is listed under XL-10 and not fetched. Audit it with its own run.

## Out of Scope
- Do not restate `SKILL.md` usage instructions. This file governs edits to the skill.
