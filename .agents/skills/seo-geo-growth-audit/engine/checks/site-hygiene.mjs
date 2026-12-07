// @ts-check
import {
  HIDDEN_MIN,
  PDF_PAGES,
  JS_CAPS,
  APP_FILES,
  secretsIn,
  appFile,
  devLeftovers,
  previewLeftovers,
} from "./hygiene.mjs";
import { clean, pathKey, upTo, urlOr } from "../crawl/fetch.mjs";
import { pool } from "../crawl/queue.mjs";
import { NOSPACE_RUN } from "../lib/html.mjs";
import { quote } from "../lib/findings.mjs";
import { mainWords as pickMainWords } from "../keyword-ideas.mjs";
import { SHORTCODE } from "./content.mjs";

// Analytics, secret keys and local addresses are checked on every page read, as they matter on pages search engines
// skip too; the rest only on indexable pages.
export async function hygieneChecks(site, UA) {
  const {
    htmlPages,
    home,
    add,
    notes,
    extra,
    start: START,
    startOrigin: START_ORIGIN,
    expectOrigin: EXPECT_ORIGIN,
    conc: CONC,
    get,
    indexable,
    selfHosts,
    bareHost,
    withSite,
  } = site;
  const read = htmlPages.filter(p => p.hygieneSignals);
  // The business nodes at the top of the home page's schema are the site's own; a rated business elsewhere is the same
  // one when its @id or name matches.
  const key = s => s.replace(/\s+/g, " ").toLowerCase(),
    own = home?.hygieneSignals?.schema.orgs || [];
  const ownId = new Set(own.map(o => o.id).filter(Boolean)),
    ownName = new Set(own.map(o => key(o.name)).filter(Boolean));
  let devPages = 0,
    devExample = "";
  for (const p of read) {
    const h = p.hygieneSignals,
      u = p.finalUrl;
    if (h.analytics.length) add("analytics-tag-twice", u, h.analytics.join("; "));
    const dev = devLeftovers(h.dev, START, EXPECT_ORIGIN);
    if (dev.found.length)
      add("dev-address", u, `${dev.found.length} address(es), e.g. ${dev.found[0].url} (${dev.found[0].kind})`);
    if (dev.devOnly.length && !devPages++) devExample = dev.devOnly[0].url;
    const preview = previewLeftovers(h.preview, START, selfHosts);
    if (preview.length)
      add("preview-address", u, `${preview.length} address(es), e.g. ${preview[0].url} (${preview[0].kind})`);
    if (h.keys.length) add("secret-key-exposed", u, h.keys.join("; "));
    // Keeps the key's words out of the words file.
    if (h.scrub.length && typeof p.mainWordsText === "string") {
      const drop = new Set(h.scrub);
      p.mainWordsText = p.mainWordsText
        .split(" ")
        .filter(w => !drop.has(w))
        .join(" ");
    }
    if (!indexable(p) || p.clientOnly) continue;
    const away = h.hidden.filter(x => {
      const y = urlOr(x);
      return y && !selfHosts.has(bareHost(y.host));
    });
    if (away.length >= HIDDEN_MIN)
      add("hidden-links", u, `${away.length} hidden link(s) to other sites, e.g. ${away[0]}`);
    if (h.ai.length) add("hidden-ai-instructions", u, h.ai.join("; "));
    if (h.schema.events.length) add("event-online", u, h.schema.events.map(e => `“${e}”`).join(", "));
    if (h.schema.reviews.length) add("review-target-conflict", u, h.schema.reviews.join("; "));
    if (h.schema.ratings.length) add("rating-out-of-range", u, h.schema.ratings.join("; "));
    if (h.authors.length) add("article-author-type", u, h.authors.join("; "));
    const self = [
      ...new Map(
        h.schema.rated.filter(x => ownId.has(x.id) || ownName.has(key(x.name))).map(x => [x.id || key(x.name), x]),
      ).values(),
    ];
    if (self.length)
      add(
        "rating-self-serving",
        u,
        self.map(x => `${x.kind} “${x.name || x.id}”${x.type ? ` (${x.type})` : ""}`).join("; "),
      );
  }
  analyticsSpread(read, notes);
  if (devPages)
    notes.push(
      `${devPages} page(s) link to or load other local addresses, e.g. ${quote(devExample)}. That's normal on a local build when they come from development settings, such as an API or image server on another port; check that the production build fills them from production settings, or crawl staging or the live site, where they count as findings (dev-address, CRAWL-07).`,
    );
  // Builds often bake a server setting into the scripts browsers get. Each on-site script is read once, most-loaded
  // first, without following redirects, so no other host is asked; an HTML answer (an app shell served for every path)
  // is skipped, and a source map beside a script is read too (below). JS_CAPS are local limits. A script that
  // redirects isn't read; follow on-site hops if that turns up.
  const scripts = new Map(); // crawl URL -> the pages that load it
  for (const p of read)
    for (const s of p.hygieneSignals.js) (scripts.get(s) || scripts.set(s, []).get(s)).push(p.finalUrl);
  const sorted = [...scripts].sort((a, b) => b[1].length - a[1].length || a[0].localeCompare(b[0]));
  // Fetched in parallel, keeping only size and keys; JS_CAPS.all is then applied in order, as if read one by one. A
  // file not started once JS_CAPS.all is spent would have gone unread that way too, so it's skipped.
  let spent = 0;
  const got = await pool(sorted.slice(0, JS_CAPS.files), CONC, async ([src]) => {
    if (spent >= JS_CAPS.all) return null;
    const r = await get(src, { accept: "*/*", text: /^(?!text\/html)/i, max: JS_CAPS.each }),
      bytes = r.over ? JS_CAPS.each : Buffer.byteLength(r.body);
    spent += bytes;
    const keys = r.over ? [] : secretsIn(r.body).map(k => `${k.label} (${k.shown})`);
    // A source map ships the original source, so a key a build step left out of the script can still be in it.
    // Only one on the script's own origin, under the same size cap.
    const mapRef = !r.over && /\/[/*]# sourceMappingURL=([^\s*]+)/.exec(r.body.slice(-2000))?.[1];
    if (mapRef && !/^data:/i.test(mapRef)) {
      const u = new URL(mapRef, src);
      if (u.origin === new URL(src).origin) {
        const m = await get(u.href, { accept: "*/*", text: /^(?!text\/html)/i, max: JS_CAPS.each });
        if (m.status === 200 && !m.over)
          keys.push(...secretsIn(m.body).map(k => `${k.label} (${k.shown}) in ${pathKey(u.href)}`));
      }
    }
    return { status: r.status, bytes, over: r.over, keys: [...new Set(keys)] };
  });
  let jsRead = 0,
    jsBytes = 0,
    jsUnread = 0;
  for (const [i, [src, from]] of sorted.entries()) {
    if (jsRead >= JS_CAPS.files || jsBytes >= JS_CAPS.all) {
      jsUnread++;
      continue;
    }
    jsRead++;
    const cap = Math.min(JS_CAPS.each, JS_CAPS.all - jsBytes),
      r = got[i],
      over = r.over || r.bytes > cap;
    // Still 429 or 503 after the slow-down means busy, not broken, as for images and stylesheets.
    if (r.status === 429 || r.status === 503) {
      notes.push(`The script ${quote(src)} answered ${r.status} (busy), so it wasn't checked.`);
      continue;
    }
    if (r.status >= 400) add("own-file-broken", from.sort()[0], `script ${src} → ${r.status}`);
    jsBytes += over ? cap : r.bytes;
    if (over) {
      jsUnread++;
      continue;
    }
    if (r.keys.length)
      add(
        "secret-key-exposed",
        from.sort()[0],
        `in the script ${pathKey(src)}${from.length > 1 ? ` (loaded by ${from.length} pages)` : ""}: ${r.keys.join("; ")}`,
      );
  }
  if (jsUnread)
    notes.push(
      `${jsUnread} of the site's ${scripts.size} script files weren't read for secret keys, because of our own limits: ${JS_CAPS.files} files, ${JS_CAPS.each / 1048576} MB each and ${JS_CAPS.all / 1048576} MB in all. A key in one of them would be missed.`,
    );
  const apps = [];
  // Only the crawled origin is asked, and redirects aren't followed: neither file may be served through one.
  for (const [k, platform] of [
    ["android", "Android"],
    ["ios", "iOS"],
  ]) {
    const page = read
      .filter(p => p.hygieneSignals.app[k])
      .map(p => p.finalUrl)
      .sort()[0];
    if (!page) continue;
    let res = { status: 0, type: "", body: "" };
    try {
      const r = await fetch(START_ORIGIN + APP_FILES[k], {
        redirect: "manual",
        headers: withSite(START_ORIGIN, { "user-agent": UA, accept: "application/json" }),
        signal: AbortSignal.timeout(15000),
      });
      res = {
        status: r.status,
        type: r.headers.get("content-type") || "",
        body: r.status === 200 && r.body ? (await upTo(r.body, 1 << 18)).toString("utf8") : "",
      };
      if (r.status !== 200) await r.body?.cancel();
    } catch {}
    const bad = appFile(k, res);
    if (bad) apps.push({ platform, file: APP_FILES[k], page, ...bad });
  }
  if (apps.length) extra.appLinks = apps;
  // PDFs linked from a menu or PDF_PAGES+ indexable pages; Microsoft advises against relying on PDFs for core content.
  // https://about.ads.microsoft.com/en/blog/post/october-2025/optimizing-your-content-for-inclusion-in-ai-search-answers
  const pdfs = new Map(); // crawl URL -> { pages, menu }
  for (const p of read)
    if (indexable(p) && !p.clientOnly)
      for (const x of p.hygieneSignals.pdfs) {
        const e = pdfs.get(x) || pdfs.set(x, { pages: 0, menu: false }).get(x);
        e.pages++;
        e.menu ||= p.hygieneSignals.navPdfs.includes(x);
      }
  const listed = [...pdfs]
    .filter(([, e]) => e.menu || e.pages >= PDF_PAGES)
    .sort(([a, x], [b, y]) => Number(y.menu) - Number(x.menu) || y.pages - x.pages || a.localeCompare(b));
  if (listed.length)
    extra.pdfLinks = { count: listed.length, pdfs: listed.slice(0, 20).map(([url, e]) => ({ url, ...e })) };
  // Googlebot reads only the first 64 MB of a PDF. A HEAD answer's Content-Length gives the size without the file;
  // redirects aren't followed, so no other host is asked. Like the other status checks, it sends no login cookie.
  // 50 PDFs is a local limit.
  // https://developers.google.com/search/docs/crawling-indexing/googlebot
  const heads = [...pdfs.keys()].sort().slice(0, 50);
  const sizes = await pool(heads, CONC, async u => {
    const r = site.heads?.get(u) ?? (await get(u, { method: "HEAD", text: false, cookie: false }));
    return r.status >= 200 && r.status < 300 ? Number(r.headers?.get?.("content-length")) || 0 : 0;
  });
  heads.forEach((u, i) => {
    if (sizes[i] > 64 * 1024 * 1024)
      add("pdf-over-64mb", u, `${Math.round(sizes[i] / 1048576)} MB, linked from ${pdfs.get(u).pages} page(s)`);
  });
  if (pdfs.size > heads.length) notes.push(`PDF sizes were checked for the first 50 of ${pdfs.size} linked PDFs.`);
}

// Pages with no Google tag while others have one, or another set of IDs, as after a move or a template change. A
// moved site may get a property of its own; mixed IDs within one site split its reports.
// https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes#prepare-new-site
function analyticsSpread(read, notes) {
  const sets = new Map(), // the IDs joined -> pages
    none = [];
  for (const p of read) {
    const k = (p.hygieneSignals.tags || []).join(" + ");
    if (!k) none.push(p.finalUrl);
    else (sets.get(k) || sets.set(k, []).get(k)).push(p.finalUrl);
  }
  if (!sets.size) return;
  if (none.length)
    notes.push(
      `${none.length} of ${read.length} pages carry no Google Analytics or Tag Manager tag while the rest do, e.g. ${quote(none[0])}, so visits to them aren't measured. Information only: fine for a page left out on purpose.`,
    );
  if (sets.size > 1) {
    const by = [...sets].sort((a, b) => b[1].length - a[1].length);
    notes.push(
      `The pages set up different Google tag IDs: ${by
        .slice(0, 4)
        .map(([ids, l]) => `${ids} on ${l.length} page${l.length === 1 ? "" : "s"}`)
        .join(
          "; ",
        )}, e.g. ${quote(by.at(-1)[1][0])}. A site usually sends every page to one GA4 property and one Tag Manager container, or its reports split. Information only; after a move, a new ID for the new site is fine.`,
    );
  }
}

// Compares the Markdown served for Accept: text/markdown with the page's words, on the render sample, only when the
// start page served Markdown (mdHome). Cloudflare's conversion drops header, footer and nav and appends the JSON-LD in
// a ```json block, so a converted copy still matches.
// https://developers.cloudflare.com/fundamentals/reference/markdown-for-agents/
// The half-the-words lines and the 50-word minimum are local; a few words would swing the share.
export async function markdownCheck(site, { mdHome, renderSample }) {
  const { byPage, add, start: START, conc: CONC, get } = site;
  if (mdHome == null) return;
  const asked = renderSample.filter(u => byPage.get(u)?.markdownWords);
  const answers = await pool(asked, CONC, async u =>
    u === START.href ? null : get(u, { accept: "text/markdown", text: /^text\/markdown/i }),
  ); // the start page reuses mdHome
  for (const [i, u] of asked.entries()) {
    const p = byPage.get(u),
      res = answers[i];
    const text = res ? (res.status === 200 && /^text\/markdown/i.test(res.ct) ? res.body : null) : mdHome;
    if (text == null) continue;
    const md = text
      .replace(/```json[\s\S]*?```|!\[[^\]]*\]\([^)]*\)|<[^>]*>|https?:\/\/\S+/g, " ")
      .replace(/\]\([^)]*\)/g, "]");
    const words = new Set(pickMainWords(md.replace(NOSPACE_RUN, " "))),
      main = p.markdownWords.main.split(" "),
      pageWords = new Set(p.markdownWords.all.split(" "));
    const kept = main.filter(w => words.has(w)).length / main.length,
      unseen = words.size ? [...words].filter(w => !pageWords.has(w)).length / words.size : 0;
    if (kept < 0.5 || unseen > 0.5)
      add(
        "markdown-differs",
        u,
        `the Markdown has ${Math.round(100 * kept)}% of the page's main words, and ${Math.round(100 * unseen)}% of its own words aren't on the page; our own limit is half`,
      );
  }
}

// Markdown copies of pages, linked from llms.txt or a page's <link rel="alternate" type="text/markdown">. One answering
// 200 with neither a rel="canonical" Link header, which Google reads on files that aren't HTML, nor a noindex may be
// indexed as a duplicate of its page. The template tags looked for are our own list, and code is skipped.
// https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
const MD_COPIES = 20; // local cap
const TEMPLATE = new RegExp(String.raw`\{\{[^{}\n]{1,80}\}\}|\{%[^%\n]{1,80}%\}|${SHORTCODE.source}`);
export async function markdownCopies(site, { llmsMarkdown = [] }) {
  const { htmlPages, add, notes, conc: CONC, get, startOrigin: START_ORIGIN, toCrawl } = site;
  const from = new Map(llmsMarkdown.map(u => [u, "linked from llms.txt"]));
  for (const p of htmlPages) {
    const u = p.markdownAlt && clean(toCrawl(p.markdownAlt));
    if (u && new URL(u).origin === START_ORIGIN && !from.has(u))
      from.set(u, `the Markdown copy (rel=alternate) of ${p.finalUrl}`);
  }
  const urls = [...from.keys()].slice(0, MD_COPIES);
  if (from.size > MD_COPIES)
    notes.push(`${from.size} Markdown copies of pages were found; the first ${MD_COPIES} were checked (our own cap).`);
  const answers = await pool(urls, CONC, u =>
    get(u, { accept: "text/markdown,text/plain;q=0.9,*/*;q=0.8", text: /^text\/(x-)?(markdown|plain)/i }),
  );
  for (const [i, u] of urls.entries()) {
    const r = answers[i];
    if (r.status !== 200 || !/^text\/(x-)?(markdown|plain)/i.test(r.ct)) continue;
    if (
      !/\brel\s*=\s*"?canonical\b/i.test(r.headers.get("link") || "") &&
      !/\b(noindex|none)\b/i.test(r.headers.get("x-robots-tag") || "")
    )
      add("markdown-copy-duplicate", u, from.get(u));
    const left = r.body
      .replace(/^(```|~~~)[\s\S]*?^\1/gm, " ")
      .replace(/`[^`\n]*`/g, " ")
      .match(TEMPLATE)?.[0];
    if (left) add("markdown-template-leftovers", u, quote(left));
  }
}
