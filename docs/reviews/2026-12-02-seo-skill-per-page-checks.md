# Hostile review: seo-geo-growth-audit — per-page checks and the no-sitemap fallback

Plan round and code round over the commit that landed as `f36bb63` (reviewed as `9deb9fd`; the code
round's fixes folded in). Base `976dc3f`.

Covers: 976dc3f..f36bb63

## Plan round

Reviewer: `reviewer` on opus. CONFORMANCE: no. EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | The fallback would mark the homepage sitemap-listed through its self-link and print a TS-22 PASS for a site with no sitemap | Fix: `sample_pool` takes the listed flag and forces `home-listed` to 0; test asserts no TS-22 line |
| 2 | P1 | Favicon verdicts left catch-all HTML, other formats, generic content types, off-host icons, no homepage, and a Googlebot-Image group undefined | Fix: per-icon outcomes judged by leading bytes, aggregate rule, homepage-not-analyzed SKIP, Googlebot-Image group noted as not evaluated; redirects unverified, not a defect |
| 3 | P2 | LIVE and the analyzer would both report the homepage's description and canonical | Fix: the new missing-title, -description and -canonical checks skip the homepage. Declined: retiring LIVE's greps, a larger change outside this scope |
| 4 | P2 | `url_key` identity would hide www and slash differences in hreflang and canonicals | Fix: exact comparison; a separate "different form of the page itself" warning |
| 5 | P2 | hreflang outside `<head>` and in Link headers not handled | Fix: both read |
| 6 | P2 | Two definitions of indexable; no dedup | Fix: one `indexable()` (meta, header, script) and `unique_pages()` |
| 7 | P2 | Docs: wrong AGENTS.md line targeted, stale request bounds and measured figures, TS index range, PS-10 "always x-default" | Fix: each updated; measured figures removed rather than kept unverified |
| 8 | P2 | A failed fallback analyzer pass had no exit | Fix: SKIP through the shared `analyze()`; crash test added |
| 9 | P2 | Fixtures would make the good-fixture assertion unreachable | Fix: server defaults (Link canonical, CSP) with per-route switches; absolute canonicals; ICO favicon; 429 assertion for the favicon |
| 10 | P2 | Provenance of the ISO code lists | Fix: `scripts/iso-codes.txt` names each source and date |
| 11 | P2 | analyze-pages.py and sample.sh over size thresholds | Partly: code lists moved to a data file; fallback and favicon in their own functions. Declined: splitting analyze-pages.py, because `python3 -I` drops the script folder from the import path |
| 12 | P2 | TS-13 and GE-06 rows did not describe the new findings | Fix: TS-13 and TS-14 rewritten; H1 moved to its own TS-45 |
| 13 | P2 | Report-Only and `<meta>` CSP counted as enforcing | Fix: only the enforcing header counts |
| — | AMBIGUITY | Dropping `lang` was a scope cut the operator had not made | Kept as TS-44, labelled: Google ignores it, WCAG 3.1.1 requires it |

## Code round

Reviewer: `reviewer` on opus. CONFORMANCE: no. EFFECTS: none. QA (`qa-verifier`): acceptance 1 to 3
passed against seo-supervisor's fixture-site and fixture-zero, every flagged defect confirmed in the
page HTML.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | A homepage-only sample printed TS-13 and TS-14 PASS with nothing compared | Fix: those checks register only on non-homepage pages; PASS text scoped; homepage-only assertion |
| 2 | P1 | A sitemap listing only another host lost its TS-22 off-host warning in the fallback | Fix: the count is reported before the fallback; fixture with a staging-host sitemap |
| 3 | P2 | A relative canonical in the Link header passed | Fix: header hrefs checked too; fixture |
| 4 | P2 | Favicon verdict: unjudged icons behind a WARN, first 3 declared not first 3 on-site, PASS beside a robots block, silence when no href resolves, `data:` icons, catch-all after a BOM or comment | Fix: each; robots-blocked, `data:` and CDN icons in the fixture |
| 5 | P2 | Wording attributed more to Google than its pages say: `en-UK` refused, out-of-head "ignored", exact-match docstring, script subtags "valid" | Fix: `en-UK` keeps its language with its own label, "requires a well-formed <head>", docstring and PASS text corrected |
| 6 | P2 | `exact()` kept host case and default ports; a shared canonical overwrote the page map | Fix |
| 7 | P2 | Fixture changes dropped the relative-canonical-to-home case; no header-versus-HTML mismatch | Fix: `/canon-home` relative again; header mismatch and relative header routes |
| 8 | P2 | `Page.titles` never read | Fix: removed |
| 9 | P2 | `check_index` keeps its own noindex test; `canonical_of` ignores the head rule and the Link header | Deferred: breadcrumb, a refactor that shifts SD-07 and TS-32 output |
| 10 | P2 | `frame-ancestors *` and `X-Frame-Options: ALLOWALL` counted as restricting | Fix |
| 11 | P2 | "sitemapped file(s) checked by HEAD only" in the fallback | Fix: "file(s)" |
