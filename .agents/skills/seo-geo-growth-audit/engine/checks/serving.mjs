// @ts-check
// What the server and its pages hand a visitor: an error trace on a live page, a maintenance answer search engines
// would keep, a redirect whose target says something else (a canonical back, or noindex), a viewport that stops
// zooming, and an og:type the Open Graph protocol doesn't define.
import { stripNonContent, textOf } from "../lib/html.mjs";
import { rateLimited } from "./crawl.mjs";

export const CHECKS = {
  "error-page-shown": [
    "CRAWL-05",
    "high",
    n => `${n} page(s) show a server or framework error to visitors`,
    "The page answered 200 but its text holds an error trace: a PHP warning, a Python traceback, a database error or a framework's error page. Search engines may index the error as the page's content, visitors see a broken page, and the trace can show file paths and software versions that help an attacker.",
    "Fix the error the trace names, and turn off detailed errors on the live site (PHP `display_errors=Off`, Django `DEBUG = False`, ASP.NET `customErrors`), so visitors get a plain error page with a 5xx status instead.",
  ],
  "maintenance-page": [
    "CRAWL-05",
    "high",
    n => `${n} page(s) answer 200 with a "back soon" maintenance message`,
    "A maintenance message sent with a 200 status tells search engines it's the page's real content, so they may index it and drop what the page normally says.",
    "While the site is down, answer 503 with a Retry-After header (Google's own advice for pausing a site), and bring the real page back as soon as it's ready.",
  ],
  "maintenance-no-retry": [
    "CRAWL-05",
    "medium",
    n => `${n} page(s) answer 503 without a Retry-After header`,
    "A 503 tells search engines the outage is temporary, which is right for maintenance. Without Retry-After they can't tell how long to wait, and Google says a 503 lasting more than a couple of days starts to drop pages from its index.",
    "Add a Retry-After header (seconds, or a date) to the 503, and keep the outage short. If the page is meant to be gone, answer 404 or 410 instead.",
  ],
  "zoom-blocked": [
    "REND-09",
    "medium",
    n => `${n} page(s) stop visitors zooming in on phones`,
    "The viewport tag says `user-scalable=no` or caps `maximum-scale` below 2, so people who need bigger text can't pinch to zoom. WCAG 2.2 asks that text can be resized to 200% (success criterion 1.4.4), and Lighthouse's accessibility check fails a viewport that blocks zooming or caps it under 5.",
    'Use `<meta name="viewport" content="width=device-width, initial-scale=1">`, without `user-scalable=no` or `maximum-scale`.',
  ],
  "og-type-unknown": [
    "META-04",
    "low",
    n => `${n} page(s) set an og:type the Open Graph protocol doesn't define`,
    "Apps that read Open Graph tags for link previews expect one of the protocol's types (ogp.me): website, article, book, profile, or the music and video ones. An unknown value may be ignored or read as website.",
    "Use `website` for most pages and `article` for posts. Meta's own types, such as `product`, are fine for its apps.",
  ],
  "sitemap-private-path": [
    "MAP-02",
    "low",
    n => `${n} sitemap URL(s) look like admin, staging or draft pages`,
    "The sitemap lists addresses with a path part such as admin, staging, draft or private, and they answer 200. A sitemap asks search engines to index what it lists, so a page that isn't meant to be public can end up in search. The pattern is our own, so check each one.",
    "If the page isn't meant to be public, take it out of the sitemap and put it behind a login (or noindex it); if it is public, leave it.",
  ],
  "redirect-canonical-loop": [
    "URL-04",
    "medium",
    n => `${n} redirect(s) lead to a page whose canonical names the redirecting URL`,
    "The redirect says the content moved to the new page, while that page's canonical says the old URL is the one to show. Google treats a redirect as a strong signal and a canonical as a hint, so it will likely follow the redirect, but the two contradict each other.",
    "Point the target page's canonical at itself (its own final URL), or remove the redirect if the old URL is the one meant to rank.",
  ],
  "redirect-to-noindex": [
    "CRAWL-08",
    "medium",
    n => `${n} redirect(s) end on a page set to noindex`,
    "Whatever the old URL earned in search passes through the redirect to a page that asks not to be indexed, so it's lost. Links and bookmarks to the old URL now lead somewhere search engines won't show.",
    "Redirect to a page meant to rank instead, or remove the noindex from the target if it should rank.",
  ],
};

// Traces as servers and frameworks print them; English text only. Code samples in pre, code, kbd and samp are
// skipped, so a tutorial about errors isn't one. Each pattern is bounded, so a long page can't stall it.
/** @type {[RegExp, string][]} */
const TRACES = [
  [/Traceback \(most recent call last\)/, "a Python traceback"],
  [
    /\b(?:Fatal error|Parse error|Warning|Notice|Deprecated)\s*:\s[^<\n]{0,300}?\bin \/[^\s<]{1,200}\.php on line \d+/,
    "a PHP error",
  ],
  [
    /SQLSTATE\[\w{1,8}\]|You have an error in your SQL syntax|\bORA-\d{5}:|\bpg_query\(\): Query failed/,
    "a database error",
  ],
  [/Server Error in '[^']{0,100}' Application\.|Exception Details: System\./, "an ASP.NET error page"],
  [/\bat [\w$.]{1,200}\([\w$]{1,100}\.(?:java|kt|scala):\d+\)/, "a Java stack trace"],
  [/Whoops, looks like something went wrong|Whoops! There was an error/, "a Laravel error page"],
  [/DisallowedHost at \/|Django Version:/, "a Django error page"],
];
/** The kind of error trace a page's text shows, or null. @param {string} html the page's HTML */
export function errorTraceOf(html) {
  const text = textOf(
    stripNonContent(String(html)).replace(/<(pre|code|kbd|samp|textarea)\b[\s\S]*?<\/\1>/gi, " "),
  ).slice(0, 200000);
  return TRACES.find(([re]) => re.test(text))?.[1] ?? null;
}

// Title or H1 only, so a page that mentions maintenance in passing isn't one. English only.
const MAINTENANCE =
  /\b(?:under(?:going)? (?:scheduled )?maintenance|down for maintenance|we'?ll be back (?:soon|shortly)|be right back|temporarily (?:unavailable|down|offline))\b/i;

// ogp.me's types, Meta's own (product, place, business.business), and namespaced custom ones (app:recipe) pass.
const OG_TYPES =
  /^(?:website|article|book|profile|product|place|business\.business|music\.(?:song|album|playlist|radio_station)|video\.(?:movie|episode|tv_show|other)|[a-z][\w-]*:[\w.-]+)$/i;
// WCAG 1.4.4 asks for 200%, so a cap under 2 stops it; https://www.w3.org/WAI/WCAG22/Understanding/resize-text
const zoomStop = vp => {
  if (/user-scalable\s*=\s*["']?(?:no|0)\b/i.test(vp)) return "user-scalable=no";
  const max = /maximum-scale\s*=\s*["']?([\d.]+)/i.exec(vp)?.[1];
  return max && Number(max) < 2 ? `maximum-scale=${max}` : null;
};

/** @param {any} site */
export function servingChecks(site) {
  const { all, htmlPages, byPage, byFinal, add, canonicalFor, ignoreNoindex, toCrawl } = site;
  for (const p of htmlPages) {
    if (p.errorTrace) add("error-page-shown", p.finalUrl, p.errorTrace);
    const said = [p.title, p.headings?.find(h => h.level === 1)?.text].find(t => t && MAINTENANCE.test(t));
    if (p.status === 200 && said) add("maintenance-page", p.finalUrl, `“${said.slice(0, 80)}”`);
    const zoom = p.viewportContent && zoomStop(p.viewportContent);
    if (zoom) add("zoom-blocked", p.finalUrl, zoom);
    if (p.ogType && !OG_TYPES.test(p.ogType)) add("og-type-unknown", p.finalUrl, `og:type “${p.ogType.slice(0, 60)}”`);
  }
  for (const p of all) {
    if (p.status === 503 && !rateLimited(p)) add("maintenance-no-retry", p.url, "503 with no Retry-After");
    if (!p.chain || p.chain.length < 2 || !p.finalUrl || p.finalUrl === p.url) continue;
    const t = byFinal?.get(p.finalUrl) || byPage?.get(p.finalUrl);
    if (!t || t.status !== 200) continue;
    const c = canonicalFor(t);
    if (c && sameUrl(toCrawl(c), p.url))
      add("redirect-canonical-loop", p.url, `redirects to ${p.finalUrl}, whose canonical is ${c}`);
    else if (t.noindex && !ignoreNoindex)
      add("redirect-to-noindex", p.url, `redirects to ${p.finalUrl}, which is noindex`);
  }
}
const sameUrl = (a, b) => {
  try {
    const x = new URL(a),
      y = new URL(b);
    return (
      x.origin === y.origin && x.pathname.replace(/\/$/, "") === y.pathname.replace(/\/$/, "") && x.search === y.search
    );
  } catch {
    return false;
  }
};

// Path parts that usually mean "not for the public". A page answering 200 there may be one, unless the site answers
// 200 to any address: one made-up address tells which, and is asked only when the sitemap lists such a page.
const PRIVATE =
  /\/(?:admin|administrator|staging|stage|draft|drafts|backup|backups|internal|private|uat|preview)(?:\/|$)/i;
/** @param {any} site */
export async function privateSitemapPaths(site) {
  const { smSet, byPage, add, get, startOrigin } = site;
  const hits = [...smSet.keys()].filter(u => {
    const p = byPage.get(u);
    return p && p.status >= 200 && p.status < 300 && PRIVATE.test(new URL(u).pathname);
  });
  if (!hits.length) return;
  const probe = await get(`${startOrigin}/seo-supervisor-${Math.random().toString(36).slice(2, 10)}/`);
  if (probe.status >= 200 && probe.status < 300) return;
  for (const u of hits) add("sitemap-private-path", u, `in the sitemap, answers ${byPage.get(u).status}`);
}
