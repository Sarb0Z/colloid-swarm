# Cross-linking: how the product's surfaces point at each other

Links inside the site, between a brand's own properties (site, app, store
listings, profiles, newsletter, other domains), and with partners. For each
kind: what the platforms state, what is only lore, and what to check.

## Contents

- What the site declares (XL-01 to XL-10)
- Strategy checks (XL-11 to XL-21)
- Lore to leave out
- Sources

## What the site declares

`scripts/surfaces.py` emits XL-01 to XL-10 from the homepage and up to ten
named pages. A WARN that rests on this skill's own rule ends with
"(working rule)". A page it could not read is a `SKIP` line under the ID
`FETCH`, and nothing is judged for that page.

| ID | Check | Verify by |
|----|-------|-----------|
| XL-01 | Every App Store and Google Play link on the site is listed, with where it sits and its parameters | `surfaces.py` |
| XL-02 | Store links carry the store's campaign parameters, so installs from the site can be told apart: `pt` and `ct` on an App Store link, `utm_source` on a Google Play link (directly or inside `referrer`). Working rule; the stores do not require it | `surfaces.py` |
| XL-03 | A Smart App Banner, where used, names the same app as the store links: `<meta name="apple-itunes-app" content="app-id=…, app-argument=…">` in the head of each page that has an app equivalent | `surfaces.py`; `app-argument` should carry the page's own URL so the app opens the same content |
| XL-04 | The web app manifest's `related_applications`, where present, names the same apps as the store links | `surfaces.py` |
| XL-05 | The brand's profiles are listed by platform and position | `surfaces.py` |
| XL-06 | The profiles the site links in its header or footer and the ones its Organization markup lists in `sameAs` are the same set. Google describes `sameAs` as "a URL to your organization's profile page on a social media or review site"; requiring the two lists to match is this skill's working rule | `surfaces.py`, one line each way |
| XL-07 | Feeds are declared where the site publishes on a schedule | `surfaces.py` |
| XL-08 | The pages that should capture an email address have a form that does | `surfaces.py` counts forms with an email input |
| XL-09 | Language or country versions on other hosts are declared with hreflang | `surfaces.py` lists the hosts; XL-20 for the rules |
| XL-10 | The other hosts the header and footer link to are known and intended: the brand's other properties, partners, or leftovers | `surfaces.py` lists them with their `rel` values; walk the list with the owner |

## Strategy checks

| ID | Check | Verify by |
|----|-------|-----------|
| XL-11 | Links inside the site follow what Google states: links are `<a href>` elements; "Every page you care about should have a link from at least one other page on your site"; anchor text is "descriptive, reasonably concise, and relevant"; links go to the canonical URL; paginated lists link onward with `<a href>`; internal links that should not be crawled are handled in robots.txt, not with `nofollow` | The site audit's TS-40 and sample; here, check that each segment's landing page (SG-10) is linked from the pages that segment enters on |
| XL-12 | The choice between a subdomain and a subdirectory (blog, docs, shop, app) is made on operations and measurement, not on a claimed ranking effect. Google: "do whatever makes sense for your business". What follows from the choice is real: Google treats each subdomain as its own site for site names, robots.txt applies per host, and analytics and Search Console need each host set up | List the hosts; for each, robots.txt, a Search Console property, analytics, and links to and from the main site |
| XL-13 | Several domains under one brand each do their own job. Risk signs, from Google's spam policies: "multiple domain names or pages targeted at specific regions or cities that funnel users to one page"; "Creating multiple sites with the intent of hiding the scaled nature of the content"; "Widely distributed links in the footers or templates of various sites". Bing names "a single website … artificially split across many different domains, all cross-linking to one another". Plain navigation between real sister products is none of these | For each owned domain: what it is for, how its content differs, and where the links between them sit (a keyword-anchored block on every page is the finding; a "more from us" link is not) |
| XL-14 | Links exchanged with other sites exist because the relationship does. Google lists as link spam "Excessive link exchanges … or partner pages exclusively for the sake of cross-linking", paid links that are not qualified, and "Requiring a link as part of a Terms of Service, contract, or similar arrangement without allowing a third-party content owner the choice of qualifying the outbound link". Paid, sponsored and affiliate links carry `rel="sponsored"` or `nofollow` | Read "partners", "resources" and "links" pages, footer credits placed on client sites, widget and badge embed code, and partner or affiliate contracts for a required link |
| XL-15 | The organization's identity links agree: `sameAs` on the home or about page lists its real profiles; each profile shows the same name and links back to the site | XL-06, then open each profile |
| XL-16 | The website hands a phone user to the app cleanly: association files in place so links open the app (the site audit's TS-37), a Smart App Banner or badge on pages with an app equivalent, and deep links only "in cases where the app page contains the same content as the corresponding web page". Google says app deep links do not change how Search ranks the web page | Open key pages on a phone with and without the app installed |
| XL-17 | The app and its store listings point back: the listing's support and marketing URLs open live pages for that market, and links from inside the app to the site carry campaign parameters. Whether a store listing's link counts as a link for search engines is not stated by either store | Open each listing's URLs; grep the app for links to the site |
| XL-18 | Every surface the brand owns off the site (profiles, video descriptions, newsletter, community signatures, directory profiles) links to the page that answers that audience, not the homepage by default, with `utm_source`, `utm_medium` and `utm_campaign` set (Google Analytics: "you should always use utm_source, utm_medium, and utm_campaign") | List the owned surfaces (XL-05 plus what the owner adds); open each link |
| XL-19 | Links inside the site carry no campaign parameters. Google Analytics describes them for "referral links and ad campaigns", and Google's URL guidance lists referral parameters among those to trim; that they would rewrite a visit's source is common knowledge the pages read do not state, so this is a working rule | Grep templates and CMS content for `utm_` in internal links |
| XL-20 | Country or language versions link to each other by hreflang with return links ("If two pages don't both point to each other, the tags will be ignored"), on one domain or several ("Alternate URLs do not need to be in the same domain"), offer a visible link to switch, and do not redirect by location ("Avoid automatically redirecting users from one language version of a site to a different language version") | The site audit's TS-42 on each host |
| XL-21 | Content republished elsewhere does not compete with the original: for syndication partners Google says a canonical "is not recommended" and "The most effective solution is for partners to block indexing of your content"; a cross-post links back to the original | List where content is republished; read each copy's robots meta and its link back |

## Lore to leave out

None of these is stated by Google on the pages read; do not write them into a
report as rules: a cap on links per page; links counting less in a footer than
in body text; click depth as a ranking factor; a subdirectory always outranking
a subdomain; `sameAs` earning a knowledge panel; redirects losing a fixed share
of value (Google: permanent redirects "don't cause a loss in PageRank").

## Sources

Read 2026-12-02 by a researcher quoting the pages; the Apple banner syntax,
Apple's campaign link and Google Play's UTM definition were re-read as raw text
by the lead on 2026-12-03. A statement older than six months is re-opened
before it decides a blocking or serious finding (working rule).

- Crawlable links and anchor text: https://developers.google.com/search/docs/crawling-indexing/links-crawlable
- Canonical URLs in internal links: https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
- Qualifying links, internal `nofollow`: https://developers.google.com/search/docs/crawling-indexing/qualify-outbound-links
- Subdomains and subdirectories: https://developers.google.com/search/docs/fundamentals/seo-starter-guide; site names per subdomain: https://developers.google.com/search/docs/appearance/site-names
- Spam policies (link spam, doorways, scaled content): https://developers.google.com/search/docs/essentials/spam-policies
- Bing on sites split across domains (2019-11-04): https://blogs.bing.com/webmaster/2019/11/Some-Thoughts-on-Website-Boundaries/
- Organization `sameAs`: https://developers.google.com/search/docs/appearance/structured-data/organization and https://schema.org/sameAs
- App deep links in Search (2025-05-02): https://developers.google.com/search/blog/2025/05/app-deep-links
- Smart App Banner: https://developer.apple.com/documentation/webkit/promoting-apps-with-smart-app-banners
- Web app manifest `related_applications`: https://developer.mozilla.org/en-US/docs/Web/Progressive_web_apps/Manifest/Reference/related_applications
- Store listing URLs: https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information
- Campaign parameters: https://support.google.com/analytics/answer/10917952; parameters to trim: https://developers.google.com/search/docs/crawling-indexing/url-structure
- hreflang and redirects by location: https://developers.google.com/search/docs/specialty/international/localized-versions and https://developers.google.com/search/docs/specialty/international/managing-multi-regional-sites
- Syndication (updated 2026-08-21): https://developers.google.com/search/docs/crawling-indexing/canonicalization-troubleshooting
- Redirects and PageRank (updated 2026-08-20): https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes
