# Engine map: each engine rule and the checks that carry it

The engine in `engine/` reports findings and passes under its own rule keys (`CRAWL-01`, `SHOP-03`). This skill's rulebook names the checks (`TS-21`, `EC-08`). A helper reads this table to turn an engine key into our check IDs, to see where this skill follows a primary source against the engine, and to see what a pass needs beyond the engine's own test.

How to read a row:

- **Our checks.** The check IDs that carry the rule. A finding keeps its engine key in `engineRule` and takes the first ID here as `check`; the others are read with it.
- **Override.** Present where this skill follows Google's or another primary source and the engine's text differs. The override wins; the helper names it in the finding.
- **Pass also needs.** What an engine pass does not prove. A pass on that rule stands only with the evidence named, and a project rule or another helper that contradicts it sends the pass to the lead for a re-check.
- **A dash** means none.

## Contents

- Crawl and indexing (CRAWL)
- Sitemaps and robots (MAP)
- URLs (URL)
- Metadata (META)
- Content (CONTENT)
- Internal linking (LINK)
- Rendering (REND)
- Structured data (SCHEMA)
- Performance (PERF)
- AI search (AI)
- Trust and security (TRUST)
- Media (MEDIA)
- Launch and monitoring (LAUNCH)
- Search intent (INTENT)
- Local business (LOCAL)
- Online shop (SHOP)
- Content sites (BLOG)
- Service sites (SVC)
- Tool sites (TOOL)
- Checks with no engine rule

## Crawl and indexing (CRAWL)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| CRAWL-01 | robots.txt lets engines crawl | TS-21, TS-22, TS-46 | The group Googlebot obeys is its own, else `*` (Google's robots.txt specification); a 4xx robots.txt means no restrictions | No sitemap URL disallowed for that group |
| CRAWL-02 | Pages meant to rank are not noindex | TS-46, TS-15, TS-22 | — | The pages the profile lists as hidden are the only noindex ones |
| CRAWL-03 | One setting controls indexing, checked after deploy | TS-46, TS-56 | — | A read of the live homepage and robots.txt after the release |
| CRAWL-04 | Staging and previews hidden by noindex and a login | TS-34, TS-54 | — | Every host of the domain read, not only the known ones |
| CRAWL-05 | Correct status codes, no soft 404 | TS-27, TS-15, TS-24, TS-16 | — | An unknown URL answers a real 404 on a live fetch |
| CRAWL-06 | Sitemap URLs return 200 | TS-22, TS-02 | — | — |
| CRAWL-07 | No internal links to broken pages | TS-40 | — | — |
| CRAWL-08 | Redirects take one hop, links skip them | TS-24, TS-40, TS-23 | — | — |
| CRAWL-09 | Bot protection does not block real search crawlers | GE-05, TS-21 | — | A fetch as Googlebot's user agent answers the page, and the edge's bot settings are read |
| CRAWL-10 | Parameter, filter and search pages stay out of the index | TS-16, TS-25, EC-08, TS-21 | Google's faceted-navigation page: filter URLs are kept out of the crawl with robots.txt rules or made unreachable; the engine's "not blocked in robots.txt" is not followed. One signal per page, never noindex with a canonical elsewhere (TS-15) | Internal search results carry noindex and are in no sitemap |
| CRAWL-11 | Unreleased content unreachable | TS-20, TS-05 | — | — |
| CRAWL-12 | Crawl budget only for large sites | TS-50, TS-68 | `noindex` does not save crawl budget (Google's crawl-budget guide) | The site's page count against Google's stated sizes |

## Sitemaps and robots (MAP)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| MAP-01 | A sitemap exists and robots.txt names it | TS-01 | A missing sitemap is not Blocking; Google does not require one (TS-01) | — |
| MAP-02 | Sitemap lists only canonical, indexable, production URLs | TS-22 | — | — |
| MAP-03 | Every indexable page is in the sitemap | TS-33 | — | The route table and the sitemap compared both ways |
| MAP-04 | lastmod dates are real | TS-06 | — | — |
| MAP-05 | robots.txt blocks only junk, never CSS or JS | TS-21 | — | — |
| MAP-06 | AI crawler policy is a written decision | GE-04, GE-05, GE-15 | — | The policy is in the profile or a doc, not only in robots.txt |
| MAP-07 | `/llms.txt` is published | GE-01, GE-02, GE-03 | Google Search ignores llms.txt; absence is Marginal | — |
| MAP-08 | Sitemaps submitted, changes pinged | TS-01, GE-16 | — | The submission is read in Search Console or Bing, or reported as not obtained |

## URLs (URL)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| URL-01 | One clean URL pattern per content type | TS-26, TS-31 | — | — |
| URL-02 | One trailing-slash style, the other redirects | TS-23, TS-14 | — | — |
| URL-03 | One host, HTTPS only | TS-23 | — | — |
| URL-04 | Self-referencing absolute canonical | TS-14 | — | — |
| URL-05 | Breadcrumbs visible, match schema, every level real | TS-58 | — | The visible trail and the markup compared on a template |
| URL-06 | Item slugs cannot clash with browse pages | TS-64 | — | — |
| URL-07 | Renames redirect automatically | TS-57, TS-24, OL-03 | — | — |
| URL-08 | Pagination crawlable and self-canonical | TS-16, EC-09 | — | — |
| URL-09 | Every content item has one primary parent | TS-64 | — | — |

## Metadata (META)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| META-01 | Unique title of sensible length | TS-13, TS-61 | Google sets no length limit on a title; the engine's 60-character line is its own rough one (TS-68) | — |
| META-02 | Unique description, 120 to 160 characters | TS-13 | Google sets no limit on a description; the range is the engine's own (TS-68) | — |
| META-03 | All metadata from one helper | TS-63, TS-12 | — | — |
| META-04 | Open Graph and Twitter tags on every page | TS-17, TS-18 | — | Each `og:image` URL fetched live |
| META-05 | Page language declared | TS-44 | — | — |
| META-06 | Robots meta by page type | TS-15, GE-15 | — | — |
| META-07 | Search Console and Bing Webmaster Tools verified | GE-16 | — | The property list read, or reported as not obtained |
| META-08 | hreflang only for real versions | TS-42, PS-10 | — | — |
| META-09 | Title matches the page | TS-61 | — | — |
| META-10 | Favicon search results can show | TS-43 | — | — |

## Content (CONTENT)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| CONTENT-01 | One H1 per page | TS-45 | More than one H1 is not a finding (TS-68) | — |
| CONTENT-02 | Heading levels never skipped | TS-62 | An accessibility rule, not a Google one | — |
| CONTENT-03 | Main phrase in title, H1, first paragraph, an H2, description | SI-01, SI-06, GE-06 | No keyword-density or placement target (TS-68) | The phrase is the one the profile lists for the page |
| CONTENT-04 | Templated pages have unique content | CS-08, PS-03, PS-06 | — | — |
| CONTENT-05 | Indexable pages have substance | PS-08, TS-16, TS-15 | No word-count target (TS-68) | — |
| CONTENT-06 | Answer first, in the searcher's words | GE-10, GE-11, CS-01 | — | — |
| CONTENT-07 | People and dates behind the advice | CS-14, CS-15, TS-19, SD-13 | — | — |
| CONTENT-08 | Images have alt text | MD-01 | — | — |
| CONTENT-09 | No placeholder, test or broken text | LC-39 | — | — |
| CONTENT-10 | Every claim true and sourced | LC-37, LC-38, LC-41, GE-14 | — | Each claim the profile or a project rule names is checked against its source |
| CONTENT-11 | Nothing breaks Google's spam policies | TS-51, OL-02 | — | — |
| CONTENT-12 | Dates change only with real edits | TS-19, TS-06 | — | — |
| CONTENT-13 | Plain language | CS-18 | — | — |

## Internal linking (LINK)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| LINK-01 | Hubs exist, every page within three clicks | TS-40, CS-13, TS-67 | — | — |
| LINK-02 | No orphan pages | TS-33, TS-40 | — | — |
| LINK-03 | Links up, across, forward, across content types | CS-13, PS-07 | — | — |
| LINK-04 | Links point only at live pages | TS-40 | — | — |
| LINK-05 | Anchor text says what the target is | TS-40, TS-65 | — | — |
| LINK-06 | Link blocks stay focused | TS-65 | — | — |
| LINK-07 | Browse pages and items link both ways | TS-40, EC-10 | — | — |
| LINK-08 | An HTML sitemap page | TS-65 | — | — |
| LINK-09 | Glossary terms link to their entry once | TS-65 | — | — |
| LINK-10 | Links from other sites earned, never bought | OL-02, OL-04 | No link is called toxic or scored (TS-68, OL-04) | — |

## Rendering (REND)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| REND-01 | Content in the server HTML | TS-32, TS-39 | — | The raw HTML and the rendered page compared on a sample |
| REND-02 | Collapsed content stays in the HTML | TS-59, TS-47 | — | Each tab, accordion and panel on the sample compared raw against clicked |
| REND-03 | Pages do not depend on a slow API to render | PF-21, TS-09, PF-15 | — | — |
| REND-04 | Navigation uses real `<a href>` links | TS-67 | — | — |
| REND-05 | One title, canonical, robots tag and graph per page | TS-13, TS-14, SD-08, SD-02 | — | One JSON-LD block per page: a template that adds a second, standalone block (a breadcrumb beside the main graph) is a finding |
| REND-06 | JavaScript does not fight the HTML | TS-39, TS-32 | — | — |
| REND-07 | Mobile shows the same content as desktop | TS-47 | — | Phone and desktop renders compared |
| REND-08 | HTML under Googlebot's 2 MB limit | TS-38 | — | — |
| REND-09 | Doctype, charset and mobile viewport | TS-60 | — | — |
| REND-10 | No obsolete HTML tags | TS-66 | — | — |
| REND-11 | Working phone menu, pages not crowded with ads | PF-26, TS-48 | — | The menu opened in a phone-size window |

## Structured data (SCHEMA)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| SCHEMA-01 | JSON-LD parses and comes from data | SD-06, SD-07, SD-09, SD-12 | A `<` in injected JSON is written as its unicode escape, not left raw (Next.js JSON-LD guide, SD-09) | — |
| SCHEMA-02 | Organization and WebSite once, with stable `@id`s | SD-02, GE-08 | — | — |
| SCHEMA-03 | Each page type carries its schema | SD-01, SD-13 | — | — |
| SCHEMA-04 | Schema matches what the page shows | SD-03, SD-04, SD-12 | — | Each marked-up value found in the visible page |
| SCHEMA-05 | No schema kept for dead rich results | SD-11 | — | — |
| SCHEMA-06 | No visitor input in schema | SD-14 | — | — |
| SCHEMA-07 | BreadcrumbList on every page below home | TS-58, SD-01 | — | — |
| SCHEMA-08 | Every template validated | SD-10 | — | A parse of the rendered HTML, not the source |

## Performance (PERF)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| PERF-01 | Core Web Vitals pass on mobile | PF-17, PF-19, PF-20 | Field data decides; a lab score alone is not a pass (PF-19) | Field data read, or a not-obtained item with the ways tried |
| PERF-02 | Each page loads only its own code | PF-27, PF-11, PF-01 | — | — |
| PERF-03 | The LCP element loads first | PF-06, PF-10, PF-21 | Fonts: `font-display: optional` or a size-matched fallback, since `swap` can shift layout (web.dev font guidance, PF-10) | — |
| PERF-04 | Layout does not jump | PF-04, PF-07, PF-10 | — | — |
| PERF-05 | Interactions stay fast | PF-23 | — | Field INP, not a lab run without interaction |
| PERF-06 | Documents and third parties stay light | PF-22, TS-38, AA-29 | — | — |
| PERF-07 | Popups do not block content or crawlers | TS-48 | — | — |
| PERF-08 | Images a sensible weight, modern format | PF-04, PF-05, PF-22 | — | — |
| PERF-09 | Speculation rules | PF-24 | — | — |
| PERF-10 | Back/forward cache | PF-25 | — | — |

## AI search (AI)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| AI-01 | Key pages eligible for AI answers | GE-15 | — | — |
| AI-02 | Each AI crawler allowed or blocked on purpose | GE-04, GE-05 | — | A per-crawler verdict against the profile's policy |
| AI-03 | Bing and Copilot preferences use the current directives | GE-17 | — | — |
| AI-04 | Content is citable because it is original | GE-18, GE-10 | — | — |
| AI-05 | Pages work for AI agents that browse | GE-02, TS-39, TS-59 | — | — |
| AI-06 | AI visibility is measured | GE-16 | — | Search Console's and Bing's reports read, or reported as not obtained |

## Trust and security (TRUST)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| TRUST-01 | HTTPS with security headers | TS-23, TS-28 | — | — |
| TRUST-02 | security.txt published | TS-53 | — | — |
| TRUST-03 | Privacy stated where visitors enter data | AA-29, AA-30, LC-11, LC-28 | — | The outside hosts a form page loads, listed and compared with the privacy policy |
| TRUST-04 | Who is behind the site is clear | GE-07, CS-14 | — | — |
| TRUST-05 | No fake trust signals | SD-04, LC-37 | — | — |
| TRUST-06 | The site passes its own claims | LC-46 | — | — |
| TRUST-07 | Certificate trusted, covers every host, renews in time | TS-55, TS-23 | — | — |

## Media (MEDIA)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| MEDIA-01 | Content images are real `<img>` elements | MD-02 | — | — |
| MEDIA-02 | Images described and named | MD-01, MD-03 | — | — |
| MEDIA-03 | Each page signals its preferred thumbnail | TS-17, SD-07 | — | — |
| MEDIA-04 | Image sitemaps only where they help | MD-04 | — | — |
| MEDIA-05 | Videos indexed on watch pages | MD-05 | — | — |
| MEDIA-06 | VideoObject complete | MD-06, SD-13 | — | — |
| MEDIA-07 | Images say who made them and whether AI did | MD-07, MD-08 | — | — |

## Launch and monitoring (LAUNCH)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| LAUNCH-01 | Crawl staging before launch, check the redirect map | TS-49, TS-46, TS-24, OL-03 | — | — |
| LAUNCH-02 | Launch day | TS-46, TS-56, GE-16 | — | — |
| LAUNCH-03 | The build fails on SEO regressions | TS-56, LC-39 | The exit code of `quick-audit.sh` never gates a build; `engine/deploy-check.mjs` exits 1 on a blocker | The owner's pipeline runs the check |
| LAUNCH-04 | Measure what visitors do | AA-07, AA-22, AA-31 | — | Each lead carries its source to the CRM, shown by a test lead (AA-31) |
| LAUNCH-05 | Watch Search Console every week | PF-20, SI-03, SI-04, GE-16 | — | — |
| LAUNCH-06 | The 404 page helps | TS-27 | — | — |
| LAUNCH-07 | Roll out programmatic pages in batches | PS-08, PS-13 | — | — |
| LAUNCH-08 | Traffic drops checked against Google updates first | TS-52 | — | — |

## Search intent (INTENT)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| INTENT-01 | Page type matches what ranks | SI-01 | — | — |
| INTENT-02 | One page per query | SI-02 | Two pages for one query is not cannibalization; only a same-intent duplicate is a finding (TS-68) | — |
| INTENT-03 | Low click rate gets a better snippet | SI-03 | — | — |
| INTENT-04 | Pages almost on page one first | SI-04 | — | — |
| INTENT-05 | Content opportunities are the owner's decision | SI-05 | — | — |

## Local business (LOCAL)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| LOCAL-01 | Only real service and city combinations | PS-08, LO-07 | — | — |
| LOCAL-02 | Every city page is genuinely local | LO-07, PS-03 | — | — |
| LOCAL-03 | Each page names one city | LO-07 | — | — |
| LOCAL-04 | Local URLs | LO-01, TS-26 | — | — |
| LOCAL-05 | Name, address and phone identical everywhere | LO-02 | — | The profile, the site and the markup compared |
| LOCAL-06 | Local business schema | LO-01, SD-01 | — | — |
| LOCAL-07 | Claims and facts | LC-41, LC-37 | — | — |
| LOCAL-08 | Mobile conversion | LO-09 | — | — |
| LOCAL-09 | Business Profile practice | LO-03, LO-04, LO-05, LO-06 | — | — |
| LOCAL-10 | No links to retired Business Profile features | LO-12 | — | — |
| LOCAL-11 | The profile's primary category | LO-13 | — | — |
| LOCAL-12 | The profile is verified and complete | LO-03, LO-10 | — | — |
| LOCAL-13 | Bing and Apple Maps listings | LO-11 | — | — |
| LOCAL-14 | Trade directories with the same details | LO-11 | — | — |
| LOCAL-15 | Every location has its own page, linked from the locator | LO-01 | — | — |
| LOCAL-16 | Opening and holiday hours on the page | LO-08 | — | — |

## Online shop (SHOP)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| SHOP-01 | A clear catalogue hierarchy | EC-13, EC-10 | — | — |
| SHOP-02 | Variants consolidate to the master | EC-06 | — | — |
| SHOP-03 | Faceted navigation does not explode the index | EC-08, TS-16 | Facets are kept out of the crawl with robots.txt rules or made unreachable (Google's faceted-navigation page); the engine's `noindex,follow` plus a canonical to the clean listing gives two signals (TS-15) and is not followed. A facet people search for is a landing page with a clean URL | — |
| SHOP-04 | Stock and lifecycle | TS-24, EC-05 | — | — |
| SHOP-05 | Product schema from live data | EC-01, EC-02, EC-03, EC-04, EC-05 | — | Markup values compared with the visible price and stock |
| SHOP-06 | Reviews are real | EC-11, SD-04, LO-06 | — | — |
| SHOP-07 | International | TS-42, PS-10 | — | — |
| SHOP-08 | Products listed through Merchant Center | EC-12, EC-05 | — | The feed read, or reported as not obtained |
| SHOP-09 | Product pages answer the buyer's questions | CS-17 | — | — |

## Content sites (BLOG)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| BLOG-01 | Topic clusters with a pillar | CS-13, CS-01 | — | — |
| BLOG-02 | The shape of a post | GE-10, CS-01 | — | — |
| BLOG-03 | Research before writing | SI-05, SI-01 | — | — |
| BLOG-04 | Authors and dates | CS-14, TS-19, SD-13 | — | — |
| BLOG-05 | No scaled or templated content | CS-08, PS-08 | — | — |
| BLOG-06 | Categories, tags and pagination | CS-01, TS-16 | — | — |
| BLOG-07 | Publishing cadence and freshness | CS-10, TS-19 | — | — |
| BLOG-08 | Topics that need extra care; who, how and why | CS-14, CS-15 | — | — |
| BLOG-09 | Publishers: editorial standards and Google News | CS-14, CS-15 | — | — |

## Service sites (SVC)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| SVC-01 | One page per service intent | SI-02, SI-06 | — | — |
| SVC-02 | Proof on the page | CS-05, LC-20, LC-37 | — | — |
| SVC-03 | Service schema | PS-04, SD-01 | — | — |
| SVC-04 | Paths into the money pages | CS-13, LC-36, TS-67 | — | — |
| SVC-05 | Comparison pages are fair | LC-43 | — | — |
| SVC-06 | Product and feature pages only for what exists | LC-38, GE-09, LC-37 | — | The profile's list of real features |
| SVC-07 | Navigation | TS-67 | — | — |
| SVC-08 | How to build comparison pages | GE-12, LC-43 | — | — |
| SVC-09 | Watch competitors, keep product facts right for AI answers | GE-09 | — | — |

## Tool sites (TOOL)

| Engine rule | Rule | Our checks | Override | Pass also needs |
|---|---|---|---|---|
| TOOL-01 | One tool registry drives everything | CS-21 | — | — |
| TOOL-02 | The tool page follows a fixed order | CS-19 | — | — |
| TOOL-03 | Input fields are real form markup | CS-19 | — | — |
| TOOL-04 | Results are real HTML | CS-19, TS-32 | — | — |
| TOOL-05 | Scan results stay out of the index | TS-25, TS-34 | — | — |
| TOOL-06 | Secrets never leave the browser | AA-29, AA-30 | — | The network log of a tool run shows no secret sent to an outside host |
| TOOL-07 | Abuse protection never blocks crawlers | LC-13, LC-31, LC-45, GE-05 | — | — |
| TOOL-08 | Tool schema | SD-01, SD-08 | — | — |
| TOOL-09 | Link loops | CS-13, LC-24 | — | — |
| TOOL-10 | Acceptable use published and enforced | CS-20 | — | — |
| TOOL-11 | A methodology page per tool family | CS-20 | — | — |
| TOOL-12 | Tool usage is measured | AA-08 | — | — |

## Checks with no engine rule

These checks are this skill's own and have no row above, so a helper runs them from the reference file and records them with no `engineRule`: AA-32 (campaign tags on links published off-site), LC-44 (email authentication for a domain that collects leads), GE-19 (a brand name that collides with another entity), and every check in the references that the table does not name.
