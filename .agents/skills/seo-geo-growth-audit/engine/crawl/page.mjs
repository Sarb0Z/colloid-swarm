// @ts-check
// Reads one crawled page into the record the checks use. site.toCrawl and site.sitemapHreflang are functions because
// the public origin can change mid-crawl.
import {
  blankComments,
  CLIENT_ROUTER,
  NOSPACE_RUN,
  attrs,
  capsOf,
  ctx,
  deepHas,
  headEndOf,
  jsonLdNodes,
  norm,
  refreshOf,
  sectionsOf,
  stripNonContent,
  tagsOf,
  textOf,
  typesOf,
  wordsOf,
} from "../lib/html.mjs";
import { clean, urlOr } from "./fetch.mjs";
import { canonicalsOf, relIs } from "./canonical.mjs";
import { RETIRED, KEPT, SHOP_FIELDS } from "./catalog.mjs";
import { trustFeatures } from "../checks/trust.mjs";
import { agentFeatures, bingAiRules } from "../checks/agents.mjs";
import { writingText, writingFeatures } from "../checks/writing.mjs";
import { linkHreflang, mergeHreflang, languageFeatures } from "../checks/hreflang.mjs";
import { insecureResources } from "../checks/technical.mjs";
import { errorTraceOf } from "../checks/serving.mjs";
import {
  ugcLinks,
  affiliateLinks,
  backTrap,
  hashRoutes,
  antiFlicker,
  paywallLeak,
  lateHead,
  schemaIds,
  snippetBlocks,
} from "../checks/page.mjs";
import { fragmentLinks } from "../checks/crawl.mjs";
import {
  analyticsTwice,
  googleTags,
  secretsIn,
  hiddenLinks,
  aiInstructions,
  localAddresses,
  previewAddresses,
  appPromo,
} from "../checks/hygiene.mjs";
import {
  SUPERSEDED,
  placeholderIn,
  merchantProblems,
  sellsWithOffer,
  reviewEventProblems,
  authorProblems,
} from "../checks/schema.mjs";
import { isBusinessType, isLocalBusinessType, isSchemaA } from "../lib/business.mjs";
import { mainWords as pickMainWords } from "../keyword-ideas.mjs";
import { lazySrc, hintsOf, domShape, htmlImages, unsizedEmbeds } from "../checks/media.mjs";
import {
  obsoleteMore,
  keywordUse,
  isGuide,
  newestDate,
  yearAhead,
  pageDates,
  fakeContact,
  PLACEHOLDER_IMG,
  unrenderedMarkup,
  placeholderText,
  wordpressStarter,
} from "../checks/content.mjs";
import { localFeatures } from "../checks/local.mjs";
import { googleRobots, LOAD_MORE, LANG_ATTR } from "./light.mjs";
export { agentRule, readLight } from "./light.mjs";

// Navigation only a script performs: routerLink, data-href or data-url, an onclick naming an address, or a javascript:
// href naming one. Google follows only <a href> URLs, so these addresses aren't crawled from here. A toggle, a jump
// target (<a name>, <a id>) or a handler that names no address isn't navigation.
// https://developers.google.com/search/docs/crawling-indexing/links-crawlable
const SCRIPT_NAV =
    /<([a-z][\w-]*)\b([^>]*\b(?:onclick|routerlink|data-href|data-url)\b[^>]*|[^>]*\bhref\s*=\s*["']?\s*javascript:[^>]*)>/gi,
  ADDRESS = /['"`]((?:https?:\/\/|\/)[^'"`\s<>]*)['"`]/;
/** The http(s) addresses a page's script-only links point at, one per element. */
function scriptLinksOf(body, base) {
  const out = [];
  for (const m of body.matchAll(SCRIPT_NAV)) {
    const a = attrs(`<${m[1]} ${m[2]}>`);
    if (m[1].toLowerCase() === "a" && a.href && !/^\s*(?:#|javascript:)/i.test(a.href)) continue; // a real link
    const to =
      a.routerlink ??
      a["data-href"] ??
      a["data-url"] ??
      ADDRESS.exec(a.onclick || "")?.[1] ??
      (/^\s*javascript:/i.test(a.href || "") ? ADDRESS.exec(a.href)?.[1] : undefined);
    const x = typeof to === "string" && to.trim() ? urlOr(to.trim(), base) : null;
    if (x && /^https?:$/.test(x.protocol)) out.push(x.href);
  }
  return out;
}
// Consent managers have to run before anything else, so a blocking script from one is fine.
const CONSENT_HOST =
  /(^|\.)(cookiebot\.(com|eu)|cookielaw\.org|onetrust\.com|usercentrics\.eu|privacy-center\.org|iubenda\.com|cookieyes\.com|termly\.io|osano\.com)$/i;
// The page's own words, without the menus, header, footer and aside: <main>, or the body without them, whichever holds
// more, since a streamed page keeps its content in hidden blocks outside <main>. A short page also gets its words
// outside the H1, and whether a form control, a player, a frame or 3+ images do its job without words (no-own-text).
// body: the page's body when it has a <main>, else null (mainHtml is then the body without them already).
const CHROME = /<(header|nav|footer|aside)\b[\s\S]*?<\/\1>/gi;
/** @returns {{ mainWords: number, mainProse: number | null, mainMedia: boolean }} */
export function ownWordsOf(mainCount, mainHtml, body) {
  if (mainCount >= 150) return { mainWords: mainCount, mainProse: null, mainMedia: false };
  const rest = body ? body.replace(CHROME, " ") : "",
    restCount = rest ? wordsOf(textOf(rest)).length : 0,
    own = restCount > mainCount ? rest : mainHtml;
  return {
    mainWords: Math.max(mainCount, restCount),
    mainProse: wordsOf(textOf(own.replace(/<h1\b[\s\S]*?<\/h1>/gi, " "))).length,
    mainMedia:
      /<(input|select|textarea|video|audio|iframe|canvas|object|embed)\b/i.test(own) ||
      (own.match(/<img\b/gi) || []).length >= 3,
  };
}

// xRobotsLines: the X-Robots-Tag lines kept apart, when crawlOne (crawl/queue.mjs) read them raw.
export function analyze(url, html, headers, xRobotsLines, site) {
  const { start: START, startOrigin: START_ORIGIN, banned: BANNED, verify: VERIFY, toCrawl, sitemapHreflang } = site;
  // Google ignores comments; the secret and AI-text scans still read the raw page.
  const raw = html;
  html = blankComments(html);
  const headEnd = html.search(/<\/head>/i);
  const head = headEnd > 0 ? html.slice(0, headEnd) : html;
  const headStop = headEndOf(html); // where Google stops reading the head
  const bodyStart = html.search(/<body\b/i);
  const bodyRaw = bodyStart >= 0 ? html.slice(bodyStart) : html;
  const body = stripNonContent(bodyRaw);
  const text = textOf(body);
  const words = wordsOf(text).length;
  // Next.js 15.2+ can stream metadata into <body> for non-bot visitors, so metas after the head count too. Only what
  // follows the head is read: </head> and <body> are optional, and minifiers drop them.
  const tailStart = Math.max(head.length, bodyStart);
  const metas = [
    ...tagsOf(head, "meta"),
    ...tagsOf(tailStart === bodyStart ? body : stripNonContent(html.slice(tailStart)), "meta"),
  ];
  const meta = n => metas.find(m => (m.name || m.property || "").toLowerCase() === n)?.content;
  const titleM = head.match(/<title\b[^>]*>([\s\S]*?)<\/title>/i) || body.match(/<title\b[^>]*>([\s\S]*?)<\/title>/i);
  const titleCount = (stripNonContent(head).match(/<title\b/gi) || []).length; // an inline SVG's <title> isn't one, nor is a script's
  const allMetas = tagsOf(html, "meta"),
    headLinks = tagsOf(head, "link");
  const googleHeadLinks =
    headStop.at < 0
      ? tagsOf(html, "link")
      : headStop.at === head.length
        ? headLinks
        : tagsOf(html.slice(0, headStop.at), "link");
  let bodyLinks;
  const bodyLinksOf = () => (bodyLinks ??= tagsOf(body, "link"));
  const robotsTags = allMetas.filter(m => ["robots", "googlebot"].includes((m.name || "").toLowerCase())); // Google honours robots meta in <body> too
  const robotsMeta = robotsTags
    .map(m => m.content || "")
    .join(",")
    .toLowerCase();
  const xRobots = (headers.get("x-robots-tag") || "").toLowerCase();
  const headerLines = xRobotsLines?.length ? xRobotsLines : [xRobots];
  const metaRules = robotsTags.flatMap(m => googleRobots(m.content)),
    headerRules = headerLines.flatMap(l => googleRobots(l)),
    directives = [...metaRules, ...headerRules];
  // Bing reads robots and bingbot tags, and unprefixed and bingbot: header rules.
  // https://www.bing.com/webmasters/help/robots-meta-tags-and-attributes-that-bing-supports-5198d240
  const bingNoindex = [
    ...allMetas.filter(m => /^(robots|bingbot)$/i.test(m.name || "")).map(m => m.content),
    ...headerLines,
  ].some(s => googleRobots(s, "bingbot").includes("noindex"));
  const hreflang = googleHeadLinks
    .filter(l => (l.rel || "").toLowerCase().split(/\s+/).includes("alternate") && l.hreflang && l.href)
    .map(l => ({ lang: l.hreflang, href: l.href }));
  // Render-blocking: head scripts without async, defer or type="module" (other types don't run, and browsers skip
  // nomodule), except consent managers', and stylesheets for every screen. Comments hide old IE shims, and <noscript>
  // holds the fallbacks of stylesheets loaded later, so both are stripped.
  const headOnly = (headEnd > 0 ? html.slice(0, headEnd) : bodyStart > 0 ? html.slice(0, bodyStart) : "").replace(
    /<!--[\s\S]*?-->|<noscript\b[\s\S]*?<\/noscript>/gi,
    " ",
  );
  const blockingJs = tagsOf(headOnly, "script")
    .filter(
      s =>
        s.src &&
        !["async", "defer", "nomodule"].some(k => k in s) &&
        /^((text|application)\/(x-)?(java|ecma)script)?$/i.test((s.type || "").trim()) &&
        !CONSENT_HOST.test(urlOr(s.src, url)?.hostname || ""),
    )
    .map(s => s.src);
  const blockingCss = tagsOf(headOnly, "link").filter(l => {
    const rel = (l.rel || "").toLowerCase().split(/\s+/);
    return (
      rel.includes("stylesheet") &&
      !rel.includes("alternate") &&
      !("disabled" in l) &&
      /^(all|screen)?$/i.test((l.media || "").trim())
    );
  }).length;
  // The favicon links Google reads, with the body as the fallback.
  // https://developers.google.com/search/docs/appearance/favicon-in-search
  const iconsIn = links =>
    links
      .filter(
        l =>
          l.href &&
          (l.rel || "")
            .toLowerCase()
            .split(/\s+/)
            .some(r => ["icon", "apple-touch-icon", "apple-touch-icon-precomposed"].includes(r)),
      )
      .map(l => l.href);
  const headIcons = iconsIn(headLinks),
    icons = headIcons.length ? headIcons : iconsIn(bodyLinksOf());
  // An empty H1 (a slot a script fills, a leftover tag) names nothing, so it isn't a heading; a logo with alt text is.
  const headingTags = [...body.matchAll(/<h([1-6])\b[^>]*>([\s\S]*?)<\/h\1>/gi)],
    emptyH1 = m => m[1] === "1" && !textOf(m[2]) && !/<img\b[^>]*\salt\s*=\s*["']?\s*[^\s"'>]/i.test(m[2]);
  const headings = headingTags
    .filter(m => !emptyH1(m))
    .map(m => ({
      level: +m[1],
      text: textOf(m[2]),
    }));
  const anchors = [...body.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a>/gi)].map(m => {
    const a = attrs("<a " + m[1] + ">");
    return { href: a.href, text: textOf(m[2]), rel: a.rel };
  });
  const imgs = tagsOf(body, "img");
  const { nodes, errors } = jsonLdNodes(html);
  const types = [...new Set(nodes.flatMap(typesOf))];
  // Microdata (itemtype) and RDFa (typeof) types: "https://schema.org/Product" and "schema:Product" read as Product.
  const schemaOther = [
    ...new Set(
      [...stripNonContent(html).matchAll(/<[a-z][\w-]*\s[^>]*(?:itemtype|typeof)\s*=[^>]*>/gi)]
        .flatMap(m => {
          const a = attrs(m[0]);
          return `${a.itemtype || ""} ${a.typeof || ""}`.trim().split(/\s+/);
        })
        .map(t => t.replace(/^.*[\/#:]/, ""))
        .filter(Boolean),
    ),
  ];
  // Top-level field names per type, merged across blocks, so a later crawl can tell which fields went missing.
  const schemaProps = {};
  for (const n of nodes)
    for (const t of typesOf(n))
      schemaProps[t] = [
        ...new Set([...(schemaProps[t] || []), ...Object.keys(n).filter(k => !k.startsWith("@"))]),
      ].sort();
  const faqQs = nodes
    .filter(n => typesOf(n).includes("FAQPage"))
    .flatMap(n => [].concat(n.mainEntity || []))
    .map(q => q && q.name)
    .filter(Boolean);
  const crumbs = nodes
    .filter(n => typesOf(n).includes("BreadcrumbList"))
    .flatMap(n => [].concat(n.itemListElement || []))
    .map(i => i && (typeof i.item === "string" ? i.item : i.item && (i.item["@id"] || i.item.url)))
    .filter(Boolean);
  const hasRating = nodes.some(n =>
    deepHas(n, o => "aggregateRating" in o || typesOf(o).some(t => t === "AggregateRating" || t === "Review")),
  );
  // Matched at any depth, as schema-check.mjs does; a `top` type (Occupation) only when not nested.
  const uses = r => (r.top ? types.includes(r.type) : nodes.some(n => deepHas(n, o => typesOf(o).includes(r.type))));
  const deprecated = RETIRED.filter(uses).map(r => r.type),
    kept = KEPT.filter(uses).map(r => r.type);
  // Code samples and form hints show example details on purpose.
  const proseHtml = body.replace(/<(pre|code|kbd|samp|textarea|form)\b[\s\S]*?<\/\1\s*>/gi, " "),
    prose = textOf(proseHtml);
  const shownFields = [
    ["title", titleM ? textOf(titleM[1]) : null],
    ["description", meta("description")],
    ...headings.filter(h => h.level === 1).map(h => ["H1", h.text]),
  ];
  const MAIN = /<main\b[^>]*>([\s\S]*?)<\/main>/i,
    mainM = body.match(MAIN),
    mainOf = b => (mainM ? (b.match(MAIN)?.[1] ?? "") : b.replace(/<(header|nav|footer|aside)\b[\s\S]*?<\/\1>/gi, " "));
  const mainHtml = mainOf(body);
  const mainText = textOf(mainHtml),
    mw = wordsOf(mainText.toLowerCase());
  // Followed links only: Google generally doesn't follow nofollow, ugc or sponsored ones.
  const mainHrefs = [...mainHtml.matchAll(/<a\b([^>]*)>/gi)]
    .map(m => attrs("<a " + m[1] + ">"))
    .filter(a => !/\b(nofollow|ugc|sponsored)\b/i.test(a.rel || ""))
    .map(a => a.href)
    .filter(Boolean);
  let shingles = null;
  if (mw.length >= 50) {
    shingles = new Set();
    for (let i = 0; i + 5 <= mw.length; i++) shingles.add(mw.slice(i, i + 5).join(" "));
  }
  // Phone and street address from local business schema (LOCAL-05). Organization, Corporation, online-only businesses
  // and Service aren't local.
  const nap = [
    ...new Map(
      nodes
        .filter(n => typesOf(n).some(isLocalBusinessType))
        .flatMap(n => [
          ...[]
            .concat(n.telephone || [])
            .filter(t => typeof t === "string" && t.replace(/\D/g, "").length >= 7)
            .map(value => ({ kind: "phone", value })),
          ...[]
            .concat(n.address || [])
            .map(a => (typeof a === "string" ? a : a?.streetAddress))
            .filter(s => typeof s === "string" && norm(s))
            .map(value => ({ kind: "street address", value })),
        ])
        .map(f => [f.kind + f.value, f]),
    ).values(),
  ];
  // Merchant listing fields (SHOP-05).
  // https://developers.google.com/search/docs/appearance/structured-data/merchant-listing
  const products = nodes
    .filter(n => typesOf(n).includes("Product"))
    .map(n => {
      const offers = [].concat(n.offers || []).filter(o => o && typeof o === "object");
      const orgHas = key => nodes.some(o => typesOf(o).some(isBusinessType) && o[key]);
      const prices = offers
        .map(o => o.price ?? o.lowPrice)
        .filter(v => v != null && !isNaN(parseFloat(v)))
        .map(v => Number(String(v).replace(/,/g, "")));
      // Every offer needs its own shipping and returns, an AggregateOffer's listed offers included, unless the
      // organization sets them once.
      const each = offers.flatMap(o =>
        typesOf(o).includes("AggregateOffer") && o.offers
          ? [].concat(o.offers).filter(x => x && typeof x === "object")
          : [o],
      );
      return {
        name: n.name || "a product",
        offers: each.length,
        singleAggregate: offers.some(
          o =>
            typesOf(o).includes("AggregateOffer") &&
            (o.offerCount == null ||
              Number(o.offerCount) <= 1 ||
              (o.highPrice != null && Number(o.highPrice) === Number(o.lowPrice))),
        ),
        noShipping: orgHas("hasShippingService") ? 0 : each.filter(o => !o.shippingDetails).length,
        noReturns:
          n.hasMerchantReturnPolicy || orgHas("hasMerchantReturnPolicy")
            ? 0
            : each.filter(o => !o.hasMerchantReturnPolicy).length,
        prices, // every offer's price: the page may show any one variant
      };
    });
  // Parses a shown amount whatever its thousands and decimal separators.
  const toNum = s => {
    s = s.replace(/\s/g, "");
    const i = Math.max(s.lastIndexOf("."), s.lastIndexOf(","));
    return i >= 0 && s.length - i - 1 !== 3
      ? Number(s.slice(0, i).replace(/[.,]/g, "") + "." + s.slice(i + 1))
      : Number(s.replace(/[.,]/g, ""));
  };
  // A number is grouped in threes ("1 299,00", "10.000", "1,299.00") or plain ("29.99"), and "$49 99" (superscript
  // cents) reads as 49.99 too. Every reading is kept, so a mismatch needs all of them to differ from the schema.
  const NUM = String.raw`\d{1,3}(?:[.,\s  ]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?`,
    CUR = String.raw`[$€£¥₹]|\b(?:USD|EUR|GBP|CAD|AUD|INR)\b`;
  const amounts = products.length
    ? [
        ...text.matchAll(
          new RegExp(
            `(?:${CUR})\\s?(${NUM})(?:\\s(\\d{2})(?!\\d))?|(${NUM})\\s?(?:[€£]|\\b(?:USD|EUR|GBP|CAD|AUD|INR)\\b)`,
            "g",
          ),
        ),
      ]
        .flatMap(m => {
          const n = toNum(m[1] ?? m[3]);
          return m[2] && !/[.,]\d{1,2}$/.test(m[1]) ? [n, n + Number(m[2]) / 100] : [n];
        })
        .filter(x => !isNaN(x))
    : [];
  const refresh = refreshOf(metas.find(m => (m["http-equiv"] || "").toLowerCase() === "refresh")?.content);
  const emptyRoot = /<div[^>]+id=["'](root|app|__next|__nuxt)["'][^>]*>\s*<\/div>/i.test(bodyRaw),
    nextError = /<html\b[^>]*\sid\s*=\s*["']?__next_error__\b/i.test(html);
  // An unload handler keeps the page out of the back/forward cache.
  // https://web.dev/articles/bfcache
  const inlineJs = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].map(m => m[1]).join("\n");
  const unload = /addEventListener\(\s*["'`]unload["'`]|\bonunload\s*=/.test(inlineJs)
    ? "an unload listener in an inline script"
    : /onunload/i.test(html) && /<[a-z][^>]*\sonunload\s*=/i.test(html)
      ? "an onunload attribute"
      : null;
  // Links with no accessible name: no text (an SVG's <title> counts), aria-label, aria-labelledby, title, or alt or
  // label inside. aria-hidden links (a card's image link beside its text link) are skipped, as axe and Lighthouse do.
  const emptyLinks = [
    ...bodyRaw
      .replace(/<(script|style|template|noscript)\b[\s\S]*?<\/\1>|<!--[\s\S]*?-->/gi, " ")
      .matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a>/gi),
  ]
    .map(m => [attrs("<a " + m[1] + ">"), m[2]])
    .filter(
      ([a, inner]) =>
        "href" in a &&
        a["aria-hidden"]?.trim().toLowerCase() !== "true" &&
        ![a["aria-label"], a["aria-labelledby"], a.title].some(v => v?.trim()) &&
        !textOf(inner) &&
        !/\s(alt|aria-label|aria-labelledby|title)\s*=\s*["']?\s*[^\s"'>]/i.test(inner),
    )
    .map(([a]) => a.href);
  // The header's charset wins over the meta tag's; names are compared as browsers read them ("latin1" is windows-1252).
  const label = s =>
      (s || "")
        .trim()
        .replace(/^["']|["']$/g, "")
        .toLowerCase() || null,
    encoding = s => {
      try {
        return new TextDecoder(s).encoding;
      } catch {
        return s;
      }
    };
  const headerCs = label((headers.get("content-type") || "").match(/charset=([^;\s]+)/i)?.[1]);
  const metaCs = label(
    metas
      .map(
        m =>
          m.charset ||
          (/^content-type$/i.test(m["http-equiv"] || "") && (m.content || "").match(/charset=([^;\s]+)/i)?.[1]),
      )
      .find(Boolean),
  );
  // The declaration must end within the first 1,024 bytes; browsers look for it there, skipping comments.
  // https://html.spec.whatwg.org/multipage/semantics.html#charset
  const csTag = [...html.replace(/<!--[\s\S]*?-->/g, c => " ".repeat(c.length)).matchAll(/<meta\b[^>]*>/gi)].find(
    ([t]) => {
      const a = attrs(t);
      return a.charset || (/^content-type$/i.test(a["http-equiv"] || "") && /charset=/i.test(a.content || ""));
    },
  );
  const csEnd = csTag ? Buffer.byteLength(html.slice(0, csTag.index + csTag[0].length)) : 0;
  // Obsolete tags are looked for in the whole document, since a frameset takes the body's place.
  const noScripts = html.replace(/<(script|style|template)\b[\s\S]*?<\/\1>|<!--[\s\S]*?-->/gi, " ");
  const obsolete = [
    ...new Set(
      [...noScripts.matchAll(/<(frameset|frame|marquee|blink|font|center)(?=[\s>\/])/gi)].map(m => m[1].toLowerCase()),
    ),
  ];
  // Relative URLs resolve against the first <base href>, itself resolved against the page URL, as browsers do.
  // resolve() is memoized because the checks resolve the same address many times.
  const base = urlOr(tagsOf(head, "base").find(b => b.href)?.href ?? url, url)?.href ?? url;
  const resolved = new Map(),
    resolve = s => {
      if (!resolved.has(s)) resolved.set(s, urlOr(s, base));
      return resolved.get(s);
    };
  const canon = canonicalsOf(googleHeadLinks, headers.get("link"), url, base),
    short = headLinks.find(l => relIs(l, "shortlink") && l.href)?.href;
  const snippetCaps = directives.flatMap(r => /^max-snippet:(\d+)$/.exec(r)?.[1] ?? []).map(Number),
    snip = snippetBlocks(body),
    mdAlt = headLinks.find(l => relIs(l, "alternate") && /^text\/(x-)?markdown\b/i.test(l.type || "") && l.href)?.href;
  const own = ownWordsOf(mw.length, mainHtml, mainM ? body : null);
  const rec = {
    base,
    title: titleM ? textOf(titleM[1]) : null,
    description: meta("description") ?? null,
    ogTitle: meta("og:title") ?? null,
    ogImage: meta("og:image") ?? null,
    ogUrl: meta("og:url") ?? null,
    ogSiteName: meta("og:site_name") ?? null,
    ogDescription: meta("og:description") ?? null,
    shortlink: short ? (resolve(short)?.href ?? null) : null,
    ogImageSized: !!(meta("og:image:width") && meta("og:image:height")),
    // X reads twitter: tags from name= and falls back to property=, and the last twitter:card on the page wins.
    // From X's cards getting-started guide, archived 30 May 2025.
    twitterCard: metas.findLast(m => (m.name || m.property || "").toLowerCase() === "twitter:card")?.content ?? null,
    doctype: /^\s*(?:<!--[\s\S]*?-->\s*)*<!doctype html/i.test(html.replace(/^\uFEFF/, "")),
    charset:
      metas.some(m => m.charset || /charset=/i.test(m.content || "")) ||
      /charset=/i.test(headers.get("content-type") || ""),
    viewport: /width\s*=\s*device-width/i.test(meta("viewport") || ""),
    viewportContent: meta("viewport") ?? null,
    ogType: meta("og:type")?.trim() || null,
    errorTrace: errorTraceOf(bodyRaw),
    refreshTo: refresh?.url ?? null,
    refreshDelay: refresh?.url ? refresh.delay : null,
    robotsMeta,
    xRobots,
    lang: html.match(LANG_ATTR)?.[1] || null,
    noindex: directives.includes("noindex"),
    bingNoindex,
    nofollow: directives.includes("nofollow"),
    metaRules,
    headerRules,
    canonicals: canon.list,
    hreflang,
    markdownAlt: mdAlt ? (resolve(mdAlt)?.href ?? null) : null,
    products,
    amounts,
    nosnippet: directives.some(r => r === "nosnippet" || r === "max-snippet:0"),
    maxSnippet: snippetCaps.length ? Math.min(...snippetCaps) : null,
    nosnippetShare:
      snip.kept === body || !mw.length
        ? 0
        : Math.max(0, 1 - wordsOf(textOf(mainOf(snip.kept)).toLowerCase()).length / mw.length),
    nosnippetOn: snip.on,
    // The earliest valid date, as the most restrictive rule applies; Google ignores the rule without a valid one.
    unavailableAfter:
      directives
        .filter(r => r.startsWith("unavailable_after:"))
        .map(r => r.slice(18).trim())
        .filter(d => !Number.isNaN(Date.parse(d)))
        .sort((a, b) => Date.parse(a) - Date.parse(b))[0] ?? null,
    largePreview: directives.includes("max-image-preview:large"),
    headings,
    h1Count: headings.filter(h => h.level === 1).length,
    emptyH1s: headingTags.filter(emptyH1).length,
    words,
    mainWords: own.mainWords,
    mainProse: own.mainProse,
    mainMedia: own.mainMedia,
    normText: norm(text),
    caps: capsOf(text),
    anchors,
    nextHref: headLinks.find(l => relIs(l, "next") && l.href)?.href ?? null,
    loadMore:
      [...body.matchAll(/<button\b[^>]*>([\s\S]*?)<\/button>/gi)]
        .map(m => textOf(m[1]))
        .concat(anchors.filter(a => !a.href || a.href === "#" || /^javascript:/i.test(a.href)).map(a => a.text))
        .find(t => LOAD_MORE.test(t)) ?? null,
    imgs,
    icons,
    blockingJs,
    blockingCss,
    nap,
    types,
    schemaOther,
    schemaProps,
    jsonldErrors: errors,
    faqQs,
    crumbs,
    hasRating,
    deprecated,
    kept,
    emptyRoot,
    nextError,
    mainHrefs,
    banned: BANNED ? ctx(text, BANNED) : null,
    unconfirmed: VERIFY ? ctx(text, VERIFY) : null,
    shingles,
    titleCount,
    placeholder: placeholderText(shownFields, prose, proseHtml),
    wpStarter: wordpressStarter(shownFields, prose),
    fakeContact: fakeContact(
      prose,
      anchors.map(a => a.href),
    ),
    placeholderImgs: [
      ...new Set(
        imgs
          .flatMap(i => [i.src, i["data-src"], ...(i.srcset || "").split(",").map(s => s.trim().split(/\s+/)[0])])
          .filter(s => s && PLACEHOLDER_IMG.test(urlOr(s, url)?.hostname || "")),
      ),
    ],
    markup: unrenderedMarkup(prose),
    scriptLinks: scriptLinksOf(body, base),
    scripts: (html.match(/<script\b[^>]*\bsrc=/gi) || []).length,
    bytes: Buffer.byteLength(html),
    noStore: /\bno-store\b/i.test(headers.get("cache-control") || ""),
    unload,
    emptyLinks,
    obsolete,
    charsetMismatch:
      headerCs && metaCs && encoding(headerCs) !== encoding(metaCs) ? `header: ${headerCs} · meta: ${metaCs}` : null,
    charsetLate: csEnd > 1024 ? { at: csEnd, header: !!headerCs } : null,
    preloads:
      /<script\b[^>]*\btype\s*=\s*["']?speculationrules/i.test(html) ||
      headers.has("speculation-rules") ||
      CLIENT_ROUTER.test(html),
    // Body elements as Lighthouse counts them; what a script, style, noscript or template holds isn't in the DOM tree.
    elements: (
      bodyRaw
        .replace(/<!--[\s\S]*?-->/g, "")
        .replace(/<(script|style|noscript|template)\b[^>]*>[\s\S]*?<\/\1>/gi, "<$1>")
        .match(/<[a-z][\w-]*/gi) || []
    ).length,
  };
  rec.trust = trustFeatures(html, url, rec.base, { nodes, bodyRaw, resolve });

  rec.agent = agentFeatures(html);
  rec.writing = writingFeatures(writingText(mainHtml), rec.lang);

  // The home page's main text feeds the business-type guess, minus post teasers (two or more <article>s).
  if (url === START.href || new URL(url).pathname === "/")
    rec.bizText =
      (mainHtml.match(/<article\b/gi) || []).length > 1
        ? textOf(mainHtml.replace(/<article\b[\s\S]*?<\/article>/gi, " "))
        : mainText;

  // Links with a space or non-ASCII character in the path or query. A non-ASCII host is fine: browsers punycode it.
  const rawPath = h => h.replace(/^(?:[a-z][\w+.-]*:)?\/\/[^/?#]*/i, "").split("#")[0];
  rec.unencoded = [
    ...new Set(
      anchors
        .map(a => a.href?.trim())
        .filter(h => h && !/^(mailto|tel|javascript|sms|data):/i.test(h) && /[^\x21-\x7e]/.test(rawPath(h))),
    ),
  ];
  // Wide images without srcset; one in a <picture> has its own sources, and SVG scales.
  const realSrc = i => i.src && !/^data:/i.test(i.src);
  rec.wideImgs = tagsOf(body.replace(/<picture\b[\s\S]*?<\/picture>/gi, " "), "img")
    .filter(
      i => realSrc(i) && parseInt(i.width) > 1000 && !i.srcset && !i["data-srcset"] && !/\.svg(?:[?#]|$)/i.test(i.src),
    )
    .map(i => `${i.src} (${parseInt(i.width)} px)`);
  // Each <picture> needs an <img> with a src as its fallback; its first source names it in the evidence.
  // https://developers.google.com/search/docs/appearance/google-images
  rec.pictureNoImg = [...body.matchAll(/<picture\b[^>]*>([\s\S]*?)<\/picture>/gi)]
    .filter(([, inner]) => !tagsOf(inner, "img").some(i => i.src?.trim()))
    .map(([, inner]) => tagsOf(inner, "source")[0]?.srcset?.trim().split(/\s+/)[0] || "no source");
  rec.mediaSrcs = [
    ...new Set(["video", "audio", "source"].flatMap(t => tagsOf(body, t).map(m => m.src?.trim())).filter(Boolean)),
  ];
  // Images from the 11th on with no loading attribute (an explicit eager is a choice), bar script-loaded and tiny ones.
  rec.eagerLate = imgs
    .slice(10)
    .filter(i => realSrc(i) && !("loading" in i) && !i["data-src"] && !(parseInt(i.width) < 100))
    .map(i => i.src);
  // A watch page's main purpose is one video; read here as one video in the main content, with under 300 words of main
  // text or a videos or watch folder in its path (local lines). Kept only when the page gives no video metadata.
  // https://developers.google.com/search/docs/appearance/video
  const players = [
    ...tagsOf(mainHtml, "video").map(() => "a <video> element"),
    ...tagsOf(mainHtml, "iframe").flatMap(f => {
      const h = urlOr(f.src || f["data-src"] || "", base)?.hostname || "";
      return /(^|\.)(youtube(-nocookie)?\.com|youtu\.be)$/i.test(h)
        ? ["a YouTube embed"]
        : /(^|\.)vimeo\.com$/i.test(h)
          ? ["a Vimeo embed"]
          : [];
    }),
  ];
  if (
    players.length === 1 &&
    (mw.length < 300 || /\/(videos?|watch)(\/|$)/i.test(new URL(url).pathname)) &&
    !["og:video", "og:video:url", "og:video:secure_url"].some(n => meta(n)) &&
    !schemaOther.includes("VideoObject") &&
    !nodes.some(n => deepHas(n, o => typesOf(o).some(t => isSchemaA(t, "VideoObject"))))
  )
    rec.watchVideo = players[0];

  // The stylesheets, scripts and images the page loads, as crawl URLs, for the robots.txt checks.
  {
    const urls = hs => [
      ...new Set(
        hs
          .map(h => h?.trim() && resolve(h.trim()))
          .filter(x => x && /^https?:$/.test(x.protocol))
          .map(x => toCrawl(x.href)),
      ),
    ];
    const code = html.replace(/<!--[\s\S]*?-->/g, " ");
    rec.loads = {
      css: urls(
        tagsOf(code, "link")
          .filter(l => /(^|\s)stylesheet(\s|$)/i.test(l.rel || ""))
          .map(l => l.href),
      ),
      js: urls(tagsOf(code, "script").map(s => s.src)),
      img: urls(imgs.map(i => i.src)),
    };
  }

  // hreflang from the HTML, Link header and sitemap is merged before the checks run, noting where sources disagree.
  Object.assign(
    rec,
    mergeHreflang(
      { html: hreflang, header: linkHreflang(headers.get("link")), sitemap: sitemapHreflang(url) },
      url,
      toCrawl,
    ),
    languageFeatures(html, nodes),
  );

  // Number-only headings are flagged, years aside.
  rec.dupHead = ["description", "robots", "viewport", "og:title"]
    .map(
      n =>
        /** @type {[string, number]} */ ([
          n,
          metas.filter(m => (m.name || m.property || "").toLowerCase() === n).length,
        ]),
    )
    .filter(([, c]) => c > 1)
    .map(([n, c]) => `${c} × ${n}`);
  rec.numberHeadings = headings
    .filter(
      h => /^[#№]?[+\-−]?[$€£¥]?\d[\d.,\s]*(?:[kmb%x×])?\+?\.?$/i.test(h.text) && !/^(1[5-9]|20)\d\d$/.test(h.text),
    )
    .map(h => `H${h.level} “${h.text}”`);
  rec.referrerMeta = meta("referrer") ?? null;

  // http:// files in the head and body, judged later site-wide against the public origin.
  rec.insecure = insecureResources(html, headers.get("content-security-policy") || "");

  // Hrefs and srcs no URL parser can read, which the crawl would otherwise skip silently.
  rec.badUrls = [
    ...new Set([...anchors.map(a => a.href), ...imgs.map(i => i.src)].filter(h => h?.trim() && !resolve(h.trim()))),
  ];

  // Inputs for checks/page.mjs.
  const idNodes = pred =>
    nodes
      .filter(n => typesOf(n).some(pred))
      .map(n => ({
        id: n["@id"],
        name: n.name,
        alternateName: n.alternateName,
        url: n.url,
        telephone: n.telephone,
        logo: n.logo,
        sameAs: n.sameAs,
      }));
  const late = lateHead(html, headStop.at);
  rec.pageChecks = {
    ugc: ugcLinks(body)
      .map(h => urlOr(h, rec.base))
      .filter(x => x && /^https?:$/.test(x.protocol))
      .map(x => x.href),
    affiliate: affiliateLinks(body),
    // Links carrying utm_ tags; checks/site-content.mjs keeps the ones to the site itself.
    utm: [
      ...new Set(
        anchors
          .map(a => (a.href?.trim() ? resolve(a.href.trim()) : null))
          .filter(x => x && /^https?:$/.test(x.protocol) && [...x.searchParams.keys()].some(k => /^utm_/i.test(k)))
          .map(x => x.href),
      ),
    ],
    backTrap: backTrap(html),
    hashRoutes: hashRoutes(html),
    antiFlicker: antiFlicker(html),
    paywall: paywallLeak(body, nodes),
    late,
    // The element that ended Google's head early (an <img>, an <iframe>), when tags came after it.
    lateAt:
      late.length && !/^<(\/head|body)\b/i.test(headStop.by)
        ? headStop.by.length > 80
          ? headStop.by.slice(0, 79) + "…"
          : headStop.by
        : null,
    relCanon: canon.relative, // a canonical written without a scheme (canonical-relative, URL-04)
    identity: {
      org: idNodes(isBusinessType),
      site: idNodes(t => t === "WebSite"),
      typed: nodes
        .filter(n => typeof n["@id"] === "string")
        .map(n => ({ id: n["@id"], types: typesOf(n).map(String) })),
      ...schemaIds(nodes),
    },
  };

  // Fragment targets (every id, and <a name>) and the links that jump to one, for checks/crawl.mjs.
  rec.anchorIds = new Set(
    [...noScripts.matchAll(/<([a-z][\w-]*)\s[^>]*\b(?:id|name)\s*=[^>]*>/gi)]
      .flatMap(m => {
        const a = attrs(m[0]);
        return [a.id, m[1].toLowerCase() === "a" ? a.name : null];
      })
      .filter(Boolean),
  );
  rec.fragLinks = fragmentLinks(
    [...body.matchAll(/<a\b[^>]*>/gi)].map(m => attrs(m[0])),
    rec.base,
  ).map(([u, name]) => [clean(toCrawl(u)), name]);

  // Inputs for checks/hygiene.mjs. A secret key leaves analyze only as its type and first characters; its words are
  // kept just to scrub them from the words file.
  {
    const keys = secretsIn(raw),
      navHrefs = [...body.matchAll(/<nav\b[\s\S]*?<\/nav>/gi)].flatMap(m => tagsOf(m[0], "a").map(a => a.href));
    // An own-site link's crawl URL and whether it's a PDF, memoized; null off the site.
    const owned = new Map(),
      own = h => {
        const k = (h || "").trim();
        if (!owned.has(k)) {
          const x = resolve(k),
            y = x && /^https?:$/.test(x.protocol) ? urlOr(toCrawl(x.href)) : null;
          if (y) y.hash = "";
          owned.set(k, y && y.origin === START_ORIGIN ? { href: y.href, pdf: /\.pdf$/i.test(y.pathname) } : null);
        }
        return owned.get(k);
      };
    const pdfOf = h => {
      const o = own(h);
      return o?.pdf ? o.href : null;
    };
    rec.hygieneSignals = {
      analytics: analyticsTwice(html),
      tags: googleTags(html),
      keys: keys.map(k => `${k.label} (${k.shown})`),
      scrub: keys.flatMap(k => pickMainWords(k.raw)),
      hidden: hiddenLinks(body),
      ai: aiInstructions(raw),
      dev: localAddresses(html, resolve),
      preview: previewAddresses(html, resolve),
      app: appPromo(html),
      schema: reviewEventProblems(nodes),
      authors: authorProblems(nodes),
      pdfs: [...new Set(anchors.map(a => pdfOf(a.href)).filter(Boolean))],
      navPdfs: [...new Set(navHrefs.map(pdfOf).filter(Boolean))],
      js: [
        ...new Set(
          tagsOf(html.replace(/<!--[\s\S]*?-->/g, " "), "script")
            .map(s => s.src && own(s.src)?.href)
            .filter(Boolean),
        ),
      ],
    };
  }

  // Words for the Markdown comparison: the main text, and all a reader sees. Kept on every page with 50+ main words,
  // as the Markdown sample is picked after the crawl, and joined into strings to save memory.
  {
    const w = s => pickMainWords(s.replace(NOSPACE_RUN, " ")),
      main = w(mainText);
    if (main.length >= 50)
      rec.markdownWords = {
        main: main.join(" "),
        all: w([rec.title, rec.description, rec.ogTitle, rec.ogDescription, text].join(" ")).join(" "),
      };
  }

  // Words of the title, H1s and main text, for keyword-ideas.mjs. Runs of a script written without spaces are dropped
  // (no words to match), and a page mostly in one is marked, so no missing search is claimed for it.
  {
    const t = [rec.title || "", ...headings.filter(h => h.level === 1).map(h => h.text), mainText].join(" "),
      ns = (t.match(NOSPACE_RUN) || []).join("").length;
    rec.mainWordsText = pickMainWords(t.replace(NOSPACE_RUN, " ")).join(" ");
    rec.mainNoSpace = ns * 2 > (t.match(/\p{L}/gu) || []).length;
  }
  // The main text's sentences by heading, for the sentence a link idea could go in. Only the first 20,000 characters,
  // to keep the words file small; raise it if long pages miss their best sentence.
  {
    let left = 20000;
    rec.mainSections = sectionsOf(mainHtml)
      .map(x => ({ ...x, sentences: x.sentences.filter(s => (left -= s.length) >= 0) }))
      .filter(x => x.sentences.length);
  }

  // Bing's AI rules (AI-03), kept only on pages that have any.
  {
    const b = bingAiRules(
      allMetas.filter(m => /^(robots|bingbot)$/i.test(m.name || "")).map(m => m.content || ""),
      xRobotsLines?.length ? xRobotsLines : [headers.get("x-robots-tag") || ""],
    );
    if (b.legacy.length || b.prefs.length) rec.bingAi = b;
  }

  rec.schemaPlaceholder = placeholderIn(JSON.stringify(nodes));
  // Deprecated types count at any JSON-LD depth, and in Microdata or RDFa.
  rec.superseded = Object.keys(SUPERSEDED).filter(
    t => schemaOther.includes(t) || nodes.some(n => deepHas(n, o => typesOf(o).includes(t))),
  );
  const schemaImages = new Set(),
    sameAs = new Set(),
    pick = (o, d) => {
      if (!o || typeof o !== "object" || d > 12) return;
      for (const k of ["image", "logo", "thumbnailUrl"])
        for (const x of [].concat(o[k] ?? [])) {
          const s = typeof x === "string" ? x : x?.contentUrl || x?.url;
          if (typeof s === "string" && s.trim()) schemaImages.add(s.trim());
        }
      for (const s of [].concat(o.sameAs ?? [])) if (typeof s === "string" && s.trim()) sameAs.add(s.trim());
      Object.values(o).forEach(x => pick(x, d + 1));
    };
  nodes.forEach(n => pick(n, 0));
  rec.schemaImages = [...schemaImages];
  rec.sameAs = [...sameAs];
  // JSON-LD addresses on the old domain after a move (--old-origin), www or not, for old-domain-named.
  if (site.oldHost) {
    const bare = h => h.replace(/^www\./, ""),
      on = new Set(),
      walk = (v, d) => {
        if (on.size >= 20 || d > 12) return;
        if (typeof v === "string") {
          const x = /^https?:\/\//i.test(v) ? urlOr(v.trim()) : null;
          if (x && bare(x.host) === bare(site.oldHost)) on.add(x.href);
        } else if (v && typeof v === "object") Object.values(v).forEach(w => walk(w, d + 1));
      };
    walk(nodes, 0);
    rec.oldSchemaUrls = [...on];
  }

  // Per Product: merchant listing problems, a missing required image, no adult label on a page rated adult for
  // SafeSearch, and the recommended fields given. A stand-in brand doesn't count as one.
  const shopNodes = nodes.filter(n => typesOf(n).includes("Product"));
  if (shopNodes.length) {
    const adult = metas.some(
      m =>
        (m.name || "").toLowerCase() === "rating" &&
        /^(adult|RTA-5042-1996-1400-1577-RTA)$/i.test((m.content || "").trim()),
    );
    const filled = (n, k) => n[k] != null && n[k] !== "" && !(Array.isArray(n[k]) && !n[k].length);
    rec.shop = shopNodes.map(n => {
      const problems = merchantProblems(n);
      if (sellsWithOffer(n) && !filled(n, "image")) problems.push({ check: "image-missing" });
      if (
        adult &&
        ![]
          .concat(n.hasAdultConsideration ?? [])
          .some(x => /SexualContentConsideration$/.test(typeof x === "string" ? x : x?.["@id"] || ""))
      )
        problems.push({ check: "adult-unlabelled" });
      const fields = Object.keys(SHOP_FIELDS).filter(
        f =>
          SHOP_FIELDS[f].some(k => filled(n, k)) &&
          !(f === "brand" && problems.some(x => x.check === "brand-placeholder")),
      );
      return { name: typeof n.name === "string" && n.name ? n.name : "a product", problems, fields };
    });
  }
  // Open Graph product tags (Facebook's, and Shopify's og:price) with no Product markup at any depth.
  const isProduct = t => isSchemaA(t, "Product"),
    ogType = meta("og:type")?.trim() || "",
    ogProduct = /^(?:og:)?product\b/i.test(ogType)
      ? `og:type “${ogType}”`
      : ["product:price:amount", "og:price:amount"].find(n => meta(n) != null);
  rec.productOgOnly =
    ogProduct && !schemaOther.some(isProduct) && !nodes.some(n => deepHas(n, o => typesOf(o).some(isProduct)))
      ? ogProduct
      : null;
  // BreadcrumbList names the page's text doesn't show, bar the home level, which is often an icon.
  // https://developers.google.com/search/docs/appearance/structured-data/sd-policies
  const shown = ` ${rec.normText} `;
  rec.crumbsHidden = nodes
    .filter(n => typesOf(n).includes("BreadcrumbList"))
    .flatMap(n => [].concat(n.itemListElement || []))
    .filter(i => i && typeof i === "object")
    .map(i => ({
      name: i.name ?? i.item?.name,
      at: typeof i.item === "string" ? i.item : i.item?.["@id"] || i.item?.url,
    }))
    .filter(
      c =>
        typeof c.name === "string" &&
        norm(c.name) &&
        urlOr(c.at || "", base)?.pathname !== "/" &&
        !shown.includes(` ${norm(c.name)} `),
    )
    .map(c => c.name.trim());
  // Separate top-level Products, not variants, on a page with no ItemList or ProductGroup. 3 is a local line.
  if (!nodes.some(n => typesOf(n).some(t => isSchemaA(t, "ItemList") || isSchemaA(t, "ProductGroup")))) {
    const items = nodes.filter(n => typesOf(n).some(isProduct) && !n.isVariantOf && !n.inProductGroupWithID);
    if (items.length >= 3)
      rec.productList = items.map(n => (typeof n.name === "string" && n.name.trim()) || "a product");
  }

  // A lazy-loading script's image (data-src behind a placeholder) is read as its real file, so it's weighed and named.
  // LCP guess: the fetchpriority="high" image, else the first of 100 × 100 px in area or more, not an icon or logo.
  const lazy = imgs.map(lazySrc);
  const small = i => Number(i.width) > 0 && Number(i.height) > 0 && Number(i.width) * Number(i.height) < 100 * 100;
  const icon = (i, k) =>
    /(?:^|[^a-z])(?:icons?|logos?)(?:[^a-z]|$)/i.test(
      `${(lazy[k] || i.src || "").split(/[?#]/)[0].split("/").pop()} ${i.alt || ""}`,
    );
  const hinted = imgs.findIndex(i => (i.fetchpriority || "").toLowerCase() === "high");
  rec.lcpIndex = hinted >= 0 ? hinted : imgs.findIndex((i, k) => !small(i) && !icon(i, k));
  rec.lcpScriptLazy = rec.lcpIndex >= 0 && !!lazy[rec.lcpIndex];
  imgs.forEach((i, k) => {
    if (lazy[k]) i.src = lazy[k];
  });
  Object.assign(rec, hintsOf(html), {
    domShape: domShape(bodyRaw),
    htmlImages: htmlImages(html),
    unsizedEmbeds: unsizedEmbeds(body),
  });

  // Dates are read from the whole body, not the main text, since an article's <header> often holds them.
  rec.obsolete.push(...obsoleteMore(html, noScripts));
  const newest = newestDate(body, nodes);
  rec.guideDate = isGuide(url, rec.title, types) ? newest : null;
  rec.yearAhead = yearAhead([rec.title, headings.find(h => h.level === 1)?.text], newest);
  rec.dates = pageDates(body, nodes);
  rec.keywordUse = /^en(?![a-z])/i.test(rec.lang || "")
    ? keywordUse({ title: rec.title, headings, description: rec.description || "", text: mainText })
    : null;

  rec.local = localFeatures(
    nodes,
    text,
    anchors.map(a => a.href).filter(h => /^tel:/i.test(h || "")),
  );

  return rec;
}
