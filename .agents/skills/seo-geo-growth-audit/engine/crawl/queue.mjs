// @ts-check
// The crawl queue. seo-crawl.mjs runs it twice: the start page first, then the sitemap's URLs and every link found.
import { platformOf } from "../checks/platform.mjs";
import { FILE_EXT, tagsOf } from "../lib/html.mjs";
import { quote } from "../lib/findings.mjs";
import { PAGE_MAX, clean, pageOf, urlOr } from "./fetch.mjs";
import { agentRule, analyze } from "./page.mjs";
import { productImages } from "../checks/media.mjs";
import { blockOf, challengeOf } from "../checks/bots.mjs";

/** Runs fn over items, at most conc at once, so the checks' own requests keep to --concurrency. Results come back in
 * item order, so findings don't depend on which answer came first.
 * @template T, R
 * @param {T[]} items
 * @param {number} conc
 * @param {(item: T) => Promise<R>} fn
 * @returns {Promise<R[]>} */
export async function pool(items, conc, fn) {
  const out = new Array(items.length);
  let next = 0;
  // A missing or zero conc means one worker, never none, which would leave every answer empty.
  await Promise.all(
    Array.from({ length: Math.min(Math.max(1, conc || 1), items.length) }, async () => {
      while (next < items.length) {
        const i = next++;
        out[i] = await fn(items[i]);
      }
    }),
  );
  return out;
}

// A link that acts instead of showing a page: log out, delete or remove, add to cart, a one-time token. Sites should
// refuse these over GET, but many don't, and with --header-file a GET to /logout ends the login mid-crawl.
// https://www.rfc-editor.org/rfc/rfc9110#section-9.2.1
const ACTION_PATH =
  /\/(log[-_]?out|log[-_]?off|sign[-_]?out|sign[-_]?off|delete|remove|add[-_]?to[-_]?cart)(\.\w+)?(\/|$)|\/cart\/(add|clear)(\.js)?\/?$/i;
const ACTION_KEY = /^(add[-_]?to[-_]?cart|remove_item|logout|nonce|_wpnonce|(?!(page|next)[-_]?token$)\w*[-_]?token)$/i;
/** @param {string} u */
export function actionLink(u) {
  const x = new URL(u);
  return (
    ACTION_PATH.test(x.pathname) ||
    [...x.searchParams].some(
      ([k, v]) => ACTION_KEY.test(k) || (/^(action|do)$/i.test(k) && /^(log-?out|delete|remove|trash)$/i.test(v)),
    )
  );
}

/**
 * @param {{ start: URL, startOrigin: string, max: number, conc: number, includeQuery: boolean, inSection: (path: string) => boolean,
 *   allowed?: (url: string) => boolean, stopped?: () => boolean,
 *   fetcher: { follow: Function, xRobotsLines: Function }, page: any, toCrawl: (u: string) => string, notes: string[] }} o
 */
export function createCrawler({
  start: START,
  startOrigin: START_ORIGIN,
  max: MAX,
  conc: CONC,
  includeQuery: INCLUDE_QUERY,
  inSection,
  fetcher: { follow, xRobotsLines },
  page,
  toCrawl,
  notes,
  allowed = () => true, // --polite: what robots.txt lets the crawler open
  stopped = () => false, // --polite: the site kept refusing
}) {
  const pages = new Map(); // requested crawl URL -> record
  const queue = [];
  const seen = new Set(),
    challenges = [], // { url, by, block? }: the URLs a bot challenge or a firewall block answered, and who sent it
    actions = [], // action links left unasked
    disallowed = []; // URLs robots.txt keeps the crawler out of (--polite)
  let fetched = 0,
    capped = false,
    platform = /** @type {{ name: string, plugin?: string } | null} */ (null);
  function enqueue(u, from) {
    const c = clean(u, from);
    if (!c) return;
    const x = new URL(c);
    if (x.origin !== START_ORIGIN) return;
    if (FILE_EXT.test(x.pathname)) return;
    // Cloudflare serves its own endpoints under /cdn-cgi/ on every site it fronts; they aren't the site's pages.
    // https://developers.cloudflare.com/fundamentals/reference/cdn-cgi-endpoint/
    if (x.pathname.startsWith("/cdn-cgi/")) return;
    // Google treats each page of a paginated list as a page of its own, so a page-number query alone is followed.
    // https://developers.google.com/search/docs/specialty/ecommerce/pagination-and-incremental-page-loading
    if (x.search && !INCLUDE_QUERY && new URL(pageOf(c)?.first ?? c).search) return;
    if (!inSection(x.pathname) && c !== clean(START.href)) return; // the start page is always the way in
    if (seen.has(c)) return;
    seen.add(c);
    queue.push(c);
  }
  // Own-origin stylesheets, for checks/assets.mjs.
  const ownStylesheets = (html, base) => [
    ...new Set(
      tagsOf(html.replace(/<!--[\s\S]*?-->/g, " "), "link")
        .filter(
          l => l.href && /(^|\s)stylesheet(\s|$)/i.test(l.rel || "") && !/(^|\s)alternate(\s|$)/i.test(l.rel || ""),
        )
        .map(l => {
          const x = urlOr(l.href.trim(), base);
          return x && /^https?:$/.test(x.protocol) ? clean(toCrawl(x.href)) : null;
        })
        .filter(c => c && new URL(c).origin === START_ORIGIN),
    ),
  ];
  async function crawlOne(u) {
    const r = await follow(u);
    if (r.kept) {
      disallowed.push(u); // --polite: robots.txt, or the crawler gave up
      return;
    }
    // A bot challenge or a firewall's block page isn't the page, so it stays out of the records and is never reported
    // as broken; seo-crawl.mjs notes it as not checked.
    const by = challengeOf(r),
      block = by ? null : blockOf(r);
    if (by || block) {
      challenges.push(block ? { url: r.finalUrl, by: block, block: true } : { url: r.finalUrl, by });
      return;
    }
    const rec = {
      url: u,
      status: r.status,
      finalUrl: r.finalUrl,
      chain: r.chain,
      error: r.error || null,
      headers: r.headers,
      ms: r.ms,
      offSite: !!r.offSite, // redirects to another site, which wasn't asked
    };
    pages.set(u, rec);
    // The builder the site runs on, from the start page alone, for the fix kit (checks/platform.mjs).
    if (u === clean(START.href) && r.status === 200) platform = platformOf(r.body || "", r.headers);
    if (r.status === 200 && /html/.test(r.ct) && /\S/.test(r.body)) {
      // Only a crawler prefix makes the joined header ambiguous, so the lines are read apart only then.
      const xrt = r.headers.get("x-robots-tag");
      // A check that throws skips this page's checks with a note. The page answered 200, so it's never reported as a
      // server error or a broken link.
      let a;
      try {
        a = analyze(
          r.finalUrl,
          r.body,
          r.headers,
          xrt && xrt.toLowerCase().split(",").some(agentRule) ? await xRobotsLines(r.finalUrl) : null,
          page,
        );
      } catch (e) {
        notes.push(
          `A check couldn't read ${quote(r.finalUrl)} (${quote(String(e.message).split("\n")[0])}), so that page's checks were skipped.`,
        );
        return;
      }
      Object.assign(rec, a, {
        html: true,
        productImages: productImages(r.body),
        stylesheets: ownStylesheets(r.body, a.base),
      });
      rec.links = [];
      // On a local crawl with --site-origin, an absolute link to the public origin means the crawled page.
      rec.mainLinks = new Set(
        a.mainHrefs
          .map(h => clean(h, a.base))
          .filter(Boolean)
          .map(toCrawl),
      );
      for (const l of a.anchors) {
        if (!l.href || /^(mailto|tel|javascript|sms):/i.test(l.href)) continue;
        const raw = clean(l.href, a.base),
          c = raw && toCrawl(raw);
        if (!c) continue;
        if (new URL(c).origin !== START_ORIGIN) continue;
        rec.links.push({ url: c, text: l.text, rel: l.rel });
        enqueue(c, r.finalUrl);
      }
      for (const b of a.crumbs) enqueue(toCrawl(b), r.finalUrl);
      for (const c of a.canonicals.slice(0, 1)) {
        const x = c && urlOr(c, a.base);
        if (x) enqueue(toCrawl(x.href), r.finalUrl);
      }
    } else if (r.over) {
      // seo-crawl.mjs still flags it as over Googlebot's 2 MB
      rec.over = true;
      notes.push(
        `${quote(r.finalUrl)} is over ${PAGE_MAX / 1048576} MB (once unpacked), our own limit for one page, so it wasn't read or checked.`,
      );
    } else if (r.status === 200 && /html/.test(r.ct)) rec.empty = true; // site-pages.mjs flags it
  }
  async function runQueue() {
    await new Promise(done => {
      let active = 0;
      const pump = () => {
        while (active < CONC && queue.length && fetched < MAX && !stopped()) {
          const u = queue.shift();
          // Here rather than in enqueue: sitemap entries join the queue directly.
          if (actionLink(u)) {
            actions.push(u);
            continue;
          }
          if (!allowed(u)) {
            disallowed.push(u);
            continue;
          }
          active++;
          fetched++;
          crawlOne(u)
            .catch(e => pages.set(u, { url: u, status: 0, error: String(e) }))
            .finally(() => {
              active--;
              pump();
            });
        }
        if (fetched >= MAX && queue.length) capped = true;
        if (active === 0 && (!queue.length || fetched >= MAX || stopped())) done();
      };
      pump();
    });
  }
  return {
    pages,
    queue,
    seen,
    challenges,
    actions,
    disallowed,
    enqueue,
    run: runQueue,
    get fetched() {
      return fetched;
    },
    get capped() {
      return capped;
    },
    get platform() {
      return platform;
    },
  };
}
