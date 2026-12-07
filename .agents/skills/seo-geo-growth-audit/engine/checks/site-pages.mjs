// @ts-check
// Per-page checks over every crawled HTML page, plus the site-wide ones that need the same pass.
import { allowedBy, endlessRedirect, groupFor, groupOf } from "./robots.mjs";
import { AI_BOTS } from "./agents.mjs";
import { alternatesOf, checkHreflang } from "./hreflang.mjs";
import { titleWidth, widthText } from "./content.mjs";
import { judgeLocal, napDrift } from "./local.mjs";
import { isHtmlSitemap } from "./links.mjs";
import { unsized } from "./media.mjs";
import { KEPT, RULES } from "../crawl/catalog.mjs";
import { clean, devServer, pageOf, pathKey, slashOnly, urlOr } from "../crawl/fetch.mjs";
import { NOSPACE, capsOf, norm } from "../lib/html.mjs";
import { rateLimited } from "./crawl.mjs";

// [i, j, dice] for pairs of 5-word chunk sets with Dice similarity over 0.6; an inverted index compares only pages that
// share a chunk. A chunk on every page (boilerplate) still costs pages² steps; index only each page's rarest chunks
// (prefix filtering) if that ever shows in a profile.
/** Each page's shingles less the site's template: those on at least 80% of pages (and 3 or more), such as a shared FAQ,
 * reviews or a call to action inside <main>. A page left with under 50 words of its own keeps all of them, so pages
 * that are mostly the shared text still pair up. A local rule.
 * @param {Set<string>[]} sets */
export function ownShingles(sets) {
  const seen = new Map();
  for (const s of sets) for (const x of s) seen.set(x, (seen.get(x) || 0) + 1);
  const cut = Math.max(3, Math.ceil(sets.length * 0.8));
  return sets.map(s => {
    const own = new Set([...s].filter(x => seen.get(x) < cut));
    return own.size >= 46 ? own : s;
  });
}
export function nearPairs(sets) {
  const index = new Map(),
    shared = new Int32Array(sets.length),
    out = [];
  sets.forEach((s, i) => {
    const met = [];
    for (const x of s) {
      const at = index.get(x);
      if (!at) {
        index.set(x, [i]);
        continue;
      }
      for (const j of at) if (shared[j]++ === 0) met.push(j);
      at.push(i);
    }
    for (const j of met) {
      const dice = (2 * shared[j]) / (sets[j].size + s.size);
      if (dice > 0.6) out.push([j, i, dice]);
      shared[j] = 0;
    }
  });
  return out.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
}

export function checkPages(site) {
  const {
    all,
    pages,
    htmlPages,
    home,
    smSet,
    robots,
    star,
    add,
    evalRules,
    evaluated,
    notes,
    notChecked,
    ignoreNoindex: IGNORE_NOINDEX,
    brand: BRAND,
    start: START,
    startOrigin: START_ORIGIN,
    expectOrigin: EXPECT_ORIGIN,
    toCrawl,
    isHome,
    canonicalFor,
    samePath,
    indexable,
    robotsBlocked,
    bareHost,
    selfHosts,
    finalOf,
  } = site;
  for (const p of all) {
    const endless = p.error === "too many redirects";
    if (endless) add("redirect-loop", p.url, endlessRedirect(p.chain, 10));
    else if (rateLimited(p)) site.busy.push(p.url);
    else if (p.status >= 500 || p.status === 0) add("server-error", p.url, p.error || `status ${p.status}`);
    if (p.chain && p.chain.length > 2 && !endless)
      add("redirect-chain", p.url, p.chain.map(c => `${c.status}`).join(" → ") + ` → ${p.finalUrl}`);
    const x = new URL(p.url);
    // Percent escapes are uppercase hex by convention.
    const letters = x.pathname.replace(/%[0-9A-F]{2}/gi, "");
    if (/[A-Z]/.test(letters) || /_/.test(x.pathname) || /%20| /.test(x.pathname) || /\/\//.test(x.pathname))
      add("url-format", p.url);
  }
  for (const u of new Set(all.filter(p => p.empty).map(p => p.finalUrl)))
    add("empty-page", u, "status 200, no content");
  const google = robots && groupOf(robots.google, "googlebot"),
    bing = robots && groupOf(robots, "bingbot");
  // An AI search crawler allowed in but kept out of indexable pages Googlebot can crawl. One that falls back to
  // Googlebot's group follows Google's rules, and a whole-site block is ai-bots-blocked's.
  if (robots)
    for (const [bot, , kind, , { alias, fallback } = {}] of AI_BOTS) {
      const own = groupFor(robots, bot) || (alias ? groupFor(robots, alias) : null),
        g = own || (fallback ? null : star);
      if (kind !== "search" || !g || !allowedBy(g, "/")) continue;
      const out = htmlPages.filter(
        p => indexable(p) && !robotsBlocked(p.finalUrl) && !allowedBy(g, pathKey(p.finalUrl)),
      );
      if (out.length)
        add(
          "ai-search-path-blocked",
          START_ORIGIN + "/robots.txt",
          `${bot} can't crawl ${out.length} indexable page${out.length === 1 ? "" : "s"} that Googlebot can, e.g. ${new URL(out[0].finalUrl).pathname}`,
        );
    }
  for (const [u, e] of smSet) {
    const p = pages.get(u);
    if (!p) continue;
    if (p.chain?.length > 1 || (p.status !== 200 && !rateLimited(p)))
      add("sitemap-bad-status", e.loc, p.chain?.length > 1 ? `redirects to ${p.finalUrl}` : `status ${p.status}`);
    else if (p.html && p.noindex && !IGNORE_NOINDEX) add("noindex-in-sitemap", e.loc);
    // Another host, path or query makes the canonical another URL; a #fragment alone doesn't.
    else if (p.html && canonicalFor(p) && clean(toCrawl(canonicalFor(p))) !== clean(p.finalUrl))
      add("sitemap-noncanonical", e.loc, `canonical → ${canonicalFor(p)}`);
    // robots-blocks-all covers a site-wide block.
    if (google && allowedBy(google, "/") && !allowedBy(google, pathKey(u))) add("sitemap-url-disallowed", e.loc);
  }
  const titleMap = new Map(),
    descMap = new Map(),
    faqMap = new Map();
  let checkedPages = 0,
    drawnByJs = 0;
  const images = new Map(); // same-origin image URL -> first indexable page using it
  const shareImages = new Map(); // og:image on the crawled site (crawl URL) -> { src, page }
  const noindexShare = htmlPages.length ? htmlPages.filter(p => p.noindex).length / htmlPages.length : 0;
  if (IGNORE_NOINDEX)
    notes.push(
      "Ran with --ignore-noindex: noindex pages were checked as if indexable (pre-launch audit). Noindex findings were not raised.",
    );
  else if (noindexShare > 0.5)
    notes.push(
      `${Math.round(noindexShare * 100)}% of pages are noindex. If the site is pre-launch, re-run with --ignore-noindex; per-page checks skipped those pages.`,
    );
  // The canonical when it names another page: another host or path, a trailing slash aside.
  const canonicalElsewhere = p => {
    const c = canonicalFor(p),
      to = c && urlOr(toCrawl(c)),
      at = new URL(p.finalUrl),
      bare = x => x.pathname.replace(/\/$/, "");
    return to && (to.origin !== at.origin || bare(to) !== bare(at)) ? c : null;
  };
  // A blocked URL that pages link to can still be indexed without its content.
  // https://developers.google.com/search/docs/crawling-indexing/robots/intro
  const blockedPages = htmlPages.filter(p => robotsBlocked(p.finalUrl));
  if (blockedPages.length) {
    const linked = new Set(htmlPages.filter(p => !robotsBlocked(p.finalUrl)).flatMap(p => p.links.map(l => l.url))),
      bare = blockedPages.filter(p => !p.noindex && (linked.has(p.url) || linked.has(p.finalUrl)));
    notes.push(
      `${blockedPages.length} crawled page(s) that robots.txt blocks for Googlebot were left out of the content checks, since Google can't read them, e.g. ${blockedPages[0].finalUrl}.${bare.length ? ` The site links to ${bare.length} of them that have no noindex, e.g. ${bare[0].finalUrl}: Google can still index such a URL from the links alone, without its content. That's fine for a cart or account page. A page that must stay out of search needs Googlebot let in to read a noindex, or a login.` : ""}`,
    );
  }
  // A basic missing on most pages is a site-wide blocker (the usual no-SEO site), reported once instead of per page.
  const sitewide = (() => {
    const idx = htmlPages.filter(
      p => indexable(p) && !(p.words < 30 && p.h1Count === 0 && (p.emptyRoot || p.scripts > 0)),
    );
    const titles = new Map();
    for (const p of idx) if (p.title) titles.set(p.title, (titles.get(p.title) || 0) + 1);
    const [topTitle, topCount] = [...titles].sort((a, b) => b[1] - a[1])[0] || [];
    const defaultTitle = topCount >= 0.8 * idx.length ? topTitle : undefined;
    const hits = test => {
      const s = new Set(idx.filter(test));
      return s.size >= 3 && s.size >= 0.8 * idx.length ? s : new Set();
    };
    // A framework's starter title marks a site with no SEO work at any size, even a one-page site.
    const STARTER =
      /^(create next app|create react app|react app|vite \+ (react|vue|svelte|preact|lit|solid|ts)( \+ ts)?|vite app|nuxt( app)?|sveltekit( app)?|remix app|astro|welcome to (next\.js|remix|astro|nuxt)!?|gatsby (default )?starter|my gatsby site|angular ?app|document|untitled( document)?)$/i;
    const starter = new Set(idx.filter(p => !p.title || STARTER.test(p.title.trim())));
    const starterSitewide =
      idx.some(p => p.title && STARTER.test(p.title.trim())) && starter.size >= 0.8 * idx.length ? starter : null;
    const named = new Map(),
      live = htmlPages.filter(
        p => (IGNORE_NOINDEX || !p.noindex) && !(p.words < 30 && p.h1Count === 0 && (p.emptyRoot || p.scripts > 0)),
      );
    for (const p of live) {
      const c = canonicalElsewhere(p),
        k = c && clean(toCrawl(c));
      if (k) (named.get(k) || named.set(k, new Set()).get(k)).add(p);
    }
    const [oneUrl, one = new Set()] = [...named].sort((a, b) => b[1].size - a[1].size)[0] || [];
    const rest = live.filter(p => clean(p.finalUrl) !== oneUrl).length;
    return {
      title: starterSitewide || hits(p => !p.title || p.title === defaultTitle),
      h1: hits(p => p.h1Count === 0),
      canonical: hits(p => !p.canonicals.length),
      oneUrl: one.size >= 3 && one.size >= 0.8 * rest ? one : new Set(),
    };
  })();
  const ownHosts = new Set(
    EXPECT_ORIGIN.startsWith("https:")
      ? [EXPECT_ORIGIN, START_ORIGIN].filter(o => o.startsWith("https:")).map(o => bareHost(new URL(o).hostname))
      : [],
  );
  // Title words worth looking for: 4+ letters, not a stopword, not a brand word (one in most titles). Words in scripts
  // written without spaces (Chinese, Japanese, Thai) can't be matched word by word, so they're left out.
  const STOP = new Set(
    "about after also been before best does each free from have here home into just like many more most much near official online only over page site some such than that them then there these they this those very website welcome were what when where which while will with your".split(
      " ",
    ),
  );
  const titleWords = t => [
    ...new Set(
      norm(t)
        .split(" ")
        .filter(w => /^\p{L}{4,}$/u.test(w) && !NOSPACE.test(w) && !STOP.has(w)),
    ),
  ];
  const brandWords = (() => {
    // every word, so a short one ("UK" in "Acme UK") is brand too
    const sets = htmlPages.filter(p => p.title && indexable(p)).map(p => new Set(norm(p.title).split(" "))),
      n = new Map();
    for (const s of sets) for (const w of s) n.set(w, (n.get(w) || 0) + 1);
    return new Set([...[...n].filter(([, c]) => c > sets.length / 2).map(([w]) => w), ...norm(BRAND).split(" ")]);
  })();
  // A title's capitalised words ("LPG") and the initials of 3+ words in a row, skipping and/of/the ("Heating,
  // Ventilation and Air Conditioning" is hvac). Two letters ("IP") would match too much by chance.
  const LINKING = new Set("a an and for in of on the to".split(" "));
  const acronyms = t => {
    const w = norm(t)
        .split(" ")
        .filter(x => x && !LINKING.has(x) && !brandWords.has(x)),
      out = new Set([...capsOf(t)].filter(x => !brandWords.has(x)));
    for (let i = 0; i < w.length; i++)
      for (let j = i + 3; j <= w.length; j++)
        out.add(
          w
            .slice(i, j)
            .map(x => x[0])
            .join(""),
        );
    return out;
  };
  // "12 High Street" and "12 High St." both become "12 high st", and "Hauptstraße 5" becomes "hauptstr 5".
  const STREET_WORDS = {
    street: "st",
    road: "rd",
    avenue: "ave",
    suite: "ste",
    apartment: "apt",
    boulevard: "blvd",
    drive: "dr",
    lane: "ln",
  };
  const streetForm = s =>
    norm(s)
      .replace(/stra(?:ß|ss)e\b/g, "str")
      .replace(/\b(?:street|road|avenue|suite|apartment|boulevard|drive|lane)\b/g, w => STREET_WORDS[w]);
  // A phone matches on its last 7 digits in any grouping ("+44 113 496 0000" is shown by "(0113) 496-0000"). An address
  // matches part by part, units included, so "12 High Road Suite 4" is shown by "Ste. 4, 12 High Rd".
  const shows = (p, f) => {
    if (f.kind === "phone")
      return new RegExp(f.value.replace(/\D/g, "").slice(-7).split("").join(" ?") + "(?!\\d)").test(p.normText);
    const text = ` ${streetForm(p.normText)} `;
    return f.value
      .split(",")
      .flatMap(s => streetForm(s).split(/ (?=(?:ste|apt|unit|flat) )/))
      .filter(Boolean)
      .every(part => text.includes(` ${part} `));
  };
  // Judged once, from every page, when the address check or the site-wide block first asks.
  let localJudged;
  const localBusiness = () => (localJudged === undefined ? (localJudged = judgeLocal(htmlPages, shows)) : localJudged);
  // A dev server often skips compression and cache validators that the host or CDN adds in production.
  const live = !devServer(START);
  const series = new Map(), // a paginated list's first page -> page number -> crawled URL
    nonCanonical = new Set();
  for (const p of htmlPages) {
    const q = pageOf(p.finalUrl);
    if (q) (series.get(q.first) || series.set(q.first, new Map()).get(q.first)).set(q.n, p.finalUrl);
  }
  for (const p of htmlPages) {
    const u = p.finalUrl,
      pg = pageOf(u);
    if (!IGNORE_NOINDEX) {
      if (isHome(p) && p.noindex) add("home-noindex", u);
      else if (p.noindex && pg?.n > 1) add("pagination-noindex", u);
      else if (p.noindex && !smSet.has(p.url)) add("noindex-review", u);
      const unread = [
        p.noindex && google && !allowedBy(google, pathKey(u)) && "Googlebot",
        p.bingNoindex && bing && !allowedBy(bing, pathKey(u)) && "Bingbot",
      ].filter(Boolean);
      if (unread.length) add("noindex-blocked", u, `blocked for ${unread.join(" and ")}`);
      if (p.bingNoindex && !p.noindex) add("bing-noindex", u);
    }
    if (p.banned) add("banned-claim", u, `“${p.banned.match}” in: ${p.banned.snippet}`);
    if (p.unconfirmed) add("unconfirmed-claim", u, `“${p.unconfirmed.match}” in: ${p.unconfirmed.snippet}`);
    if (robotsBlocked(u)) continue;
    if (p.words < 30 && p.h1Count === 0 && (p.emptyRoot || p.scripts > 0)) {
      if (!p.noindex) add("client-rendered", u, `${p.words} words in server HTML`);
      p.clientOnly = true;
      drawnByJs++;
      continue;
    }
    const says = rs =>
      rs.includes("noindex") ? "noindex" : rs.some(r => r === "index" || r === "all") ? "index" : null;
    if (says(p.metaRules) && says(p.headerRules) && says(p.metaRules) !== says(p.headerRules))
      add("robots-conflict", u, `meta: “${p.robotsMeta}” · header: “${p.xRobots}”`);
    if (p.noindex && !IGNORE_NOINDEX) {
      // Another page is another host or path; a trailing slash alone doesn't make one.
      const c = canonicalFor(p),
        to = c && urlOr(toCrawl(c)),
        at = new URL(u),
        bare = x => x.pathname.replace(/\/$/, "");
      if (to && (to.origin !== at.origin || bare(to) !== bare(at))) add("noindex-canonical", u, `→ ${c}`);
      continue;
    }
    if (p.unavailableAfter && Date.parse(p.unavailableAfter) < Date.now())
      add("unavailable-after-past", u, `unavailable_after: ${p.unavailableAfter}`);
    if (sitewide.canonical.has(p)) add("canonical-missing-sitewide", u);
    // Google ignores a canonical in the body (Next.js streamed metadata).
    else if (!p.canonicals.length)
      add(
        "canonical-missing",
        u,
        p.pageChecks?.late?.includes("canonical")
          ? "one in the body, which Google ignores: move it into <head>"
          : undefined,
      );
    else {
      if (p.canonicals.length > 1) add("canonical-multiple", u, p.canonicals.join(" | "));
      const c = urlOr(p.canonicals[0], p.base);
      if (!c) add("canonical-bad-target", u, `not a valid URL: ${p.canonicals[0]}`);
      else {
        const cp = pageOf(toCrawl(c.href));
        if (c.search && new URL(cp?.first ?? c.href).search) add("canonical-query", u, c.href);
        if (c.origin !== EXPECT_ORIGIN) add("canonical-origin", u, c.href);
        if (c.hash) add("canonical-fragment", u, c.href);
        if (sitewide.oneUrl.has(p)) add("canonical-one-url-sitewide", u, `→ ${c.href}`);
        else if (pg?.n > 1 && (cp?.n ?? 1) === 1 && slashOnly(cp?.first ?? toCrawl(c.href), pg.first))
          add("pagination-canonical-first", u, `→ ${c.href}`);
        else if (!samePath(toCrawl(c.href), u)) add("canonical-not-self", u, `→ ${c.href}`);
        // A rate-limited target is noted as busy, not judged.
        const hit = pages.get(clean(toCrawl(c.href))),
          t = hit && !rateLimited(hit) ? hit : undefined,
          chain = t?.html && canonicalElsewhere(t);
        if (t && (t.status !== 200 || (t.chain && t.chain.length > 1)))
          add("canonical-bad-target", u, `${c.href} → ${t.chain && t.chain.length > 1 ? "redirect" : t.status}`);
        else if (t && t.noindex && !IGNORE_NOINDEX) add("canonical-bad-target", u, `${c.href} → noindex`);
        // A page blocked like its target can't show Google its canonical anyway.
        else if (t && google && !allowedBy(google, pathKey(c.href)) && allowedBy(google, pathKey(u)))
          add("canonical-bad-target", u, `${c.href} → blocked by robots.txt`);
        else if (chain) add("canonical-chain", u, `${c.href} → ${chain}`);
      }
    }
    // The next page is its rel=next, or the crawled page after it; with neither, a Load more control alone.
    {
      const first = pg?.first ?? clean(u),
        n = pg?.n ?? 1,
        rel = p.nextHref && urlOr(p.nextHref, p.base),
        next = (rel && clean(toCrawl(rel.href))) || series.get(first)?.get(n + 1),
        linksTo = test => p.links.some(l => test(l.url) || test(finalOf(l.url)));
      if (
        next
          ? !linksTo(l => slashOnly(l, next))
          : p.loadMore && !linksTo(l => pageOf(l)?.n > n && slashOnly(pageOf(l).first, first))
      )
        add("pagination-no-link", u, next ? `no link to ${next}` : `“${p.loadMore}”, and no link to a next page`);
    }
    if (!indexable(p)) continue;
    checkedPages++;
    for (const q of p.faqQs) {
      const k = norm(q);
      if (k) (faqMap.get(k) || faqMap.set(k, { q, pages: [] }).get(k)).pages.push(u);
    }
    if (p.titleCount > 1) add("title-multiple", u, `${p.titleCount} <title> tags`);
    if (p.placeholder) add("placeholder-text", u, p.placeholder);
    if (p.wpStarter) add("wordpress-starter-content", u, p.wpStarter);
    const fake = p.fakeContact.filter(
      x => !x.host || ![...selfHosts].some(h => x.host === h || x.host.endsWith("." + h)),
    );
    if (fake.length)
      add(
        "placeholder-contact",
        u,
        fake
          .slice(0, 3)
          .map(x => `“${x.text}”`)
          .join(", "),
      );
    if (p.placeholderImgs.length)
      add("placeholder-image", u, `${p.placeholderImgs.length} image(s), e.g. ${p.placeholderImgs[0]}`);
    if (p.markup) add("unrendered-markup", u, `“${p.markup}”`);
    if (p.scriptLinks.length) add("href-hash", u, `${p.scriptLinks.length} link(s)`);
    if (!p.lang) add("lang-missing", u);
    if (sitewide.title.has(p)) add("title-missing-sitewide", u, p.title ? `“${p.title}”` : undefined);
    else if (!p.title) add("title-missing", u);
    else {
      if (titleWidth(p.title) > 60)
        add("title-long", u, `${widthText(p.title)}: ${p.title}`); // CJK characters count as two
      else if (titleWidth(p.title) < 20) add("title-short", u, p.title);
      if (!(pg?.n > 1)) (titleMap.get(p.title) || titleMap.set(p.title, []).get(p.title)).push(u);
      if (BRAND && p.title.split(BRAND).length > 2) add("title-brand-twice", u, p.title);
    }
    // Errs towards not flagging: a word counts when its stem is on the page ("pricing" finds "prices"), an acronym when
    // the page shows it in capitals, and the H1 counts as page text.
    const tw = p.title ? titleWords(p.title).filter(w => !brandWords.has(w)) : [];
    if (tw.length >= 2 && p.words >= 50) {
      evalRules("META-09");
      const onPage = " " + p.normText;
      if (
        !tw.some(w => onPage.includes(" " + w.slice(0, Math.max(4, w.length - 3)))) &&
        ![...acronyms(p.title)].some(a => p.caps.has(a))
      )
        add("title-mismatch", u, `“${p.title}”: ${tw.join(", ")} aren't on the page`);
    }
    if (!p.description) add("desc-missing", u);
    else {
      if (titleWidth(p.description) < 120 || titleWidth(p.description) > 160)
        add("desc-length", u, widthText(p.description));
      if (!(pg?.n > 1)) (descMap.get(p.description) || descMap.set(p.description, []).get(p.description)).push(u);
    }
    // og:description is optional (https://ogp.me), but X falls back only to it and LinkedIn requires it. None says
    // whether the meta description stands in, so it's listed only when that's missing too, and only beside a missing
    // og:title or og:image: alone it's desc-missing's.
    const noOg = [!p.ogTitle && "og:title", !p.ogImage && "og:image"].filter(Boolean);
    if (noOg.length)
      add(
        "og-missing",
        u,
        [...noOg, !p.ogDescription && !p.description && "og:description"].filter(Boolean).join(", "),
      );
    // Without twitter:card, X shows at most the small summary card. A page with no share image gets og-missing instead.
    // From X's cards markup guide, archived 30 May 2025; X has since taken its card docs down.
    const card = p.twitterCard?.trim().toLowerCase();
    if (card && !["summary", "summary_large_image", "app", "player"].includes(card))
      add("twitter-card-invalid", u, `“${p.twitterCard}”`);
    // Open Graph's URL type is an absolute http:// or https:// URL. https://ogp.me
    const notAbsolute = [
      ["og:image", p.ogImage],
      ["og:url", p.ogUrl],
    ].filter(([, v]) => v && !/^https?:\/\//i.test(v.trim()));
    if (notAbsolute.length) add("og-not-absolute", u, notAbsolute.map(([k, v]) => `${k} ${v}`).join(" · "));
    if (p.ogImage) {
      if (!card) add("twitter-card-missing", u);
      if (!p.ogImageSized) add("og-image-no-size", u);
      const src = urlOr(p.ogImage, p.base),
        c = src && clean(toCrawl(src.href));
      // Files read from the site are also judged by their bytes (checks/assets.mjs).
      const ext = src?.pathname.match(/\.(svg|avif)$/i)?.[1];
      if (ext) add("og-image-format", u, `${src.href} · ${ext.toUpperCase()}`);
      if (c && new URL(c).origin === START_ORIGIN && !shareImages.has(c))
        shareImages.set(c, { src: src.href, page: u });
    }
    if (sitewide.h1.has(p)) add("h1-missing-sitewide", u);
    else if (p.h1Count === 0) add("h1-missing", u, p.emptyH1s ? `${p.emptyH1s} empty <h1> tag(s)` : undefined);
    else if (p.h1Count > 1) add("h1-multiple", u, `${p.h1Count} H1s`);
    const skips = [];
    let prev = null;
    for (const h of p.headings) {
      if (prev !== null && h.level > prev + 1) skips.push(`H${prev} → H${h.level} (“${h.text.slice(0, 40)}”)`);
      prev = h.level;
    }
    if (skips.length) add("heading-skip", u, skips.slice(0, 3).join("; "));
    // Counted without the menus and footer: a page with none of its own text still has their words.
    const own = p.mainWords ?? p.words,
      counted = own === p.words ? `${own} words` : `${own} words, ${p.words} with the menus and footer`;
    if (p.h1Count > 0 && !p.mainMedia && p.mainProse != null && p.mainProse <= 5) add("no-own-text", u, counted);
    else if (own < 150 && !(p.words < 30 && p.h1Count === 0)) add("thin-page", u, counted);
    const noAlt = p.imgs.filter(i => !("alt" in i)).length;
    if (noAlt) add("img-alt", u, `${noAlt} image(s)`);
    const noDim = p.imgs.filter(unsized).length;
    if (noDim) add("img-dimensions", u, `${noDim} image(s)`);
    if (p.unsizedEmbeds?.length)
      add("embed-dimensions", u, `${p.unsizedEmbeds.length} embed(s), e.g. ${p.unsizedEmbeds[0]}`);
    const lcp = p.imgs[p.lcpIndex];
    if (lcp && ((lcp.loading || "").toLowerCase() === "lazy" || p.lcpScriptLazy)) add("lazy-lcp", u, lcp.src || "");
    // Counts stylesheets, not sizes: one or two are normal, six or more usually means plugin CSS loaded everywhere.
    const blocking = [
      p.blockingJs.length && `${p.blockingJs.length} script(s) without async or defer, e.g. ${p.blockingJs[0]}`,
      p.blockingCss >= 6 && `${p.blockingCss} stylesheets`,
    ].filter(Boolean);
    if (blocking.length) add("render-blocking", u, blocking.join("; "));
    if (p.bytes > 2 * 1024 * 1024) add("html-over-2mb", u, `${Math.round(p.bytes / 1024)} KB`);
    else if (p.bytes > 500 * 1024) add("html-size", u, `${Math.round(p.bytes / 1024)} KB`);
    if (p.elements > 1400) add("dom-size", u, `${p.elements.toLocaleString("en")} elements`);
    // Google's crawlers ask for gzip, deflate and Brotli and revalidate with ETag or Last-Modified; the crawler's own
    // fetch asks for gzip too. 10 KB: below it compression saves little.
    // https://developers.google.com/crawling/docs/crawlers-fetchers/overview-google-crawlers
    // https://developers.google.com/search/blog/2024/12/crawling-december-caching
    if (live) {
      if (p.bytes >= 10 * 1024 && /^(identity)?$/i.test((p.headers.get("content-encoding") || "").trim()))
        add("html-uncompressed", u, `${Math.round(p.bytes / 1024)} KB, with no Content-Encoding`);
      // https://developers.cloudflare.com/cache/reference/etag-headers/
      if (!p.headers.has("etag") && !p.headers.has("last-modified"))
        add(
          "html-no-validators",
          u,
          p.headers.has("cf-ray")
            ? "served through Cloudflare, which drops an ETag when one of its features changes the page"
            : undefined,
        );
    }
    if (p.nosnippet) add("nosnippet", u);
    else {
      // Local cut-offs.
      if (p.maxSnippet != null && p.maxSnippet < 50) add("max-snippet-small", u, `max-snippet:${p.maxSnippet}`);
      if (p.nosnippetShare > 0.5)
        add("data-nosnippet-most", u, `${Math.round(p.nosnippetShare * 100)}% of the main text`);
    }
    if (p.nosnippetOn.length) add("data-nosnippet-unsupported", u, p.nosnippetOn.map(t => `<${t}>`).join(", "));
    if (p.nofollow && !p.noindex)
      add(
        "page-nofollow",
        u,
        [p.robotsMeta && `meta: “${p.robotsMeta}”`, p.xRobots && `header: “${p.xRobots}”`].filter(Boolean).join(" · "),
      );
    const basics = [!p.doctype && "no doctype", !p.charset && "no charset", !p.viewport && "no mobile viewport"].filter(
      Boolean,
    );
    if (basics.length) add("doc-basics", u, basics.join(", "));
    if (p.charsetMismatch) add("charset-mismatch", u, p.charsetMismatch);
    if (p.charsetLate)
      add(
        p.charsetLate.header ? "charset-late-has-header" : "charset-late",
        u,
        `the tag ends at byte ${p.charsetLate.at.toLocaleString("en")}`,
      );
    if (p.refreshTo)
      add(
        "meta-refresh",
        u,
        `→ ${p.refreshTo}${p.refreshDelay ? ` after ${p.refreshDelay} s, which Google treats as a temporary redirect` : ""}`,
      );
    evalRules("REND-10"); // only once a page was checked; PERF-10 waits for Chrome's own test
    if (p.obsolete.length) add("obsolete-tags", u, p.obsolete.map(t => `<${t}>`).join(", "));
    if (p.noStore) add("bfcache-no-store", u, `Cache-Control: ${p.headers.get("cache-control")}`);
    if (p.unload) add("bfcache-unload", u, p.unload);
    if (p.ogUrl && p.canonicals.length) {
      const og = urlOr(p.ogUrl, p.base)?.href,
        c = urlOr(p.canonicals[0], p.base)?.href;
      if (c && og !== c)
        add("og-url-mismatch", u, og ? `og:url ${og} · canonical ${c}` : `og:url isn't a valid URL: ${p.ogUrl}`);
    }
    const prod = test => p.products.find(test);
    let pr;
    if ((pr = prod(x => x.singleAggregate))) add("product-aggregate-offer", u, pr.name);
    if ((pr = prod(x => x.noShipping)))
      add("product-no-shipping", u, `${pr.name}: ${pr.noShipping} of ${pr.offers} offer(s)`);
    if ((pr = prod(x => x.noReturns)))
      add("product-no-returns", u, `${pr.name}: ${pr.noReturns} of ${pr.offers} offer(s)`);
    if (
      p.amounts.length &&
      (pr = prod(x => x.prices.length && !x.prices.some(v => p.amounts.some(a => Math.abs(a - v) < 0.005))))
    )
      add(
        "product-price-mismatch",
        u,
        `schema ${pr.prices.join(" / ")} · page shows ${p.amounts.slice(0, 3).join(", ")}`,
      );
    if (!p.largePreview) add("no-large-preview", u);
    for (const i of p.imgs) {
      // No src (a lazy loader's data-src image) names no file; new URL() would resolve it to the page.
      if (typeof i.src !== "string" || !i.src.trim()) continue;
      try {
        const src = new URL(i.src, p.base);
        if (src.origin === new URL(u).origin && !images.has(src.href)) images.set(src.href, u);
      } catch {}
    }
    if (p.jsonldErrors.length) add("jsonld-invalid", u, p.jsonldErrors[0]);
    const allTypes = [...p.types, ...p.schemaOther]; // Google reads Microdata and RDFa too; only JSON-LD is validated here
    if (!allTypes.length) add("jsonld-none", u);
    else if (!p.types.length) add("schema-not-jsonld", u, p.schemaOther.join(", "));
    if (!isHome(p) && !allTypes.includes("BreadcrumbList")) add("breadcrumb-missing", u);
    if (p.deprecated.length) add("deprecated-schema", u, p.deprecated.join(", "));
    if (p.hasRating) add("rating-review", u);
    if (p.nap.length) evalRules("LOCAL-05");
    // A service-area business may hide its street address (LOCAL-06), so it isn't asked to show it.
    const napGone = p.nap.filter(
      f =>
        ![p, home?.html && home].some(r => r && shows(r, f)) &&
        !(f.kind === "street address" && localBusiness()?.kind === "service-area"),
    );
    if (napGone.length)
      add(
        "nap-not-shown",
        u,
        `${napGone.map(f => `${f.kind} “${f.value}”`).join(" and ")} ${napGone.length > 1 ? "aren't" : "isn't"} shown on this page or the home page`,
      );
    const missingQ = p.faqQs.filter(q => !p.normText.includes(norm(q)));
    if (missingQ.length)
      add("faq-not-visible", u, `${missingQ.length} of ${p.faqQs.length}: “${missingQ[0].slice(0, 60)}”`);
    if (p.links.length > 150 && !isHtmlSitemap(p)) add("too-many-links", u, `${p.links.length} links`); // an HTML sitemap is all links
    const generic = p.links.filter(l =>
      /^(click here|here|read more|learn more|more|this|link|details)$/i.test(l.text.trim()),
    ).length;
    if (generic) add("generic-anchor", u, `${generic} link(s)`);
    if (p.emptyLinks.length) add("link-no-text", u, `${p.emptyLinks.length} link(s), e.g. ${p.emptyLinks[0]}`);
    const insecure = p.anchors
      .map(l => l.href)
      .filter(h => /^http:\/\//i.test(h || "") && ownHosts.has(bareHost(urlOr(h)?.hostname || "")));
    if (insecure.length) add("link-http", u, `${insecure.length} link(s), e.g. ${insecure[0]}`);
    // Filter, sort and later list pages are meant to canonicalize elsewhere and still be linked.
    for (const l of p.links) {
      const t = pages.get(l.url),
        c =
          t?.html &&
          !(t.chain?.length > 1) &&
          !new URL(l.url).search &&
          !pageOf(l.url) &&
          !sitewide.oneUrl.has(t) &&
          canonicalElsewhere(t);
      if (c && !nonCanonical.has(l.url)) {
        nonCanonical.add(l.url);
        add("link-to-noncanonical", u, `links to ${l.url}, whose canonical is ${c}`);
      }
    }
    // Sitemap tools leave out page 2 and on by design.
    if (smSet.size && !smSet.has(p.url) && !smSet.has(u) && !(pageOf(u)?.n > 1)) add("missing-from-sitemap", u);
    for (const b of p.crumbs.slice(0, -1)) {
      const t = pages.get(clean(toCrawl(b)));
      if (t && t.status !== 200 && !rateLimited(t)) add("breadcrumb-dead-level", u, `${b} → ${t.status}`);
    }
  }
  // On-site pages reached only through a script, each once with the first page pointing at it, 20 at most (a local
  // cap). A capped or one-section crawl doesn't know every link, so coverage.mjs drops these there with LINK-02.
  const real = new Set(htmlPages.flatMap(p => p.links.map(l => finalOf(l.url)))),
    scriptOnly = new Map();
  for (const p of htmlPages)
    for (const h of p.scriptLinks) {
      if (!selfHosts.has(bareHost(new URL(h).host))) continue;
      const t = finalOf(clean(toCrawl(h)));
      if (!real.has(t) && t !== home?.finalUrl && !scriptOnly.has(t)) scriptOnly.set(t, p.finalUrl);
    }
  for (const [t, from] of [...scriptOnly].slice(0, 20))
    add(
      "script-only-link",
      from,
      `${new URL(t).pathname} is reached only through a script; no page links to it with <a href>`,
    );
  for (const [u, d] of napDrift(
    htmlPages.filter(p => indexable(p) && !p.clientOnly),
    streetForm,
  ))
    add("nap-differs", u, d);
  // A retired type worth keeping gets one note for the site, not a finding.
  for (const r of KEPT) {
    const at = htmlPages.filter(p => p.kept.includes(r.type));
    if (at.length)
      notes.push(
        `${r.type} on ${at.length} page(s), e.g. ${at[0].finalUrl}: Google retired ${r.feature} in ${r.since.slice(0, 4)}, but keep it: ${r.note}.`,
      );
  }
  const versions = alternatesOf(htmlPages, EXPECT_ORIGIN);
  const cand = htmlPages.filter(p => p.shingles && !p.clientOnly && indexable(p));
  for (const [i, j, dice] of nearPairs(ownShingles(cand.map(p => p.shingles))))
    if (!versions(cand[i].finalUrl, cand[j].finalUrl))
      add("near-duplicate", cand[i].finalUrl, `${Math.round(dice * 100)}% shared with ${cand[j].finalUrl}`);
  for (const { q, pages: ps } of faqMap.values())
    if (ps.length > 1) add("faq-reused", ps[0], `“${q.slice(0, 70)}” on ${ps.length} pages`);
  const PER_PAGE_RULES = [
    "AI-01",
    "REND-08",
    "URL-04",
    "META-01",
    "META-02",
    "META-04",
    "META-05",
    "CONTENT-01",
    "CONTENT-02",
    "CONTENT-04",
    "CONTENT-05",
    "CONTENT-08",
    "CONTENT-09",
    "REND-04",
    "SCHEMA-01",
    "SCHEMA-03",
    "SCHEMA-04",
    "SCHEMA-05",
    "SCHEMA-07",
    "MAP-03",
    "LINK-05",
    "LINK-06",
    "PERF-03",
    "PERF-04",
    "PERF-06",
    "REND-09",
    "MEDIA-03",
    "PERF-08",
  ];
  const nothingChecked = drawnByJs
    ? `No page could be checked: ${drawnByJs === 1 ? "the page the crawler read is" : `the ${drawnByJs} pages the crawler read are`} drawn by JavaScript, with almost no content in the server HTML (see the client-rendered finding, REND-01).`
    : "No indexable pages were checked (all noindex, non-canonical or failed). For a pre-launch site, re-run with --ignore-noindex.";
  if (checkedPages === 0)
    for (const r of PER_PAGE_RULES)
      if (evaluated.delete(r)) notChecked.push({ rule: r, area: `${r} ${RULES[r][0]}`, reason: nothingChecked });
  const shared = (us, u) => us.some(v => v !== u && !versions(u, v));
  for (const [t, us] of titleMap) for (const u of us) if (shared(us, u)) add("title-dup", u, t);
  for (const [d, us] of descMap) for (const u of us) if (shared(us, u)) add("desc-dup", u, d.slice(0, 80));
  if (htmlPages.some(p => p.products?.length)) evalRules("SHOP-05");
  if (htmlPages.some(p => pageOf(p.finalUrl) || p.nextHref || p.loadMore)) evalRules("URL-08");
  evalRules("META-08");
  checkHreflang(
    htmlPages.filter(p => !robotsBlocked(p.finalUrl)),
    {
      add,
      canonicalFor,
      statusOf: href => pages.get(clean(toCrawl(href)))?.status,
      origin: EXPECT_ORIGIN,
      blocked: robotsBlocked,
      ignoreNoindex: IGNORE_NOINDEX,
      redirectOf: href => {
        const t = pages.get(clean(toCrawl(href)));
        return t?.chain?.length > 1 ? t.finalUrl : null;
      },
    },
  );
  return { checkedPages, images, shareImages, titleWords, brandWords, acronyms, localBusiness };
}
