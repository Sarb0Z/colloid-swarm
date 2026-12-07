// @ts-check
// The crawler's HTTP layer: the private-address guard, the 429/503 brake and URL helpers.
import { lookup } from "node:dns";
import { get as httpGet, request as httpRequest } from "node:http";
import { get as httpsGet, request as httpsRequest } from "node:https";
import { Readable, pipeline } from "node:stream";
import { promisify } from "node:util";
import { createBrotliDecompress, createGunzip, createInflate } from "node:zlib";
import { guarded, isPublic, loopback } from "../lib/net.mjs";
import { bodyUpTo, retryAfter } from "../lib/http.mjs";
import { brake, sleep } from "../checks/crawl.mjs";
import { POLITE } from "./polite.mjs";

export const TEMPORARY = new Set([302, 303, 307]); // redirects that tell search engines the old URL may come back
// A redirect between URLs that differ only by a trailing slash counts under URL-02.
export const slashOnly = (a, b) => {
  const x = new URL(a),
    y = new URL(b);
  return (
    x.origin === y.origin && x.search === y.search && x.pathname.replace(/\/$/, "") === y.pathname.replace(/\/$/, "")
  );
};
// The home page's other addresses, which may redirect to it: index.html, default.aspx, /home, /en/, /en-us/.
export const homeAlias = p => /^\/((index|default)\.\w+|home\/?|[a-z]{2}([-_][a-z]{2})?\/?)$/i.test(p);
const SITEMAP_MAX = 50 * 1024 * 1024; // the sitemap protocol's limit per file, uncompressed
// Local cap on an unpacked page body, which also stops a small gzip that unpacks huge.
export const PAGE_MAX = 10 * 1024 * 1024;
// Reads one chunk past max when there's more, so callers can tell the body was cut.
export async function upTo(stream, max) {
  const chunks = [];
  let n = 0;
  for await (const c of stream) {
    chunks.push(c);
    if ((n += c.length) > max) break;
  }
  return Buffer.concat(chunks);
}

// A local dev server, for notes. Narrower than the private-address test on purpose: tests run a "staging" server on
// 127.0.0.2.
export const isLocal = o => /^https?:\/\/(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\])(:\d+)?$/i.test(o);
// A local build or LAN server: no CDN or firewall sits in front, so its headers often aren't production's.
export const devServer = start =>
  isLocal(start.origin) || /^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\./.test(start.hostname);
// Only a public host may be sent to an outside service.
export { isPublic };
export const urlOr = (u, base) => {
  try {
    return new URL(u, base);
  } catch {
    return null;
  }
}; // template bugs produce invalid URLs
// Backs toCrawl: rewrites public-origin URLs onto the crawled origin.
export function mapOrigin(u, SITE_ORIGIN, START_ORIGIN) {
  try {
    const x = new URL(u);
    if (SITE_ORIGIN && x.origin === SITE_ORIGIN && SITE_ORIGIN !== START_ORIGIN)
      return START_ORIGIN + x.pathname + x.search;
    return x.href;
  } catch {
    return u;
  }
}
export function clean(u, base) {
  try {
    const x = new URL(u, base);
    x.hash = "";
    return x.href;
  } catch {
    return null;
  }
}
export const pathKey = u => {
  const x = new URL(u);
  return x.pathname + x.search;
};
/** A paginated list's page number, from ?page= (or pg, paged) or /page/N/, and the URL of its first page. Not ?p=:
 * on WordPress, /?p=123 is a post's shortlink.
 * @param {string} u @returns {{ n: number, first: string } | null} */
export function pageOf(u) {
  const x = urlOr(clean(u));
  if (!x) return null;
  const k = [...x.searchParams.keys()].find(k => /^(page|pg|paged)$/i.test(k) && /^\d+$/.test(x.searchParams.get(k)));
  const m = /^(.*\/)page\/(\d+)\/?$/i.exec(x.pathname);
  if (!k && !m) return null;
  const n = Number(k ? x.searchParams.get(k) : m[2]);
  if (k) x.searchParams.delete(k);
  else x.pathname = m[1];
  return { n, first: x.href };
}

// --header-file: "Name: value" lines and # comments. Errors name the line, never the value. The names the crawler
// sends itself, and the hop-by-hop ones, are refused.
// https://www.rfc-editor.org/rfc/rfc9110#section-5.1
const OWN_HEADERS =
  /^(host|user-agent|accept|accept-encoding|range|connection|content-length|transfer-encoding|keep-alive|te|upgrade|expect)$/i;
/** @param {string} text @param {number} [now] @returns {Record<string, string>} names lowercased */
export function readHeaderFile(text, now = Date.now()) {
  const headers = /** @type {Record<string, string>} */ ({});
  for (const [i, line] of text.split(/\r?\n/).entries()) {
    if (!line.trim() || line.trimStart().startsWith("#")) continue;
    const m = /^([!#$%&'*+.^`|~\w-]+):[ \t]*([\t\x20-\x7e]*?)[ \t]*$/.exec(line);
    if (!m || !m[2]) throw new Error(`line ${i + 1} isn't a "Name: value" header`);
    if (OWN_HEADERS.test(m[1])) throw new Error(`line ${i + 1} sets ${m[1]}, which the crawler sets itself`);
    headers[m[1].toLowerCase()] = m[2];
  }
  if (!Object.keys(headers).length) throw new Error("it has no headers");
  // A Shopify crawler signature can't be renewed, and an expired one is rate-limited like any crawler.
  // https://help.shopify.com/en/manual/promoting-marketing/seo/crawling-your-store
  // https://www.rfc-editor.org/rfc/rfc9421#section-2.3
  const expires = Number(/;\s*expires=(\d+)/.exec(headers["signature-input"] || "")?.[1]) * 1000;
  if (expires && expires < now)
    throw new Error(
      `its Signature-Input expired on ${new Date(expires).toISOString().slice(0, 10)}. Create a new signature in Shopify admin (Online Store > Preferences > Crawler access)`,
    );
  return headers;
}

// fetch() for off-site URLs, connecting through guarded() so the address connected to is the one checked. The body is
// unpacked through pipeline(), not pipe(), so a timeout or dropped connection errors instead of hanging the unpacker.
// Exported for tests.
const UNPACK = { gzip: createGunzip, "x-gzip": createGunzip, deflate: createInflate, br: createBrotliDecompress };
// Keep HEAD so a status check never downloads the page.
export const pinnedFetch = (url, { headers, signal, method = "GET" }, dns) =>
  new Promise((ok, ko) => {
    (url.startsWith("https:") ? httpsRequest : httpRequest)(
      url,
      { method, headers: { ...headers, "accept-encoding": "gzip, deflate, br" }, signal, lookup: guarded(dns) },
      res => {
        try {
          const h = new Headers();
          for (let i = 0; i < res.rawHeaders.length; i += 2) h.append(res.rawHeaders[i], res.rawHeaders[i + 1]);
          const unpack = UNPACK[(h.get("content-encoding") || "").trim().toLowerCase()];
          ok(
            new Response(
              method === "HEAD" || [204, 205, 304].includes(res.statusCode)
                ? null
                : /** @type {ReadableStream} */ (Readable.toWeb(unpack ? pipeline(res, unpack(), () => {}) : res)),
              { status: res.statusCode, headers: h },
            ),
          );
        } catch (e) {
          res.destroy();
          ko(e);
        }
      },
    )
      .on("error", ko)
      .end();
  });

// One crawl's request state. toCrawl is a function because seo-crawl.mjs may learn the public origin mid-crawl (from
// robots.txt, the sitemap or the home page's canonical). Tests pass their own dns. headers: --header-file's.
// Encoding as browsers pick it: BOM, Content-Type charset, <meta charset> in the first 1,024 bytes, else UTF-8.
// https://html.spec.whatwg.org/multipage/parsing.html#determining-the-character-encoding
export function decodeAs(b, ct = "") {
  const bom =
    b[0] === 0xef && b[1] === 0xbb && b[2] === 0xbf
      ? "utf-8"
      : b[0] === 0xff && b[1] === 0xfe
        ? "utf-16le"
        : b[0] === 0xfe && b[1] === 0xff
          ? "utf-16be"
          : null;
  const label =
    bom ||
    /charset\s*=\s*["']?([\w.:-]+)/i.exec(ct)?.[1] ||
    /<meta\b[^>]*charset\s*=\s*["']?([\w.:-]+)/i.exec(Buffer.from(b.subarray(0, 1024)).toString("latin1"))?.[1];
  try {
    return new TextDecoder(label || "utf-8").decode(b);
  } catch {
    return new TextDecoder().decode(b);
  }
}

export function createFetcher({
  startOrigin: START_ORIGIN,
  ua: UA,
  toCrawl,
  dns = lookup,
  headers: SITE = {},
  polite = false,
  fresh = false, // --fresh: ask caches for a fresh copy, for a recheck after a fix
}) {
  const blocked = new Map(); // URL -> why it wasn't fetched
  // Sent to the crawled origin only. Redirects are followed by hand, so they never carry them to another host.
  const FRESH = fresh ? { "cache-control": "no-cache", pragma: "no-cache" } : {};
  const withSite = (url, h) => (urlOr(url)?.origin === START_ORIGIN ? { ...SITE, ...FRESH, ...h } : h);
  // Their values, as written and JSON-escaped, are hidden wherever a page echoes them back. Parts under 8 characters
  // stay, since they'd match ordinary text.
  const secrets = [
    ...new Set(
      Object.values(SITE)
        .flatMap(v => v.split(/\s+/))
        .filter(p => p.length >= 8)
        .flatMap(p => [p, JSON.stringify(p).slice(1, -1)]),
    ),
  ].sort((a, b) => b.length - a.length);
  /** @param {string} s */
  const hideSent = s => secrets.reduce((t, p) => t.split(p).join("[hidden]"), s);
  const publicLookup = /** @type {(host: string, opts: { all: boolean }) => Promise<unknown>} */ (
    promisify(guarded(dns))
  );
  // The crawled origin is never guarded, so a localhost or LAN site can be crawled, and a localhost crawl may reach
  // other local ports (a dev server redirecting to its API). Anything else on a private, reserved or cloud-metadata
  // address is blocked.
  const onSite = x => x.origin === START_ORIGIN || (loopback(new URL(START_ORIGIN).hostname) && loopback(x.hostname));
  async function offLimits(u) {
    let x;
    try {
      x = new URL(u);
    } catch {
      return null;
    }
    if (onSite(x)) return null;
    const why = !isPublic(u)
      ? `${x.host} isn't a public address`
      : await publicLookup(x.hostname, { all: true }).then(
          () => null,
          e => (e.code === "ENOTPUBLIC" ? e.message : null),
        );
    if (why) blocked.set(u, why);
    return why;
  }
  // Off-site requests connect to the address the guard checked, so a name can't resolve differently the second time
  // (DNS rebinding).
  // --polite: robots.txt decides what may be opened (crawl/polite.mjs sets allow and gap once it's read), the site
  // itself must be on a public address unless it's this computer, and refusals in a row back off further.
  const P = polite
    ? { allow: (/** @type {string} */ u) => true, gap: 0, next: 0, streak: 0, gaveUp: false, keepOut: false }
    : null;
  const guardOwn = !!P && !loopback(new URL(START_ORIGIN).hostname);
  const request = (url, init) => (onSite(new URL(url)) && !guardOwn ? fetch(url, init) : pinnedFetch(url, init, dns));
  // After giving up, nothing more is asked of the site, by the crawl or any later check.
  const keptOut = url => !!P && urlOr(url)?.origin === START_ORIGIN && (P.gaveUp || !P.allow(url));
  const KEPT_OUT = () => ({
    status: 0,
    error: P?.gaveUp ? "the crawler gave up on the site" : "robots.txt keeps the crawler out",
    refused: true,
    kept: true,
    headers: new Headers(),
    ct: "",
    body: "",
  });
  // Crawl-delay: each request takes the next slot.
  const spaced = async () => {
    if (!P?.gap) return;
    const at = Math.max(Date.now(), P.next);
    P.next = at + P.gap;
    if (at > Date.now()) await sleep(at - Date.now());
  };
  // A 429 pauses every request to the site for its Retry-After (local cap 30 s, 2 s when absent), then retries once.
  // Own-site requests also pause on a 503, Google's other temporary brake, and for 2 s on no answer. Bot comparisons
  // retry busy answers themselves, and a 503 to a bot may be a firewall, so only a 429 pauses them. brake() caps the
  // pauses at 2 minutes in all.
  // https://developers.google.com/search/docs/crawling-indexing/http-network-errors
  const slow = brake();
  const slowDown = res => {
    slow.busy++;
    const asked = retryAfter(res.headers.get("retry-after"));
    if (!P) return slow.pause(Math.min(asked ?? 2000, 30000));
    // 2, 4, 8, 16 s, or longer when the site asks, then give up: our own steps for someone else's site.
    if (++P.streak >= POLITE.giveUp) P.gaveUp = true;
    slow.pause(Math.min(Math.max(asked ?? 0, 2000 * 2 ** (P.streak - 1)), 60000));
  };
  // manual: false goes through follow(), so each hop passes the guard. text is the content-type pattern of 2xx bodies
  // to read (true: HTML, XML, plain text). A body over max comes back empty and marked `over`, and an unread body is
  // drained only up to PAGE_MAX, so no endless answer can fill memory. cookie: false leaves out --header-file's Cookie.
  async function get(
    url,
    {
      manual = true,
      text = /** @type {boolean | RegExp} */ (true),
      ua = UA,
      accept = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
      max = PAGE_MAX,
      lang = /** @type {string | undefined} */ (undefined),
      headers: more = /** @type {Record<string, string>} */ ({}),
      method = "GET",
      range = /** @type {string | undefined} */ (undefined),
      cookie = true,
    } = {},
  ) {
    if (!manual) return follow(url, ua);
    if (keptOut(url)) return KEPT_OUT();
    const own = ua === UA && urlOr(url)?.origin === START_ORIGIN;
    const headers = withSite(url, {
      "user-agent": ua,
      accept,
      ...(lang ? { "accept-language": lang } : {}),
      ...(range ? { range } : {}),
      ...more,
    });
    if (!cookie) delete headers.cookie;
    let waited = false;
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        if (slow.until > Date.now()) await sleep(slow.until - Date.now());
        await spaced();
        const t = performance.now(); // time to the response headers, in ms
        const res = await request(url, {
          method,
          redirect: "manual",
          headers,
          signal: AbortSignal.timeout(20000),
        });
        if ((res.status === 429 || (res.status === 503 && own)) && !waited) {
          waited = true;
          attempt--;
          slowDown(res);
          await bodyUpTo(res, PAGE_MAX).catch(() => {});
          continue;
        }
        if (P && own && res.status !== 429) P.streak = 0;
        const ms = Math.round(performance.now() - t),
          ct = res.headers.get("content-type") || "";
        const want = text === true ? /html|xml|text\/plain/ : text;
        // Google reads robots.txt whatever its type (S3 serves octet-stream).
        const readable = want && (want.test(ct) || (text === true && (!ct || new URL(url).pathname === "/robots.txt")));
        let body = "",
          over = false,
          peek;
        if (readable && res.status < 300) {
          const b = await bodyUpTo(res, max);
          if (!(over = !b)) body = hideSent(decodeAs(b, ct));
        } else if (res.status >= 400 && /html/.test(ct)) {
          // A bot challenge can come with an error status, so checks/bots.mjs looks at the error page too.
          const b = await bodyUpTo(res, 65536).catch(() => null);
          if (b) peek = hideSent(decodeAs(b, ct));
        } else await bodyUpTo(res, PAGE_MAX).catch(() => {});
        return {
          status: res.status,
          headers: res.headers,
          ct,
          body,
          location: res.headers.get("location"),
          ms,
          over,
          ...(peek ? { peek } : {}),
        };
      } catch (e) {
        // The guard refused the resolved address at connect time, so a retry would fail the same way.
        if (e.code === "ENOTPUBLIC")
          return { status: 0, error: e.message, refused: true, headers: new Headers(), ct: "", body: "" };
        if (attempt === 1)
          return { status: 0, error: String(e.message || e), headers: new Headers(), ct: "", body: "" };
        if (own) {
          slow.silent++;
          slow.pause(2000);
        } else await sleep(500);
      }
    }
  }
  // A blocked redirect ends the chain at the redirect itself, which is what the server answered. Google follows 10 hops
  // for pages and 5 for robots.txt, so seo-crawl.mjs passes 5 there.
  // https://developers.google.com/search/docs/crawling-indexing/http-network-errors
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  // The same host apart from www, or both on this computer.
  const ownSite = (next, from) => {
    const bare = h => h.replace(/^www\./, ""),
      n = new URL(next).hostname;
    return [START_ORIGIN, from].some(o => {
      const h = new URL(o).hostname;
      return bare(h) === bare(n) || (loopback(h) && loopback(n));
    });
  };
  async function follow(url, ua, hops = 10, lang = undefined) {
    const chain = [];
    let cur = url,
      why = await offLimits(cur),
      last = null;
    if (why) return { status: 0, error: why, chain, finalUrl: cur, headers: new Headers(), ct: "", body: "" };
    for (let i = 0; i <= hops; i++) {
      const r = await get(cur, { ua, lang });
      if (r.refused) {
        blocked.set(cur, r.error);
        return last ? { ...last, chain, finalUrl: chain.at(-1).url } : { ...r, chain, finalUrl: cur };
      }
      chain.push({ url: cur, status: r.status });
      if (r.status >= 300 && r.status < 400 && r.location) {
        const next = new URL(r.location, cur).href;
        // Redirects to another public site are recorded, never followed or resolved; private ones are refused below.
        if (!ownSite(next, url) && isPublic(next)) return { ...r, chain, finalUrl: next, offSite: true };
        if ((why = await offLimits(next))) return { ...r, chain, finalUrl: cur };
        last = r;
        cur = next;
        continue;
      }
      return { ...r, chain, finalUrl: cur };
    }
    return { status: 0, error: "too many redirects", chain, finalUrl: cur, headers: new Headers(), ct: "", body: "" };
  }
  // The start of an own-site file by Range request, read no further if the range is ignored. A redirect off the site
  // returns null, so no third party is contacted, as does one that maps back onto the same URL, which would loop.
  // size is the whole file: Content-Range's total, or Content-Length when the range is ignored. Answers are cached per
  // URL and max, since several checks read the same file, and a 429 or 503 slows the crawl and retries once.
  const starts = new Map();
  const firstBytes = (url, max = 65536) => {
    const k = `${max} ${url}`;
    return starts.get(k) ?? starts.set(k, readStart(url, max)).get(k);
  };
  async function readStart(url, max) {
    if (keptOut(url)) return null;
    try {
      let waited = false;
      for (let hop = 0; hop < 5; hop++) {
        if (slow.until > Date.now()) await sleep(slow.until - Date.now());
        const r = await fetch(url, {
          redirect: "manual",
          headers: withSite(url, {
            "user-agent": UA,
            range: `bytes=0-${max - 1}`,
            accept: "image/avif,image/webp,image/*,*/*;q=0.8",
          }),
          signal: AbortSignal.timeout(15000),
        });
        if ((r.status === 429 || r.status === 503) && !waited) {
          waited = true;
          hop--;
          slowDown(r);
          await r.body?.cancel();
          continue;
        }
        const loc = r.headers.get("location");
        if (r.status >= 300 && r.status < 400 && loc) {
          await r.body?.cancel();
          const next = clean(toCrawl(new URL(loc, url).href));
          if (!next || next === url || new URL(next).origin !== START_ORIGIN) return null;
          url = next;
          continue;
        }
        const chunks = [];
        let n = 0;
        if (r.body)
          for await (const c of r.body) {
            chunks.push(c);
            if ((n += c.length) >= max) break;
          }
        return {
          status: r.status,
          type: r.headers.get("content-type") || "",
          headers: r.headers,
          bytes: Buffer.concat(chunks),
          size:
            Number(
              r.status === 206
                ? r.headers.get("content-range")?.match(/\/(\d+)$/)?.[1]
                : r.headers.get("content-length"),
            ) || 0,
        };
      }
      return { status: 0, error: "too many redirects" };
    } catch (e) {
      return { status: 0, error: String(e.message || e) };
    }
  }
  // Gunzips by the magic bytes, whatever the content type says: fetch undoes only Content-Encoding, and a .gz file may
  // be compressed twice. Redirects are followed by hand, 5 at most, so each hop passes the guard.
  async function fetchSitemap(url, retry = true) {
    if (P?.keepOut) return KEPT_OUT(); // sitemaps a robots.txt lists stay readable, unless it couldn't be read
    try {
      let res,
        waited = false;
      for (let hop = 0; ; hop++) {
        const why = await offLimits(url);
        if (why) return { status: 0, error: why };
        if (slow.until > Date.now()) await sleep(slow.until - Date.now());
        res = await request(url, {
          redirect: "manual",
          headers: withSite(url, { "user-agent": UA, accept: "application/xml,text/xml;q=0.9,*/*;q=0.8" }),
          signal: AbortSignal.timeout(60000),
        });
        if ((res.status === 429 || (res.status === 503 && urlOr(url)?.origin === START_ORIGIN)) && !waited) {
          waited = true;
          hop--;
          slowDown(res);
          await res.body?.cancel();
          continue;
        }
        const loc = res.headers.get("location");
        if (res.status < 300 || res.status > 399 || !loc || hop === 5) break;
        await res.body?.cancel();
        url = new URL(loc, url).href;
      }
      if (res.status !== 200 || !res.body) {
        await res.body?.cancel();
        return { status: res.status };
      }
      let buf = await upTo(res.body, SITEMAP_MAX);
      if (buf[0] === 0x1f && buf[1] === 0x8b) {
        const gz = createGunzip();
        gz.end(buf);
        buf = await upTo(gz, SITEMAP_MAX).catch(() => null);
        if (!buf) return { status: 200, body: "", broken: "it's a gzip file that doesn't unzip" };
      }
      const bom = buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf ? 3 : 0;
      return { status: 200, body: buf.toString("utf8", bom, SITEMAP_MAX), tooBig: buf.length > SITEMAP_MAX };
    } catch (e) {
      if (e.code === "ENOTPUBLIC") {
        blocked.set(url, e.message);
        return { status: 0, error: e.message };
      }
      if (retry) {
        await sleep(500);
        return fetchSitemap(url, false);
      }
      return { status: 0, error: String(e.message || e) };
    }
  }
  // Raw header lines, since fetch joins repeated headers with commas: "bingbot: noarchive" then "noindex" would read as
  // one value whose noindex is Bing's.
  const xRobotsLines = url =>
    new Promise(ok => {
      const req = (url.startsWith("https:") ? httpsGet : httpGet)(
        url,
        {
          headers: withSite(url, { "user-agent": UA, accept: "text/html" }),
          timeout: 15000,
          ...(onSite(new URL(url)) ? {} : { lookup: guarded(dns) }),
        },
        res => {
          const lines = [];
          for (let i = 0; i < res.rawHeaders.length; i += 2)
            if (res.rawHeaders[i].toLowerCase() === "x-robots-tag") lines.push(res.rawHeaders[i + 1]);
          res.destroy();
          ok(res.statusCode === 200 ? lines : null);
        },
      );
      req.on("timeout", () => req.destroy(new Error("timeout"))).on("error", () => ok(null));
    });
  return { get, follow, firstBytes, fetchSitemap, xRobotsLines, blocked, slow, withSite, hideSent, polite: P };
}

/** The same site on another origin: www added or dropped, http upgraded to https, or another address on this computer.
 * @param {URL} a @param {URL} b */
export const sameSite = (a, b) =>
  (loopback(a.hostname) && loopback(b.hostname)) ||
  ((a.protocol === b.protocol || b.protocol === "https:") &&
    a.hostname.replace(/^www\./, "") === b.hostname.replace(/^www\./, ""));

/** Where the start URL's redirects lead off its own origin, or null. The crawl follows links on one origin only, so a
 * start URL that moves to www or https would otherwise give one page. HEAD asks no page body; another site is named,
 * not asked, and an address that doesn't answer or that the private-address guard refuses counts as no redirect.
 * @param {URL} start @param {{ ua: string, headers?: Record<string, string>, fresh?: boolean }} o */
export async function landing(start, { ua, headers, fresh = false }) {
  const { get } = createFetcher({ startOrigin: start.origin, ua, toCrawl: u => u, headers, fresh });
  let u = start;
  for (let hop = 0; hop < 10; hop++) {
    const r = await get(u.href, { method: "HEAD", text: false });
    if (!r.status) return null;
    const next = r.status >= 300 && r.status < 400 && r.location ? urlOr(r.location, u) : null;
    if (!next) break;
    if (!sameSite(start, next)) return next;
    u = next;
  }
  return u.origin !== start.origin ? u : null;
}
