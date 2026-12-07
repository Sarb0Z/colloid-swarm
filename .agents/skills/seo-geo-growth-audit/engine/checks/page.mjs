// @ts-check
// Per-page checks for seo-crawl.mjs. Thresholds are local, and HTML is read with regexes, as in the crawler.
import { FILE_EXT, attrs, headEndOf } from "../lib/html.mjs";
import { isA } from "../lib/business.mjs";

const PAID_WORDS = 150; // local threshold for paid text sent in full
export const CHECKS = {
  // Google suggests rel ugc or nofollow on every link in untrusted content.
  // https://developers.google.com/search/docs/monitor-debug/prevent-abuse
  "ugc-link-followed": [
    "CONTENT-11",
    "low",
    n => `${n} page(s) have links to other sites in comments without rel="ugc" or rel="nofollow"`,
    'Spammers leave comments to get links to their own sites. Google\'s guidance on user-generated spam says to add `rel="ugc"` or `rel="nofollow"` to all links in content from users you don\'t trust, so those links pass nothing on and the spam isn\'t worth posting. These links sit in a comment section (WordPress-style comment markup, or schema.org Comment markup) and carry neither, nor `rel="sponsored"`. Links your own staff added in a reply, or from users you trust, can stay as they are.',
    'Add `rel="ugc"` (or `rel="nofollow ugc"`) to links in comments, through the comment template or the comment plugin\'s settings. Google also suggests holding comments for approval and keeping posts from new users out of search (noindex) until they\'ve earned trust.',
  ],
  // Google asks for rel="sponsored" on paid links, affiliate ones included, and still accepts nofollow.
  // https://developers.google.com/search/docs/crawling-indexing/qualify-outbound-links
  // https://developers.google.com/search/docs/essentials/spam-policies
  "affiliate-link-followed": [
    "CONTENT-11",
    "low",
    n => `${n} page(s) have affiliate links without rel="sponsored" or rel="nofollow"`,
    'These links go through an affiliate network, or carry Amazon\'s affiliate tag (tag=), so the site is paid when a visitor buys. Google asks for `rel="sponsored"` on links that are paid for (it still accepts `rel="nofollow"`), and its spam policies allow affiliate links when they\'re "treated appropriately": a paid link that passes ranking credit counts as link spam. The networks are our own list (Amazon\'s tag, amzn.to, Awin, ShareASale, Rakuten, CJ, Impact, Partnerize, Skimlinks, Sovrn, ClickBank, AvantLink, Pepperjam, Tradedoubler, Webgains and eBay\'s), so links cloaked behind your own address (/go/…) aren\'t seen.',
    'Add `rel="sponsored"` to affiliate links, in the link component, the template or the affiliate plugin\'s settings (most have an option for it). Telling visitors the links earn you money is a separate, legal matter in many countries.',
  ],
  // Spam since 15 Jun 2026. Google names no code, so the pattern is local.
  // https://developers.google.com/search/blog/2026/04/back-button-hijacking
  "back-button-trap": [
    "CONTENT-11",
    "low",
    n => `${n} page(s) have a script that may stop the Back button working`,
    "Since 15 Jun 2026 Google treats back-button hijacking as spam: a site that changes the browser's history so that Back doesn't return visitors to the page they came from can get a manual action or lose rankings. Google says it can come from a site's ad platform or the libraries it includes. An inline script on these pages adds or changes a history entry as the page loads, with no click (`history.pushState` or `replaceState`), and sends the visitor to another page when they press Back (a `popstate` handler). That's only a possible issue: single-page apps, galleries and filters use the same calls properly. It's fine if pressing Back still takes you to where you came from.",
    'Open the page from another page, then press Back: you should land where you started. If you don\'t, find the script (often an ad, popup or "before you go" offer) and remove it or turn that feature off. Change the history only when the visitor moves within the page, never on load.',
  ],
  // Hiding sent content with JavaScript isn't a reliable paywall to Google. Applebot skips pages marked
  // isAccessibleForFree false as AI context, judged on the page-level markup only.
  // https://developers.google.com/search/docs/crawling-indexing/javascript/fix-search-javascript
  // https://support.apple.com/en-us/119829
  "paywall-text-sent": [
    "REND-06",
    "low",
    n => `${n} paywalled page(s) send the paid text to every visitor`,
    `The page's structured data marks a section as paid (\`isAccessibleForFree: false\`, with \`hasPart\` naming its CSS class), but the HTML this crawler got without logging in already holds ${PAID_WORDS} or more words in that section (our own cut-off). Google says sending the full text and hiding it with JavaScript "isn't a reliable way to limit access": anyone can read it in the page source or with scripts turned off. Google adds that it makes it hard for Google to tell which content is paid and which isn't. This is fine if the page is free to this visitor on purpose, such as a metered site's free articles. Separately, Apple's Applebot doesn't use pages marked \`isAccessibleForFree: false\` as context for AI answers in Apple products; that follows the page-level markup, whatever the HTML holds.`,
    'Send the paid section only once the server has confirmed the visitor may read it; Google says the paywall should provide the full content only "once the subscription status is confirmed". Keep the paywall structured data as it is.',
  ],
  "hash-routing": [
    "REND-06",
    "medium",
    n => `${n} page(s) use # addresses for their views or page numbers`,
    "Google ignores the part of an address after a `#`, so views a script shows at `#/prices` or `#!/prices`, and page numbers written as `#page=2`, aren't pages of their own to Google. Its JavaScript SEO basics page says not to use fragments to load different content, as Googlebot can't reliably resolve those URLs, and its pagination guide says not to put page numbers after a `#`. `#!` addresses and `<meta name=\"fragment\">` belong to the AJAX crawling scheme, which Google stopped using in 2018. Two or more view links count (our own line), since a single `#/` link is often a placeholder.",
    "Route with the History API, so each view has its own path (`/prices/`) that the server answers too. Most client routers have a mode for it (React Router's `createBrowserRouter`, Vue Router's `createWebHistory`, Angular without `useHash`). Put page numbers in the path or the query (`/blog/page/2/`, `?page=2`), linked with `<a href>`, and remove `<meta name=\"fragment\">`.",
  ],
  // Google reads only the first 2 MB, accepts a canonical only in the head, ends the head at the first element it
  // can't hold, and reads robots meta anywhere. Next.js 15.2+ streams metadata into the body for all but its bot list.
  // https://developers.google.com/search/blog/2026/03/crawler-blog-post
  // https://developers.google.com/search/docs/crawling-indexing/valid-page-metadata
  // https://nextjs.org/blog/next-15-2
  "head-tags-late": [
    "REND-08",
    "low",
    n => `${n} page(s) send their title, description, canonical, robots or hreflang tag after the <head> ends`,
    "These tags came after the page's `<head>` had ended. For Google the head also ends early, at the first element a head can't hold, such as an `<img>`, an `<iframe>` or a tracking pixel: Google then stops reading the head, so the tags after it count as being in the body. Text outside any tag ends it too, such as a PHP notice, a stray character or an invisible byte order mark (U+FEFF) from an included file: browsers' HTML parser closes the head there and puts the tags after it in the body. Google names only elements, so the text case is inferred from the HTML standard. Google asks for the title, meta tags and canonical early in the HTML, because it reads only the first 2 MB of a page, and it accepts a canonical only inside the `<head>`, so one sent in the body works only if the page's JavaScript moves it there. Google does read a robots tag anywhere in the page. Next.js 15.2 and later send metadata late on purpose when it loads slowly (\"streamed metadata\"): browsers and Googlebot, which runs JavaScript, get it in the body, while the bots on Next.js's own list, such as Bingbot, Applebot and the link previews of X, Slack and Facebook, get it in the head. This crawler (user agent seo-supervisor-crawler) isn't on that list, so it saw what a browser gets.",
    "Put these tags in the `<head>`, before any element that doesn't belong there (move an `<img>`, `<iframe>` or tracking pixel into the body). For stray text, fix the notice or remove the character, and save included files as UTF-8 without a byte order mark. In Next.js, make `generateMetadata` fast (cache the data it reads), or list the bots that should get the head version in `htmlLimitedBots` in next.config; `/.*/` turns streaming off. Elsewhere, check the template, component or plugin that writes the tags into the body.",
  ],
  // Google supports relative canonicals but recommends absolute ones, in the HTML and the HTTP header.
  // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
  "canonical-relative": [
    "URL-04",
    "low",
    n => `${n} page(s) give their canonical as a relative URL`,
    "The canonical is written without the site's address (`/page/` or `//host/page/`). Google supports relative canonicals but recommends full URLs: a relative one points at whatever host serves the page, so a staging or test copy that gets crawled names itself as the canonical.",
    "Write the canonical as a full URL on the production origin (`https://www.example.com/page/`), built from one setting such as Next.js `metadataBase`, in the HTML and in any `Link` header.",
  ],
  // One Organization and one WebSite node, with stable @ids, on every page.
  "site-identity-differs": [
    "SCHEMA-02",
    "low",
    n => `${n} page(s) describe the site's organization or website with a different @id, name or details`,
    "Organization and WebSite structured data say who runs the site and what it's called. Each should be one node with the same `@id` and name on every page, so that every page points at the same organization and site. On these pages the node uses a different `@id` from the one most pages use, or the same `@id` with a different name, phone number, logo or sameAs list, or with a type that doesn't fit the one other pages give (Organization and Plumber fit; Organization and Person don't). So the pages disagree about who runs the site. A phone number is compared on its last 7 digits, so +44 113 496 0000 and 0113 496 0000 count as one. A relative `@id` such as `#organization` is read against the page it's on, so on `/about/` it names `/about/#organization`, another node from the home page's.",
    "Output the Organization and WebSite nodes from one place, such as the root layout, with fixed `@id`s (`https://your-site/#organization`, `https://your-site/#website`), and take their name, phone, logo and profiles from one setting.",
  ],
  // An @id identifies a node, so other nodes and pages can point at it.
  // https://www.w3.org/TR/json-ld11/#node-identifiers
  "site-identity-no-id": [
    "SCHEMA-02",
    "low",
    n => `${n} page(s) describe the site's organization or website without an @id`,
    "These pages give an Organization (or business) or WebSite node with no `@id`, though it carries the name the site's node with an `@id` has, or appears the same way on other pages. JSON-LD tells nodes apart by their `@id`: without one, each page's copy is a separate node that nothing else can point at, so an article's `publisher` or the WebSite's `publisher` can't name it, and nothing ties the copies on different pages together. Google doesn't require an `@id`, so no rich result depends on it.",
    "Give the node a fixed, absolute `@id`, the same on every page (`https://your-site/#organization`, `https://your-site/#website`), and output it from one place such as the root layout.",
  ],
  "schema-id-undefined": [
    "SCHEMA-02",
    "low",
    n => `${n} page(s) point at a structured-data @id that no crawled page describes`,
    'Structured data on these pages refers to a node by its `@id` alone, such as `"publisher": { "@id": "https://your-site/#organization" }`, but no page the crawl read has a node with that `@id`, so there\'s no name, logo or other detail behind the reference. A relative `@id` is a common cause: `#organization` is read against the page it\'s on, so on `/blog/post/` it names `/blog/post/#organization`, not the home page\'s node. Only an `@id` with a `#` part on this site is judged, when the page it belongs to was crawled and the crawl read every page it found (no --max cut-off, --include or --exclude).',
    "Point the reference at the `@id` the node really has, written in full (`https://your-site/#organization`), or add a node with that `@id` from the root layout, so every page has it.",
  ],
};

// Takes a whole tag or just the attribute text after its name.
const attr = (tag, name) => attrs(tag)[name] ?? null;
const strip = h => h.replace(/<(script|style|noscript|template|svg|textarea)\b[\s\S]*?<\/\1>|<!--[\s\S]*?-->/gi, " ");
const SEG = new Intl.Segmenter(undefined, { granularity: "word" });
const wordCount = h => [...SEG.segment(h.replace(/<[^>]+>/g, " "))].filter(s => s.isWordLike).length;

// Index just past the matching end tag, or -1. Optional end tags aren't inferred, so an element left open is skipped;
// a real parser would fix that.
function elementEnd(html, i, tag) {
  const re = new RegExp(`<(/?)${tag}\\b[^>]*>`, "gi");
  re.lastIndex = i;
  let depth = 0;
  for (let m; (m = re.exec(html));)
    if (!m[1]) depth++;
    else if (--depth === 0) return re.lastIndex;
  return -1;
}
// [start, end] of each element whose start tag passes test, outermost only.
function regions(html, test) {
  const out = [];
  for (const m of html.matchAll(/<([a-z][\w-]*)\b[^>]*>/gi)) {
    if ((out.length && m.index < out[out.length - 1][1]) || !test(m[0])) continue;
    const end = elementEnd(html, m.index, m[1]);
    if (end > 0) out.push([m.index, end]);
  }
  return out;
}

// ---------- links in user content (CONTENT-11) ----------
// Only documented comment markup counts: WordPress's comment template and schema.org Comment in Microdata or RDFa.
// A bare "comment" class doesn't (code highlighters use it), nor do forums or reviews a site may write itself.
const UGC_CLASS = /^(comments-area|comment-list|commentlist|comment-body|comment-content)$/;
const ugcArea = tag =>
  /comment/i.test(tag) &&
  (/^(comments|comment-\d+)$/.test(attr(tag, "id") || "") ||
    (attr(tag, "class") || "").split(/\s+/).some(c => UGC_CLASS.test(c)) ||
    `${attr(tag, "itemtype") || ""} ${attr(tag, "typeof") || ""}`
      .split(/\s+/)
      .some(t => /(^|[\/#:])(Comment|UserComments)$/.test(t)));
// Links there without rel ugc, nofollow or sponsored. body is the page body without scripts.
export const ugcLinks = body =>
  regions(body, ugcArea)
    .flatMap(([s, e]) => [...body.slice(s, e).matchAll(/<a\b[^>]*>/gi)].map(m => m[0]))
    .filter(a => !/\b(ugc|nofollow|sponsored)\b/i.test(attr(a, "rel") || ""))
    .map(a => attr(a, "href")?.trim())
    .filter(Boolean);

// ---------- affiliate links (CONTENT-11) ----------
// Affiliate networks' link hosts (a local list) and Amazon with its associate tag.
const AFFILIATE =
  /(?:^|\.)(?:amzn\.to|amzn\.eu|awin1\.com|shareasale\.com|shrsl\.com|linksynergy\.com|anrdoezrs\.net|dpbolvw\.net|jdoqocy\.com|kqzyfj\.com|tkqlhce\.com|sjv\.io|pxf\.io|7eer\.net|ojrq\.net|prf\.hn|skimresources\.com|redirectingat\.com|viglink\.com|clickbank\.net|avantlink\.com|pntra\.com|pntrs\.com|gopjn\.com|tradedoubler\.com|webgains\.com|rover\.ebay\.com)$/i;
const affiliate = h => {
  const x = URL.canParse(h) ? new URL(h) : null;
  return (
    !!x &&
    /^https?:$/.test(x.protocol) &&
    (AFFILIATE.test(x.hostname) || (/(?:^|\.)amazon\.[a-z.]+$/i.test(x.hostname) && x.searchParams.has("tag")))
  );
};
/** Hrefs of affiliate links without rel sponsored or nofollow. body is the page body without scripts. */
export const affiliateLinks = body =>
  [...body.matchAll(/<a\b[^>]*>/gi)]
    .map(m => attrs(m[0]))
    .filter(a => !/\b(?:sponsored|nofollow)\b/i.test(a.rel || "") && affiliate((a.href || "").trim()))
    .map(a => a.href.trim());

// ---------- back-button hijacking (CONTENT-11) ----------
// One inline script that changes history with no user event in it (so on load or a timer) and whose popstate handler
// navigates within its first 400 characters, a local window.
const PUSH = /\bhistory\s*\.\s*(pushState|replaceState)\s*\(/,
  POP = /\baddEventListener\s*\(\s*["'`]popstate["'`]|\bonpopstate\s*=/;
const AWAY = /\blocation\s*(?:\.\s*href\s*)?=(?!=)|\blocation\s*\.\s*(?:replace|assign)\s*\(/;
const USER =
  /\baddEventListener\s*\(\s*["'`](?:click|submit|change|input|keydown|keyup|keypress|mousedown|mouseup|pointerdown|pointerup|touchstart|touchend)["'`]|\bon(?:click|submit|change|input|keydown|keyup|mousedown|pointerdown|touchstart)\s*=|\.on\(\s*["'](?:click|submit|change)|\.(?:click|submit|change)\(\s*function/;
export function backTrap(html) {
  for (const [, a, js] of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
    if (
      /\ssrc\s*=/i.test(a) ||
      !/^((text|application)\/(x-)?(java|ecma)script|module)?$/i.test((attr(a, "type") || "").trim())
    )
      continue;
    const push = PUSH.exec(js),
      pop = POP.exec(js);
    if (push && pop && !USER.test(js) && AWAY.test(js.slice(pop.index, pop.index + 400)))
      return `an inline script calls history.${push[1]} with no click, and sends the visitor to another page on Back (popstate)`;
  }
  return null;
}

// ---------- # addresses (REND-06) ----------
// Google ignores fragments and can't reliably resolve views routed after a #. <meta name="fragment"> is the retired
// AJAX crawling scheme's. Views count from two links, a local line.
// https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics
// https://developers.google.com/search/docs/specialty/ecommerce/pagination-and-incremental-page-loading
// https://developers.google.com/search/blog/2017/12/rendering-ajax-crawling-pages
const PAGE_HASH = /^#!?\/?(?:page|pg|paged)[=\/]\d+\/?$/i,
  VIEW_HASH = /^#(?:!\/?|\/)[^\s/]/;
export function hashRoutes(html) {
  const h = strip(html),
    frags = [
      ...new Set(
        [...h.matchAll(/<a\b[^>]*>/gi)]
          .map(m => (attr(m[0], "href") || "").trim())
          // Own pages only: another site's #/ or a PDF's #page= isn't this site's routing.
          .filter(x => x.includes("#") && !/^(?:[a-z][a-z\d+.-]*:|\/\/)/i.test(x) && !FILE_EXT.test(x.split("#")[0]))
          .map(x => x.slice(x.indexOf("#"))),
      ),
    ];
  const pages = frags.filter(f => PAGE_HASH.test(f)),
    views = frags.filter(f => VIEW_HASH.test(f)),
    eg = list => `(${list.slice(0, 2).join(", ")})`;
  if (pages.length) return `page numbers after a # ${eg(pages)}`;
  if (views.length >= 2) return `links to views after a # ${eg(views)}`;
  if ([...h.matchAll(/<meta\b[^>]*>/gi)].some(m => (attr(m[0], "name") || "").toLowerCase() === "fragment"))
    return '<meta name="fragment"> (the AJAX crawling scheme Google retired)';
  return null;
}

// ---------- the whole page hidden until a script runs (PERF-03) ----------
// Anti-flicker snippets hide the page until the testing script runs or a timeout ends. Google Optimize, whose snippet
// adds async-hide, shut down on 30 Sep 2023.
// https://developer.chrome.com/docs/modern-web-guidance/guides/performance/flicker-free-client-side-ab-testing
// https://support.google.com/analytics/answer/12979939
const HIDES = /\b(opacity\s*:\s*0(?![.\d])|visibility\s*:\s*hidden)/i;
export function antiFlicker(html) {
  const h = html.replace(/<!--[\s\S]*?-->/g, " ");
  for (const [, a, js] of h.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
    if (/\ssrc\s*=/i.test(a)) continue;
    const ms = /['"]async-hide['"]\s*,\s*['"]\w+['"]\s*,\s*(\d+)/.exec(js)?.[1];
    if (ms || (/async-hide/.test(js) && /\.hide\s*=/.test(js)))
      return {
        optimize: true,
        detail: `Google Optimize's anti-flicker snippet (async-hide)${ms ? `, up to ${ms} ms` : ""}`,
      };
    if (/\bhide_element\s*=\s*['"]body['"]/.test(js)) {
      const t = /\bsettings_tolerance\s*=\s*(\d+)/.exec(js)?.[1];
      return { optimize: false, detail: `VWO's snippet hides the body${t ? `, up to ${t} ms` : ""}` };
    }
  }
  const says = (el, rule) => ({
    optimize: false,
    detail: `an inline style hides <${el.toLowerCase()}> (${rule.toLowerCase().replace(/\s*:\s*/, " ")})`,
  });
  for (const [, css] of h.matchAll(/<style\b[^>]*>([\s\S]*?)<\/style>/gi))
    for (const [, el, rules] of css.matchAll(/(?:^|[}\s,;])(html|body)\s*\{([^}]*)/gi)) {
      const m = HIDES.exec(rules);
      if (m) return says(el, m[1]);
    }
  for (const [tag, el] of h.matchAll(/<(html|body)\b[^>]*>/gi)) {
    const m = HIDES.exec(attr(tag, "style") || "");
    if (m) return says(el, m[1]);
  }
  return null;
}

// ---------- paid text sent in full (REND-06) ----------
// Google's paywall markup: isAccessibleForFree false, with hasPart elements marked the same and a .class cssSelector.
// https://developers.google.com/search/docs/appearance/structured-data/paywalled-content
const paid = v => v === false || /^false$/i.test(String(v ?? ""));
export function paywallLeak(body, nodes) {
  const classes = new Set(),
    walk = (o, d) => {
      if (!o || typeof o !== "object" || d > 12) return;
      if (paid(o.isAccessibleForFree))
        for (const part of [].concat(o.hasPart ?? []))
          if (part && paid(part.isAccessibleForFree))
            for (const s of [].concat(part.cssSelector ?? []))
              if (typeof s === "string" && /^\.[\w-]+$/.test(s.trim())) classes.add(s.trim().slice(1));
      Object.values(o).forEach(x => walk(x, d + 1));
    };
  nodes.forEach(n => walk(n, 0));
  if (!classes.size) return null;
  const has = tag => (attr(tag, "class") || "").split(/\s+/).some(c => classes.has(c));
  const words = regions(body, tag => /class/i.test(tag) && has(tag)).reduce(
    (n, [s, e]) => n + wordCount(body.slice(s, e)),
    0,
  );
  return words >= PAID_WORDS ? { selector: [...classes].map(c => "." + c).join(", "), words } : null;
}

// ---------- data-nosnippet (AI-01) ----------
// Google reads data-nosnippet only on span, div and section, and one left open runs to the end of the page. Returns
// the HTML without those elements, and the other tags that carry it.
// https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag
export function snippetBlocks(html) {
  const on = new Set();
  let kept = "",
    from = 0;
  for (const m of html.matchAll(/<([a-z][\w-]*)\b[^>]*\bdata-nosnippet\b[^>]*>/gi)) {
    if (m.index < from || attr(m[0], "data-nosnippet") === null) continue;
    const t = m[1].toLowerCase();
    if (!/^(span|div|section)$/.test(t)) {
      on.add(t);
      continue;
    }
    const end = elementEnd(html, m.index, t);
    kept += html.slice(from, m.index) + " ";
    from = end < 0 ? html.length : end;
  }
  return { kept: kept + html.slice(from), on: [...on] };
}

// ---------- head tags after the head ends (REND-08) ----------
// The head ends where Google ends it (headEndOf): at </head>, <body> or the first element a head can't hold.
// When nothing ends it (at < 0), no tag can be called late.
export function lateHead(html, at = headEndOf(html).at) {
  if (at < 0) return [];
  const found = new Set();
  for (const [tag, name] of strip(html.slice(at)).matchAll(/<(title|meta|link)\b[^>]*>/gi)) {
    const t = name.toLowerCase(),
      n = (attr(tag, "name") || "").toLowerCase(),
      rel = (attr(tag, "rel") || "").toLowerCase().split(/\s+/);
    if (t === "title") found.add("title");
    else if (t === "meta" && n === "description") found.add("description");
    else if (t === "meta" && (n === "robots" || n === "googlebot")) found.add("robots");
    else if (t === "link" && rel.includes("canonical")) found.add("canonical");
    else if (t === "link" && rel.includes("alternate") && attr(tag, "hreflang")) found.add("hreflang");
  }
  return ["title", "description", "canonical", "robots", "hreflang"].filter(x => found.has(x));
}

// ---------- the site's identity (SCHEMA-02) ----------
// The most common value and its count, or [] when there's none or a tie.
const tally = list => {
  const m = new Map();
  for (const k of list) m.set(k, (m.get(k) || 0) + 1);
  const [[top, n] = [], [, next] = []] = [...m].sort((a, b) => b[1] - a[1]);
  return n > (next ?? 0) ? [top, n] : [];
};
// A relative @id ("#organization") resolves against the page it's on, so it names a different node on each page.
// https://www.w3.org/TR/json-ld11/#iris
const idOf = (id, page) => {
  if (typeof id !== "string" || !id.trim()) return null;
  for (const base of [undefined, page])
    try {
      return new URL(id.trim(), base).href;
    } catch {}
  return id.trim();
};
const nameOf = s => (typeof s === "string" && s.trim() ? s.replace(/\s+/g, " ").trim() : null);
const KINDS = [
  ["org", "Organization"],
  ["site", "WebSite"],
];
const notes = () => {
  const out = new Map();
  return { out, note: (url, s) => out.set(url, out.has(url) ? `${out.get(url)}; ${s}` : s) };
};
const list = x => [].concat(x ?? []);
// An ImageObject's @id first, so a logo given in full on one page and by reference on another is one logo.
const urlIn = (v, page) => {
  const x = list(v)[0],
    s = typeof x === "string" ? x : (x?.["@id"] ?? x?.url ?? x?.contentUrl);
  return typeof s === "string" && s.trim() ? idOf(s, page) : null;
};
// A phone number compares on its last 7 digits, so +44 113 496 0000 and 0113 496 0000 are one number.
/** @type {[string, (v: any, page: string) => any, (mine: string, theirs: string, id: string) => string][]} */
const DETAILS = [
  [
    "telephone",
    v => {
      const s = list(v).find(x => typeof x === "string"),
        d = s ? s.replace(/\D/g, "") : "";
      return d.length >= 7 && [d.slice(-7), s.trim()];
    },
    (mine, theirs, id) => `telephone “${mine}” for ${id}, where other pages say “${theirs}”`,
  ],
  [
    "logo",
    (v, page) => (u => u && [u, u])(urlIn(v, page)),
    (mine, theirs, id) => `logo ${mine} for ${id}, where other pages use ${theirs}`,
  ],
  [
    "sameAs",
    v => {
      const l = list(v).filter(s => typeof s === "string" && s.trim());
      const k = [...new Set(l.map(s => s.trim().toLowerCase().replace(/\/+$/, "")))].sort().join(" ");
      return k && [k, k];
    },
    (mine, theirs, id) => {
      const a = mine.split(" "),
        b = theirs.split(" "),
        gone = b.find(x => !a.includes(x));
      return gone
        ? `sameAs for ${id} leaves out ${gone}, which other pages list`
        : `sameAs for ${id} adds ${a.find(x => !b.includes(x))}, which other pages don't list`;
    },
  ],
];
const term = t =>
  String(t)
    .trim()
    .replace(/^(?:https?:\/\/schema\.org\/|schema:)/, "");
// Organization and Plumber fit (one is a subtype of the other); Organization and Person don't.
const fits = (a, b) => a.every(x => b.some(y => isA(x, y) || isA(y, x)));
// pages: [{ url, org: [{ id, name, telephone, logo, sameAs }], site: [same], typed: [{ id, types }] }]; url -> detail.
// The site's @id is the one most pages use, and each @id is held to what most pages give. Nodes without an @id or the
// site's name are other organizations (a partner, a client): one can't be told from two, so they're not flagged.
export function identityDrift(pages) {
  const { out, note } = notes();
  for (const [kind, label] of KINDS) {
    const nodes = pages.map(p => p[kind].map(x => ({ ...x, id: idOf(x.id, p.url), name: nameOf(x.name) })));
    const [id, onPages] = tally(nodes.flatMap(ns => [...new Set(ns.map(x => x.id).filter(Boolean))]));
    const [name] = tally(nodes.flatMap(ns => [...new Set(ns.filter(x => x.id === id && x.name).map(x => x.name))]));
    if (id && onPages >= 2)
      nodes.forEach((ns, i) => {
        if (ns.some(x => x.id === id && (!name || !x.name || x.name === name))) return;
        const renamed = ns.find(x => x.id === id),
          moved = name && ns.find(x => x.id && x.name === name);
        if (renamed) note(pages[i].url, `${label} name “${renamed.name}” for ${id}, where other pages say “${name}”`);
        else if (moved) note(pages[i].url, `${label} @id ${moved.id}, where other pages use ${id}`);
      });
    for (const did of new Set(nodes.flat().map(x => x.id))) {
      if (!did) continue;
      for (const [field, read, say] of DETAILS) {
        const got = nodes.map((ns, i) =>
          ns
            .filter(x => x.id === did && x[field] != null)
            .map(x => read(x[field], pages[i].url))
            .filter(Boolean),
        );
        const [top] = tally(got.flatMap(g => [...new Set(g.map(([k]) => k))]));
        if (!top) continue;
        const theirs = got.flat().find(([k]) => k === top)[1];
        got.forEach((g, i) => {
          if (g.length && !g.some(([k]) => k === top)) note(pages[i].url, `${label} ${say(g[0][1], theirs, did)}`);
        });
      }
    }
  }
  const ids = new Set(pages.flatMap(p => [...p.org, ...p.site].map(x => idOf(x.id, p.url)).filter(Boolean)));
  const typed = pages.map(p => (p.typed || []).map(x => ({ id: idOf(x.id, p.url), types: x.types.map(term) })));
  for (const did of ids) {
    const sets = typed.map(ts => [...new Set(ts.filter(x => x.id === did).map(x => [...x.types].sort().join(", ")))]);
    const [top] = tally(sets.flat());
    if (!top) continue;
    const want = top.split(", ");
    sets.forEach((s, i) => {
      if (s.length && !s.some(k => fits(k.split(", "), want) && fits(want, k.split(", "))))
        note(pages[i].url, `@id ${did} has @type ${s[0]} here, where other pages give ${top}`);
    });
  }
  return out;
}

/** The site's Organization and WebSite nodes that have no @id, url -> detail. A node is the site's when it carries the
 *  name the site's nodes with an @id have, or has its name (or none) on two or more pages. pages as identityDrift's. */
export function identityNoId(pages) {
  const { out, note } = notes();
  for (const [kind, label] of KINDS) {
    const nodes = pages.map(p => p[kind].map(x => ({ id: idOf(x.id, p.url), name: nameOf(x.name) })));
    const [site] = tally(nodes.flatMap(ns => [...new Set(ns.filter(x => x.id && x.name).map(x => x.name))]));
    const bare = nodes.map(ns => [...new Set(ns.filter(x => !x.id).map(x => x.name ?? ""))]),
      count = new Map();
    for (const k of bare.flat()) count.set(k, (count.get(k) || 0) + 1);
    bare.forEach((ks, i) => {
      const k = ks.find(k => k === site || count.get(k) >= 2);
      if (k != null) note(pages[i].url, `${label}${k ? ` “${k}”` : ""} has no @id`);
    });
  }
  return out;
}

/** The @ids that nodes describe (an @id plus more) and bare references ({ "@id" } alone), at any depth, as written. */
export function schemaIds(nodes) {
  const declared = new Set(),
    refs = new Set(),
    seen = new Set();
  const walk = (o, d) => {
    if (!o || typeof o !== "object" || d > 12 || seen.has(o)) return;
    seen.add(o);
    if (!Array.isArray(o) && typeof o["@id"] === "string")
      (Object.keys(o).some(k => k !== "@id") ? declared : refs).add(o["@id"]);
    Object.values(o).forEach(x => walk(x, d + 1));
  };
  nodes.forEach(n => walk(n, 0));
  return { declared: [...declared], refs: [...refs] };
}

/** References on judged pages to an on-site @id with a #part that no page describes, url -> detail. Blank nodes, plain
 *  page URLs and any @id on a page the crawl didn't read are skipped. pages: [{ url, judged, declared, refs }]. */
export function undefinedIds(pages, { onSite, crawled }) {
  const iri = (id, url) => (typeof id === "string" && !id.trim().startsWith("_:") ? idOf(id, url) : null);
  const known = new Set(pages.flatMap(p => p.declared.map(id => iri(id, p.url))));
  const out = new Map();
  for (const p of pages) {
    if (!p.judged) continue;
    const miss = [...new Set(p.refs.map(id => iri(id, p.url)))].filter(
      h => h && URL.canParse(h) && new URL(h).hash.length > 1 && onSite(h) && crawled(h.split("#")[0]) && !known.has(h),
    );
    if (miss.length)
      out.set(
        p.url,
        `no crawled page describes ${miss.slice(0, 3).join(", ")}${miss.length > 3 ? ` and ${miss.length - 3} more` : ""}`,
      );
  }
  return out;
}
