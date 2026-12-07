---
applyTo: '.agents/skills/app-store-audit/**,.claude/skills/app-store-audit/**'
paths:
  - '.agents/skills/app-store-audit/**'
  - '.claude/skills/app-store-audit/**'
---

# App-Store-Audit Skill Rules

## Business Invariants
- A reference line that states how a store behaves quotes the store's own page and lists it under Sources with the date read. Each file's Sources section says which rows the lead read as raw page text and which were read by a researcher and quoted from its report. A line or a table column that came through a summarising fetch or an archive copy says "reported" where it stands. A rule that is this skill's own says "working rule". Nothing is asserted about ranking beyond what Apple or Google states.
- `scripts/store-listing.py` is an evidence tool, not a gate: it exits 0 when a mode ran and 2 on a usage error or an unreadable `--file`. Findings never change its exit code. A failed or refused fetch is a `SKIP` line; a field it could not read is never a PASS.
- Its statuses are `PASS`, `FAIL`, `WARN`, `SKIP` and `DATA`. `DATA` is evidence with no verdict: ratings, counts and repeated words are printed, never graded, because neither store publishes a threshold for them.
- Every request is a GET with the user agent `app-store-audit/1.0 (+store-listing.py)`, to `https://itunes.apple.com/lookup` or `https://play.google.com/store/apps/details` only: at most 10 storefronts (`apple`) or 25 listing pages (`play`) a run, at least 3 seconds apart per host, 20-second timeout, at most 3 MB read, redirects followed only on the same host. A `READ <url>` line precedes each request. It never requests a store search path, which both stores' robots.txt files disallow.
- GP-04's emoji test counts a character as an emoji only when it shows as one by default: the supplementary pictograph blocks, the Basic Multilingual Plane code points Unicode marks `Emoji_Presentation` (`emoji-data.txt`, Unicode 17.0), the variation selector U+FE0F and the zero-width joiner. Text symbols such as ★ (U+2605) and ✓ (U+2713) are not emoji.
- The lint modes apply only limits and rules the stores publish (`references/app-store.md`, `references/google-play.md`). A new lint rule needs the store's sentence in the reference file first.
- Check IDs (`AS-`, `GP-`, `AK-`, `AM-`) are the join key between the script, the reference files and the report template. `store-listing.py` emits AS-01 to AS-10 and GP-01 to GP-09; when an ID is renamed or added, update the script, its reference table and `SKILL.md`. No prefix here is used by another skill.
- `scripts/test-store-listing.sh` drives every mode from fixtures with no network and runs the suite again under Python 3.8 where one is installed; run it after any change to the script. Fixtures carry only the fields the script reads, never a saved live page.
- The skill submits nothing to a store. Listing text it proposes is a draft for the owner.

## Abnormal Cases and Rationale
- Apple's two pages give the keyword limit as 100 characters and as 100 bytes; the lint fails on bytes and says so, because bytes are the tighter limit for non-Latin scripts.
- Google Play's listing page serves the same `ratingCount` for every locale and an unrounded `ratingValue`; the script rounds for display and reports both as `DATA`.

## Out of Scope
- Do not restate `SKILL.md` usage instructions. This file governs edits to the skill.
