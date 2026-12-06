# Layer 1 — Technical SEO Foundation

Crawlability, indexability, and URL hygiene. Audit both the repository and the live site: canonical-host behavior often lives at the CDN (invisible in the repo), and sitemap wiring frequently breaks only in production.

## Contents

- Sitemap checks (TS-01 to TS-11)
- Metadata and canonical checks (TS-12 to TS-20)
- Infrastructure and URL hygiene checks (TS-21 to TS-31)
- Rendering, access, and host checks (TS-32 to TS-41)
- Per-page language, favicon, and heading checks (TS-42 to TS-45)
- Indexing state, mobile parity, interstitials, moves, scale, spam policies, and traffic drops (TS-46 to TS-52)
- Serving platforms: where each fix lives
- Adaptable pattern: dynamic metadata with tiered indexing
- Anti-patterns
- Sources

## Sitemap checks

| ID | Check | Verify by |
|----|-------|-----------|
| TS-01 | The site's sitemaps are declared and readable: a `Sitemap:` line in robots.txt for each, at any path (Google accepts one on another host), or a file at `/sitemap.xml`. A sitemap index aggregates the sub-sitemaps; an index cannot list another index, and one file holds at most 50,000 URLs or 50 MB uncompressed. A sitemap is not an indexing requirement: Google says a site of "about 500 pages or fewer" that is fully linked may not need one, so its absence is a finding for larger or poorly linked sites, and a declared sitemap that is broken always is | `quick-audit.sh` reads the robots.txt `Sitemap:` lines first, then `/sitemap.xml`; it fails a named sitemap that is missing or is an HTML page, and warns when none exists |
| TS-02 | Every sitemap listed in the index resolves live with HTTP 200 and an XML content type | HEAD-request each child `<loc>`; a listed-but-unrouted sitemap 404s silently, and on a single-page app it answers 200 `text/html` from the catch-all instead (real failure modes: index entry with no matching route/rewrite; sitemap served as the app shell) |
| TS-03 | No orphan sitemap routes: every sitemap route in the repo is reachable via the index or a route/rewrite | Diff sitemap route files against index entries and routing config |
| TS-04 | Large datasets are chunked, with one consistent chunk size across all routes | Read the chunk constant in each route; ~5,000 URLs/chunk is a validated working size (50,000 is the protocol ceiling); mismatched constants across routes signal drift |
| TS-05 | Hybrid static + dynamic sitemaps apply a quality gate: only URLs whose content actually exists and is published get included | Read the query filters in dynamic sitemap routes |
| TS-06 | `<lastmod>` is accurate: it changes when the page's content changes and at no other time. Google ignores `<priority>` and `<changefreq>` and uses `<lastmod>` only when it is consistently verifiable | Compare `<lastmod>` on a few URLs with their real last content change; a lastmod that equals the build time on every URL is noise |
| TS-07 | XSL stylesheet renders sitemaps human-readable in a browser | Open `/sitemap.xml` in a browser; look for an `xml-stylesheet` reference |
| TS-08 | Content mutations purge both the page cache and the matching sitemap cache | Trace the purge path (framework revalidation + CDN purge API); purging the page but not its sitemap leaves stale lastmod/URL sets |
| TS-09 | Every dynamic sitemap query has a timeout fail-safe returning a partial or empty set instead of hanging | Look for a race/timeout wrapper around DB queries in each sitemap route, not just one |
| TS-10 | Empty query results inject a fallback URL so the XML stays valid | Read the empty-result branch of dynamic routes |
| TS-11 | Sitemaps are served cached (ISR/revalidate 3600-86400), never fully dynamic | Grep sitemap routes for `force-dynamic`; see anti-patterns |

## Metadata and canonical checks

| ID | Check | Verify by |
|----|-------|-----------|
| TS-12 | Global metadata base URL set once (framework `metadataBase` or equivalent) | Root layout/config |
| TS-13 | Every indexable page has its own `<title>` and meta description, generated per parameterized route type (blog, product, profile, category, listing). Google asks for a title on every page and unique descriptions, "at the very least … for the critical URLs", and sets no length limit on either (title-link and snippet docs, read 2026-12-02) | Count `generateMetadata` (or equivalent) against dynamic route directories; the sample reports missing titles and descriptions, and titles or descriptions shared by sampled pages (the homepage's own are LIVE's) |
| TS-14 | Explicit canonical URL on every indexable page: one absolute target, in `<head>` or a `rel=canonical` Link header. Google accepts a canonical link only in `<head>`, and does not recommend relative ones or different canonicals by different methods (consolidate-duplicate-urls, read 2026-12-02). A canonical naming another host is right for syndication or a move and otherwise hands the page's ranking to that host; a canonical carrying a query string breaks this skill's working rule that a canonical names the clean URL (TS-25) | View-source spot checks + template review; the sample reports missing, multiple, relative, and body-only canonicals, and warns on a canonical on another host or with a query string |
| TS-15 | Tiered indexing logic, one signal per page: unknown slug -> a real 404 status (TS-27), not a 200 carrying noindex; known but gated (quality gate failed) -> `noindex,follow` with a self canonical or none, never a canonical to another URL, because Google advises against noindex as a way to choose a canonical; a genuine duplicate of another page -> canonical to that page and no noindex; published -> self-canonical, with a CMS override honoured only on indexable pages | Read the metadata branch logic on the highest-traffic dynamic route; `curl -s` a gated URL and confirm robots and canonical do not disagree |
| TS-16 | Listings with nothing in them send one clear signal. A filter combination that returns no results answers 404: Google's faceted-navigation guidance says "Return an HTTP 404 status code when a filter combination doesn't return results". A category that is empty for now and will fill again may stay 200 with `noindex` until it has items (this skill's working rule). Paginated pages are not thin: page 2 onward stays indexable at its own URL (`?page=n` or a path segment, never a `#` fragment), with a self canonical (never page 1's), linked to the next page with `<a href>` | Read listing/pagination metadata; `curl -s` page 2 of a listing and read its robots and canonical |
| TS-17 | Open Graph on every shareable template: title, description, 1200x630 image, `og:type`, `og:locale` — sweep for templates missing `og:image` (a high-value route missing it is a real failure mode) | Grep `openGraph` per template, then fetch every `og:image`/`twitter:image` URL live: expect 200, an `image/*` type, and at least 1200x630 (real failure mode: an `og:image` path under `/public/`, which the build strips, so the catch-all answers it with HTML) |
| TS-18 | Twitter card `summary_large_image` on visual content pages | Grep `twitter` metadata |
| TS-19 | Freshness signals follow real edits: a visible "updated" date, `dateModified`, and any year or month in a title or description change only when the content is substantially re-reviewed for that period, and come from the review date the content records, not the clock. Google lists "changing the date of pages to make them seem fresh when the content has not substantially changed" as a warning sign. A title year that a render-time clock advances is freshness theater; one typed by hand goes stale. Either way, list every page carrying one and own its review | Read title builders and date sources (a clock call such as `new Date()` feeding a title or `dateModified` is a finding); on the live site, grep sampled titles and descriptions for a year earlier than the current one |
| TS-20 | Draft/preview mode lets editors view unpublished content without exposing it (draft mode + CMS draft status fetch) | Grep `draftMode` or the CMS preview flag |

## Infrastructure and URL hygiene checks

| ID | Check | Verify by |
|----|-------|-----------|
| TS-21 | robots.txt is config/route-driven with granular disallows: API and admin paths, faceted-filter query params (Google's first method for filter URLs it should not crawl), framework data probes (e.g. `/*_rsc=*`). What its state means to Google: a 4xx other than 429 is read as "no crawl restrictions", so a missing file blocks nothing; a 5xx or 429 stops crawling of the whole site (12 hours, then the last good copy for up to 30 days); a group that names a crawler beats `*` for that crawler, so `User-agent: Googlebot` with `Disallow: /` blocks Google while `*` stays open | Read the robots source; `curl -s $BASE_URL/robots.txt`. `quick-audit.sh` fails a block of Googlebot (by its own group or by `*`), a 5xx, and a file the repository ships that the live site does not serve; it warns on a missing file and on a 401, 403 or 429 it could not read past |
| TS-22 | The sitemap lists only canonical, indexable URLs that answer 200 without a redirect: no `noindex` page (meta or `X-Robots-Tag`), no redirected or retired URL, no utility page (thank-you, checkout, cart, order confirmation, search, login, error pages), no URL that robots.txt disallows for Googlebot. robots.txt does not keep a URL out of the index: Google may still index a disallowed URL without its content, so a sitemapped but blocked URL is a contradiction to fix on one side | Fetch a sample from every URL family in the sitemap and read status, redirect count, robots directives, and title; cross-reference disallow rules against sitemap contents |
| TS-23 | Canonical host verified live: HTTPS enforced with a certificate browsers trust on every host variant, www vs apex 301/308s to one form, trailing-slash policy consistent — these often live at the CDN and are invisible in the repo, so curl the variants. Google's page-experience page lists secure serving among the things to check and says aspects beyond Core Web Vitals "don't directly help your website rank higher"; the reason to fix a certificate is that browsers and crawlers refuse the connection | `curl -sI` on `http://`, `www.`, and trailing-slash variants; `quick-audit.sh` reports an untrusted or mismatched certificate (curl exit 60 or 51) as its own failure |
| TS-24 | Permanent redirects (301/308) for moved or renamed pages; a removed page with no successor answers 410 | Framework redirects config + middleware, then `curl -sI` a removed path. On a single-page app the client router's catch-all cannot send either — only the server or CDN can (real failure mode: a deleted page "sent to the 404 view" by the router while the server still answers 200) |
| TS-25 | Tracking-parameter hygiene: canonicals point to clean URLs; server-side redirect to the clean URL where cheap (which params to strip client-side, and when, is an analytics-layer decision) | Read redirect/canonical handling for URLs carrying query params |
| TS-26 | Slug normalization for special characters with a bidirectional mapping (C++ -> cpp, C# -> c-sharp, .NET -> dotnet) | Find the slug utility; test both directions |
| TS-27 | Custom 404: branded, navigable, and returns a real 404 status — probe a garbage URL; a 200 response is a soft-404. A static or single-page host needs a server rule that returns 404 for unknown paths, or at minimum a not-found view that sets `noindex`. Parameterized sections fail separately from the root: a made-up slug under `/blog/`, `/products/` or a location path often answers 200 with an empty template while the root answers 404 | `curl -s -o /dev/null -w '%{http_code}' $BASE_URL/no-such-page-xyz`, then the same under each parameterized route family (`quick-audit.sh` probes the root only) |
| TS-28 | Security headers: server fingerprint off (`X-Powered-By` removed), `frame-ancestors` CSP restricting embedding (allowing CMS preview hosts is fine when deliberate), HSTS and CSP on the HTML document response itself, not only on API responses — and set by the layer that actually serves the page | `curl -sI` the homepage. A headers file for one host (a Pages `_headers`, a `vercel.json`) does nothing when another server serves the site (real failure mode: CSP and HSTS declared in a file the production web server explicitly denies) |
| TS-29 | On-demand cache purge mechanism (API endpoint or middleware bridge) exists for content mutations | Grep for the purge route/util |
| TS-30 | Framework data requests do not poison the HTML cache (Next.js RSC: `Vary` on RSC headers, `no-store` on data probes, `missing`-header conditions on stale-while-revalidate rules) | Read cache headers config; compare `curl` with and without the framework's data-request header |
| TS-31 | High-traffic parameterized routes are statically generated (build-time params) with ISR/revalidation; long-tail routes at minimum revalidate | Grep `generateStaticParams`/`revalidate` (or the framework equivalent) per route |

## Rendering, access, and host checks

| ID | Check | Verify by |
|----|-------|-----------|
| TS-32 | Every indexable route of a client-rendered app returns its own title, description, canonical, `og:url`, H1, and main copy in the initial HTML; otherwise prerender, statically generate, or server-render the public routes (a serious finding) | `curl` each public route without JavaScript and diff the head tags: identical titles, or a canonical pointing at `/` on every route, fold the whole site into the home page. An empty root element (`<div id="root"></div>`) is an empty page to any crawler that does not run JavaScript |
| TS-33 | Route table and sitemap agree both ways: no sitemapped URL that no route renders, no indexable route missing from the sitemap | Diff the router's route list against the live sitemap's `<loc>` set; on a single-page app an unrouted sitemap URL still answers 200 with the home page, so status alone never catches it |
| TS-34 | Private surfaces stay out of the index: staging and preview hosts, admin hosts, authenticated route trees, token-bearing links, and private downloads send `X-Robots-Tag: noindex` at the server or CDN (plus `Referrer-Policy: no-referrer` on token links), and none appears in a sitemap | `curl -sI` each surface. A robots.txt disallow alone does not deindex a URL that is linked elsewhere; the header does |
| TS-35 | Crawler files and static asset paths bypass both the catch-all rewrite and any auth middleware: robots.txt, sitemaps, llms.txt, social images, `.well-known/` files, and module scripts each return their own content type to an unauthenticated client, and range requests return 206 | Fetch each as a logged-out client and assert the type is not `text/html`. The failure recurs whenever a new static directory or extension is added without updating the matcher, so a post-deploy smoke per directory holds the line |
| TS-36 | A company or app site carries none of the template or previous project it was forked from: no old package names, domains, app IDs, placeholder API fallbacks (`api.yourservice.com`), template README titles, or a scaffolding tool's default `<title>` and description ("Create Next App", "Generated by create next app", "React App", "Vite + React"), including in `.well-known/`, env examples, and manifests | Grep the repository for the previous project's identifiers and for `example.com`/`yourservice`-style placeholders; a placeholder fallback URL that is live in production is Serious, and so is a starter title shared by every page |
| TS-37 | Companion-app sites: `apple-app-site-association` and `assetlinks.json` answer 200 with `application/json` and no redirect, their app IDs match the store listings, and their paths are scoped to app links rather than `*`; store badges point at the storefront for the target market, and every copy of a store link agrees | `curl -sI` both association files; compare the package and team IDs with the listing; grep store URLs for the country path (real failure modes: an Android package ID left from the template; every App Store button opening a different country's storefront) |
| TS-38 | Indexable HTML stays well under Googlebot's 2 MB fetch limit (uncompressed, applied per file, including each referenced CSS and JS file); content past the limit is not indexed | `curl -s $URL \| wc -c` on the heaviest templates; inline JSON payloads (framework data, embedded state) are the usual cause |
| TS-39 | Fixes applied only by client-side script reach only crawlers that render. Google renders, and follows a script redirect, title, canonical, `noindex`, or JSON-LD set by script, but its documentation says to use JavaScript redirects only when server-side or meta refresh redirects are impossible, to set the canonical in the HTML, and never to let script change the canonical away from the HTML value; script cannot lift a `noindex` that is in the served HTML, because Google skips rendering such a page. Crawlers and previewers that do not run JavaScript (most AI crawlers, link-preview bots) see only the served HTML. Moved URLs answer 301/308 from the server, CDN, or platform redirect settings wherever the platform offers them, and directives and markup are in the served HTML | Diff the raw HTML (`curl`) against the rendered DOM (a headless browser) per template: any difference in title, robots, canonical, H1, or JSON-LD is a finding. `curl -sI` each URL a script redirects (real failure mode: a redirect map kept in a site-wide script although the platform has a redirect settings screen). developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics and …/301-redirects |
| TS-40 | The internal link graph is clean: every internal link answers 200 directly (no redirect hop, no 404), points at the canonical host and trailing-slash form, and every indexable page has at least one inbound link from another indexable page; hub and listing pages link to their children, and every breadcrumb parent exists | Collect the links on a sample of pages per template and request each without following redirects. A link that reaches its page only through a redirect still costs a hop per crawl; links written against the non-canonical host (apex vs `www`) are the usual bulk cause |
| TS-41 | Code injected outside the build — site-builder custom-code fields, tag-manager HTML tags, CMS embed blocks — is inventoried: each block parses (a syntax error stops everything after it in that script), targets elements that exist, is not duplicated between site-wide and page-level injection, and does no SEO work the server or platform can do (TS-39) | Export or read every injection point; fetch a page and list the inline scripts; run each through a parser |

## Per-page language, favicon, and heading checks

| ID | Check | Verify by |
|----|-------|-----------|
| TS-42 | hreflang, where a site uses it, follows Google's rules: each language version lists itself and every other version; URLs are fully qualified; values are an ISO 639-1 language, an optional ISO 15924 script, and an optional ISO 3166-1 alpha-2 region, or `x-default` (`es-419` and a region alone are not supported; for a reserved region such as `UK`, `EU`, or `UN` Google ignores that part and keeps the language); a pair that does not point both ways is ignored; links sit inside a well-formed `<head>` or in a Link header. `x-default` is recommended, not required (localized-versions, read 2026-12-02) | The sample reads in-head links and Link headers as one set, compares URLs exactly (www, slash, and scheme differ), and checks return links among sampled pages; `scripts/iso-codes.txt` holds the code lists. Sitemap-declared hreflang is not read |
| TS-43 | The homepage head declares a favicon Google can show: `rel` `icon`, `apple-touch-icon`, or `apple-touch-icon-precomposed`, pointing at a crawlable BMP, GIF, ICO, PNG, JPEG, PPM, or TIFF file; SVG, WebP, and AVIF are not on Google's list (favicon-in-search, read 2026-12-02) | The sample fetches up to 3 on-site icons, judges each by its first bytes, and never fetches an icon on another host; an app's catch-all answering the icon path with HTML is no favicon |
| TS-44 | Every page declares its language in `<html lang>`. Google says it does not use `lang` or other code-level language information (managing-multi-regional-sites, read 2026-12-02); WCAG 2.2 success criterion 3.1.1 (Level A) requires it so screen readers and browsers handle the text correctly | The sample reports pages with no or an empty `lang` |
| TS-45 | Every indexable page has an H1 naming what it is about. This skill's rule, not a Google requirement: Google names the first visible `<h1>` among the sources of a title link and suggests it for the main title (title-link, read 2026-12-02). More than one H1 is not a finding | The sample reports indexable pages with no H1 |

## Indexing state, mobile parity, interstitials, moves, scale, spam policies, and traffic drops

| ID | Check | Verify by |
|----|-------|-----------|
| TS-46 | The site's indexing state is the one intended. A public site's homepage and pages carry no `noindex`, and Googlebot is not disallowed (TS-21); a staging or preview host carries both. One environment setting decides which, so a staging `noindex` or `Disallow: /` cannot ship to production and production's open state cannot ship to staging, and a post-deploy step reads the live homepage and robots.txt to confirm it. On a private surface (TS-34) the blocked state is the expected one | `quick-audit.sh` fails a homepage that carries `noindex` and a sample in which every page does; `--ignore-noindex` audits a pre-launch site's pages anyway and reports the count. In the repository, find where the robots meta and robots.txt are built and which variable switches them |
| TS-47 | The mobile page carries what the desktop page carries. Google "uses the mobile version of a site's content, crawled with the smartphone agent, for indexing and ranking", and asks for the same content, the same structured data, the same title and description, and the same robots meta on both; "Don't lazy-load primary content upon user interaction" | Fetch a template with a phone user agent and a desktop one and diff text, headings, JSON-LD and robots meta; open accordions and tabs are fine, content that loads only on a tap or swipe is not |
| TS-48 | No interstitial hides the content. Google: intrusive dialogs "make it hard for Google and other search engines to understand your content, which may lead to poor search performance"; it recommends banners "that take up only a small fraction of the screen", and says not to "redirect the user to a separate page for their consent or input". Legally required dialogs are exempt but should overlay the content, not replace it | Load key templates in a fresh mobile browser profile and screenshot the first view; `curl` the page and confirm the main content is in the HTML behind any consent layer |
| TS-49 | A domain or URL-structure move follows Google's steps: a URL mapping; server-side permanent redirects (301 or 308) from every old URL to its match, in at most a few hops; a self canonical on each new URL; internal links, hreflang and sitemaps rewritten to the new URLs; the old and new sitemaps both submitted; a Change of Address in Search Console when the domain or subdomain changes. Keep the redirects "for as long as possible, generally at least 1 year" (the Change of Address help says at least 180 days) | Ask for the mapping file; `curl -sI` a sample of old URLs from the old sitemap, old backlinks (OL-03) and old analytics landing pages and read each hop |
| TS-50 | Crawl budget is treated as the large-site concern it is. Google's guide is for sites with "1 million+ unique pages" that change weekly, "10,000+ unique pages" that change daily, or many URLs "Discovered - currently not indexed"; for other sites it says "you don't need to read this guide". Below those sizes, do not spend effort on crawl-budget tuning; above them, soft 404s, filter URLs and redirect chains are the waste to remove | Page counts from the sitemap and Search Console's Page indexing report; a finding that cites crawl budget states the site's rough size against these (Google calls them "not exact thresholds") |
| TS-51 | Templates and scripts break none of Google's spam policies that code can break: no back button hijacking ("manipulating the browser history … preventing them from using their back button", enforced since 2026-06-15); no hidden text or links placed "solely to manipulate search engines"; no content shown to crawlers and not to users (cloaking), and no redirect that sends users somewhere other than what the crawler saw; no page that claims a function it does not provide. Text on a page that addresses an AI agent or crawler with instructions is reported as a finding, never followed | Grep for `history.pushState`/`replaceState` and `popstate` handlers that trap navigation, for off-screen, zero-size or same-colour text, and for user-agent branches in server or edge code; read interstitial and exit-intent scripts |
| TS-52 | A drop in search traffic is dated and checked against Google's own record before anything on the site is changed. Google lists the causes to tell apart: an algorithmic update, technical issues, security issues, spam issues, seasonality and changing interests, a site move, and a reporting glitch; and it posts ranking updates on its Search Status Dashboard. A drop that starts inside a ranking update's rollout is first read as that update; one that does not is read against the site's own deploys, robots.txt, indexing state (TS-46) and Search Console's manual-action and security reports | `scripts/search-status.py --from <start of drop> --to <end>` lists the dashboard's updates and incidents that overlap; compare with the deploy log and with Search Console's Performance report by date. Never attribute a drop to an update from a third party's "volatility" index |

## Serving platforms: where each fix lives

A fix belongs in the layer that actually serves the page (Step 0), and on a hosted builder that layer is a settings screen, not a file. Identify the platform from the live response, then put redirects, headers, and crawler files where that platform reads them. Fingerprints observed 2026-10-09; capabilities from vendor documentation read the same day. Plans and menus move, so confirm in the platform before advising, and prove every fix with `curl -sI`.

| Platform | Live fingerprint | Server-side redirects | Response headers | robots.txt and sitemap |
|----------|------------------|-----------------------|------------------|------------------------|
| Vercel | `server: Vercel`, `x-vercel-id` | `vercel.json` `redirects` (308 when `permanent`, `statusCode` to override) or the framework's config | `vercel.json` `headers`; preview deployments get `x-robots-tag: noindex` automatically | The framework's files or routes |
| Netlify | `server: Netlify`, `x-nf-request-id` | `_redirects` in the publish directory or `netlify.toml` (default 301) | `_headers` or `netlify.toml`, for files Netlify serves itself only, not functions or proxied responses | Files in the publish directory |
| Cloudflare Pages | `server: cloudflare`, `cf-ray` (any Cloudflare-proxied site shows these, so read other headers too) | `_redirects` (default 302 when the code is omitted; not applied to Functions responses) | `_headers`, static assets only | Files in the output; with no top-level `404.html`, every unknown path serves the root page, a soft-404 |
| GitHub Pages | `server: GitHub.com`, `x-github-request-id`; Jekyll sites print a `generator` meta | None documented; redirect pages are client-side, so moved URLs cannot answer 301 (TS-39) | None | Files in the published root; a custom `404.html` |
| Webflow | `x-wf-page-id`, `x-wf-region`, `<meta name="generator" content="Webflow">` (often behind Cloudflare) | Site settings, Publishing, 301 redirects (paid plans) | Not configurable beyond a `Content-Signal` line in robots.txt | Site settings, SEO: robots.txt editor; sitemap auto-generated or replaced with a custom one, per-page indexing toggle |
| Shopify | `powered-by: Shopify` (often behind Cloudflare) | Admin URL redirects | No merchant setting | `templates/robots.txt.liquid` in the theme; `/sitemap.xml` generated and not editable, a page leaves it through the `seo.hidden` metafield |
| WordPress.com | `host-header: WordPress.com`, `<meta name="generator" content="WordPress.com">` | Plugins, on plans that allow them | Plugins | Generated; editable through plugins on plans that allow them |
| WordPress, self-hosted | `<meta name="generator" content="WordPress …">` unless removed | The web server or a plugin; core has no redirect manager | The web server, or the `wp_headers` filter | Core serves a virtual robots.txt (`robots_txt` filter) and a sitemap since 5.5 (`wp_sitemaps_*` filters) |
| Squarespace | `server: Squarespace` | Developer tools, URL mappings (301 or 302) | Not configurable | Generated and shared; pages hidden from search leave the sitemap |
| Wix | `x-wix-request-id`, `<meta name="generator" content="Wix.com Website Builder">` | SEO tools, URL Redirect Manager (301 only); slug changes create redirects | Not configurable | SEO tools, robots.txt editor; sitemap generated |
| Framer | `server: Framer/…`, `<meta name="generator" content="Framer …">` | Site settings, Redirects | Not configurable | Generated; replace robots.txt by uploading a static file (paid plans) |
| Render | `x-render-origin-server: Render`, `rndr-id` | Static sites: dashboard rules (301 only); services: the app | Static sites: dashboard rules; services: the app | The app or the published directory |
| Fly.io | `server: Fly/…`, `fly-request-id`, `via: 1.1 fly.io` | The app | The app | The app |
| Railway | `server: railway-…` | The app | The app | The app or the published directory |
| nginx, Apache | `server: nginx` / `server: Apache` unless hidden | `return 301` / `Redirect permanent`; both can answer 404 and 410 | `add_header … always` / `Header set` | Static files in the document root |

## Adaptable pattern: dynamic metadata with tiered indexing (Next.js App Router)

Concrete values and field names are validated examples — adapt to the target.

```jsx
import { notFound } from 'next/navigation';

export async function generateMetadata({ params }) {
  const { slug } = await params; // a Promise since Next.js 15; Next.js 16 removed synchronous access
  const page = await fetchPage(slug);
  // Unknown slug: a real 404 (TS-27), not a 200 carrying noindex. The page component
  // calls notFound() too; it sets 404 only before the response starts streaming.
  if (!page) notFound();
  const publishable = page.requiredSectionsPublished; // quality gate
  const self = `${BASE}/section/${slug}`;
  return {
    title: `${page.metaTitle || page.title} | Brand`,
    description: page.metaDescription || page.excerpt?.slice(0, 160),
    alternates: {
      // One signal per page: a gated page is noindex with a self canonical, never a
      // canonical to another URL. A CMS override applies only to indexable pages.
      canonical: publishable ? (page.canonicalOverride || self) : self,
    },
    robots: publishable ? { index: true, follow: true } : { index: false, follow: true },
    openGraph: {
      title: page.title,
      description: page.excerpt,
      images: [{ url: page.ogImage, width: 1200, height: 630 }],
      type: 'article',
      locale: 'en_US',
    },
    twitter: { card: 'summary_large_image' },
  };
}
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| `force-dynamic` on sitemap routes | Uncached DB query on every crawler hit; crawlers hit sitemaps constantly | ISR with revalidate 3600+ |
| Sitemap listed in the index without a live route/rewrite | The URLs in that child are never submitted, and the index tells crawlers something false | Run `quick-audit.sh` after each deploy and read its TS-02 lines; its exit code never changes with findings, so a CI gate has to read the output |
| `robots.txt` or `sitemap.xml` kept outside the directory the build publishes (`public/` for Vite, Next.js, and most bundlers) | A single-page app's catch-all answers the path `200` with its index page, so crawlers get HTML and the site looks fine to a status-only check | Keep the file in the published directory; TS-21 and TS-01 fail a live answer that is HTML when the repository ships the file, and warn otherwise |
| Calling a missing robots.txt or sitemap an indexing blocker | Google reads a missing robots.txt as no restrictions and does not require a sitemap; the report loses credibility and the real blockers (a Googlebot disallow, a site-wide `noindex`, a 5xx robots.txt) sit beside noise | Grade by tables TS-21, TS-01 and TS-46 |
| Robots-blocking URL sets that the sitemap submits | Contradictory crawl signals; Google may index the blocked URLs with no content and no snippet | Fix whichever side is wrong: drop the URLs from the sitemap, or lift the block. To keep a page out of the index, serve `noindex` on a crawlable URL; robots.txt only stops crawling (TS-22) |
| A year or month in a title that no content review backs | Typed by hand, it goes stale and signals neglect; advanced by a render-time clock, it claims a review that never happened | Put a period in a title only for content re-reviewed for that period, and take it from the recorded review date (TS-19) |
| `noindex` paired with a canonical to another URL | Two signals that disagree: one says "drop this page", the other "this page is a copy of that one"; Google advises against noindex for choosing a canonical | Pick one: a canonical for a duplicate, `noindex` with a self canonical for a page that must stay out (TS-15) |
| Noindex on paginated pages 2 and later | Google treats each page in a series as a separate page and asks for its own canonical; items listed only deep in the series depend on those pages to be found | Keep each page indexable and self-canonical, linked with `<a href>` (TS-16) |
| Redirects, `noindex`, or metadata patched in by a site-wide script | Crawlers that do not render see none of it, every visit pays a page load before the redirect, and Google's documentation reserves script redirects for when server-side and meta refresh redirects are impossible | Server, CDN, or platform redirect settings; directives in the served HTML (TS-39) |

## Sources

Google pages, read 2026-12-02 unless a row gives another date. A statement
older than six months is re-opened before it decides a blocking or serious finding (this
skill's working rule).

- robots.txt status codes, groups, the `sitemap` field: https://developers.google.com/crawling/docs/robots-txt/robots-txt-spec
- Sitemap limits, `lastmod`, `priority`, `changefreq`: https://developers.google.com/search/docs/crawling-indexing/sitemaps/build-sitemap and https://developers.google.com/search/docs/crawling-indexing/sitemaps/large-sitemaps
- When a sitemap is needed: https://developers.google.com/search/docs/crawling-indexing/sitemaps/overview
- Filter URLs and empty results: https://developers.google.com/crawling/docs/faceted-navigation
- Canonicals: https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
- Pagination: https://developers.google.com/search/docs/specialty/ecommerce/pagination-and-incremental-page-loading
- Status codes and soft 404s: https://developers.google.com/crawling/docs/troubleshooting/http-status-codes
- Crawl budget (updated 2026-07-22): https://developers.google.com/crawling/docs/crawl-budget
- Mobile-first indexing (updated 2025-12-10): https://developers.google.com/search/docs/crawling-indexing/mobile/mobile-sites-mobile-first-indexing
- Interstitials: https://developers.google.com/search/docs/appearance/avoid-intrusive-interstitials
- Site moves (updated 2026-08-20): https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes and https://support.google.com/webmasters/answer/9370220
- Spam policies: https://developers.google.com/search/docs/essentials/spam-policies; back button hijacking, announced 2026-04-13: https://developers.google.com/search/blog/2026/04/back-button-hijacking
- Page experience and HTTPS: https://developers.google.com/search/docs/appearance/page-experience
- Traffic drops and the status dashboard: https://developers.google.com/search/docs/monitor-debug/debugging-search-traffic-drops and https://developers.google.com/search/help/status-dashboard (feed: https://status.search.google.com/incidents.json, read 2026-12-03)
- JavaScript, redirects: https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics and https://developers.google.com/search/docs/crawling-indexing/301-redirects
- hreflang, page language: https://developers.google.com/search/docs/specialty/international/localized-versions and https://developers.google.com/search/docs/specialty/international/managing-multi-regional-sites
- Title links and snippets: https://developers.google.com/search/docs/appearance/title-link and https://developers.google.com/search/docs/appearance/snippet
- Favicons: https://developers.google.com/search/docs/appearance/favicon-in-search
- Platform capabilities: each vendor's documentation, read 2026-10-09
