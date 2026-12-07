// @ts-check
import { SHOP_FIELDS } from "../crawl/catalog.mjs";
import { norm } from "../lib/html.mjs";
import { clean } from "../crawl/fetch.mjs";
import { identityDrift, identityNoId, undefinedIds } from "./page.mjs";
import { brandTail, cutMidWord, dateProblems, sectionOf, templatedDescs, templatedShare } from "./content.mjs";
import { quote, urlPattern } from "../lib/findings.mjs";
import { isSchemaA } from "../lib/business.mjs";

export function pageMarkup(site) {
  const { htmlPages, add, indexable, videoListed } = site;
  for (const p of htmlPages) {
    if (p.clientOnly || !indexable(p)) continue;
    const u = p.finalUrl;
    if (p.watchVideo && !videoListed.has(p.url))
      add("video-not-described", u, `${p.watchVideo}, with no VideoObject, video sitemap entry or og:video`);
    if (p.unencoded.length)
      add("url-unencoded", u, `${p.unencoded.length} link(s), e.g. ${p.unencoded.slice(0, 3).join(", ")}`);
    if (p.crumbsHidden.length) add("breadcrumb-not-shown", u, p.crumbsHidden.map(n => `“${n}”`).join(", "));
    if (p.pictureNoImg.length)
      add("picture-no-img", u, `${p.pictureNoImg.length} <picture> element(s), e.g. one showing ${p.pictureNoImg[0]}`);
    if (p.wideImgs.length)
      add("img-no-srcset", u, `${p.wideImgs.length} image(s) over 1,000 px wide, e.g. ${p.wideImgs[0]}`);
    if (p.eagerLate.length)
      add("img-not-lazy", u, `${p.eagerLate.length} image(s) from the 11th on, e.g. ${p.eagerLate[0]}`);
    if (p.dupHead.length) add("duplicate-head-tags", u, p.dupHead.join(", "));
    if (p.numberHeadings.length) add("heading-only-number", u, p.numberHeadings.slice(0, 3).join("; "));
  }
}

// Titles under 20 characters ("Contact us") are skipped: a short title often starts a natural sentence.
export function descStartsWithTitle(site) {
  const { htmlPages, add, indexable } = site;
  for (const p of htmlPages) {
    if (!indexable(p) || !p.title || !p.description) continue;
    const flat = s => s.toLowerCase().replace(/\s+/g, " ").trim(),
      t = flat(p.title);
    if (t.length >= 20 && flat(p.description).startsWith(t.slice(0, Math.ceil(t.length * 0.8))))
      add("desc-starts-with-title", p.finalUrl, `“${p.description.slice(0, 80)}”`);
  }
}

// Findings from page.mjs's per-page checks; CONTENT-11 stays under NOT_CRAWLABLE. An @id no page describes is judged
// only on a full crawl (no --max cap, no section) of a site with no browser-built page, whose schema may come from JS.
export function pageSignals(site, { capped = false, section = false } = {}) {
  const { htmlPages, add, indexable, selfHosts, bareHost, byPage, finalOf, toCrawl } = site;
  const read = htmlPages.filter(p => p.pageChecks && indexable(p) && !p.clientOnly);
  for (const { finalUrl: u, pageChecks: r } of read) {
    const away = r.ugc.filter(h => !selfHosts.has(bareHost(new URL(h).host)));
    if (away.length) add("ugc-link-followed", u, `${away.length} link(s), e.g. ${away[0]}`);
    if (r.affiliate.length) add("affiliate-link-followed", u, `${r.affiliate.length} link(s), e.g. ${r.affiliate[0]}`);
    const utm = r.utm.filter(h => selfHosts.has(bareHost(new URL(h).host)));
    if (utm.length) add("internal-link-utm", u, `${utm.length} link(s), e.g. ${utm[0]}`);
    if (r.backTrap) add("back-button-trap", u, r.backTrap);
    if (r.hashRoutes) add("hash-routing", u, r.hashRoutes);
    if (r.antiFlicker)
      add(r.antiFlicker.optimize ? "anti-flicker-optimize" : "anti-flicker-hide", u, r.antiFlicker.detail);
    if (r.paywall) add("paywall-text-sent", u, `about ${r.paywall.words} words inside ${r.paywall.selector}`);
    if (r.late.length) {
      const at = !r.lateAt
        ? ""
        : r.lateAt.startsWith("<")
          ? ` (Google's head ends at ${r.lateAt})`
          : ` (the HTML parser ends the head at the text ${r.lateAt}; inferred, as Google names only elements)`;
      add("head-tags-late", u, `in the body: ${r.late.join(", ")}${at}`);
    }
    if (r.relCanon) add("canonical-relative", u, r.relCanon);
  }
  const ids = read.map(p => ({ url: p.finalUrl, ...p.pageChecks.identity }));
  for (const [u, d] of identityDrift(ids)) add("site-identity-differs", u, d);
  for (const [u, d] of identityNoId(ids)) add("site-identity-no-id", u, d);
  if (capped || section || htmlPages.some(p => p.clientOnly)) return;
  const all = htmlPages
    .filter(p => p.pageChecks)
    .map(p => ({ url: p.finalUrl, judged: read.includes(p), ...p.pageChecks.identity }));
  const onSite = h => selfHosts.has(bareHost(new URL(h).host)),
    crawled = h => byPage.has(finalOf(clean(toCrawl(h))));
  for (const [u, d] of undefinedIds(all, { onSite, crawled })) add("schema-id-undefined", u, d);
}

// One finding per check per page. An H1 shared by 3+ product pages counts as reused unless it names one of their
// products (a variant's "Wool coat" names "Wool coat, small").
export function shopChecks(site) {
  const { htmlPages, add, extra, indexable } = site;
  const shop = htmlPages.filter(p => p.shop && indexable(p)),
    byH1 = new Map();
  for (const p of htmlPages) {
    if (!indexable(p) || p.clientOnly) continue;
    if (p.productOgOnly) add("product-schema-missing", p.finalUrl, p.productOgOnly);
    if (p.productList)
      add(
        "product-list-markup",
        p.finalUrl,
        `${p.productList.length} Product items: ${p.productList.slice(0, 3).join(", ")}${p.productList.length > 3 ? ", …" : ""}`,
      );
  }
  for (const p of shop) {
    const reported = new Set();
    for (const pr of p.shop)
      for (const x of pr.problems)
        if (!reported.has(x.check)) {
          reported.add(x.check);
          add(`product-${x.check}`, p.finalUrl, x.key ? `${pr.name}: ${x.key} “${x.value}”` : pr.name);
        }
    const h = p.headings.find(x => x.level === 1)?.text,
      k = h && norm(h);
    if (k) (byH1.get(k) || byH1.set(k, { h, pages: [] }).get(k)).pages.push(p);
  }
  for (const [k, { h, pages: ps }] of byH1)
    if (ps.length >= 3 && !ps.some(p => p.shop.some(pr => norm(pr.name).includes(k))))
      for (const p of ps) add("product-h1-reused", p.finalUrl, `“${h}” on ${ps.length} product pages`);
  const products = shop.flatMap(p => p.shop);
  if (products.length)
    extra.productFields = {
      products: products.length,
      ...Object.fromEntries(
        Object.keys(SHOP_FIELDS).map(f => [f, products.filter(pr => pr.fields.includes(f)).length]),
      ),
    };
}

// Pages of one URL pattern usually share a template, so the main schema type or byline most of them carry and a few
// lack points at a template branch that drops it. 5 pages and 80% are local lines.
const GAP_TYPES = "Product Article Event Recipe JobPosting Course SoftwareApplication LocalBusiness".split(" ");
export function templateGaps(site) {
  const { htmlPages, add, indexable } = site;
  const byPattern = new Map();
  for (const p of htmlPages) {
    const k = indexable(p) && !p.clientOnly && urlPattern(p.finalUrl);
    if (k) (byPattern.get(k) || byPattern.set(k, []).get(k)).push(p);
  }
  for (const [k, ps] of byPattern) {
    if (ps.length < 5) continue;
    const gap = (check, has, what) => {
      const n = ps.filter(has).length;
      if (n < ps.length && n >= 0.8 * ps.length)
        for (const p of ps.filter(p => !has(p)))
          add(check, p.finalUrl, `${n} of ${ps.length} pages in ${k} ${what}; this one doesn't`);
    };
    for (const t of GAP_TYPES)
      gap("schema-template-gap", p => [...p.types, ...p.schemaOther].some(x => isSchemaA(x, t)), `carry ${t}`);
    gap("byline-template-gap", p => p.trust?.authorByline.length > 0, "name an author");
  }
}

// A description's main words are read as META-09 reads a title's, matched by stem or acronym. The 4-word minimum, a
// quarter on the page and the one-year guide age are local lines. titleWords, brandWords and acronyms come from
// checkPages.
export function contentChecks(site, { titleWords, brandWords, acronyms }) {
  const { htmlPages, add, extra, indexable, smSet } = site;
  const read = htmlPages.filter(p => indexable(p) && !p.clientOnly);
  for (const p of read) {
    const u = p.finalUrl;
    if (p.description) {
      const dw = titleWords(p.description).filter(w => !brandWords.has(w)),
        onPage = " " + p.normText;
      if (dw.length >= 4 && p.words >= 50) {
        const on = dw.filter(w => onPage.includes(" " + w.slice(0, Math.max(4, w.length - 3)))).length;
        if (on < dw.length / 4 && ![...acronyms(p.description)].some(a => p.caps.has(a)))
          add("desc-mismatch", u, `“${p.description.slice(0, 80)}”: ${on} of ${dw.length} main words are on the page`);
      }
      const tail = p.title && brandTail(p.title, p.description);
      if (tail) add("desc-brand-tail", u, `ends with “${tail}”, as the title does`);
    }
    if (p.title && cutMidWord(p.title, p.normText)) add("title-cut", u, `“${p.title}”`);
    if (p.description && cutMidWord(p.description, p.normText)) add("desc-cut", u, `“${p.description}”`);
    if (p.yearAhead) add("title-year-ahead", u, p.yearAhead);
    if (p.guideDate && Date.now() - p.guideDate.time > 365 * 864e5)
      add("stale-guide", u, `newest date ${p.guideDate.date}, from ${p.guideDate.from}`);
    for (const x of dateProblems(p.dates)) add(x.check, u, x.detail);
    // Google checks lastmod against the page's own last change; a day's gap is a local margin for time zones.
    // https://developers.google.com/search/docs/crawling-indexing/sitemaps/build-sitemap
    const lastmod = (smSet.get(p.url) || smSet.get(u))?.lastmod?.match(/^\d{4}-\d{2}-\d{2}/)?.[0];
    if (lastmod && p.dates.modified && Date.parse(p.dates.modified) - Date.parse(lastmod) > 864e5)
      add(
        "sitemap-lastmod-behind",
        u,
        `the schema's dateModified is ${p.dates.modified}, the sitemap's lastmod ${lastmod}`,
      );
  }
  const descs = read
    .filter(p => p.description)
    .map(p => ({ url: p.finalUrl, section: sectionOf(p.finalUrl), desc: p.description }));
  const hits = templatedDescs(descs);
  for (const [u, why] of hits) add("templated-desc", u, why);
  if (hits.length)
    extra.templatedDescriptions = templatedShare(
      descs,
      hits.map(h => h[0]),
    );
  const kw = read.filter(p => p.keywordUse).map(p => ({ url: p.finalUrl, ...p.keywordUse }));
  if (kw.length)
    extra.keywordUse = {
      counts: Object.fromEntries(
        ["natural", "missing", "repetitive", "forced"].map(v => [v, kw.filter(k => k.verdict === v).length]),
      ),
      pages: kw.filter(k => k.verdict !== "natural").slice(0, 50),
    };
}

// A service-area business whose schema gives a street address no page shows gets a note instead of the address
// finding. localBusiness comes from checkPages and judges on its first call.
export function localData(site, localBusiness) {
  const { notes, extra } = site;
  const lb = localBusiness();
  if (lb) extra.localBusiness = lb;
  if (lb?.streetHidden)
    notes.push(
      `The business schema gives the street address ${quote(lb.address?.streetAddress || lb.address?.text)}, but no page shows it, and the site says the business goes to its customers, so the address check skipped it. If customers don't come to that address, take it out of the schema too and keep the town, region and postcode (LOCAL-06). If they do, show it on the site (LOCAL-05).`,
    );
}
