// @ts-check
// Every rule and check, with each check module's CHECKS merged in. Later merges win, so keep their order.
// lib/score.mjs knownChecks() scans this file's text for check keys, so keep one entry per line.
import { readFileSync } from "node:fs";
import { CHECKS as HREFLANG_CHECKS } from "../checks/hreflang.mjs";
import { CHECKS as TLS_CHECKS } from "../checks/tls.mjs";
import { CHECKS as SPEED_CHECKS } from "../checks/speed.mjs";
import { CHECKS as RENDER_CHECKS } from "../checks/render.mjs";
import { CHECKS as VISUAL_CHECKS, MORE_CHECKS as RENDER_MORE_CHECKS } from "../checks/visual.mjs";
import { CHECKS as AGENT_CHECKS } from "../checks/agents.mjs";
import { CHECKS as BUSINESS_CHECKS } from "../checks/business-type.mjs";
import { CHECKS as TECH_CHECKS, SERVER_CHECK } from "../checks/technical.mjs";
import { CHECKS as OUTBOUND_CHECKS } from "../checks/outbound.mjs";
import { CHECKS as MEDIA_CHECKS } from "../checks/media.mjs";
import { CHECKS as CONTENT_CHECKS } from "../checks/content.mjs";
import { CHECKS as PAGE_CHECKS } from "../checks/page.mjs";
import { CHECKS as CRAWL_CHECKS } from "../checks/crawl.mjs";
import { CHECKS as HYGIENE_CHECKS } from "../checks/hygiene.mjs";
import { CHECKS as SERVING_CHECKS } from "../checks/serving.mjs";

// Old check ids -> current ones, so settings.json lists and findings filed before a rename (won't-fix ones too) keep
// working. A split check maps to all its new ids, and a setting for the old id applies to each.
/** @type {Record<string, string | string[]>} */
export const ID_ALIASES = {
  // Not renames: short ids that settings.json files may still use.
  "image-missing": "product-image-missing",
  "adult-unlabelled": "product-adult-unlabelled",
  // Split because Google treats a missing H1 and several H1s differently.
  "h1-count": ["h1-missing", "h1-multiple"],
};
/** Follows ID_ALIASES through chained renames and splits; an id with no alias comes back alone. */
export function currentIds(id, seen = new Set()) {
  if (!Object.hasOwn(ID_ALIASES, id) || seen.has(id)) return [id];
  seen.add(id);
  return [...new Set([ID_ALIASES[id]].flat().flatMap(n => currentIds(n, seen)))];
}
export const currentId = id => currentIds(id)[0];

export const RULES = {
  "CRAWL-01": ["robots.txt lets search engines crawl the site", "Crawling & indexing"],
  "CRAWL-02": ["Pages meant to rank are not set to noindex", "Crawling & indexing"],
  "CRAWL-05": ["Correct status codes, and no soft 404s", "Crawling & indexing"],
  "CRAWL-06": ["Sitemap URLs return 200", "Crawling & indexing"],
  "CRAWL-07": ["No internal links to broken pages", "Crawling & indexing"],
  "CRAWL-08": ["Redirects take one hop, and internal links skip them", "Crawling & indexing"],
  "CRAWL-09": ["Bot protection doesn't block real search crawlers", "Crawling & indexing"],
  "URL-01": ["One clean URL pattern per content type", "URLs & canonicals"],
  "URL-02": ["One trailing-slash style, with the other variant redirecting", "URLs & canonicals"],
  "URL-04": ["Every indexable page has a self-referencing, absolute canonical", "URLs & canonicals"],
  "URL-05": ["Breadcrumbs are visible, match their schema, and every level is a real page", "URLs & canonicals"],
  "URL-07": ["Renames redirect automatically", "URLs & canonicals"],
  "URL-08": ["Pagination is crawlable and self-canonical", "URLs & canonicals"],
  "REND-01": ["Content is in the server HTML, not only in JavaScript", "Rendering"],
  "REND-04": ["Navigation uses real `<a href>` links", "Rendering"],
  "CONTENT-09": ["No placeholder, test or broken text on live pages", "Headings & content"],
  "CONTENT-10": ["Every claim is true and sourced", "Headings & content"],
  "META-01": ["Every indexable page has a unique title of a sensible length", "Metadata"],
  "META-02": ["Every indexable page has a unique meta description", "Metadata"],
  "META-03": ["All metadata comes from one helper", "Metadata"],
  "META-04": ["Open Graph and Twitter tags on every page; key pages get their own image", "Metadata"],
  "META-05": ["The page language is declared", "Metadata"],
  "META-09": ["Each title matches what its page is about", "Metadata"],
  "META-10": ["The site has a favicon search results can show", "Metadata"],
  "CONTENT-01": ["Exactly one H1 per page", "Headings & content"],
  "CONTENT-02": ["Heading levels are never skipped", "Headings & content"],
  "CONTENT-04": ["Templated pages have unique content", "Headings & content"],
  "CONTENT-05": ["Indexable pages have substance", "Headings & content"],
  "CONTENT-08": ["Images have alt text", "Headings & content"],
  "SCHEMA-01": ["JSON-LD parses and comes from data", "Structured data"],
  "SHOP-05": ["Product schema from live data", "Structured data"],
  "SCHEMA-02": [
    "Organization (or the right business subtype) and WebSite, once, with stable `@id`s",
    "Structured data",
  ],
  "SCHEMA-03": ["Each page type carries the schema the profile assigns", "Structured data"],
  "SCHEMA-04": ["Schema matches what the page visibly shows", "Structured data"],
  "SCHEMA-05": ["No schema kept for rich results that no longer exist", "Structured data"],
  "SCHEMA-07": ["BreadcrumbList on every page below the home page", "Structured data"],
  "LOCAL-05": ["NAP is identical everywhere", "Local business"],
  "MAP-01": ["An XML sitemap exists and robots.txt references it", "Sitemaps & robots"],
  "MAP-02": ["The sitemap lists only canonical, indexable URLs on the production host", "Sitemaps & robots"],
  "MAP-03": ["Every indexable page is in the sitemap", "Sitemaps & robots"],
  "MAP-04": ["lastmod dates are real", "Sitemaps & robots"],
  "MAP-05": ["robots.txt blocks only junk, and never CSS or JS", "Sitemaps & robots"],
  "MAP-06": ["The AI crawler policy is a deliberate, written decision", "Sitemaps & robots"],
  "MAP-07": ["/llms.txt is published", "Sitemaps & robots"],
  "LINK-01": ["Hubs exist, and every page is within three clicks of home", "Internal linking"],
  "LINK-02": ["No orphan pages", "Internal linking"],
  "LINK-05": ["Anchor text says what the target is", "Internal linking"],
  "LINK-06": ["Link blocks stay focused", "Internal linking"],
  "PERF-01": ["Core Web Vitals pass on mobile", "Performance"],
  "PERF-03": ["The LCP element loads first", "Performance"],
  "PERF-04": ["Layout doesn't jump", "Performance"],
  "PERF-09": ["The next page starts loading before the click (speculation rules)", "Performance"],
  "PERF-10": ["Back and Forward are instant (back/forward cache)", "Performance"],
  "PERF-06": ["Documents and third parties stay light", "Performance"],
  "TRUST-01": ["HTTPS with security headers", "Trust & security"],
  "TRUST-02": ["/.well-known/security.txt is published", "Trust & security"],
  "TRUST-07": ["The HTTPS certificate is trusted, covers every host and renews in time", "Trust & security"],
  "URL-03": ["One host, HTTPS only", "URLs & canonicals"],
  "AI-01": ["Key pages are eligible to be used in AI answers", "AI search"],
  "AI-03": ["Bing/Copilot preferences use the new directives", "AI search"],
  "AI-05": ["Pages work for AI agents that browse", "AI search"],
  "REND-06": ["JavaScript doesn't fight the HTML", "Rendering"],
  "REND-07": ["Mobile shows the same content as desktop", "Rendering"],
  "PERF-07": ["Popups don't block content or crawlers", "Performance"],
  "REND-08": ["HTML stays under Googlebot's 2 MB limit", "Rendering"],
  "META-08": ["hreflang only when there are real language or region versions", "Metadata"],
  "REND-09": ["Pages declare a doctype, a charset and a mobile viewport", "Rendering"],
  "REND-10": ["No obsolete HTML tags", "Rendering"],
  "META-06": ["Robots meta depends on page type, using the object form", "Metadata"],
  "MEDIA-02": ["Images are described and named", "Media"],
  "MEDIA-03": ["Each page signals its preferred thumbnail", "Media"],
  "MEDIA-01": ["Content images are real `<img>` elements", "Media"],
  "MEDIA-05": ["Videos get indexed on watch pages", "Media"],
  "PERF-08": ["Images are a sensible weight and in a modern format", "Performance"],
};

// Types whose Google rich result is retired. One marked keep (FAQPage) is never flagged, but its note still shows.
const GONE = JSON.parse(readFileSync(new URL("../data/google-rich-results.json", import.meta.url), "utf8")).retired;
export const RETIRED = GONE.filter(r => !r.keep),
  KEPT = GONE.filter(r => r.keep && r.note);

// https://support.google.com/webmasters/answer/6062598
const RECRAWL =
  "Then use Request a recrawl in Search Console's robots.txt report, so Google reads the new file sooner.";
// key -> [rule, severity, title(n), why, fix]
export const CHECKS = {
  "robots-blocks-all": [
    "CRAWL-01",
    "blocker",
    () => "robots.txt blocks the whole site",
    "The group Googlebot obeys says `Disallow: /`: its own `User-agent: Googlebot` group, or `User-agent: *` when it has none (Google reads only the most specific group that names it, and never combines the two). Google can't crawl any page, so nothing new gets indexed and existing pages decay.",
    `Allow crawling in production (\`Allow: /\`). Keep staging out of Google with a noindex header and a password instead. ${RECRAWL}`,
  ],
  // https://www.bing.com/webmasters/help/how-to-create-a-robots-txt-file-cb7c31ec
  "robots-blocks-bing": [
    "CRAWL-01",
    "high",
    () => "robots.txt keeps Bing out of the whole site",
    "Google may crawl the site, but the group Bingbot obeys says `Disallow: /`: its own `User-agent: Bingbot` group, or `User-agent: *` when it has none. Bing says that once Bingbot finds a group for itself it ignores the generic one, so a `*` block that a `User-agent: Googlebot` group gets around still stops Bing. Bing's index feeds Bing, Copilot and the AI answers grounded in it, so the site drops out of all of them.",
    "If Bing should crawl the site, give Bingbot the same rules as Googlebot: add `User-agent: Bingbot` to the Googlebot group, or allow `/` for `*`. Then check the file in Bing Webmaster Tools' robots.txt tester.",
  ],
  "robots-server-error": [
    "CRAWL-01",
    "high",
    () => "robots.txt answers with a server error, so Google stops crawling",
    "When robots.txt fails with a 5xx or 429 status, or doesn't answer, Google stops crawling the whole site for the first 12 hours while it retries. After that it uses the last copy it read, for up to 30 days, so rule changes go unseen; if the rest of the site is unreachable too, crawling stops altogether. Only a 404 means “no rules”.",
    `Make \`/robots.txt\` return 200 with its rules, or 404 if there are none. Check that the server, CDN or framework route that builds it isn't failing, timing out or rate-limiting crawlers. ${RECRAWL}`,
  ],
  "sitemap-url-disallowed": [
    "CRAWL-01",
    "high",
    n => `${n} sitemap URL(s) are blocked by robots.txt`,
    "The sitemap asks Google to index these URLs while robots.txt forbids crawling them. Google gets contradictory signals and may index them without content.",
    "Either remove the Disallow rule for these paths or remove the URLs from the sitemap. After a robots.txt change, use Request a recrawl in Search Console's robots.txt report, so Google reads the new file sooner.",
  ],
  "home-noindex": [
    "CRAWL-02",
    "blocker",
    () => "The home page is set to noindex",
    "A noindex home page usually means a staging or launch setting leaked into production. The whole site can drop out of search.",
    "Remove the noindex (meta robots or X-Robots-Tag) in production. Drive it from one environment variable.",
  ],
  "noindex-in-sitemap": [
    "CRAWL-02",
    "high",
    n => `${n} sitemap URL(s) are set to noindex`,
    "The sitemap says “index this” and the page says “don't”. Either the page should rank and the noindex is a bug, or it shouldn't be in the sitemap.",
    "Decide per page type. Remove noindex from pages meant to rank, or drop noindex pages from the sitemap.",
  ],
  "noindex-review": [
    "CRAWL-02",
    "low",
    n => `${n} crawled page(s) are noindex`,
    "Noindex is right for search, filter, account and result pages, and wrong anywhere you want traffic.",
    "Check each against the project's SEO profile. Keep noindex only on page types meant to stay hidden.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/block-indexing
  // https://www.bing.com/webmasters/help/robots-meta-tags-and-attributes-that-bing-supports-5198d240
  "noindex-blocked": [
    "CRAWL-02",
    "medium",
    n => `${n} noindex page(s) are blocked by robots.txt, so search engines never see the noindex`,
    "These pages say noindex, but the robots.txt group Googlebot or Bingbot obeys doesn't let it crawl them, so that search engine never reads the noindex. Google can still index such a URL when other pages link to it, and show it in results without its content, and Bing asks sites not to block a page they want kept out of its index.",
    `If a page should stay out of search, remove the Disallow rule that covers it, so the crawler named can read the noindex. If it mustn't be crawled at all, put it behind a login instead. ${RECRAWL}`,
  ],
  "bing-noindex": [
    "CRAWL-02",
    "medium",
    n => `${n} page(s) are set to noindex for Bing only`,
    "A `<meta name=\"bingbot\">` tag or an `X-Robots-Tag: bingbot:` header tells Bing not to index these pages, while Google may. Bing's index also feeds Copilot and the AI answers grounded in it, so the pages drop out of those too. It's usually a leftover plugin or SEO-tool setting rather than a choice.",
    'If the page should rank on Bing, remove the bingbot noindex. If it should stay out of every search engine, use `<meta name="robots" content="noindex">` instead.',
  ],
  // https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag
  "unavailable-after-past": [
    "CRAWL-02",
    "medium",
    n => `${n} page(s) have an unavailable_after date that has passed`,
    "The robots meta tag or `X-Robots-Tag` header says `unavailable_after` with a date that's gone. Google doesn't show a page in search results after that date, so these pages drop out as if they were noindex. That's right for an event, offer or job that has ended, and wrong for a page meant to keep ranking.",
    "If the page should still rank, remove `unavailable_after` or move the date on; a template or plugin often sets it for every page of a type. If it has ended, keep the date, or return 404 or 410 once the page is gone.",
  ],
  // https://developers.google.com/search/blog/2019/07/a-note-on-unsupported-rules-in-robotstxt
  "robots-noindex": [
    "CRAWL-02",
    "medium",
    n => `robots.txt has ${n} Noindex line(s), which Google doesn't read`,
    "Google stopped reading `Noindex:` lines in robots.txt on 1 September 2019, and had never documented them. The pages they name can still be indexed.",
    "Remove the `Noindex:` lines. Keep those pages out of search with a noindex robots meta tag or `X-Robots-Tag` header instead, and let Googlebot crawl them so it sees it.",
  ],
  "soft-404": [
    "CRAWL-05",
    "high",
    () => "Unknown URLs don't return 404 (soft 404)",
    "A made-up URL returned a page instead of a 404 status. Google wastes crawls on these and may index junk URLs.",
    "Return a real 404 status for unknown paths (and 410 for removed content). Don't redirect unknown URLs to the home page.",
  ],
  "server-error": [
    "CRAWL-05",
    "high",
    n => `${n} URL(s) returned a server error (5xx) or no answer`,
    "Repeated 5xx responses make Google crawl less and drop pages from the index.",
    "Find the failing route in the server logs and fix it. A page must not fail because a slow API is down.",
  ],
  "sitemap-bad-status": [
    "CRAWL-06",
    "high",
    n => `${n} sitemap URL(s) don't return 200`,
    "Sitemaps should only list final, working URLs. Redirects and errors in the sitemap waste crawl budget and lower trust in the sitemap.",
    "Generate the sitemap from the same live data the pages use, and list only the final URL of each page.",
  ],
  "broken-internal-link": [
    "CRAWL-07",
    "high",
    n => `${n} internal link target(s) are broken (4xx/5xx)`,
    "Every broken link is a dead end for visitors and crawlers and wastes the authority passed through it.",
    "Fix or remove each link. Filter generated links (related, next, breadcrumbs) through the set of live pages.",
  ],
  "redirect-chain": [
    "CRAWL-08",
    "medium",
    n => `${n} URL(s) redirect through more than one hop`,
    "Each extra hop slows crawling and loses a little signal. Chains also often end somewhere unintended.",
    "Point each old URL straight at its final destination in one 301/308.",
  ],
  // Google follows up to 10 hops, and Search Console files a loop or a chain too long as a redirect error.
  // https://developers.google.com/search/docs/crawling-indexing/http-network-errors
  // https://support.google.com/webmasters/answer/7440203
  "redirect-loop": [
    "CRAWL-08",
    "high",
    n => `${n} URL(s) redirect in a loop or through more than 10 hops`,
    "These URLs never reach a page: the redirects lead back to a URL already visited, or go on past the 10 hops Google's crawlers follow. Visitors get a browser error instead of the page, and Search Console lists the URL as a redirect error, so it can't be indexed.",
    "Follow the hops in the evidence and fix the rule that sends a URL back to an earlier one, often two trailing-slash, www or http/https rules undoing each other (one at the CDN, one in the app). Each URL should reach its page in one 301 or 308.",
  ],
  "link-to-redirect": [
    "CRAWL-08",
    "low",
    n => `${n} internal link target(s) point at a redirect`,
    "Linking to a redirecting URL costs a hop on every click and crawl.",
    "Update the links to the final URL (often a missing or extra trailing slash).",
  ],
  "googlebot-blocked": [
    "CRAWL-09",
    "high",
    n => `${n} page(s) give Googlebot an error or a noindex that visitors don't get`,
    "Asked with Googlebot's user agent, these pages returned an error or a noindex, while the same request as a visitor got the page. A bot blocker, a firewall rule or a failing prerender service for bots usually does this, and Google drops such pages. A real Googlebot comes from Google's IP addresses, so a firewall that checks IPs can treat it differently than this test shows: some block anything that claims to be Googlebot from other addresses, which is right.",
    "Check the CDN, firewall and bot-protection settings and any prerender service for rules on Googlebot, and let verified Googlebot through. Then run the live test in Search Console's URL Inspection, which uses the real Googlebot.",
  ],
  "googlebot-differs": [
    "CRAWL-09",
    "medium",
    n => `${n} page(s) show Googlebot something different from what visitors get`,
    "Asked with Googlebot's user agent, these pages redirected elsewhere or gave a different canonical, title or much less text than a visitor gets. A prerender service serving stale or broken pages, or code that switches content for bots, does this; showing search engines something other than what visitors see is cloaking under Google's spam policies. A real Googlebot comes from Google's IP addresses, so a firewall that checks IPs can treat it differently than this test shows.",
    "Serve Googlebot the same HTML as visitors: fix or remove the prerender service or bot-specific code, and render pages on the server for everyone. Confirm with the live test in Search Console's URL Inspection.",
  ],
  "googlebot-firewall": [
    "CRAWL-09",
    "needs-decision",
    n => `${n} page(s) turn away requests that claim to be Googlebot`,
    "Asked with Googlebot's user agent, these pages answered 403, 429 or 503 or showed a bot challenge, while the same request as a visitor got the page. A firewall that verifies Google by IP does exactly this, and it's right to: a request that claims to be Googlebot from an address that isn't Google's is a fake, and Cloudflare's fake-Googlebot rule, Wordfence and Sucuri block them. A firewall that goes by the user agent alone blocks the real Googlebot too, and pages then drop out of search. This test runs from this machine, not Google's addresses, so it can't tell the two apart.",
    "Run the live test in Search Console's URL Inspection on one of these pages; it uses the real Googlebot. If it gets the page, the firewall is verifying Google by IP and nothing needs to change. If it doesn't, let verified Googlebot through in the CDN, firewall or bot-protection settings (by Google's IP ranges or the CDN's verified-bots list, not by user agent). On Cloudflare, check AI Crawl Control: since 15 Sep 2026, Block for Training also stops Googlebot, Bingbot and Applebot, search included, while Disallow AI Training lets them in for search.",
  ],
  "link-http": [
    "CRAWL-08",
    "medium",
    n => `${n} page(s) link to the site's own pages over http://`,
    "The site runs on HTTPS, so every http:// link to it goes through a redirect on each click and crawl before the page loads, and points search engines at an address that isn't the real one.",
    "Use https:// or a relative path (such as `/pricing/`) in every internal link. Hard-coded http:// links usually sit in old content, menus or a base-URL setting.",
  ],
  "url-format": [
    "URL-01",
    "low",
    n => `${n} URL(s) have uppercase letters, underscores, spaces or double slashes`,
    "Mixed-case and underscored URLs are easy to duplicate and hard to share.",
    "Use lowercase words joined by hyphens. Redirect old variants once.",
  ],
  "url-repeated-segment": [
    "URL-01",
    "low",
    n => `${n} page(s) link to addresses that repeat a folder name`,
    "These links point at addresses on the site that name the same folder twice, such as `/blog/blog/post/` or `/category/community/category/stuff`. That's usually a link written relative to the current page (`blog/post/`, `../../category/stuff`) used on a page at another depth. Google's URL structure guide warns that a parent-relative link on the wrong page can create infinite spaces: endless new addresses for crawlers to fetch. Spotting a repeated name is our own rule, so a real folder that repeats a name is flagged too; folders that are only numbers, such as dates, aren't.",
    "Write internal links as paths from the site root (`/blog/post/`) or full URLs, built by the site's link helper, not relative to the current page.",
  ],
  "link-url-variant": [
    "URL-01",
    "low",
    n => `${n} page(s) link to another form of a crawled page's address`,
    "These links change the letter case (`/About/`) or add an index file (`/about/index.html`) to the address of a page the crawl found at its plain form (`/about/`). Google's URL handling is case sensitive, so each form is a separate URL for the same page, and Google asks for links within a site to point at the canonical URL rather than a duplicate. A form that redirects is link-to-redirect's, and one that's broken is broken-internal-link's.",
    "Link to the plain address (`/about/`), and 301-redirect the other forms to it.",
  ],
  "trailing-slash-mixed": [
    "URL-02",
    "high",
    n => `${n} page(s) break the site's trailing-slash style`,
    "`/page` and `/page/` are different URLs to search engines. Mixing them splits ranking signals.",
    "Pick one style (record it in the SEO profile), configure the framework to redirect the other, and use it in every link, canonical, sitemap entry and schema URL.",
  ],
  "slash-variant-no-redirect": [
    "URL-02",
    "high",
    n => `${n} page(s) answer 200 on both the slash and no-slash URL`,
    "Both versions return the page, so every page exists twice.",
    "Redirect the non-preferred variant with a 301/308 (in Next.js: `trailingSlash`).",
  ],
  "slash-redirect-temporary": [
    "URL-02",
    "medium",
    n => `${n} page(s) redirect the other trailing-slash form temporarily (302, 303 or 307)`,
    "A temporary redirect tells search engines the other form may come back, so they can keep both URLs and split the page's signals between them.",
    "Make the trailing-slash redirect permanent (301 or 308) in the framework or server config. Hand-written redirects are the usual cause: `res.redirect()` in Express and `redirect_to` in Rails send a 302 unless told otherwise.",
  ],
  "canonical-missing": [
    "URL-04",
    "high",
    n => `${n} indexable page(s) have no canonical tag`,
    "Without a canonical, Google picks one itself among parameter, slash and tracking variants. A canonical in the `<body>`, or after an element that ended the head early, doesn't count: Google accepts it only in the `<head>`.",
    "Add a self-referencing absolute canonical to every indexable page through the shared metadata helper.",
  ],
  "canonical-multiple": [
    "URL-04",
    "high",
    n => `${n} page(s) declare more than one canonical`,
    'Conflicting canonicals are ignored. A `Link` header with rel="canonical" counts too: Google says giving one URL there and another in the page\'s link element is the error to avoid.',
    "Emit exactly one canonical per page from one place: the HTML link element or the `Link` header, not both.",
  ],
  "canonical-not-self": [
    "URL-04",
    "medium",
    n => `${n} indexable page(s) canonicalize to a different URL`,
    "That tells Google to rank another URL instead. Right for variants, wrong for pages meant to rank.",
    "Check each against the profile. Pages meant to rank need a canonical to themselves, with the same trailing-slash style.",
  ],
  // https://developers.google.com/search/docs/specialty/ecommerce/pagination-and-incremental-page-loading
  "pagination-canonical-first": [
    "URL-08",
    "medium",
    n => `${n} later page(s) of a paginated list name page 1 as their canonical`,
    "Google treats each page of a paginated list as a page of its own. It says not to use the first page as the canonical for the others, and to give each page its own canonical URL. With page 1 as their canonical, pages 2 and on look like copies of it, so Google may leave them out of search.",
    "Give each page its own canonical (`?page=2` names `?page=2`), built from the page's own URL, and keep real `<a href>` links from each page to the next.",
  ],
  "pagination-noindex": [
    "URL-08",
    "low",
    n => `${n} later page(s) of a paginated list are noindex`,
    "Google treats each page of a paginated list as a page of its own, with its own canonical, so pages 2 and on are meant to be indexable (inferred: Google's pagination guide doesn't mention noindex). A noindex is often added there to hide repeated titles, but Google says every page of a list can use the same title and description.",
    "Drop the noindex from pages 2 and on unless they're meant to stay out of search, and give each its own canonical. Repeated titles and descriptions are fine on them.",
  ],
  "pagination-no-link": [
    "URL-08",
    "medium",
    n => `${n} page(s) of a paginated list have no link to the next page`,
    "Google finds the pages of a list through `<a href>` links and asks for a link from each page to the next. Its crawlers don't click buttons, so a list paged only by a “Load more” button or by JavaScript leaves the later pages, and the items listed only there, unfound. The next page is the page's rel=next, or the next page the crawl found; with neither, a “Load more” control counts (the wording list is our own).",
    "Link each page to the next with a real `<a href>` (`?page=2`), even when a “Load more” button or infinite scroll loads it for visitors.",
  ],
  "noindex-canonical": [
    "CRAWL-02",
    "medium",
    n => `${n} noindex page(s) also name a different page as canonical`,
    "The noindex says “leave this page out of search” while the canonical says “this is a copy of that page, rank that one instead”. Google has called the pair contradictory: it may ignore the canonical, or carry the noindex over to the page it points at.",
    "Pick one per page. A duplicate of another page keeps the canonical and drops the noindex; a page that should stay out of search keeps the noindex and points its canonical at itself, or has none.",
  ],
  "canonical-query": [
    "URL-04",
    "high",
    n => `${n} canonical(s) contain a query string`,
    "Canonicals built from the request URL leak `?utm_` and other parameters, creating duplicates.",
    "Build canonicals from the clean path, never from the incoming request URL.",
  ],
  "canonical-origin": [
    "URL-04",
    "high",
    n => `${n} canonical(s) point at the wrong host`,
    "Canonicals on staging, localhost or the wrong www/https variant send signals to the wrong site.",
    "Set the base URL (e.g. `metadataBase`) from one production origin setting.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "canonical-fragment": [
    "URL-04",
    "low",
    n => `${n} canonical(s) contain a #fragment`,
    "Google says not to give a URL fragment (the part after `#`) as the canonical, since it generally doesn't support fragments. It reads the address without it, so the fragment does nothing at best, and a single-page app that tells pages apart by fragment names one URL for all of them.",
    "Build the canonical from the page's path, with no `#` part.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "canonical-bad-target": [
    "URL-04",
    "high",
    n => `${n} canonical(s) point at a page Google can't use as the canonical`,
    "The canonical names the page Google should show in place of this one, but that page redirects, gives an error, is set to noindex or is blocked by the robots.txt group Googlebot obeys. A canonical pointing at a redirect or error is ignored. Google says a noindex “will completely block the page from Search”, and not to use robots.txt for canonicals: it can't crawl a blocked page to see that it's the same as this one.",
    "Point canonicals at the final, working URL that's meant to rank: one that answers 200, isn't noindex and that robots.txt lets Googlebot crawl.",
  ],
  // Google asks for a self-referencing canonical on the canonical page itself.
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "canonical-chain": [
    "URL-04",
    "low",
    n => `${n} canonical(s) point at a page whose own canonical names another URL`,
    "The canonical names a page that in turn names a third URL as its canonical, so the page named isn't the canonical by its own account. Google asks for the canonical page itself to carry a canonical to itself; with a chain it gets two answers and has to pick one.",
    "Point the canonical straight at the final URL: the page whose canonical names itself.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "link-to-noncanonical": [
    "URL-04",
    "low",
    n => `${n} internal link target(s) name another page as their canonical`,
    "These links go to pages whose canonical says another page is the one to show in search. Google asks sites to link to the canonical URL rather than a duplicate, so that links and canonicals agree on which URL to show. Links to filter, sort and later list pages are left out, since those are meant to canonicalize elsewhere.",
    "Update the links to the canonical URL. If the linked page is meant to rank itself, fix its canonical instead.",
  ],
  "breadcrumb-dead-level": [
    "URL-05",
    "high",
    n => `${n} breadcrumb level URL(s) don't return 200`,
    "Every breadcrumb level except the last is a link on every page below it. A missing hub page is a broken link sitewide.",
    "Create a real hub page for each level, or fix the breadcrumb URL.",
  ],
  // https://developers.google.com/search/docs/appearance/structured-data/sd-policies
  "breadcrumb-not-shown": [
    "URL-05",
    "low",
    n => `${n} page(s) name breadcrumb levels in their schema that the page doesn't show`,
    "The BreadcrumbList on these pages names levels that appear nowhere in the page's text, so the visible trail and the markup say different things, or there's no visible trail at all. Google's structured data guidelines say not to mark up content that isn't visible to readers of the page. The home level is skipped, as it's often an icon.",
    "Render the visible breadcrumb and the BreadcrumbList from one array, so every name in the markup is a link or label in the trail. If the page has no visible trail, add one, or remove the markup.",
  ],
  "client-rendered": [
    "REND-01",
    "blocker",
    n => `${n} page(s) have almost no content in the server HTML`,
    "The HTML the server sends is nearly empty, so crawlers that don't run JavaScript (most AI crawlers, and Google's first pass) see a blank page.",
    "Server-render or pre-render page content. Only interactive widgets should depend on client JavaScript.",
  ],
  "title-missing-sitewide": [
    "META-01",
    "blocker",
    n => `${n} indexable pages have no title, or all share one default title`,
    "The title is the headline in search results. With none, or one default title such as “Create Next App” on almost every page, search engines write their own and every page looks the same.",
    "Give every page a unique title through the shared metadata helper.",
  ],
  "h1-missing-sitewide": [
    "CONTENT-01",
    "blocker",
    n => `${n} indexable pages have no H1`,
    "Almost no page states its topic in a main heading, so search engines have to guess what each page is about.",
    "Give every page template one H1 that names the page's topic.",
  ],
  "canonical-missing-sitewide": [
    "URL-04",
    "blocker",
    n => `${n} indexable pages have no canonical tag`,
    "With no canonicals anywhere, search engines choose among the slash, parameter and tracking variants of every page themselves.",
    "Add a self-referencing absolute canonical to every indexable page through the shared metadata helper.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "canonical-one-url-sitewide": [
    "URL-04",
    "blocker",
    n => `${n} pages name one other URL as their canonical`,
    "A canonical tells Google which URL to show in search in place of the page. Almost every page here names the same other URL, often the home page, so Google may treat them all as copies of it and leave them out of search. It's usually a template or metadata setting that writes one fixed address instead of each page's own. It's flagged when 3 or more pages, and at least 80% of the others, name the same URL: that cut-off is our own.",
    "Build each page's canonical from its own path plus one base-URL setting, so every page meant to rank names itself. Google asks for a self-referencing canonical on the canonical page itself.",
  ],
  "title-multiple": [
    "META-01",
    "high",
    n => `${n} page(s) have more than one <title>`,
    "Two titles usually mean a hard-coded layout title plus a page title, or two SEO plugins. Search engines may pick the wrong one.",
    "Emit the title from one place only.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/links-crawlable
  "script-only-link": [
    "LINK-02",
    "medium",
    n => `${n} page(s) on the site are reached only through a script, not a link`,
    "Something on these pages opens another page of the site with a script (an onclick, routerLink, data-href or javascript: link), and no page links to it with a real <a href>. Google follows only <a> elements with an href, so it can find that page only through the sitemap, and the page gets no link signals.",
    'Make each one a real link: `<a href="/the/page/">` (a framework\'s link component renders one). Keep the script for extras such as tracking.',
  ],
  "href-hash": [
    "REND-04",
    "low",
    n => `${n} page(s) navigate with scripts instead of links (onclick, routerLink, data-href or javascript:)`,
    "Crawlers only follow real URLs in <a href>. Navigation done by a click handler hides the page it opens from search engines. Toggles and jump targets aren't counted.",
    "Use real `<a href>` links for navigation and `<button>` for actions.",
  ],
  "placeholder-text": [
    "CONTENT-09",
    "high",
    n => `${n} page(s) show placeholder, test or broken-encoding text`,
    "Lorem ipsum, TODO or FIXME notes, template code that never ran ({{ name }}, {% if %}, <%= title %>, ${price}), a script's [object Object], undefined, null or NaN where a value should be, a theme's stock name (“Your Company Name”), and mangled characters (“donâ€™t” for “don’t”, “cafÃ©” for “café”, or a visible &nbsp;) on a live page look unfinished to visitors and quality reviewers. The title, the description and the H1 are read too: Google lists a title with a part missing as a common problem, and then takes the title link from other text on the page. The patterns are our own, and code samples in <pre> and <code> aren't read.",
    "Replace the text with real content. For template code or undefined, fix the template or the data it reads, so the value is filled in when the page is built. Mangled characters come from text saved in one encoding and read as another, or encoded twice: save and serve everything as UTF-8, and escape text once, when the page is built. Add these strings to a build check that fails.",
  ],
  // RFC 2606 reserves the example domains; NANPA keeps 555-0100 to 555-0199 for fiction, Ofcom 07700 900000 to
  // 07700 900999 for drama. The rest is a local list.
  // https://www.rfc-editor.org/rfc/rfc2606
  // https://nanpa.com/numbering/555-line-numbers
  // https://www.ofcom.org.uk/phones-and-broadband/phone-numbers/numbers-for-drama
  "placeholder-contact": [
    "CONTENT-09",
    "medium",
    n => `${n} page(s) show made-up contact details`,
    "These pages give an email address or link at example.com, example.net, example.org or a .example name, which RFC 2606 keeps for examples only, a US phone number from 555-0100 to 555-0199, which the numbering plan keeps for films and adverts, a UK mobile number from 07700 900000 to 07700 900999, which Ofcom keeps for TV and radio drama, “123 Main St”, or a theme's sample social links: a link to a network's home page, or to a profile such as facebook.com/yourpage, or a handle such as @yourhandle (the stock address and the social patterns are our own). None of them reaches the business: a visitor who writes or calls gets nowhere, and the page looks unfinished. Code samples and text inside forms aren't read, and a site that is itself on an example domain isn't flagged for its own address. It's fine on a page that explains how to fill something in, where the details are clearly an example.",
    "Put the real email address, phone number and address in, from the one business-details setting the rest of the site uses (LOCAL-05), and add these patterns to a build check that fails. Point each social link at the business's own profile, set in the theme's social settings, or remove the ones it doesn't have.",
  ],
  "placeholder-image": [
    "CONTENT-09",
    "medium",
    n => `${n} page(s) show images from a placeholder image service`,
    "These images come from a service that makes stand-in pictures for designs, such as placehold.co, via.placeholder.com, dummyimage.com or picsum.photos (the list is our own). Visitors see grey boxes or random photos instead of your own, the page depends on another site staying up, and the images can't show for your business in image search.",
    "Replace each with your own photo or illustration, saved on your site with its real width and height and alt text.",
  ],
  "unrendered-markup": [
    "CONTENT-09",
    "medium",
    n => `${n} page(s) show Markdown, HTML tags or shortcodes as plain text`,
    'Formatting code reached the page as text: Markdown such as **bold**, [link text](address), a ## heading or a ``` code fence, HTML tags such as <p>…</p> or <a href="…">, or a WordPress-style shortcode such as [contact-form-7 id="12"] or [vc_row]. WordPress shows a shortcode whose plugin is gone as plain text, Markdown shows as typed when the page skips the step that turns it into HTML, and HTML shows as tags when the content is escaped before it\'s shown. Visitors see the symbols, and the heading, form, gallery or link that should be there is missing. A tag named in a sentence ("one <h1> per page") doesn\'t count. The patterns are our own, and code samples in <pre> and <code> aren\'t read.',
    "Turn the Markdown into HTML when the page is built, or put back the plugin or theme that handled the shortcode. If the shortcode belonged to a plugin you removed on purpose, take it out of the content (a search and replace over the posts finds every copy). For HTML shown as tags, output the content field as HTML instead of escaping it, once it comes from a trusted editor or has been cleaned.",
  ],
  // Title-link asks titles to avoid boilerplate.
  // https://developers.google.com/search/docs/appearance/title-link
  "wordpress-starter-content": [
    "CONTENT-09",
    "medium",
    n => `${n} page(s) still show WordPress's sample content`,
    "WordPress fills a new site with a sample post (“Hello world!”, “This is your first post. Edit or delete it”), a “Sample Page”, and on older installs the tagline “Just another WordPress site”, which many themes add to every title and description. Left live, they look unfinished to visitors and put the same boilerplate in each search result, which Google's title-link guide asks you to avoid. The patterns are our own, read in the title, description, H1 and text.",
    "Delete the sample post and page (Posts and Pages in the dashboard), and redirect their addresses if anything links to them. Change or clear the tagline under Settings › General, or turn off the theme's option that adds it to titles.",
  ],
  "doc-basics": [
    "REND-09",
    "medium",
    n => `${n} page(s) lack a doctype, a charset or a mobile viewport`,
    "Without a doctype browsers fall back to quirks mode; without a viewport the page renders as a zoomed-out desktop page on phones, and Google indexes the mobile version.",
    'Start every page with `<!doctype html>`, `<meta charset="utf-8">` and `<meta name="viewport" content="width=device-width, initial-scale=1">` in the shared layout.',
  ],
  "charset-mismatch": [
    "REND-09",
    "medium",
    n => `${n} page(s) name one character set in the server header and another in the HTML`,
    "Browsers and search engines follow the server's Content-Type header over the page's own meta tag. If the page was saved in the encoding its meta tag names, accented letters, curly quotes and symbols turn into garbage on screen and in search snippets.",
    'Save and serve pages as UTF-8, and make the header (`Content-Type: text/html; charset=utf-8`) and `<meta charset="utf-8">` agree. The header usually comes from the server or CDN settings.',
  ],
  // Severity by the header: when it names a charset, it wins over the meta tag.
  // https://html.spec.whatwg.org/multipage/semantics.html#charset
  "charset-late": [
    "REND-09",
    "medium",
    n => `${n} page(s) declare their character set after the first 1,024 bytes, and not in the header`,
    "Browsers look for the `<meta charset>` tag in the first 1,024 bytes before they start reading, and the HTML standard asks for it there. These pages put it later and the server's Content-Type header names no charset, so browsers start with a guessed encoding and may have to read the page again once they find the tag. When the guess sticks, accented letters, curly quotes and symbols turn into garbage on screen and in search snippets.",
    'Put `<meta charset="utf-8">` first in `<head>`, before the title, scripts, styles and analytics snippets, and have the server send `Content-Type: text/html; charset=utf-8` as well.',
  ],
  "charset-late-has-header": [
    "REND-09",
    "low",
    n => `${n} page(s) declare their character set after the first 1,024 bytes`,
    "The HTML standard asks for the `<meta charset>` tag within the first 1,024 bytes, where browsers look for it. Here the server's Content-Type header names the charset, and browsers follow it, so these pages read correctly today. A copy served without that header (another host, a cache, a saved page) would have its encoding guessed.",
    'Move `<meta charset="utf-8">` to the start of `<head>`, before the title, scripts, styles and analytics snippets.',
  ],
  "obsolete-tags": [
    "REND-10",
    "low",
    n => `${n} page(s) use obsolete HTML tags`,
    "Tags such as `<frameset>`, `<frame>`, `<marquee>`, `<blink>`, `<font>` and `<center>` were dropped from HTML years ago. Frames split a page into separate documents that search engines index on their own, and the others are old styling that makes a page look and behave dated.",
    "Replace frames with ordinary pages (an `<iframe>` is fine for embeds), and move what `<font>`, `<center>`, `<marquee>` and `<blink>` do into CSS.",
  ],
  "meta-refresh": [
    "CRAWL-08",
    "medium",
    n => `${n} page(s) redirect with a meta refresh`,
    "A meta refresh is a redirect made by the page after it loads. Google treats an instant one (a delay of 0) as a permanent redirect, and a delayed one as a temporary redirect: a weaker sign that the new page should replace the old one in search. Google prefers a redirect from the server, and suggests a meta refresh only where the host can't send one. Visitors may see the page flash first.",
    'Replace it with a server-side 301 or 308 redirect to the final URL. If the host can\'t redirect, make the meta refresh instant: `content="0; url=…"`.',
  ],
  "og-url-mismatch": [
    "META-04",
    "low",
    n => `${n} page(s) have an og:url that differs from the canonical`,
    "Shares then point at a different URL from the one search engines rank, splitting share counts and signals.",
    "Build og:url from the same value as the canonical in the metadata helper.",
  ],
  // https://ogp.me
  "og-not-absolute": [
    "META-04",
    "low",
    n => `${n} page(s) give og:image or og:url without the site's address`,
    "The Open Graph protocol defines its URLs as full addresses starting with http:// or https://. A relative one (`/images/share.png`, or `//cdn.example.com/share.png` with no scheme) leaves each platform to guess the rest, so a shared link can show no picture or point at the wrong page.",
    "Write og:image and og:url as full https:// URLs on the public site, built from one setting such as Next.js `metadataBase`.",
  ],
  "robots-conflict": [
    "META-06",
    "high",
    n => `${n} page(s) get contradicting robots rules from the meta tag and the X-Robots-Tag header`,
    "When the two disagree, search engines follow the stricter one, so a page that says “index” in its HTML can still be dropped by a header nobody looks at.",
    "Set robots in one place. Remove the header rule (often a CDN or server config) or make the meta tag match it.",
  ],
  "page-nofollow": [
    "META-06",
    "medium",
    n => `${n} indexable page(s) tell search engines not to follow any of their links (nofollow)`,
    "A page-wide `nofollow` (or `none`) in the robots meta tag or the X-Robots-Tag header stops Google following every link on the page, so the pages it links to are found later and get nothing from it. It's usually a leftover staging setting or a plugin default.",
    'Use `index, follow` (or no robots rule) on pages meant to rank. Put `rel="nofollow"` on the single links that need it instead.',
  ],
  "no-large-preview": [
    "MEDIA-03",
    "low",
    n => `${n} indexable page(s) don't allow large image previews`,
    "Without `max-image-preview:large`, Google shows small thumbnails at most, and pages are less likely to appear with large images in Discover.",
    "Add `max-image-preview:large` to the robots meta of indexable pages through the metadata helper.",
  ],
  // https://developers.google.com/search/docs/appearance/google-images
  "picture-no-img": [
    "MEDIA-01",
    "low",
    n => `${n} page(s) have a <picture> with no <img> fallback that has a src`,
    'A `<picture>` only groups versions of one image: the `<img>` inside it is what browsers show, and Google asks for "an img element as a fallback with a src attribute". Without one, Google Images may not index the picture, and with no `<img>` at all, browsers show nothing. An `<img>` whose real file waits in `data-src` for a script has no src until that script runs.',
    'Put an `<img src="…" alt="…" width="…" height="…">` last inside each `<picture>`, pointing at a JPEG, PNG or WebP version, after the `<source>` elements. Lazy-load it with `loading="lazy"` rather than a script.',
  ],
  // https://developers.google.com/search/docs/appearance/video
  "video-not-described": [
    "MEDIA-05",
    "low",
    n => `${n} video page(s) give Google no details about their video`,
    "These look like watch pages, pages whose main purpose is one video: one video in the main content, with little other text or a videos or watch folder in the address (our own reading). Google can find the video in the page, but recommends describing it, and supports three ways: VideoObject structured data, a video sitemap and Open Graph's `og:video`. These pages use none, so Google has to guess the title, thumbnail and upload date, and the video is less likely to show in video results. None of the three is required.",
    "Add VideoObject JSON-LD with `name`, `thumbnailUrl` and `uploadDate` (plus `contentUrl` or `embedUrl`, `description` and `duration`), built from the same data as the player. A video sitemap entry or `og:video` tags work too.",
  ],
  "heavy-image": [
    "PERF-08",
    "low",
    n => `${n} image(s) weigh over 200 KB`,
    "Heavy images slow down the largest paint on mobile connections and cost visitors data.",
    "Resize images to their displayed size and compress them, or serve them through the framework's image optimiser.",
  ],
  "legacy-image-format": [
    "PERF-08",
    "low",
    n => `${n} image(s) over 100 KB are served as JPEG or PNG`,
    "WebP and AVIF are usually 25–50% smaller at the same quality, and every current browser supports them.",
    "Serve WebP or AVIF (most image CDNs and framework image components do this from the Accept header).",
  ],
  // Browsers block http:// scripts, styles and frames, and upgrade http:// media (mixed-content-media).
  "mixed-content-media": [
    "TRUST-01",
    "low",
    n => `${n} HTTPS page(s) load images or media over plain http://`,
    "Browsers upgrade http:// images, video and audio to https:// on an https page, so they still show when the other server has https; when it hasn't, they don't load.",
    "Load every file over https:// (or a relative URL): fix the theme, template or CMS setting that writes http://.",
  ],
  "mixed-content": [
    "TRUST-01",
    "medium",
    n => `${n} HTTPS page(s) load files over plain http://`,
    "Browsers block http:// scripts, stylesheets, preloads, frames and embeds on an https page, so styles or features break, and they upgrade or block http:// images, video and audio, which then fail if the other server has no https. Chrome also stops showing the page as fully secure.",
    "Load every file over https:// (or a relative URL): fix the theme, template or CMS setting that writes http://. While that's done, `Content-Security-Policy: upgrade-insecure-requests` makes browsers ask for https:// themselves.",
  ],
  "title-missing": [
    "META-01",
    "high",
    n => `${n} page(s) have no title`,
    "The title is the main headline in search results.",
    "Give every page a unique title through the shared metadata helper.",
  ],
  "title-long": [
    "META-01",
    "low",
    n => `${n} title(s) are longer than 60 characters`,
    "Google sets no length limit on titles, but it cuts the title link in results to fit the screen, so the end of a long title (often the brand or the key phrase) may not show. 60 characters is our own rough line.",
    "Put the main keyword first and the brand last, so a cut title still makes sense. Shorten it to about 60 characters if the end matters.",
  ],
  "title-cut": [
    "META-01",
    "low",
    n => `${n} title(s) are cut off mid-word`,
    "The title ends in “…” straight after part of a word that the page's own text finishes, so the site cut it at a fixed length before Google ever saw it. Results show it cut, and Google may write its own title instead. Only titles whose cut the page proves are counted (our own check).",
    "Stop the theme or CMS from cutting titles. Write each title short enough to stand whole, main keyword first, and let Google shorten it to fit the screen if it needs to.",
  ],
  "title-short": [
    "META-01",
    "low",
    n => `${n} title(s) are shorter than 20 characters`,
    "Very short titles waste the most visible spot in results.",
    "Describe the page: what it is and who it's for, in under 60 characters.",
  ],
  "title-dup": [
    "META-01",
    "high",
    n => `${n} title(s) are shared by more than one page`,
    "Duplicate titles make pages compete with each other and look templated.",
    "Make each title unique, usually by including the page's specific subject.",
  ],
  "title-brand-twice": [
    "META-03",
    "low",
    n => `${n} title(s) repeat the brand`,
    "A title template plus a title that already has the brand doubles it.",
    "Use an absolute title when the brand is already present, or drop it from the page title.",
  ],
  "title-mismatch": [
    "META-09",
    "low",
    n => `${n} page(s) have a title that doesn't match their content`,
    "None of the main words in the title appear anywhere on the page. Google often rewrites such titles in results, and visitors who click expecting one thing find another. It's usually a copied template or a title left over from an older page.",
    "Rewrite the title to name what the page actually covers, using the words of its heading and text.",
  ],
  "desc-missing": [
    "META-02",
    "medium",
    n => `${n} page(s) have no meta description`,
    "Google then writes its own snippet, often from navigation text.",
    "Write a unique 120–160 character description per page: what you get and why.",
  ],
  // https://developers.google.com/search/docs/appearance/snippet#meta-descriptions
  "desc-length": [
    "META-02",
    "low",
    n => `${n} description(s) are outside 120–160 characters`,
    "Google sets no length limit on descriptions, but it cuts the snippet in results to fit the screen, so the end of a long one may not show, and a short one says little about the page. 120–160 characters is our own rough range.",
    "Aim for about 120–160 characters, with what the visitor gets first, so a cut description still makes sense.",
  ],
  "desc-cut": [
    "META-02",
    "low",
    n => `${n} description(s) are cut off mid-word`,
    "The description ends in “…” straight after part of a word that the page's own text finishes: the site cut an excerpt at a fixed length. Searchers see a broken word in the snippet, or Google replaces it with text of its own. Only descriptions whose cut the page proves are counted (our own check).",
    "Write the description as its own sentence or two, instead of an excerpt cut from the page, or cut the excerpt at the end of a sentence.",
  ],
  "desc-dup": [
    "META-02",
    "medium",
    n => `${n} description(s) are shared by more than one page`,
    "Duplicate descriptions signal templated pages.",
    "Write a specific description for each page.",
  ],
  "og-missing": [
    "META-04",
    "low",
    n => `${n} page(s) lack og:title or og:image`,
    "Without og:title and og:image, shared links on Slack, LinkedIn and X show a bare URL instead of a card. Where og:description is listed too, the page has no description at all, so each platform guesses its text from the page or shows none.",
    "Emit Open Graph and Twitter tags from the metadata helper, with a default image and per-page images for key pages, and og:description from the page's meta description.",
  ],
  "og-image-broken": [
    "META-04",
    "medium",
    n => `${n} share image(s) don't load`,
    "The og:image URL doesn't return an image, so shared links show no picture and Google can't use it as the page's thumbnail.",
    "Point og:image at an absolute URL on the public site that returns the image with status 200. A moved file or the wrong host in the metadata helper is the usual cause.",
  ],
  // X's cards take JPG, PNG, WEBP and GIF only; Facebook's sharing images page names no formats.
  // https://developer.x.com/cards/markup
  // https://developers.facebook.com/docs/sharing/webmasters/images/
  "og-image-format": [
    "META-04",
    "low",
    n => `${n} share image(s) are SVG or AVIF, which X doesn't show`,
    "X's card guide supports JPG, PNG, WEBP and GIF share images and says SVG isn't supported, so on X a link to these pages gets a card with no picture. Facebook and LinkedIn don't say which formats they take, so a JPG or PNG is the safe choice everywhere.",
    "Point og:image (and twitter:image, if set) at a JPG or PNG of at least 1200 × 630 px. Keep SVG or AVIF for images on the page itself.",
  ],
  "og-image-no-size": [
    "META-04",
    "low",
    n => `${n} page(s) don't declare their share image's size`,
    "Without og:image:width and og:image:height, Facebook and LinkedIn have to download the image before they can lay out the card, so the first share of a page often shows no image.",
    "Emit `og:image:width` and `og:image:height` next to og:image in the metadata helper.",
  ],
  // Inferred: Meta says content its crawler can't reach can't be displayed, not what a robots.txt block does.
  // https://developers.facebook.com/docs/sharing/webmasters/web-crawlers
  "share-crawler-blocked": [
    "META-04",
    "low",
    () => "robots.txt blocks a crawler that builds link previews (Meta's apps, X or LinkedIn)",
    "When someone shares a link, facebookexternalhit (Meta's apps, such as Facebook), Twitterbot (X) or LinkedIn's crawler (LinkedInBot) fetches the page to show its title, description and picture. Meta's crawler page says the content must be reachable by this crawler, or Facebook will be unable to display it; X's card guide says Twitterbot follows robots.txt and names it for an exception there; LinkedIn's help says a site may be blocking it from pulling the image. So with one blocked, links to the site may be shared there without a preview (inferred: none of them spells out what a robots.txt block does). Meta also says it may skip robots.txt for security checks.",
    "Unless keeping that app from showing previews is deliberate, remove the `Disallow` lines from the crawler's `User-agent` group, or the whole group. Meta says robots.txt changes can take up to 24 hours to apply.",
  ],
  "twitter-card-missing": [
    "META-04",
    "low",
    n => `${n} page(s) have a share image but no twitter:card`,
    "X shows a large image card only when the page asks for one with twitter:card. Without it, X shows at most a small card with a thumbnail, and only when og:type, og:title and og:description are all set.",
    'Add `<meta name="twitter:card" content="summary_large_image">` next to og:image in the metadata helper. X takes the title, description and image from the Open Graph tags.',
  ],
  "twitter-card-invalid": [
    "META-04",
    "low",
    n => `${n} page(s) have a twitter:card value X doesn't know`,
    "X has four card types: summary, summary_large_image, app and player. Any other value, old ones such as gallery, photo and product included, names a card X can't show.",
    "Set twitter:card to `summary_large_image` for pages with a share image, or `summary` for a small square one.",
  ],
  "og-image-small": [
    "MEDIA-03",
    "low",
    n => `${n} share image(s) are narrower than 1200 px`,
    "Google Discover and the large link cards on X, LinkedIn and Facebook need images at least 1200 px wide. Smaller ones show as a small thumbnail or not at all.",
    "Use share images of at least 1200 × 630 px (1.91:1), as a sitewide default and for each key page.",
  ],
  "lang-missing": [
    "META-05",
    "low",
    n => `${n} page(s) don't declare a language`,
    "`<html lang>` helps search engines and screen readers.",
    "Set `lang` on the `<html>` element in the root layout.",
  ],
  // https://developers.google.com/search/docs/appearance/favicon-in-search
  "favicon-blocked": [
    "META-10",
    "medium",
    () => "robots.txt keeps Googlebot-Image away from the favicon",
    "Google shows a site's favicon next to its results only if Googlebot-Image can crawl the file, and its guide says a robots.txt rule must not block it. Googlebot-Image obeys its own `User-agent` group, else `User-agent: *`.",
    "Allow the favicon's path for Googlebot-Image, for example `Allow: /favicon.ico` in the group it obeys, or remove the `Disallow` that covers it.",
  ],
  // https://developers.google.com/search/docs/appearance/site-names
  "site-name-differs": [
    "SCHEMA-02",
    "low",
    () => "The home page gives the site two different names",
    "Google picks the name it shows above results from the home page's WebSite markup, og:site_name, title and headings, and asks for one name used consistently across them. Here the WebSite markup and og:site_name disagree, so Google may show either.",
    "Use one name in both: change og:site_name to the WebSite `name`, or add the other form to the WebSite markup as `alternateName`.",
  ],
  "favicon-missing": [
    "META-10",
    "medium",
    () => "The site has no favicon that loads",
    "Google shows the site's favicon next to its name in search results. Without one that loads, results show a generic globe icon, which looks unfinished next to other sites' logos.",
    'Add `<link rel="icon" href="/favicon.png">` to the home page\'s `<head>`, pointing at a square PNG or ICO of at least 48 × 48 px that returns 200. Keep its URL stable and don\'t block it in robots.txt.',
  ],
  "favicon-unsuitable": [
    "META-10",
    "low",
    () => "The favicon is small, not square, or in a format Google Search doesn't list",
    "Google needs a square favicon and recommends one larger than 48 × 48 px. It lists BMP, GIF, ICO, PNG, JPEG, PPM and TIFF as the formats it supports, so an SVG or WebP icon on its own may not show, and a 16 or 32 px icon looks blurred beside results.",
    'Add a square PNG of at least 48 × 48 px (192 × 192 works everywhere), for example `<link rel="icon" href="/icon-192.png" sizes="192x192">`, next to any SVG icon.',
  ],
  "heading-skip": [
    "CONTENT-02",
    "low",
    n => `${n} page(s) skip heading levels`,
    "Screen readers use heading levels to move around a page, so a skipped level can confuse the people who use them. Google Search doesn't mind headings out of order.",
    "Nest headings in order (H1 → H2 → H3). Style with CSS, not heading levels.",
  ],
  "near-duplicate": [
    "CONTENT-04",
    "high",
    n => `${n} pair(s) of indexable pages share most of their main content`,
    "Pages that differ only by a swapped name (a city, product or tool) look like doorway or scaled content. Google can filter them out or hold down the whole site.",
    "Give each page its own substance: specific details, local proof, its own intro and FAQs. Merge or noindex pages that can't be made unique.",
  ],
  "faq-reused": [
    "CONTENT-04",
    "medium",
    n => `${n} FAQ question(s) are reused on more than one page`,
    "Identical FAQs across pages add nothing unique and signal templated content.",
    "Give each page questions specific to it, and keep shared questions on one FAQ page.",
  ],
  "banned-claim": [
    "CONTENT-10",
    "high",
    n => `${n} page(s) contain banned text`,
    "Banned claims (years, licences, guarantees, prices the owner has ruled out) are a legal and trust risk. Matches are leads: read the context, because an honest denial (“No, we don't work 24/7”) is fine.",
    "Remove or reword the claim at its source, and keep the banned list in a build check.",
  ],
  "unconfirmed-claim": [
    "CONTENT-10",
    "needs-decision",
    n => `${n} page(s) contain claims the owner hasn't confirmed`,
    "Unconfirmed claims become false advertising if they turn out wrong.",
    "Ask the owner to confirm each claim. Until then, hold the text or the pages.",
  ],
  "redirect-broken": [
    "URL-07",
    "high",
    n => `${n} old URL(s) end in an error instead of a live page`,
    "Old URLs carry backlinks, bookmarks and printed links. If they end in a 404 or a loop, that traffic and authority is lost.",
    "Point each old URL at its closest live page with one 301/308, covering both trailing-slash forms. Where a crawled page's address or title shares most of the old URL's words, the evidence names it as suggested: our own guess, so check it before you redirect.",
  ],
  "old-url-temporary": [
    "URL-07",
    "medium",
    n => `${n} old URL(s) redirect temporarily (302, 303 or 307)`,
    "A temporary redirect tells search engines the old URL may come back, so they keep it in results and are slow to pass its links and ranking on to the new page.",
    "For a move that's for good, use a 301 or 308 (in Next.js `permanent: true`; in Express `res.redirect(301, …)`).",
  ],
  "old-url-to-home": [
    "URL-07",
    "medium",
    n => `${n} old URL(s) redirect to the home page`,
    "Google says not to redirect old URLs to one irrelevant page, such as the home page: it can confuse visitors and may be treated as a soft 404, so what the old page ranked for isn't passed on.",
    "Point each old URL at its closest new page with one 301 or 308. If no new page comes close, let the old URL answer 404 or 410.",
  ],
  "old-url-not-redirected": [
    "URL-07",
    "high",
    n => `${n} old URL(s) still answer with their own page instead of redirecting`,
    "Each of these old URLs has a new URL (its pair in the list, the target of its redirect rule, or after a domain move the same path on the new domain), but the old URL still shows a page. Search engines keep both, and the old page's links and rankings don't move to the new one.",
    "Add a 301 or 308 from each old URL to its new URL, in one hop, and keep it for at least a year. When that new URL isn't a page the crawl found, the evidence names a suggested one by the words in its address and title: our own guess, so check it first. On Netlify, a rule doesn't replace a file that exists at its path unless it's forced: `301!` in `_redirects`, or `force = true` in `netlify.toml`.",
  ],
  "redirect-wrong-target": [
    "URL-07",
    "medium",
    n => `${n} old URL(s) redirect somewhere other than their new URL`,
    "Each of these old URLs has a new URL (its pair in the list, the target of its redirect rule, or after a domain move the same path on the new domain), but the redirect lands on a different page, so visitors and search engines don't reach the page meant to replace the old one.",
    "Point each redirect at its new URL, in one hop. After a domain move, redirect every path to the same path on the new domain, unless the list maps it elsewhere. If the list is out of date, fix the list. In a rules file the first rule that matches wins, so a broader rule above it can send the path elsewhere.",
  ],
  "old-domain-named": [
    "URL-07",
    "medium",
    n => `${n} page(s) still point at the old domain`,
    "After a move, Google asks for the new site's internal links and hreflang to use the new URLs. These pages still name the old domain in a link, an hreflang tag, og:url or the structured data, so visitors and search engines go through a redirect every time, and shares and structured data keep naming the old address.",
    "Change each address to its URL on this site: the links in templates, menus and content, the hreflang tags, og:url and the URLs in the structured data. A search and replace of the old domain in the content and templates finds most of them.",
  ],
  "moved-page-lost": [
    "URL-07",
    "medium",
    n => `${n} new page(s) lost what their old page had`,
    "Each of these pages replaces an old URL that redirects to it. In an earlier crawl the old page had a title, an H1, structured data or no noindex, and the new page has lost it, so it may not rank for what the old page did.",
    "Carry the title, the H1 and the structured data across to the new page, and remove a noindex left from the build.",
  ],
  "thin-page": [
    "CONTENT-05",
    "low",
    n => `${n} indexable page(s) have fewer than 150 words`,
    "A short page is worth a look, not a problem in itself: Google says there's no word count target, minimum or maximum. 150 words is our own line for a second look. A contact page or a calculator can do its job in few words.",
    "If the page does its job, close this finding. If it doesn't, add useful, specific content, merge it into a stronger page, or noindex it until it grows.",
  ],
  // Words counted without the menus, footer and headings; 5 is our own line. Google counts a page with no main content
  // among soft 404s.
  // https://developers.google.com/search/docs/crawling-indexing/http-network-errors#soft-404-errors
  "no-own-text": [
    "CONTENT-05",
    "medium",
    n => `${n} indexable page(s) show only a heading and the site's menus`,
    "These pages have a heading, but no text of their own: count the menus, header and footer and they look like short pages, leave them out and nothing is left. Google can treat a page with no main content as a soft 404 and leave it out of search, and a visitor finds nothing there. Empty legal pages (terms, privacy) and pages whose content didn't load are the usual cause.",
    "Write the page's content, or check why the template rendered none: data that didn't load, or an entry left empty. If the page shouldn't exist yet, return a 404 or noindex it until it's written.",
  ],
  "img-alt": [
    "CONTENT-08",
    "low",
    n => `${n} page(s) have images without an alt attribute`,
    'Alt text describes images to screen readers and image search. Decorative images still need `alt=""`.',
    "Add descriptive alt text to meaningful images and empty alt to decorative ones.",
  ],
  "jsonld-invalid": [
    "SCHEMA-01",
    "high",
    n => `${n} page(s) have JSON-LD that doesn't parse`,
    "Invalid JSON-LD is ignored completely.",
    "Generate JSON-LD with JSON.stringify from data, escape `<`, and validate templates in the Rich Results Test.",
  ],
  "schema-not-jsonld": [
    "SCHEMA-01",
    "low",
    n => `${n} page(s) mark up structured data only in Microdata or RDFa`,
    "Google reads Microdata and RDFa too, so these pages aren't missing structured data. But Google recommends JSON-LD as the easiest to keep right, and this audit validates JSON-LD only, so the markup on these pages wasn't checked for errors or missing fields.",
    "Move the markup to one JSON-LD block built from the page's data (keep the Microdata until the JSON-LD is live), or check these templates in Google's Rich Results Test.",
  ],
  "article-author-type": [
    "SCHEMA-01",
    "low",
    n => `${n} page(s) give an article's author as plain text or a Thing, not a Person or Organization`,
    "Google's article guide wants each `author` as a Person (for people) or an Organization, and says not to use the Thing type. A name given as plain text, as a Thing, or as an item with no `@type` doesn't tell Google whether the author is a person or an organization, so it may not connect the article to its author.",
    'Give each author as `{"@type": "Person", "name": "Ann Lee", "url": "https://…/team/ann-lee/"}` (or `"@type": "Organization"` for a company), with a `url` or `sameAs` that identifies them, and one `author` entry per author.',
  ],
  "org-missing": [
    "SCHEMA-02",
    "medium",
    () => "The home page has no Organization (or business) schema",
    "Organization schema identifies who runs the site and anchors every other schema node.",
    "Add one Organization (or the right LocalBusiness subtype) node in the root layout with a stable `@id`.",
  ],
  "website-missing": [
    "SCHEMA-02",
    "low",
    () => "The home page has no WebSite schema",
    "WebSite schema names the site and links pages to the organization.",
    "Add a WebSite node with a stable `@id` and `publisher` pointing at the organization.",
  ],
  "site-name-incomplete": [
    "SCHEMA-02",
    "low",
    () => "The home page's WebSite schema doesn't give Google the site's name and home page",
    "Google shows a site name above each result. The WebSite structured data on the home page is how a site states the name it wants, and Google requires two properties there: `name`, and `url` set to the home page of the domain or subdomain, since Google doesn't support site names for a subdirectory. Without them Google picks a name from other signals, such as `og:site_name`, the title and the headings.",
    'Give the home page\'s WebSite node `"name"` (the site\'s name as it should show, such as "Acme") and `"url"` set to the canonical home page (`https://www.example.com/`). Add `alternateName` for a second name Google may use.',
  ],
  // https://developers.google.com/search/docs/appearance/structured-data/organization
  "sameas-dead": [
    "SCHEMA-02",
    "low",
    n => `${n} sameAs profile(s) in the schema look gone`,
    "The schema lists these profiles in `sameAs`, the pages on other sites (social, review or directory profiles) that Google reads as more about the organization or person, and each answered 404 or 410. We read that as a deleted or renamed profile (our own reading: a site may answer that way for other reasons), so the schema points at nothing. Checked only with --outbound-links.",
    "Open each URL. Update it to the profile's current address, or remove it from `sameAs`. Build `sameAs` from the same list of profiles the site links to, so they stay in step.",
  ],
  "jsonld-none": [
    "SCHEMA-03",
    "low",
    n => `${n} indexable page(s) have no structured data`,
    "Schema tells search and AI engines what each page is.",
    "Add the schema type the profile assigns to each page type.",
  ],
  "schema-template-gap": [
    "SCHEMA-03",
    "low",
    n => `${n} page(s) lack the structured data most pages of their kind carry`,
    "Most pages with the same URL pattern (such as /products/*/) carry one main schema type (Product, Article, Event, Recipe, JobPosting, Course, SoftwareApplication or LocalBusiness), and these pages don't. Pages of one pattern usually come from one template, so the template probably leaves the markup out in some cases, such as a missing field or another layout, and these pages lose their rich results. This is our own heuristic: a pattern of 5 or more pages, with the type on at least 80% of them.",
    "Open the template for this pattern and find why it leaves the markup out on these pages (often a field that's empty for them), then build the schema the same way for every page. If these pages really are a different kind of page, close this finding.",
  ],
  "byline-template-gap": [
    "CONTENT-07",
    "low",
    n => `${n} page(s) don't name an author where most pages of their kind do`,
    "Most pages with the same URL pattern (such as /blog/*/) name their author, in the Article schema or a byline on the page, and these pages don't. Pages of one pattern usually come from one template, so some articles are probably missing their author field. Readers and Google look for who wrote the advice. This is our own heuristic: a pattern of 5 or more pages, with an author on at least 80% of them.",
    "Give each of these articles its author, on the page and as `author` in its Article schema, from the same author field as the others. If they're meant to have no author (a press release, a notice), close this finding.",
  ],
  "nap-not-shown": [
    "LOCAL-05",
    "medium",
    n => `${n} page(s) give a phone number or street address in their business schema that visitors can't see`,
    "Google checks structured data against the visible page, and local rankings lean on the name, address and phone reading the same in the schema, on the site and on the Google Business Profile. A number or address that is only in the schema, or differs from the one shown, weakens that match.",
    "Show the same phone number and street address as the schema, on the page or in the site-wide footer, from one business-details setting that feeds both. With call tracking, keep the real number in the HTML and swap the tracking number in on the client.",
  ],
  // Google's local guide asks for a primary phone number and the business's location, one LocalBusiness per location.
  // https://developers.google.com/search/docs/appearance/structured-data/local-business
  "nap-differs": [
    "LOCAL-05",
    "medium",
    n => `${n} page(s) give a different phone number or street address from the rest of the site`,
    "Most pages give one phone number and street address in their business schema, but these pages give another: a different telephone in the schema, phone links (tel:) that call a number the schema doesn't give, or the same street written another way. Local rankings lean on the business's name, address and phone reading the same on the site, in the schema and on its Google Business Profile, and Google's local business guide asks for one primary number customers can call. A number left over on one page sends callers to the wrong place, and two versions of one address weaken the match. Numbers are compared by their digits, with or without the country code, and addresses with common abbreviations read as the full word. Sites with several locations are left out: two addresses in the schema, two businesses with different numbers on one page, or three or more numbers.",
    "Give every page the same phone number and street address, from one business-details setting that feeds the schema, the footer and the contact page. If the other number is a second line on purpose (sales, out of hours), keep the main number in the schema and show the other one as well, not instead.",
  ],
  "faq-not-visible": [
    "SCHEMA-04",
    "high",
    n => `${n} page(s) mark up FAQ questions that aren't in the page`,
    "Schema that describes content the page doesn't show breaks Google's guidelines and can bring a manual action.",
    "Build FAQPage from the same array that renders the visible FAQ, or remove it.",
  ],
  "rating-review": [
    "SCHEMA-04",
    "needs-decision",
    n => `${n} page(s) carry ratings or reviews in schema`,
    "Ratings must come from real reviews that are visible on the page. Invented or unsourced ratings risk a manual action that removes rich results sitewide.",
    "Confirm each rating's source. Keep it only if real reviews are shown on the page; otherwise remove it.",
  ],
  "deprecated-schema": [
    "SCHEMA-05",
    "low",
    n => `${n} page(s) use schema with no rich result (${RETIRED.map(r => r.type).join(", ")})`,
    `Google ended ${RETIRED.map(r => `${r.feature} (${r.since.slice(0, 4)})`).join(", ")}. The markup does no harm but earns nothing.`,
    "Remove it, or keep it knowingly. Don't promise these rich results.",
  ],
  // https://developers.google.com/search/docs/appearance/structured-data/breadcrumb
  "breadcrumb-missing": [
    "SCHEMA-07",
    "low",
    n => `${n} page(s) below the home page have no BreadcrumbList`,
    "Google can show a breadcrumb trail beside the result in desktop results, from BreadcrumbList markup; since January 2025 results on phones show only the site's domain there. The markup also tells search engines where the page sits in the site.",
    "Render BreadcrumbList from the same array as the visible breadcrumb.",
  ],
  "sitemap-missing": [
    "MAP-01",
    "high",
    () => "No XML sitemap found",
    "Without a sitemap, new and deep pages are found slowly.",
    "Generate `/sitemap.xml` from the live content data and reference it in robots.txt.",
  ],
  "sitemap-not-in-robots": [
    "MAP-01",
    "low",
    () => "robots.txt doesn't reference the sitemap",
    "The `Sitemap:` line lets every crawler find it without manual submission.",
    "Add `Sitemap: https://…/sitemap.xml` (absolute URL) to robots.txt.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  "robots-sitemap-relative": [
    "MAP-01",
    "low",
    n => `robots.txt lists ${n} sitemap(s) without a full URL`,
    "Google's robots.txt rules say a `Sitemap:` line must give a fully qualified URL, with the protocol and host. A path such as `/sitemap.xml` doesn't, so crawlers may not find the sitemap through it.",
    "Write each `Sitemap:` line as a full URL, such as `Sitemap: https://www.example.com/sitemap.xml`.",
  ],
  "sitemap-invalid": [
    "MAP-01",
    "high",
    n => `Google can't read ${n} sitemap(s): not valid XML`,
    "A sitemap is read as XML, and XML with one mistake in it (a bare `&` in a URL, a tag that isn't closed, text before `<?xml`, or an HTML page in its place) can't be read. Search Console reports it as a sitemap error, and the URLs in it may never be found from it.",
    "Build the sitemap with the framework's sitemap helper or an XML library instead of joining strings: it writes `&` as `&amp;` and closes every tag. Make sure nothing (a blank line, a PHP notice) is printed before `<?xml`, and that the sitemap URL serves the XML file, not a page.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/sitemaps/large-sitemaps
  "sitemap-index-nested": [
    "MAP-01",
    "medium",
    n => `${n} sitemap index(es) are listed inside another sitemap index`,
    "A sitemap index may list only sitemaps: Google doesn't support a sitemap index listed in another one, so the sitemaps it lists aren't read through it, and Search Console reports “Nested sitemap indexes”.",
    "List every sitemap file directly in one top-level sitemap index (and reference that in robots.txt), and remove the entry that points at the other index.",
  ],
  "sitemap-too-big": [
    "MAP-01",
    "medium",
    n => `${n} sitemap file(s) are over the 50,000-URL or 50 MB limit`,
    "One sitemap file may list at most 50,000 URLs and be at most 50 MB uncompressed. Search Console reports a bigger file as an error, and the URLs past the limit may be ignored.",
    "Split it into sitemaps of up to 50,000 URLs each (one per section works well), list them in a sitemap index (`<sitemapindex>`), and reference the index in robots.txt.",
  ],
  "news-sitemap-tags": [
    "MAP-01",
    "medium",
    n => `${n} news sitemap(s) have articles without Google News's required tags`,
    "Every `<news:news>` entry needs `<news:publication>` with `<news:name>` and `<news:language>`, a `<news:publication_date>` in W3C format, and `<news:title>`. Google reports entries without them as errors and can't use them for news.",
    "Generate each entry from the article record: the publication's name as Google News shows it, an ISO 639 language code (`en`), the time it was first published (`2026-11-17T10:30:00+00:00`) and the headline as it appears on the page.",
  ],
  "news-sitemap-name-differs": [
    "MAP-01",
    "low",
    n => `${n} news sitemap(s) give the publication's name more than one way`,
    "Google says `<news:name>` must exactly match the publication's name as it appears on its articles on news.google.com. These sitemaps give different names in different articles, so at least one of them doesn't match.",
    "Write `<news:name>` from one publication-name setting, exactly as Google News shows it, and leave out anything in parentheses.",
  ],
  "news-sitemap-too-many": [
    "MAP-01",
    "medium",
    n => `${n} news sitemap(s) list more than 1,000 articles`,
    "A news sitemap may hold at most 1,000 `<news:news>` entries. Google may skip the rest.",
    "Keep only the last two days of articles in it, and split it into more news sitemaps if that's still over 1,000.",
  ],
  "news-sitemap-old": [
    "MAP-01",
    "low",
    n => `${n} news sitemap(s) list articles older than two days`,
    "Google wants only articles first published in the last two days in a news sitemap. Older ones add noise and push the file toward its 1,000-article limit.",
    "Drop articles older than two days from the news sitemap, or remove their `<news:news>` block; the regular sitemap keeps listing them.",
  ],
  "sitemap-origin": [
    "MAP-02",
    "high",
    n => `${n} sitemap URL(s) use a different host than the site`,
    "Sitemaps listing localhost, staging or the wrong www/https variant point Google at the wrong site.",
    "Build sitemap URLs from one production origin setting.",
  ],
  "sitemap-noncanonical": [
    "MAP-02",
    "high",
    n => `${n} sitemap URL(s) canonicalize elsewhere`,
    "Only canonical URLs belong in the sitemap.",
    "List the canonical URL, or fix the page's canonical.",
  ],
  "missing-from-sitemap": [
    "MAP-03",
    "medium",
    n => `${n} indexable page(s) are missing from the sitemap`,
    "Pages outside the sitemap are discovered and refreshed more slowly.",
    "Generate the sitemap from the same data as the pages so nothing is left out.",
  ],
  "sitemap-lastmod-same": [
    "MAP-04",
    "low",
    () => "Almost every sitemap lastmod has the same date",
    "When 90% or more of the lastmod dates fall on one day (our own line), the build time was usually used. Google learns to ignore lastmod that isn't accurate.",
    "Use each record's real last-updated date.",
  ],
  "sitemap-lastmod-future": [
    "MAP-04",
    "low",
    n => `${n} sitemap(s) have lastmod dates in the future`,
    "A page can't have changed after today. Google uses lastmod only on sites where it proves accurate, so impossible dates teach it to ignore the sitemap's dates.",
    "Use each record's real last-updated date, never a scheduled or generated one.",
  ],
  "sitemap-lastmod-behind": [
    "MAP-04",
    "low",
    n => `${n} page(s) changed after the lastmod date their sitemap gives`,
    "The page's structured data says it was modified (dateModified) more than a day after the lastmod date in its sitemap entry (the day is our own margin, for time zones). Google uses lastmod only when it's consistently and verifiably accurate, and checks it against the page's own last change, so a lastmod that falls behind teaches Google to ignore the sitemap's dates and pick up changes later.",
    "Write lastmod from the same last-modified date that fills dateModified, each time the sitemap is built.",
  ],
  "sitemap-lastmod-invalid": [
    "MAP-04",
    "low",
    n => `${n} sitemap(s) have lastmod values that aren't W3C dates`,
    "Search engines read lastmod only in W3C Datetime format (`2026-11-17` or `2026-11-17T10:30:00+00:00`) and ignore anything else.",
    "Write lastmod as `YYYY-MM-DD` or a full datetime with a timezone (for example with `toISOString()`).",
  ],
  // Low: Google reads a 4xx other than 429 as no rules, and a site needs the file only to keep crawlers out.
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  // https://developers.google.com/search/docs/crawling-indexing/robots/intro
  "robots-missing": [
    "MAP-05",
    "low",
    () => "robots.txt is missing",
    "Google reads a missing robots.txt (a 4xx answer) as no rules, so everything may be crawled, and a site only needs one to keep crawlers out of something. It's still where the sitemap is listed for every crawler, and where junk URLs (search results, filters, carts) are kept out.",
    "Serve robots.txt that allows crawling, blocks only junk, and lists the sitemap.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  "robots-too-big": [
    "MAP-05",
    "medium",
    () => "robots.txt is over Google's 500 KiB limit",
    "Google reads only the first 500 KiB of robots.txt and ignores everything after it, so the rules past that point don't apply to Googlebot.",
    "Make the file smaller: merge rules that share a path, use `*` patterns instead of listing URLs one by one, and move what you keep crawlers out of into one folder you can block with one line.",
  ],
  "robots-blocks-assets": [
    "MAP-05",
    "medium",
    n => `robots.txt blocks ${n} file(s) the pages load`,
    "Google renders pages with their CSS and JavaScript, so a blocked stylesheet or script can make a page look broken or empty to Google. Images are fetched by Googlebot-Image, which follows its own group in robots.txt, or `User-agent: *` when it has none, never Googlebot's: a `*` rule can keep the site's images out of Google Images while Googlebot still crawls the pages.",
    `Remove the Disallow rules that cover these files. To keep images out of Google Images on purpose, give Googlebot-Image a group of its own; this check leaves those alone. ${RECRAWL}`,
  ],
  // Google skips lines it can't read but forgives a missing colon and a few misspellings; RFC 9309 crawlers don't.
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  "robots-line-ignored": [
    "MAP-05",
    "low",
    n => `robots.txt has ${n} line(s) that crawlers skip`,
    "Crawlers read only the fields they know (`User-agent`, `Allow`, `Disallow` and `Sitemap`), each followed by a colon, and an `Allow` or `Disallow` rule only inside a group that starts with a `User-agent:` line. They skip any other line without a word, so a misspelt `Disallow` quietly lets them crawl what it was meant to block. Google's own parser forgives a missing colon and a few common misspellings, such as `Disalow`, and this audit reads Googlebot's rules the same way, but other crawlers that follow the robots.txt standard (RFC 9309) don't. Lines other crawlers use on purpose, such as `Crawl-delay`, `Host`, `Clean-param` and `Content-Signal`, aren't counted.",
    "Fix each line listed: spell the field `User-agent`, `Allow`, `Disallow` or `Sitemap`, put a colon after it, and move each rule under the `User-agent:` line it's for. Search Console's robots.txt report shows how Google read the file.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#order-of-precedence-for-rules
  "robots-allow-disallow": [
    "MAP-05",
    "low",
    n => `robots.txt both allows and disallows the same path ${n} time(s)`,
    "One group has an `Allow` and a `Disallow` line for exactly the same path. Google uses the least restrictive rule when rules conflict, so the path stays crawlable: whoever added the `Disallow` may think it's blocked.",
    "Keep the one you mean: delete the `Allow` line if the path should be blocked, or the `Disallow` line if it shouldn't. Search Console's robots.txt report shows how Google reads the file.",
  ],
  // An AI search crawler blocked from part of the site, not all of it, which ai-bots-blocked covers.
  // https://developers.openai.com/api/docs/bots
  "ai-search-path-blocked": [
    "MAP-06",
    "needs-decision",
    n => `robots.txt keeps ${n} AI search crawler(s) out of pages Googlebot can crawl`,
    "These AI search crawlers may crawl the site, but their robots.txt group blocks sections that Googlebot is allowed into, so those pages can't appear in that assistant's answers. OpenAI says sites opted out of OAI-SearchBot aren't shown in ChatGPT's search answers. It may be deliberate, such as keeping a members' area out, or a leftover rule.",
    "Confirm each section should stay out of AI answers. If not, remove the `Disallow` lines for it from the crawler's group (or from `User-agent: *`, if the crawler has no group of its own).",
  ],
  // OpenAI: a site blocking OAI-SearchBot can still show as a navigational link, and ChatGPT search takes ~24 hours to
  // follow a robots.txt change; Perplexity up to 24 hours.
  // https://developers.openai.com/api/docs/bots
  // https://docs.perplexity.ai/guides/bots
  "ai-bots-blocked": [
    "MAP-06",
    "needs-decision",
    n => `robots.txt blocks ${n} AI crawler(s)`,
    "Blocking an AI search crawler, or a fetcher for pages a person asks about, can keep the site out of that assistant's answers, such as ChatGPT, Claude or Perplexity. OpenAI says a site that blocks OAI-SearchBot isn't shown in ChatGPT's search answers, though it can still show as a navigational link. Blocking a training crawler keeps the content out of that vendor's AI training only: Google-Extended, for one, doesn't remove a site from AI Overviews or AI Mode.",
    "Confirm this is deliberate. A common middle ground blocks training crawlers and allows search crawlers. After a change to robots.txt, give it a day: OpenAI says ChatGPT search takes about 24 hours to adjust, and Perplexity up to 24 hours.",
  ],
  // https://support.claude.com/en/articles/8896518
  "anthropic-old-names": [
    "MAP-06",
    "low",
    () => "robots.txt keeps out Anthropic's old crawler names, which no Anthropic bot uses",
    "Anthropic's crawler page lists three bots: ClaudeBot, Claude-SearchBot and Claude-User. `anthropic-ai` and `Claude-Web` aren't among them, so a group that names only those keeps none of Anthropic's bots out. With no group naming ClaudeBot, Anthropic's training crawler follows the `User-agent: *` group instead.",
    "If the aim is to keep Anthropic from training on the site, add `User-agent: ClaudeBot` to that group, and `Claude-SearchBot` or `Claude-User` too if Claude shouldn't cite or fetch the site either. The old names can go.",
  ],
  "content-signal-invalid": [
    "MAP-06",
    "low",
    n => `robots.txt has ${n} invalid Content-Signal value(s)`,
    "Content-Signal states how AI systems may use the content (search, ai-input, ai-train), each set to yes or no, and Cloudflare is testing a fourth field, use (immediate, reference or full). Anything else is ignored, so the stated preference doesn't apply.",
    "Use only `search`, `ai-input` and `ai-train`, each `yes` or `no`, and optionally `use=immediate`, `use=reference` or `use=full`, for example `Content-Signal: search=yes, ai-train=no`.",
  ],
  "markdown-no-vary": [
    "AI-05",
    "low",
    () => "Markdown responses don't send Vary: Accept",
    "The site returns Markdown to agents that ask for it, but without `Vary: Accept` a cache or CDN can serve that Markdown to browsers, or HTML to agents.",
    "Send `Vary: Accept` with every response whose body depends on the Accept header.",
  ],
  // The quote is from Google's AI guide; in the llmstxt.org format only the H1 is required.
  // https://developers.google.com/search/docs/fundamentals/ai-optimization-guide
  // https://llmstxt.org
  "llms-txt-missing": [
    "MAP-07",
    "low",
    () => "The site has no llms.txt",
    "llms.txt is a short Markdown map of a site's key pages, served at /llms.txt. Some AI tools and coding assistants read it to find their way around a site, which matters most for developer docs and API sites. SEO Supervisor asks for one because it makes the site easier for AI tools to read. It isn't a ranking factor: Google says an llms.txt file “will neither harm nor help your site's visibility or rankings in Google Search”, and no search engine says it ranks pages by it.",
    'Serve a plain-text file at /llms.txt: a `# Site name` heading, a one-line `>` summary, then Markdown links to the key pages (`- [Page](https://…): one sentence`). A copy-ready example is in `examples/snippets.md`. Build it from the same data as the sitemap so it stays current. A site that doesn\'t want one can turn this check off in `seo-audit/settings.json`: `"checks": { "off": ["llms-txt-missing"] }`.',
  ],
  "llms-structure": [
    "MAP-07",
    "low",
    () => "llms.txt doesn't follow the llms.txt format",
    "The format starts with a `# Site name` heading, then a short summary and Markdown lists of links. Tools that read llms.txt expect that structure.",
    "Start with `# Site name`, add a one-line `>` summary, then sections of `- [Page](url): description` links.",
  ],
  // https://developers.google.com/search/docs/appearance/structured-data/merchant-listing
  "product-schema-missing": [
    "SHOP-05",
    "medium",
    n => `${n} product page(s) have no Product structured data`,
    "These pages say they're products in their Open Graph tags (`og:type` product, or a `product:price:amount` or `og:price:amount` price), which Facebook and Pinterest read for shared links, but they carry no Product markup. Google builds product snippets and merchant listings from Product structured data, and its product guides don't read Open Graph tags, so these products can't show in Google with their price or stock.",
    "Add Product JSON-LD with an Offer (`price`, `priceCurrency`, `availability`) to each product page, built from the same data the page shows. Keep the Open Graph tags for the social networks.",
  ],
  // https://developers.google.com/search/docs/appearance/structured-data/product-snippet
  "product-list-markup": [
    "SHOP-05",
    "low",
    n => `${n} page(s) mark up three or more products, as a category or list page might`,
    "Google's product rich results support only pages that focus on a single product (or variants of one product), and Google recommends marking up product pages rather than pages that list products. Three or more separate Product items on one page (our own line) usually means a category, search or list page. It's a possible issue: a page can describe a few products on purpose. Products listed in an ItemList, and variants in a ProductGroup or naming their group, aren't counted.",
    "Keep each product's markup on its own page. On a category or list page, remove the Product items, or list them in an ItemList, the markup Google reads for lists.",
  ],
  "llms-txt-links": [
    "MAP-07",
    "low",
    n => `llms.txt has ${n} link(s) to pages on the site that are broken, redirect or are noindex`,
    "llms.txt is a map that AI tools and coding assistants follow to the site's key pages. A broken link sends them nowhere, a link to a redirect sends them on an extra step to the real address, and a noindex page is one the site keeps out of search, so it's most likely listed by mistake. Only links to this site are checked; the ones the crawl didn't reach are asked once, up to 20 (our own cap).",
    "Point each link at the page's final address, one that answers 200, and remove pages that are gone or kept out of search on purpose. Building llms.txt from the same data as the sitemap keeps the two in step.",
  ],
  "product-aggregate-offer": [
    "SHOP-05",
    "medium",
    n => `${n} product page(s) use AggregateOffer for a single offer`,
    "Merchant listings need an `Offer`. `AggregateOffer` is meant for several sellers, so a shop's own product may not qualify for the shopping features.",
    "Emit an `Offer` with `price`, `priceCurrency` and `availability` for products you sell yourself.",
  ],
  "product-no-shipping": [
    "SHOP-05",
    "low",
    n => `${n} product page(s) have no shipping details in their schema`,
    "Shipping costs and delivery times can show in Google's merchant listings; without them the listing is less complete.",
    "Add `shippingDetails` to each Offer, or a site-wide shipping policy (`hasShippingService` on the Organization).",
  ],
  "product-no-returns": [
    "SHOP-05",
    "low",
    n => `${n} product page(s) have no return policy in their schema`,
    "The return policy can show in merchant listings and helps shoppers choose.",
    "Add `hasMerchantReturnPolicy` to each Offer, or once on the Organization.",
  ],
  "product-image-small": [
    "SHOP-05",
    "low",
    n => `${n} product image(s) are under 50,000 pixels`,
    "Google recommends Product images of at least 50,000 pixels (width × height, such as 250 × 200) for merchant listings. Smaller ones make a weak listing in shopping results and may not be shown.",
    "Use product photos of at least 50,000 pixels, ideally several high-resolution ones in 16:9, 4:3 and 1:1, and list them in the Product schema's `image`.",
  ],
  "product-price-mismatch": [
    "SHOP-05",
    "high",
    n => `${n} product page(s) show a different price from their schema`,
    "Google checks structured data against the visible page; a price mismatch can remove the product's rich results or get the listing disapproved.",
    "Generate the schema price from the same data the page displays.",
  ],
  "deep-page": [
    "LINK-01",
    "low",
    n => `${n} page(s) are more than three clicks from the home page`,
    "Deep pages are crawled less often and look less important.",
    "Link them from hubs or related-content blocks.",
  ],
  "orphan": [
    "LINK-02",
    "medium",
    n => `${n} sitemap page(s) have no internal links pointing to them`,
    "Only the sitemap lists these pages: no page on the site links to them, so visitors can't reach them by browsing. Google asks that every page you care about has a link from at least one other page on the site.",
    "Link each one from its hub and from related pages, or take it out of the sitemap if it isn't meant to be found.",
  ],
  "nofollow-only-links": [
    "LINK-02",
    "medium",
    n => `${n} page(s) are linked from the site only by nofollow links`,
    'Every link to these pages from the crawled pages is marked `rel="nofollow"` (or `ugc` or `sponsored`), or sits on a page whose robots rules say nofollow. Google says links marked this way "will generally not be followed", so it may not find these pages through the site, and they get no credit from its links. Google asks that every page you care about has a link from at least one other page on the site.',
    "Drop the nofollow from the links to pages you want found, at least from their hub and one related page. A page that shouldn't be crawled belongs in a robots.txt disallow rule instead.",
  ],
  "internal-nofollow": [
    "LINK-02",
    "low",
    n => `${n} page(s) mark links to the site's own pages nofollow`,
    'These links go to pages on this site and carry `rel="nofollow"` (or `ugc` or `sponsored`). Google says links marked this way "will generally not be followed", and that for links within your own site you should use a robots.txt disallow rule instead. A nofollow link doesn\'t keep its target out of search either. Links with a query string (filters, sort orders, search results) are left out: Google accepts nofollow on links to filtered results.',
    "Drop the nofollow from links to pages you want found. For pages that shouldn't be crawled (a cart, a login, an internal search), disallow them in robots.txt; for pages that shouldn't show in search, use noindex.",
  ],
  "generic-anchor": [
    "LINK-05",
    "low",
    n => `${n} page(s) use generic link text like “click here” or “read more”`,
    "Anchor text tells search engines what the target is about.",
    "Use descriptive anchors such as “check your DMARC record”.",
  ],
  "link-no-text": [
    "LINK-05",
    "medium",
    n => `${n} page(s) have links with no text`,
    "A link with no text, label or image alt tells search engines nothing about the page it points to, and screen readers announce it only as “link”. Icon-only links (social icons, a logo, a cart) are the usual cause.",
    'Give each link visible text, an `aria-label` for icon-only links (`<a href="/cart/" aria-label="Cart">`), or alt text on the image inside it.',
  ],
  "too-many-links": [
    "LINK-06",
    "low",
    n => `${n} page(s) have more than 150 internal links`,
    "Huge link blocks pass little to each target and read like link farms.",
    "Cap related blocks and keep the footer to hubs.",
  ],
  "lazy-lcp": [
    "PERF-03",
    "low",
    n => `${n} page(s) lazy-load their main image`,
    "If the first image is the largest element, lazy-loading it delays LCP. A lazy-loading script (an image whose real file is in `data-src` behind a placeholder) delays it even more, as the script has to run first. On pages a lab load measured (PageSpeed, Lighthouse, or the crawler's own Chrome load), Chrome's own LCP check decides instead: the image it found as the largest element, not the first one.",
    'Load the hero image eagerly with high priority (`priority` / `fetchpriority="high"`). In a lazy-loading plugin (Perfmatters, EWWW, WP Rocket, LiteSpeed), exclude the first images or the hero.',
  ],
  "lcp-not-discoverable": [
    "PERF-03",
    "low",
    n => `${n} page(s) start loading their largest image only from CSS or a script`,
    "In a lab load (PageSpeed, Lighthouse, or the crawler's own Chrome load), Chrome found that the page's largest element (the LCP) is an image that neither an `<img>` in the HTML nor a preload asks for: a stylesheet's background or a script does, so the browser finds it late. web.dev says the LCP image should be discoverable from the HTML source.",
    'Put the hero in the HTML as an `<img>` with its real `src` (not a CSS background or a lazy-loading script\'s `data-src`). If it has to stay in CSS or a script, preload it: `<link rel="preload" as="image" href="…" fetchpriority="high">`.',
  ],
  "render-blocking": [
    "PERF-03",
    "low",
    n => `${n} page(s) hold up their first paint with scripts or many stylesheets in the <head>`,
    "The browser stops drawing the page until each `<script src>` in the head without `async` or `defer` has downloaded and run, and until every stylesheet has loaded. That delays the first paint and the largest one (LCP), most on slow phones.",
    'Add `defer` to head scripts (or move them to the end of the body); keep only scripts that must run first, such as a consent manager, blocking. Combine stylesheets, load page-specific CSS only where it\'s used, and load non-critical CSS with `media="print" onload="this.media=\'all\'"`.',
  ],
  "anti-flicker-hide": [
    "PERF-03",
    "low",
    n => `${n} page(s) hide the whole page until a script shows it`,
    "An inline snippet hides the page (opacity 0 or visibility hidden on `<html>` or `<body>`) until a script shows it again, usually an A/B testing tool's anti-flicker snippet with a timeout of a few seconds, or a fade-in effect. Nothing on the page is drawn until then, so the first paint and the LCP wait for the script or the timeout. Chrome's guide to flicker-free A/B testing says hiding the entire page this way gives up progressive rendering and lets visitors click on content they can't see.",
    'Remove the snippet when no test is running. While one is, load the testing script in the head with `blocking="render"` instead of hiding the page, as Chrome\'s guide suggests, or run the test on the server. For a fade-in, start from the page fully shown.',
  ],
  "anti-flicker-optimize": [
    "PERF-03",
    "medium",
    n => `${n} page(s) still hide themselves for Google Optimize, which has shut down`,
    "These pages carry Google Optimize's anti-flicker snippet (the `async-hide` class), which hides the whole page until Optimize says its experiment is ready, or until the snippet's timeout (4 seconds by default). Google shut Optimize down on 30 September 2023, so the wait buys nothing: each visitor's first view of the page can be held back for it. Chrome's guide to flicker-free A/B testing says hiding the entire page this way gives up progressive rendering.",
    "Delete the snippet: the `<style>.async-hide …</style>` line and the script that adds `async-hide` to `<html>`, usually just above the Google Tag Manager or gtag code. Remove any `optimize.js` script tag too.",
  ],
  "font-preload-no-crossorigin": [
    "PERF-03",
    "low",
    n => `${n} page(s) preload a font without crossorigin, so the preload may go unused`,
    "Browsers fetch web fonts in CORS mode, even from the page's own site, and a preloaded file serves only a later request made the same way. MDN says a font preload needs the `crossorigin` attribute, set to match the font's request even when it isn't cross-origin. Without it the preload may go unused: it takes bandwidth early in the load without making the text show sooner.",
    'Add `crossorigin` to each font preload: `<link rel="preload" href="/fonts/body.woff2" as="font" type="font/woff2" crossorigin>`. It\'s needed for fonts on your own site too.',
  ],
  "img-dimensions": [
    "PERF-04",
    "low",
    n => `${n} page(s) have images without width and height`,
    "Images without dimensions shift the layout as they load (CLS). web.dev asks for `width` and `height` on every image, or the space reserved with CSS `aspect-ratio`. An image with an inline `aspect-ratio` style counts as reserved, and so does one whose class looks like an aspect-ratio utility (Tailwind's `aspect-video`, `aspect-square` or `aspect-[4/3]`; our own guess, as stylesheets in files aren't read).",
    "Set `width` and `height` on every image, at its real size (CSS can still scale it), or reserve its space with `aspect-ratio`.",
  ],
  "embed-dimensions": [
    "PERF-04",
    "low",
    n => `${n} page(s) have embeds or videos with no space kept for them`,
    "These iframes, videos or embeds have no `width` and `height` and no `aspect-ratio`, so the page sets no space aside for them and the content below jumps when they load (CLS). web.dev's guide to CLS names embeds and iframes as a common cause and asks for their space to be reserved in advance. A wrapper just around one that looks like a ratio box (an aspect or ratio class, or a padding-top or padding-bottom in %) counts as reserved: our own guess, as stylesheets in files aren't read. Hidden ones aren't counted.",
    "Give each iframe and video its `width` and `height` (YouTube's and Vimeo's embed codes include them), and let CSS scale it with `width: 100%; height: auto; aspect-ratio: 16 / 9`. For an embed whose height varies (a map, a form, a social post), reserve its likely height with `min-height` on the container.",
  ],
  "no-speculation-rules": [
    "PERF-09",
    "low",
    () => "No page asks the browser to start loading the next page early (speculation rules)",
    "Speculation rules let Chrome and Edge start loading a page as soon as a visitor shows they're about to open it (hovering over or pressing a link), so it appears almost at once. A few lines in the shared layout turn this on for the whole site; other browsers ignore them.",
    'Add `<script type="speculationrules">{"prefetch":[{"where":{"href_matches":"/*"},"eagerness":"moderate"}]}</script>` to the shared layout, or send a `Speculation-Rules` header from the server or CDN. Leave out links that change something (log out, add to cart) with a `not` condition.',
  ],
  "bfcache-no-store": [
    "PERF-10",
    "low",
    n => `${n} page(s) are sent with Cache-Control: no-store, which can make Back and Forward reload them`,
    "Browsers keep recently visited pages in memory so Back and Forward show them instantly (the back/forward cache). Other browsers may leave out pages sent with `no-store`; Chrome now keeps them, but only for 3 minutes and not once a cookie changes, so visitors going back often wait for a full reload.",
    "Keep `no-store` for pages with private data (account, checkout). For pages that must always be fresh, send `Cache-Control: no-cache` or `max-age=0` instead: browsers still check for updates, and the page can be kept for Back and Forward.",
  ],
  "bfcache-unload": [
    "PERF-10",
    "low",
    n => `${n} page(s) have an unload handler, which keeps them out of the back/forward cache`,
    "Browsers keep recently visited pages in memory so Back and Forward show them instantly. Firefox leaves out any page with an `unload` handler, and so does Chrome wherever it still runs them; Chrome is phasing `unload` out, so the code may not run at all.",
    "Replace `unload` with `pagehide`, or with `visibilitychange` for sending analytics and saving state. Only inline code was read: with outside checks on, Chrome's own test also catches handlers that third-party scripts add.",
  ],
  "nosnippet": [
    "AI-01",
    "high",
    n => `${n} indexable page(s) block snippets (nosnippet or max-snippet:0)`,
    "Pages that block snippets can't appear as text snippets or be used in Google's AI Overviews and AI Mode.",
    "Remove nosnippet/max-snippet:0 from pages meant to be found; use data-nosnippet on specific sections instead.",
  ],
  // max-snippet also limits what AI Overviews and AI Mode may use; Google reads data-nosnippet only on span, div and
  // section, Bing on any element, keeping the text out of its AI summaries and Copilot too.
  // https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag
  // https://blogs.bing.com/webmaster/October-2025/Bing-Introduces-Support-for-the-data-nosnippet-HTML-Attribute
  "max-snippet-small": [
    "AI-01",
    "needs-decision",
    n => `${n} indexable page(s) cap their snippet at under 50 characters (max-snippet)`,
    "`max-snippet` sets how many characters of the page Google may show as its text snippet, and Google says it also limits how much of the content may be used as a direct input for AI Overviews and AI Mode. Under 50 characters (our own line) leaves a few words, so the page has little to show in results or to offer AI answers. Some sites set a small cap on purpose.",
    "If the cap isn't deliberate, remove `max-snippet` or raise it; `max-snippet:-1` lets Google choose the length. If it is, record the choice in the SEO profile.",
  ],
  "data-nosnippet-most": [
    "AI-01",
    "needs-decision",
    n => `${n} indexable page(s) keep most of their main text out of snippets (data-nosnippet)`,
    "Elements marked `data-nosnippet` hold more than half of the page's main text (our own line), and Google doesn't use text marked that way in the page's snippet, so the snippet has little left to draw on. Bing keeps that text out of its snippets, AI summaries and Copilot answers too. A `data-nosnippet` element around the whole content, often from a theme or a layout component, is the usual cause.",
    "Keep `data-nosnippet` for the few parts that must stay out of snippets, such as a price that changes or a legal notice, and take it off the main content. If the choice is deliberate, record it in the SEO profile.",
  ],
  "data-nosnippet-unsupported": [
    "AI-01",
    "low",
    n => `${n} page(s) put data-nosnippet on elements where Google ignores it`,
    "Google reads `data-nosnippet` only on `span`, `div` and `section` elements, so on any other element, such as a `<p>` or a table, the text can still show in Google's snippets. Bing honours it on any element and keeps the text out of its snippets, AI summaries and Copilot answers, so the page is treated one way by Bing and another by Google.",
    "Move the attribute to a `<div>`, `<span>` or `<section>` around the text, which both Google and Bing read. A custom element needs one of those as a wrapper too.",
  ],
  "html-over-2mb": [
    "REND-08",
    "high",
    n => `${n} page(s) send more than 2 MB of HTML`,
    "Googlebot reads only the first 2 MB of each HTML response. Anything after that isn't indexed.",
    "Move bulky inline data (hydration JSON, long lists) out of the HTML and keep head tags early.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/googlebot
  "pdf-over-64mb": [
    "REND-08",
    "low",
    n => `${n} linked PDF(s) are bigger than the 64 MB Googlebot reads`,
    "Googlebot reads only the first 64 MB of a PDF and indexes that part, so anything later in these files can't be found in Google. The size comes from the server's answer to a HEAD request; the files weren't downloaded.",
    "Shrink the PDF (compress or downsample its images), or split it into smaller files. Put the key facts on an HTML page too.",
  ],
  "html-size": [
    "PERF-06",
    "low",
    n => `${n} page(s) send more than 500 KB of HTML`,
    "Very large HTML slows the first render and often means inlined data that isn't needed.",
    "Move bulky data out of the HTML and paginate long lists.",
  ],
  "dom-size": [
    "PERF-06",
    "low",
    n => `${n} page(s) have more than 1,400 HTML elements`,
    "Every element costs memory and makes each style and layout change slower, so very large pages react late to taps and clicks on phones. Lighthouse flagged pages over about 1,400 elements until version 13. This is counted from the HTML the server sends, so scripts may add more.",
    "Trim repeated markup: paginate or load long lists in parts, drop wrapper `<div>`s, keep inline SVG icons lean, and build menus and pop-ups only when they open.",
  ],
  "html-uncompressed": [
    "PERF-06",
    "low",
    n => `${n} page(s) send their HTML uncompressed`,
    "The crawler asked for a compressed answer, as browsers and Google's crawlers do, but these pages came back as plain text. Compressed HTML is much smaller, so it arrives sooner on slow connections and costs the server and crawlers less. Only pages of 10 KB or more are flagged, our own floor.",
    "Turn on gzip or Brotli for HTML in the server, host or CDN settings (`gzip on;` and `gzip_types` in nginx, mod_deflate in Apache; most CDNs have a switch). Then check that the page's response carries `Content-Encoding: gzip` or `br`.",
  ],
  "html-no-validators": [
    "CRAWL-12",
    "low",
    n => `${n} page(s) send neither an ETag nor a Last-Modified header`,
    "Google's crawlers can ask whether a page has changed since their last visit (with `If-None-Match` for an ETag, or `If-Modified-Since` for a Last-Modified date), and a server that answers `304 Not Modified` saves sending the page again. Without either header they download every page in full each time. It matters most on a large site whose pages rarely change; on a small site it's a cheap fix, not a priority. Cloudflare removes the server's ETag, or turns it into a weak one, when one of its features changes the page on the way (Email Obfuscation, Rocket Loader, Automatic HTTPS Rewrites, Replace insecure JavaScript libraries), so the evidence says when a page came through Cloudflare.",
    "Have the server or framework send an `ETag` (Google prefers it) or a `Last-Modified` date that changes only when the content does, and answer conditional requests with 304. Many hosts and CDNs do this once it's switched on. On Cloudflare, turn on Respect Strong ETags under Caching, which turns Rocket Loader, Email Obfuscation and Automatic HTTPS Rewrites off, or turn those features off yourself.",
  ],
  "html-no-304": [
    "CRAWL-12",
    "low",
    () => "The server doesn't answer a conditional request with 304",
    "The page sends an ETag or a Last-Modified date, so Google's crawlers ask with `If-None-Match` or `If-Modified-Since` whether it changed since their last visit. Asked the same way, this server sent the whole page again instead of `304 Not Modified`, so the validator saves nothing. An ETag that changes on every request (built from a timestamp, a nonce or a token in the page) can never match. The crawler asks once, for the first page with a validator. It matters most on a large site whose pages rarely change.",
    "Have the server or framework compare the request's `If-None-Match` (or `If-Modified-Since`) with the page's current value and answer 304 with no body when they match. Build the ETag from the content without its per-request parts, or from the content's last change. Many frameworks and CDNs do this once it's switched on.",
  ],
  "bing-crawl-delay": [
    "CRAWL-12",
    "medium",
    () => "Crawl-delay lets Bingbot fetch fewer URLs a day than the site has",
    "Bing honours `Crawl-delay`: Bingbot fetches at most one URL per that many seconds, so `Crawl-delay: 10` allows about 8,640 a day. The site has more URLs than that, so Bing takes days to see new and changed pages, and Copilot answers grounded in Bing's index lag with it. Bingbot reads the delay from its own group when it has one, else from `User-agent: *`, and the robots.txt setting overrides Crawl Control in Bing Webmaster Tools. More URLs than a day's allowance is our own line.",
    "Remove the `Crawl-delay` line, or lower it, and set Bing's pace with Crawl Control in Bing Webmaster Tools instead, which can follow the site's busy and quiet hours. Google ignores `Crawl-delay`.",
  ],
  "sec-headers": [
    "TRUST-01",
    "low",
    n => `The site is missing ${n} recommended security header(s)`,
    "Security headers protect visitors from attacks such as clickjacking and code injection. They aren't a Google ranking signal, but technical visitors do look for them.",
    "Add the missing headers at the server or framework level.",
  ],
  "security-txt": [
    "TRUST-02",
    "low",
    () => "No /.well-known/security.txt",
    "security.txt tells researchers how to report vulnerabilities.",
    "Publish one following RFC 9116 with Contact and Expires.",
  ],
  // https://www.rfc-editor.org/rfc/rfc9116
  "security-txt-invalid": [
    "TRUST-02",
    "low",
    () => "security.txt breaks the rules of RFC 9116",
    "RFC 9116 asks for at least one `Contact` line, exactly one `Expires` line with a full date and time (like `2027-06-30T23:00:00Z`), and the file sent as `text/plain` over https://. Without a Contact line the file gives researchers no way to reach you, and RFC 9116 says a file past its Expires date is stale and shouldn't be used.",
    "Fix the lines the evidence names. Give each way to report a problem its own `Contact:` line (a `mailto:` or an `https://` address), set one `Expires:` date less than a year ahead (RFC 9116's advice) and renew it before it passes, and serve the file as `text/plain; charset=utf-8`.",
  ],
};

Object.assign(CHECKS, HREFLANG_CHECKS, TLS_CHECKS, SPEED_CHECKS, RENDER_CHECKS, VISUAL_CHECKS);
Object.assign(CHECKS, AGENT_CHECKS);
Object.assign(CHECKS, BUSINESS_CHECKS);
Object.assign(CHECKS, TECH_CHECKS, OUTBOUND_CHECKS);
Object.assign(CHECKS, {
  "desc-starts-with-title": [
    "META-02",
    "low",
    n => `${n} description(s) start by repeating the page title`,
    "Search results show the title right above the description, so a description that opens with the title spends its first, most-read words saying it again.",
    "Open the description with what the page offers or answers, and leave the title's words to the title.",
  ],
});
Object.assign(CHECKS, SERVER_CHECK);
RULES["CRAWL-10"] = ["Parameter, filter, search and result pages stay out of the index", "Crawling & indexing"];
Object.assign(CHECKS, {
  "parameter-page-indexable": [
    "CRAWL-10",
    "medium",
    n => `${n} page(s) with URL parameters can be indexed as copies of another page`,
    "These URLs add parameters (a filter, a sort order, an option) to a page the crawl also found without them, and nothing keeps them out of the index: they have no canonical, or one that keeps the parameters. Google then has several URLs for one page, crawls them all and picks a canonical itself, which may not be the one you want.",
    "Give each parameter version a canonical to the clean URL (or noindex, follow for search and result pages), built from the path, never the request URL. Don't give them a canonical to themselves.",
  ],
  // Google: when linking within a site, link to the canonical URL rather than a duplicate.
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "internal-link-utm": [
    "CRAWL-10",
    "low",
    n => `${n} page(s) link to the site's own pages with utm_ tracking tags`,
    "These links go to pages on this site with campaign tags in the address (utm_source, utm_medium, utm_campaign…). Each tagged address is another URL for the same page, which crawlers find and fetch, and Google asks sites to link to the canonical URL rather than a duplicate. Analytics tools read utm_ tags as the start of a new campaign visit, so a visitor who clicks one inside the site can be counted as coming from that campaign instead of from where they really came. The tags are meant for links from other places, such as emails, ads and social posts.",
    "Link to the plain address. To measure clicks on a banner or button inside the site, use an analytics event on the click instead of utm_ tags.",
  ],
  "link-session-id": [
    "CRAWL-10",
    "low",
    n => `${n} page(s) link to the site's own pages with a session ID in the address`,
    "These links carry a session ID (`sessionid=`, `PHPSESSID=`, `jsessionid=` and similar), so every visit and every crawl gets new addresses for the same pages, which crawlers fetch again and again. Google's URL structure guide says to avoid session IDs in URLs and use cookies instead. A link like this that's shared or copied can also hand someone else the visitor's session. The IDs are hidden in this report.",
    "Keep the session in a cookie and turn off sessions in the URL (PHP's `session.use_trans_sid`, URL rewriting in a Java servlet container), so links are plain addresses.",
  ],
  "url-malformed": [
    "CRAWL-07",
    "medium",
    n => `${n} page(s) have links or images whose address can't be read`,
    "A link or image address that isn't a valid URL, such as `https://` with no host or a host with a space in it, leads nowhere: browsers and crawlers can't follow the link or load the image. It's usually a template that built the address from an empty or wrong setting.",
    "Fix the template or content that builds these addresses so each is a full URL (`https://www.example.com/page/`) or a path (`/page/`).",
  ],
  "dev-address": [
    "CRAWL-07",
    "medium",
    n => `${n} page(s) link to or load files from a local or private address`,
    "These pages link to, load or send a form to an address that only the machine or network that built them can reach: localhost or 127.0.0.1, a private network address (10.x, 172.16–31.x, 192.168.x), a name with no dot or one ending in .local, .internal, .lan, .test, .localhost or .home.arpa, a file:// address or a Windows drive path (C:\\…). For visitors and search engines these links are broken, the images, scripts and styles don't load, and the forms go nowhere. It's usually a development setting that went live, such as a base URL or API address, or a file linked from a folder on someone's computer. The crawled site's own host and its public address don't count, since frameworks fill those in from the address they were asked for. It's fine in a tutorial that tells readers to open a server on their own machine.",
    "Build these addresses from production settings (one site URL and API URL setting per environment), or write them as paths on the site (`/images/van.jpg`). Upload files that are linked from a computer's folders, and link to their address on the site.",
  ],
  // Vercel marks previews noindex, but not a staging custom domain.
  // https://vercel.com/docs/deployments/environments
  "preview-address": [
    "CRAWL-07",
    "medium",
    n => `${n} page(s) link to or load files from a preview or staging address`,
    "These pages link to, load or send a form to a preview or test copy of a site: an address on vercel.app, netlify.app, pages.dev or an ngrok tunnel, or the site's own staging. or dev. subdomain (the list is our own). Previews are often behind a login, out of date or taken down, so visitors and search engines meet a sign-in page, old content or an error, and files stop loading when the preview goes. Vercel marks its previews noindex, but says a staging domain of your own can be indexed unless you protect it, and then it competes with the live pages. It's usually a link pasted while testing, or a site URL setting from the preview build. The crawled host and the live site's own address don't count.",
    "Link to the live address, or write the link as a path on the site (`/prices/`), and build addresses from the production site URL setting. Keep staging behind a login or a noindex header.",
  ],
});
Object.assign(CHECKS, {
  "schema-placeholder": [
    "SCHEMA-01",
    "high",
    n => `${n} page(s) have placeholder text in their structured data`,
    "Template text such as [Business Name], [Phone] or a REPLACE_ token went live in the JSON-LD. Search engines read it as the real name, phone or address, so the business is described wrongly where visitors can't see it.",
    "Fill each field from the site's real data, the same settings that feed the page. `scripts/schema-check.mjs` reports these tokens as errors, so run it on the built pages before each release.",
  ],
  "schema-superseded": [
    "SCHEMA-05",
    "low",
    n => `${n} page(s) use a schema type that schema.org has deprecated`,
    "schema.org marks these types as deprecated and names the type to use instead: LegalService for Attorney, which it calls more inclusive and less ambiguous.",
    "Change the type to the one named (Attorney → LegalService) and keep the same properties.",
  ],
  "schema-image-broken": [
    "SCHEMA-01",
    "medium",
    n => `${n} schema image(s) don't load`,
    "Structured data points at these images (an article's image, a logo, a video thumbnail), but the URL answers with an error or a web page instead of an image. Google asks for image URLs it can crawl and index, and recipes, movies and vacation rentals show as rich results only with an image.",
    "Restore the file, or fix the URL in the data the schema is built from. Use the full https:// URL of an image on the public site.",
  ],
});
// schema-check.mjs holds the value lists (ISO 4217, ItemAvailability). The 3-page shared-H1 cut-off is a local choice.
// https://developers.google.com/search/docs/appearance/structured-data/merchant-listing
// https://developers.google.com/search/docs/specialty/explicit/guidelines
Object.assign(CHECKS, {
  "product-image-missing": [
    "SHOP-05",
    "medium",
    n => `${n} product page(s) sell a product with no image in its schema`,
    "Google's merchant listings require an `image` for a Product sold with an Offer, so these products can't show as merchant listings.",
    "Add the product photos to the Product schema's `image`, from the same data that shows them on the page. Google suggests several high-resolution images in 16:9, 4:3 and 1:1.",
  ],
  "product-price-zero": [
    "SHOP-05",
    "low",
    n => `${n} product page(s) give a price of 0 in their schema`,
    "Google's merchant listings need a price above zero, so a product priced 0 can't show as one. A 0 can also be a price that didn't load when the page was built.",
    "Fill `price` from the live price the page shows. If the product really is free, leave it: product snippets accept a price of 0.",
  ],
  "product-currency-invalid": [
    "SHOP-05",
    "medium",
    n => `${n} product page(s) give a currency that isn't an ISO 4217 code`,
    "Google wants `priceCurrency` as a three-letter ISO 4217 code (USD, EUR, GBP), and merchant listings require it. A symbol such as £ or a word such as Euro isn't one.",
    'Use the three-letter code, such as `"priceCurrency": "GBP"`, from the shop\'s currency setting.',
  ],
  "product-availability-invalid": [
    "SHOP-05",
    "low",
    n => `${n} product page(s) give a stock status that isn't one of schema.org's values`,
    "Google lists schema.org's ItemAvailability values for `availability`, as the full URL (`https://schema.org/InStock`) or the short name (`InStock`), and asks for one. Free text such as “in stock”, or several values at once, isn't one of them.",
    "Map the shop's stock status to one value: `https://schema.org/InStock`, `OutOfStock`, `BackOrder`, `PreOrder` and so on.",
  ],
  "product-brand-placeholder": [
    "SHOP-05",
    "low",
    n => `${n} product page(s) give “N/A” or a similar stand-in as the brand`,
    "N/A, None, Generic or an empty name isn't a brand. Google's Merchant Center help says to leave the brand out when in doubt, rather than guess or make one up.",
    "Leave `brand` out for products that have none. For products the shop makes itself, use the shop's name as the brand, as Merchant Center asks.",
  ],
  "product-price-expired": [
    "SHOP-05",
    "medium",
    n => `${n} product page(s) have a price whose priceValidUntil date has passed`,
    "Google says a merchant listing may not show when `priceValidUntil` is in the past.",
    "Give `priceValidUntil` only for a sale price that really ends, from the same data as the sale, or leave it out.",
  ],
  "product-adult-unlabelled": [
    "SHOP-05",
    "medium",
    n => `${n} adult product page(s) don't label their products as adult in the schema`,
    'These pages label themselves adult for SafeSearch (`<meta name="rating" content="adult">`), but their Product schema has no `hasAdultConsideration`. Google says adult products must use it to label them, and they\'re subject to age and country restrictions.',
    'Add `"hasAdultConsideration": "https://schema.org/SexualContentConsideration"` to each adult Product. It\'s the only value Google Search supports.',
  ],
  "product-h1-reused": [
    "CONTENT-04",
    "medium",
    n => `${n} product page(s) share an H1 that doesn't name their product`,
    "Three or more product pages have the same H1, and it isn't the name of any of their products. It's usually a template heading, such as “Product details” or the shop's name, so each page's main heading says nothing about what it sells.",
    "Make the product's name the H1 of its page, and use H2s for the sections below it (description, specifications, delivery and returns, reviews).",
  ],
});
// Merchant listing fields Google recommends where a product has them; the report counts them.
export const SHOP_FIELDS = {
  brand: ["brand"],
  gtin: ["gtin", "gtin8", "gtin12", "gtin13", "gtin14", "isbn", "mpn"],
  sku: ["sku"],
  color: ["color"],
  size: ["size"],
  material: ["material"],
  category: ["category"],
};
Object.assign(CHECKS, MEDIA_CHECKS);
RULES["REND-11"] = ["Phones get a working menu, and pages that aren't crowded with ads", "Rendering"];
Object.assign(CHECKS, RENDER_MORE_CHECKS);
Object.assign(CHECKS, CONTENT_CHECKS);
RULES["CONTENT-07"] ??= ["People and dates are behind the advice", "Headings & content"]; // stale-guide's rule; never passed here
RULES["CONTENT-12"] ??= ["Dates change only with real edits", "Headings & content"]; // the date checks' rule; never passed here
Object.assign(CHECKS, PAGE_CHECKS);
RULES["CONTENT-11"] ??= ["Nothing breaks Google's spam policies", "Headings & content"]; // never passed: see NOT_CRAWLABLE
Object.assign(CHECKS, CRAWL_CHECKS);
Object.assign(CHECKS, HYGIENE_CHECKS, SERVING_CHECKS);
// Raised by checks/assets.mjs. Error pages aren't indexed, images included, and Google indexes the page as rendered
// with its scripts and stylesheets. Medium is a local choice.
// https://developers.google.com/search/docs/appearance/google-images
// https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics
CHECKS["own-file-broken"] = [
  "CRAWL-07",
  "medium",
  n => `${n} of the site's own images, scripts or stylesheets answer with an error (4xx/5xx)`,
  "A page that loads a missing script or stylesheet looks and works differently from what you built, for visitors and for Google, which renders pages with their scripts and styles and indexes the result. A missing image shows as a broken icon and can't appear in image search, since Google doesn't index error answers.",
  "Restore each file at its address, or change the pages to the file's new address (a hashed build file often moves on every deploy), and remove references to files you dropped.",
];
RULES["LAUNCH-04"] ??= ["Measure what visitors do", "Launch & monitoring"]; // only failed here; passing needs a look at the analytics setup
RULES["CRAWL-12"] ??= ["Crawl budget, only for large sites", "Crawling & indexing"]; // only failed here, by html-no-validators, html-no-304 and bing-crawl-delay
// Sitemap, soft-404 and old-URL checks. Severities are local choices, in line with their siblings.
Object.assign(CHECKS, {
  "sitemap-url-invalid": [
    "MAP-02",
    "high",
    n => `${n} sitemap URL(s) aren't full URLs`,
    "Google asks for fully-qualified, absolute URLs in a sitemap (`https://www.example.com/page/`, not `/page/` or `page.html`) and crawls them exactly as listed, so a relative path or another kind of address in `<loc>` points nowhere, and those pages aren't found through the sitemap.",
    "Write every `<loc>` as a full URL, built from one production origin setting: `https://`, the host and the path.",
  ],
  // Google says a well-linked site of about 500 pages or fewer, without much media or news, may not need a sitemap.
  // checks/coverage.mjs swaps sitemap-missing for this on such a site.
  // https://developers.google.com/search/docs/crawling-indexing/sitemaps/overview
  "sitemap-missing-small": [
    "MAP-01",
    "low",
    () => "No XML sitemap found (a small, well-linked site, so it matters less)",
    "Google says a site of about 500 pages or fewer, linked well enough that every important page can be found from the home page, and without many videos or news pages, might not need a sitemap. This crawl found every page through links from the home page, none more than three clicks deep. A sitemap still tells search engines when pages change, and lists a new page before any link to it exists.",
    "Generate `/sitemap.xml` from the live content data and reference it in robots.txt, or leave it until the site grows.",
  ],
  "sitemap-unreachable": [
    "MAP-01",
    "medium",
    n => `${n} listed sitemap file(s) don't load`,
    "robots.txt or a sitemap index names these sitemap files, but they answer an error instead of the file, so search engines can't read the URLs in them. An old `Sitemap:` line left behind after the sitemap moved usually does this.",
    "Point the `Sitemap:` line and the sitemap index at the sitemap's current address, or serve the file there again, and check it answers 200 with the XML.",
  ],
  "soft-404-noindex": [
    "CRAWL-05",
    "low",
    () => "Unknown URLs answer 200 with a noindex",
    "A made-up URL returned a page with status 200 that says noindex, so Google won't index it. Google accepts this for apps that route in the browser, where sending a real status code can be impractical. A real 404 is still the plainer answer where the server can send one.",
    "Where the server or framework can, return a 404 status for unknown paths (and 410 for removed content). In an app that routes in the browser, keep the noindex, or send the browser to a URL that answers 404.",
  ],
  "soft-404-page": [
    "CRAWL-05",
    "high",
    n => `${n} page(s) answer 200 but read like an error page`,
    'These pages return status 200, but their title or main heading says “not found”, “404” or “no results”, or the page is Next.js\'s error page (`<html id="__next_error__">`), shown when a page fails to render. Google treats a page like that as a soft 404 and leaves it out of search, and the links to it lead visitors to a dead end.',
    "If the page is gone, return a 404 or 410 status and remove the links to it. If it's a real page, give it a real title and heading and its content. An empty category or search page that shows “no results” should be noindex, or not linked, until it has items.",
  ],
  // https://developers.google.com/search/docs/crawling-indexing/http-network-errors
  "empty-page": [
    "CRAWL-05",
    "high",
    n => `${n} page(s) answer 200 but send nothing`,
    "These addresses answer status 200 as an HTML page, but the page is empty: not a word, not a tag. Google treats an empty page as a soft 404 and leaves it out of search, and visitors who follow a link here get a blank screen. A template that rendered nothing, or server code that failed after sending the status, usually does this.",
    "Open the address and find why the server sends nothing: a failing template, data that didn't load, or a route with no page behind it. Return the real page, or a 404 or 410 status when there's no page here, and remove the links to it.",
  ],
  "old-urls-same-target": [
    "URL-07",
    "medium",
    n => `${n} page(s) receive the redirects of many old URLs`,
    "5 or more old URLs (our own line) redirect to the same page. Google says not to redirect many old URLs to one irrelevant page, since it can confuse visitors and may be treated as a soft 404, so the old pages' links and rankings aren't passed on.",
    "Point each old URL at its closest new page with one 301 or 308. If the old pages' content was merged into this page, the redirects are fine as they are. An old page with no match can answer 404 or 410.",
  ],
  "sitemap-empty": [
    "MAP-01",
    "medium",
    n => `${n} sitemap file(s) list no URLs`,
    "These sitemap files answer, but no URL is in them, so they tell search engines nothing. A generator that ran before the content loaded, or a query that came back empty, usually does this.",
    "Build the sitemap from the same live data as the pages, and check that it lists every page meant to rank. If a file isn't needed, take it out of robots.txt and the sitemap index.",
  ],
});
// Google reads a rel="canonical" Link header on files that aren't HTML; the template tags are our own list.
// https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
CHECKS["markdown-copy-duplicate"] = [
  "AI-05",
  "low",
  n => `${n} Markdown copy(ies) of pages may show in search as duplicates`,
  'These Markdown files copy a page for AI tools, linked from llms.txt or from the page\'s `<link rel="alternate" type="text/markdown">`, and answer 200 with neither a `Link: <page address>; rel="canonical"` header nor a noindex. A search engine that finds one can index it as a second version of the page. Google reads a rel="canonical" HTTP header on files that aren\'t HTML, so the header can point it back at the page. This is only a possible duplicate: a copy no search engine finds does no harm.',
  'Send a `Link: <https://www.example.com/page/>; rel="canonical"` header with each Markdown copy, naming the page it copies, or `X-Robots-Tag: noindex` to keep it out of search. AI tools can still read it either way.',
];
CHECKS["markdown-template-leftovers"] = [
  "AI-05",
  "low",
  n => `${n} Markdown copy(ies) of pages still hold template tags or shortcodes`,
  'These Markdown copies hold text such as `{{ title }}`, `{% include %}` or `[gallery ids="1,2"]`: template tags or shortcodes meant to be filled in when the page is built. AI tools that read the copy get the raw tags instead of the content. The patterns are our own list, and code blocks are skipped, so docs that show template code as an example aren\'t flagged.',
  "Make the Markdown from the built page, or run the same template and shortcode step that builds the HTML before writing the Markdown.",
];
CHECKS["markdown-differs"] = [
  "AI-05",
  "low",
  () => "The Markdown version of a page says something different from the page",
  "AI agents that ask for Markdown read this version instead of the page. Markdown made from the page as it's served (Cloudflare's Markdown for Agents works this way) says the same thing, so a big difference usually means a Markdown copy written by hand that has fallen behind the page. Agents then quote old or missing facts.",
  "Make the Markdown from the page itself, when the page is built or served, so the two can't drift apart. If it's written by hand on purpose, update it every time the page changes.",
];
// Heading order and count don't matter to Search, only to screen readers, but an H1 can feed the title link.
// https://developers.google.com/search/docs/fundamentals/seo-starter-guide
// https://developers.google.com/search/docs/appearance/title-link
Object.assign(CHECKS, {
  "h1-missing": [
    "CONTENT-01",
    "low",
    n => `${n} page(s) have no H1`,
    "The H1 is the page's main heading. Visitors read it to check they're in the right place, and Google reads headings, the H1 among them, when it writes a page's title link in results. An empty <h1> tag, with no text and no image with alt text, names nothing, so it doesn't count.",
    "Give the page one H1 that names its topic, usually close to its title. If the template has an empty <h1>, fill it from the page's title field in the server HTML, or remove it. Logos and card titles are not H1s.",
  ],
  "h1-multiple": [
    "CONTENT-01",
    "low",
    n => `${n} page(s) have more than one H1`,
    "Google says there's no ideal number of headings, so this isn't a Search problem. It can blur which heading is the page's main title, for visitors and for Google when it writes the title link.",
    "Keep one H1 for the page's topic, and make logos, card titles and section titles H2s or plain text.",
  ],
  // Google wants every page that matters linked in context from at least one other page.
  // https://developers.google.com/search/docs/crawling-indexing/links-crawlable
  "nav-only-links": [
    "LINK-02",
    "low",
    n => `${n} sitemap page(s) are linked only from menus, footers or sidebars`,
    "Menu and footer links are real links that search engines follow, so these pages aren't orphans. Google suggests linking pages in context too, from the text of related pages, which helps people and Google see what each page is about.",
    "Add a link from the body of one or two related pages, with link text that says what the page is.",
  ],
});
// Fixed in the server, host or CDN settings rather than the site's code; the crawler marks them fixBy: "host".
export const HOST_OR_CDN = new Set([
  "cert-untrusted",
  "cert-expired",
  "cert-expiring",
  "cert-host-mismatch",
  "https-unreachable",
  "https-missing",
  "tls-old-versions",
  "http-not-redirected",
  "http-redirect-hops",
  "host-not-redirected",
  "host-redirect-hops",
  "host-redirect-drops-path",
  "host-error",
  "redirect-temporary",
  "no-hsts",
  "hsts-invalid",
  "server-known-holes",
  "googlebot-firewall",
  "ai-bot-refused",
]);
