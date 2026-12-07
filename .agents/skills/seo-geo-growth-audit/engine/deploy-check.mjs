#!/usr/bin/env node
// @ts-check
// Fast post-deploy check for CI: exits 1 on anything that keeps search engines out, 2 on bad usage.
import { lookup as dnsLookup } from "node:dns";
import { isMain } from "./lib/is-main.mjs";
import { parseArgs } from "./lib/args.mjs";
import { Fail, annotation, runMain, warnProxy } from "./lib/cli.mjs";
import { isPublic, pinnedGet } from "./lib/net.mjs";
import { tlsCert } from "./checks/tls.mjs";
import { allowedBy, groupFor, groupOf, parseRobots } from "./lib/robots.mjs";
import { headEndOf, stripNonContent, tagsOf } from "./lib/html.mjs";
import { canonicalsOf } from "./crawl/canonical.mjs";
import { blockOf, challengeOf } from "./checks/challenge.mjs";
import { urlOr } from "./crawl/fetch.mjs";
import { VERSION } from "./update-check.mjs";
import { anomaliesIn, anomalyNote, searchConsole } from "./google/search-console.mjs";

const UA = "seo-supervisor-deploy-check/" + VERSION,
  TIMEOUT = 10000,
  DAY = 864e5;

// Redirects are followed by hand, 5 at most. Off the site's origin the address must be public, and pinnedGet connects
// only to the address it checked, so a name can't pass the check and then resolve elsewhere (DNS rebinding). With stay,
// a redirect off the origin ends the load, as { left: the address }.
async function load(url, origin, { fetchFn, lookup, stay = false }) {
  let hops = 0;
  try {
    for (; hops <= 5; hops++) {
      if (new URL(url).origin !== origin) {
        if (stay) return { left: url, url, hops };
        if (!isPublic(url))
          return { error: `${new URL(url).host} isn't a public address, so it wasn't visited`, url, hops };
        let asked = 0;
        const got = await pinnedGet(url, {
          headers: { "user-agent": UA },
          dns: lookup,
          timeout: TIMEOUT,
          hops: 5 - hops,
          allow: u => (asked++, isPublic(u)),
          read: (r, u) => ({ res: asResponse(r), url: u }),
        });
        return got.reason
          ? { error: got.reason.replace(/^couldn't connect \((\w+)\)$/, (m, c) => (WHY[c] ? why(c) : m)), url, hops }
          : { ...got, hops: hops + asked - 1 };
      }
      const res = await fetchFn(url, {
        redirect: "manual",
        headers: { "user-agent": UA },
        signal: AbortSignal.timeout(TIMEOUT),
      });
      const loc = res.status >= 300 && res.status < 400 && res.headers.get("location");
      if (!loc) return { res, url, hops };
      await res.body?.cancel();
      url = new URL(loc, url).href;
    }
    return { error: "it redirects more than 5 times", url, hops, redirects: true };
  } catch (e) {
    return {
      error:
        e.name === "TimeoutError"
          ? `no answer within ${TIMEOUT / 1000} seconds`
          : why(e.cause?.code) || e.cause?.message || e.message,
      url,
      hops,
    };
  }
}
// pinnedGet's answer, shaped like the parts of a fetch() Response the checks read.
const asResponse = r => ({
  status: r.statusCode,
  headers: {
    get: k => {
      const v = r.headers[k.toLowerCase()];
      return v == null ? null : [v].flat().join(", ");
    },
  },
  text: async () => {
    let s = "";
    r.setEncoding("utf8");
    for await (const c of r) s += c;
    return s;
  },
  body: {
    cancel: async () => {
      r.destroy();
    },
  },
});
const WHY = {
  ECONNREFUSED: "the server refused the connection",
  ECONNRESET: "the connection was dropped",
  ETIMEDOUT: "the connection timed out",
  ENOTFOUND: "the name isn't in DNS",
  EAI_AGAIN: "DNS didn't answer",
  CERT_HAS_EXPIRED: "the certificate has expired",
};
const why = code => code && (WHY[code] ? `${WHY[code]} (${code})` : code);

const attr = (tag, name) => {
  const m = new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>]+))`, "i").exec(tag);
  return m ? (m[1] ?? m[2] ?? m[3]) : null;
};
const tags = (html, el) => html.match(new RegExp(`<${el}\\b[^>]*>`, "gi")) || [];
// noindex, or none (which includes it), for bot. Another crawler's directive, and max-image-preview's "none" value,
// aren't its noindex. Bing reads <meta name="bingbot"> and a "bingbot:" X-Robots-Tag the same way.
// https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag
// https://www.bing.com/webmasters/help/robots-meta-tags-and-attributes-that-bing-supports-5198d240
// Known limit: a directive after another crawler's name ("otherbot: nofollow, noindex") reads as everyone's. Carry the
// crawler name across the list, as backlinks.mjs pageNofollow does, if that matters.
function noindexOf(html, header, bot = "googlebot") {
  const meta = tags(stripNonContent(html), "meta")
    .filter(t => ["robots", bot].includes((attr(t, "name") || "").toLowerCase()))
    .find(t => (attr(t, "content") || "").split(",").some(d => /^(noindex|none)$/i.test(d.trim())));
  if (meta) return `a meta tag says ${meta.replace(/\s+/g, " ")}`;
  const h = (header || "")
    .split(",")
    .map(d => d.trim())
    .find(d => {
      const m = /^(?:([a-z][\w-]*)\s*:\s*)?(noindex|none)$/i.exec(d);
      return m && (!m[1] || m[1].toLowerCase() === bot);
    });
  return h ? `the X-Robots-Tag header says ${h}` : null;
}

// The staging copy after launch, as [state, text]: fine when it doesn't answer, asks for a login, redirects away,
// errors or is noindex. A robots.txt block alone isn't: a blocked URL can still be indexed from links to it.
// https://developers.google.com/search/docs/crawling-indexing/control-what-you-share
// https://developers.google.com/search/docs/crawling-indexing/robots/intro
async function stagingState(staging, o) {
  const origin = new URL(staging).origin,
    r = await load(origin + "/", origin, { ...o, stay: true });
  const is = `The staging copy (${origin})`;
  if (r.error) return ["ok", `${is} doesn't answer: ${r.error}.`];
  if (r.left) return ["ok", `${is} redirects to ${r.left}.`];
  const s = r.res.status;
  if (s !== 200) {
    await r.res.body?.cancel();
    return [
      "ok",
      s === 401 || s === 403 ? `${is} asks for a login (${s}).` : `${is} answers ${s}, so it can't be indexed.`,
    ];
  }
  const body = await r.res.text().catch(() => ""),
    n = noindexOf(body, r.res.headers.get("x-robots-tag"));
  if (n) return ["ok", `${is} is noindex: ${n}.`];
  if (/<input\b[^>]*\btype\s*=\s*["']?password\b/i.test(body)) return ["ok", `${is} shows a login form.`];
  const robots = await load(origin + "/robots.txt", origin, { ...o, stay: true }),
    txt =
      robots.res?.status === 200 ? await robots.res.text().catch(() => "") : (await robots.res?.body?.cancel(), null);
  const fix =
    "Put it behind a login (the surest way), or redirect it to the live site or answer 410, or at least add noindex.";
  return txt != null && !/<html/i.test(txt) && !allowedBy(groupOf(parseRobots(txt).google, "googlebot"), "/")
    ? [
        "warning",
        `${is} answers 200 with no login and no noindex. Its robots.txt blocks Googlebot, but that doesn't keep it out of Google: a blocked URL can still be indexed from links to it. ${fix}`,
      ]
    : [
        "warning",
        `${is} answers 200 and can be indexed: no login, no noindex, and robots.txt doesn't block it, so search engines can list it as a copy of the live site. ${fix}`,
      ];
}

// Error 1020 is only in a 403's body.
const withBody = async r => ({
  ...r,
  body: [200, 403].includes(r.res?.status) ? await r.res.text().catch(() => "") : (await r.res?.body?.cancel(), ""),
});
// A firewall's challenge or block page, or null. Verified Googlebot usually gets through, so it's a warning.
const wallOf = r => {
  if (!r.res) return null;
  const a = { status: r.res.status, headers: r.res.headers, body: r.body, finalUrl: r.url },
    c = challengeOf(a);
  return c ? `${c}'s bot challenge` : blockOf(a);
};

// A made-up URL at the root and in up to 3 top sections (a local cap), the ones the home page links to most, since a
// dynamic route (/blog/[slug]) can answer 200 for any slug. Once the root answers 200 the sections would only repeat
// it. A 200 with noindex is fine: Google accepts it where a real status is impractical.
// https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics
async function notFoundState(home, origin, o, sections, id) {
  if (!sections) {
    const own = new URL(home.url).origin,
      n = new Map();
    for (const a of tagsOf(home.body, "a")) {
      const u = a.href ? urlOr(a.href, home.url) : null,
        s = u?.origin === own && u.pathname.split("/")[1];
      if (s && !s.includes(".")) n.set(s, (n.get(s) || 0) + 1);
    }
    sections = [...n]
      .sort((a, b) => b[1] - a[1])
      .slice(0, 3)
      .map(([s]) => `/${s}`);
  }
  const ask = async path => {
    const asked = `${origin}${path}/seo-supervisor-404-probe-${id}`,
      r = await withBody(await load(asked, origin, o));
    return { ...r, asked, path: path + "/", noindex: !!noindexOf(r.body, r.res?.headers.get("x-robots-tag")) };
  };
  const root = await ask(""),
    got = [root, ...(root.res?.status === 200 ? [] : await Promise.all(sections.map(ask)))];
  const soft = got.filter(p => p.res?.status === 200 && !p.noindex);
  if (soft.length)
    return [
      "warning",
      `A made-up URL answers 200 instead of 404 (a soft 404): ${soft.map(p => `${p.asked} answers 200${p.hops ? ` after redirecting to ${p.url}` : ""}`).join("; ")}. Google wastes crawls on these and may index junk URLs. Return a real 404 for unknown paths, and don't redirect them to the home page.`,
    ];
  return [
    "ok",
    `Made-up URLs aren't served as pages to index: ${got
      .map(p =>
        p.error
          ? `${p.path} didn't answer (${p.error})`
          : p.noindex
            ? `${p.path} answers 200 with noindex, which Google accepts (a real 404 is plainer)`
            : `${p.path} answers ${p.res.status}`,
      )
      .join(", ")}.`,
  ];
}

/** The checks, in order, each { id, state: "ok" | "warning" | "blocker" | "skipped" | "info", text }; info never
 * counts. staging is the staging copy's address, checked last. notFoundPaths: the sections to ask a made-up URL in,
 * besides the root (default: the ones the home page links to most).
 * @param {string} site
 * @param {{ fetchFn?: typeof fetch, connect?: typeof tlsCert, lookup?: any, now?: number, staging?: string | null, notFoundPaths?: string[] | null }} [options] */
export async function deployCheck(
  site,
  {
    fetchFn = fetch,
    connect = tlsCert,
    lookup = dnsLookup,
    now = Date.now(),
    staging = null,
    notFoundPaths = null,
  } = {},
) {
  const t0 = Date.now(),
    origin = new URL(site).origin,
    o = { fetchFn, lookup },
    checks = [];
  const put = (id, state, text) => checks.push({ id, state, text });
  const https = origin.startsWith("https:"),
    host = new URL(origin).hostname,
    port = Number(new URL(origin).port) || 443;
  const [home, robots, cert] = await Promise.all([
    load(origin + "/", origin, o).then(withBody),
    load(origin + "/robots.txt", origin, o).then(withBody),
    https
      ? connect(host, port, TIMEOUT).then(
          c => ({ c, error: null }),
          e => ({ c: null, error: why(e.code) || e.message }),
        )
      : null,
  ]);
  const via = home.hops ? ` after ${home.hops === 1 ? "a redirect" : `${home.hops} redirects`} to ${home.url}` : "";
  const homeWall = wallOf(home),
    robotsWall = wallOf(robots),
    homeOk = home.res?.status === 200 && !homeWall,
    probing = homeOk && notFoundState(home, origin, o, notFoundPaths, now.toString(36));
  if (home.error) put("home", "blocker", `The home page didn't answer: ${home.error}.`);
  else if (homeWall)
    put(
      "home",
      "warning",
      `The home page answers ${home.res.status}${via} with ${homeWall}, not the page, so it wasn't read. Googlebot is usually let through: check with Search Console's URL Inspection, or run this from an address the firewall allows.`,
    );
  else put("home", homeOk ? "ok" : "blocker", `The home page answers ${home.res.status}${via}.`);
  if (!homeOk) put("noindex", "skipped", "The home page didn't load, so its robots rules weren't read.");
  else {
    const xrt = home.res.headers.get("x-robots-tag"),
      n = noindexOf(home.body, xrt),
      bing = !n && noindexOf(home.body, xrt, "bingbot");
    if (n)
      put(
        "noindex",
        "blocker",
        `The home page is noindex: ${n}. Search engines drop it, and often the whole site follows.`,
      );
    else if (bing)
      put(
        "noindex",
        "warning",
        `The home page is noindex for Bing only: ${bing}. Bing drops it, and often the whole site follows.`,
      );
    else put("noindex", "ok", "The home page isn't noindex.");
  }
  // Google halts crawling the whole site while robots.txt answers 5xx or 429, and reads a 4xx as no rules. Right after
  // a deploy that halt is immediate, so it's a blocker.
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  const rs = robots.res?.status,
    txt = rs === 200 && !/<html/i.test(robots.body) ? robots.body : null;
  // Googlebot obeys only its own group, or `User-agent: *` when it has none.
  const rules = txt != null ? parseRobots(txt) : null,
    ownGoogle = rules && groupFor(rules.google, "googlebot");
  // Past 5 redirects Google treats robots.txt as a 404: no rules, not an error.
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#http-status-codes
  if (robotsWall)
    put(
      "robots",
      "skipped",
      `robots.txt answers ${rs} with ${robotsWall}, so its rules weren't read. Check them in Search Console's robots.txt report.`,
    );
  else if ((robots.error && !robots.redirects) || rs >= 500 || rs === 429)
    put(
      "robots",
      "blocker",
      `robots.txt ${robots.error ? `didn't answer: ${robots.error}` : `answers ${rs}`}. Google stops crawling the whole site while it fails.`,
    );
  else if (!rules)
    put(
      "robots",
      "warning",
      `robots.txt ${robots.redirects ? "redirects more than 5 times" : rs === 200 ? "is an HTML page, not a robots.txt file" : `answers ${rs}`}, so Google reads it as no rules: nothing is blocked, and no sitemap is listed there.`,
    );
  else if (!allowedBy(groupOf(rules.google, "googlebot"), "/"))
    put(
      "robots",
      "blocker",
      ownGoogle
        ? "robots.txt blocks Googlebot from the whole site (its own User-agent: Googlebot group)."
        : "robots.txt blocks every crawler without a group of its own (User-agent: *) from the whole site, Googlebot included.",
    );
  // Bingbot also obeys only its own group, else `*`.
  // https://www.bing.com/webmasters/help/how-to-create-a-robots-txt-file-cb7c31ec
  else if (!allowedBy(groupOf(rules, "bingbot"), "/"))
    put(
      "robots",
      "warning",
      groupFor(rules, "bingbot")
        ? "robots.txt blocks Bingbot from the whole site (its own User-agent: Bingbot group), so Bing can't crawl it."
        : "robots.txt blocks every crawler without a group of its own (User-agent: *) from the whole site. Googlebot has its own group that lets it in, but Bingbot and other search engines without a group are kept out.",
    );
  else if (!allowedBy(groupFor(rules, "*"), "/"))
    put(
      "robots",
      "warning",
      "robots.txt blocks every crawler without a group of its own (User-agent: *) from the whole site. Googlebot and Bingbot have their own groups that let them in, but other search engines without one are kept out.",
    );
  else put("robots", "ok", "robots.txt doesn't block the home page.");
  // Google caches robots.txt for up to 24 hours, and may keep it longer or shorter by its max-age.
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#caching
  const maxAge = rules
    ? Number(/(?:^|[\s,])max-age\s*=\s*"?(\d+)/i.exec(robots.res.headers.get("cache-control"))?.[1])
    : 0;
  if (maxAge > 86400)
    put(
      "robots-cache",
      "info",
      `robots.txt is sent with Cache-Control max-age=${maxAge} (${+(maxAge / 86400).toFixed(1)} days). Google keeps robots.txt for up to 24 hours, and may keep it longer when max-age says so, so a change to it can take longer to reach Google. Information only.`,
    );
  if (!rules?.sitemaps.length)
    put(
      "sitemap",
      "warning",
      rules ? "robots.txt lists no sitemap (no Sitemap: line)." : "No sitemap could be read from robots.txt.",
    );
  else {
    const list = rules.sitemaps.slice(0, 5),
      got = await Promise.all(
        list.map(u => {
          try {
            return load(new URL(u).href, origin, o).then(async r => (await r.res?.body?.cancel(), r));
          } catch {
            return { error: "it isn't a valid URL", url: u, hops: [] };
          }
        }),
      );
    const bad = got.map((r, i) => [list[i], r]).filter(([, r]) => r.res?.status !== 200);
    put(
      "sitemap",
      bad.length ? "warning" : "ok",
      bad.length
        ? `The sitemap ${bad.map(([u, r]) => `${u} ${r.error ? `wasn't reached: ${r.error}` : `answers ${r.res.status}`}`).join("; ")}.`
        : `robots.txt lists ${list.length === 1 ? "the sitemap" : `${list.length} sitemaps`}, and ${list.length === 1 ? "it answers" : "each answers"} 200.`,
    );
  }
  if (!homeOk) put("canonical", "skipped", "The home page didn't load, so its canonical wasn't read.");
  else {
    // Read as the crawl reads it: tags in the head, plus the Link header.
    // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
    const at = headEndOf(home.body).at,
      links = tagsOf(at < 0 ? home.body : home.body.slice(0, at), "link"),
      hrefs = canonicalsOf(links, home.res.headers.get("link"), home.url, home.url).list.map(h => h ?? "");
    const self = new URL(home.url);
    self.hash = "";
    const to =
      hrefs.length === 1
        ? (() => {
            try {
              const x = new URL(hrefs[0], home.url);
              x.hash = "";
              return x.href;
            } catch {
              return hrefs[0];
            }
          })()
        : null;
    if (!hrefs.length) put("canonical", "warning", "The home page has no canonical, in a tag or a Link header.");
    else if (hrefs.length > 1)
      put(
        "canonical",
        "warning",
        `The home page has ${hrefs.length} canonicals (tags and Link header entries), so search engines ignore them all.`,
      );
    else
      put(
        "canonical",
        to === self.href ? "ok" : "warning",
        to === self.href
          ? "The home page's canonical points to itself."
          : `The home page's canonical points to ${to}, not to itself (${self.href}).`,
      );
  }
  if (!probing) put("not-found", "skipped", "The home page didn't load, so no made-up URL was asked.");
  else put("not-found", ...(await probing));
  // Same thresholds as checks/tls.mjs checkLive. Under a third of its lifetime and under 30 days left usually means
  // automatic renewal stopped.
  if (!cert) put("certificate", "skipped", "The site isn't on https://, so there's no certificate to check.");
  else if (!cert.c) put("certificate", "warning", `The certificate couldn't be read: ${cert.error}.`);
  else {
    const c = cert.c,
      to = Date.parse(c.valid_to),
      from = Date.parse(c.valid_from),
      left = to - now,
      days = Math.floor(left / DAY);
    if (!c.authorized && /^UNABLE_TO_(?:VERIFY_LEAF_SIGNATURE|GET_ISSUER_CERT_LOCALLY)$/.test(c.authorizationError))
      put(
        "certificate",
        "warning",
        `The server doesn't send the certificate's intermediate (${c.authorizationError}). Browsers usually fill the gap, but apps, link previews and some crawlers refuse the connection: send the full chain.`,
      );
    else if (!c.authorized && c.authorizationError !== "CERT_HAS_EXPIRED")
      put(
        "certificate",
        "blocker",
        `The certificate isn't trusted (${c.authorizationError || "not trusted"}). Browsers show a full-page warning.`,
      );
    else if (left < 2 * DAY)
      put(
        "certificate",
        "blocker",
        left < 0
          ? `The certificate expired on ${c.valid_to}.`
          : `The certificate expires within 2 days (${c.valid_to}). Renew it now.`,
      );
    else if (left < Math.min(isNaN(from) ? Infinity : (to - from) / 3, 30 * DAY))
      put(
        "certificate",
        "warning",
        `The certificate has ${days} days left (until ${c.valid_to}). Automatic renewal may have stopped.`,
      );
    else put("certificate", "ok", `The certificate has ${days} days left (until ${c.valid_to}).`);
  }
  if (staging) put("staging", ...(await stagingState(staging, o)));
  const count = s => checks.filter(c => c.state === s).length;
  return {
    site: origin,
    checkedAt: new Date(now).toISOString(),
    seconds: Math.round((Date.now() - t0) / 100) / 10,
    blockers: count("blocker"),
    warnings: count("warning"),
    checks,
  };
}

// ---------- --search-console: Google Search clicks hour by hour ----------
// Local thresholds: warn at a 30% fall in clicks, judged only with 100+ clicks a week before; with fewer, an ordinary
// slow hour looks like a fall.
const HOUR = 36e5,
  WEEK = 7 * DAY,
  DROP = 30,
  MIN_CLICKS = 100;
// Search Analytics takes dates, and returns hours, in Pacific Time.
// https://developers.google.com/webmaster-tools/v1/searchanalytics/query
const ptDate = t => new Date(t).toLocaleDateString("en-CA", { timeZone: "America/Los_Angeles" }); // YYYY-MM-DD
const utc = t => new Date(t).toISOString().slice(0, 16).replace("T", " ") + " UTC";
const iso = t => new Date(t).toISOString();
const pct = (a, b) => (b ? Math.round((a / b - 1) * 100) : null);
const pc = p => (p == null ? "" : ` (${p > 0 ? "+" : ""}${p}%)`),
  vs = (a, b, p) => `${a}, against ${b} in the same hours a week before${pc(p)}`;
const SINCE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/i;

/** Clicks in the hours since `since` (an ISO time; default Google's last 24 hours) beside the same hours a week before,
 * as { state: "ok" | "warning" | "too-little-data" | "skipped", text, ... }. Never throws for Google's answers.
 * @param {{ site: string, since?: string | null, now?: number, home?: string, endpoints?: any }} opts */
export async function searchHourly({ site, since, now = Date.now(), home, endpoints }) {
  const skip = text => ({ state: "skipped", text }),
    t = since ? Date.parse(since) : null;
  if (t != null && t > now) return skip(`--since (${since}) is in the future, so there's nothing to compare yet.`);
  if (t != null && t < now - 2 * DAY)
    return skip(
      `--since (${since}) is more than 2 days ago. Google keeps hourly data for 10 days, and the same hours a week before have to fit in them. For an older deploy, change-check.mjs compares whole days.`,
    );
  let sc, res;
  try {
    sc = await searchConsole({ site, home, endpoints });
    // Hourly data covers up to 10 days and may be partial; Google suggests comparing with the same day a week before.
    // https://developers.google.com/search/blog/2025/04/san-hourly-data
    res = await sc.query({
      startDate: ptDate(now - 9 * DAY),
      endDate: ptDate(now),
      type: "web",
      dimensions: ["hour"],
      dataState: "hourly_all",
    });
  } catch (e) {
    return skip(`Google Search wasn't read: ${sc ? sc.explain(e) : String(e.message).replace(/^google: /, "")}`);
  }
  const little = text => ({ state: "too-little-data", property: sc.prop, text: `${text} This isn't a drop.` });
  const got = new Map();
  for (const r of res.rows || []) {
    const h = Date.parse(r.keys?.[0]);
    if (!isNaN(h)) got.set(h, { clicks: Number(r.clicks) || 0, impressions: Number(r.impressions) || 0 });
  }
  if (!got.size)
    return little("Too little data to tell: Search Console has no hourly data for this site in the last 10 days.");
  // Up to Google's latest hour; the deploy's own hour is left out (Pacific offsets are whole hours, so hours line up).
  const end = Math.max(...got.keys()) + HOUR,
    from = t != null ? Math.ceil(t / HOUR) * HOUR : end - 24 * HOUR;
  if (from >= end)
    return little(
      `Too early to tell: Google's hourly data so far ends at ${utc(end)}, before the first full hour after the deploy. It shows up a few hours late, so run this again later.`,
    );
  const none = { clicks: 0, impressions: 0 },
    hours = []; // an hour with no row had no impressions
  for (let h = from; h < end; h += HOUR)
    hours.push({ hour: iso(h), ...(got.get(h) || none), weekBefore: got.get(h - WEEK) || none });
  const sum = (k, wb) => hours.reduce((s, x) => s + (wb ? x.weekBefore[k] : x[k]), 0);
  const after = { from: iso(from), to: iso(end), clicks: sum("clicks"), impressions: sum("impressions") };
  const before = {
    from: iso(from - WEEK),
    to: iso(end - WEEK),
    clicks: sum("clicks", true),
    impressions: sum("impressions", true),
  };
  const change = { clicks: pct(after.clicks, before.clicks), impressions: pct(after.impressions, before.impressions) };
  const span = `${hours.length} hour${hours.length === 1 ? "" : "s"} from ${utc(from)} to ${utc(end)}`,
    imp = ` Impressions: ${after.impressions} against ${before.impressions}${pc(change.impressions)}.`;
  // firstIncompleteHour is the first hour Google is still collecting; the API's prose spells it first_incomplete_hour.
  const notes = [],
    m = res.metadata || {},
    open = Date.parse(m.firstIncompleteHour ?? m.first_incomplete_hour);
  if (open < end)
    notes.push(
      `Google is still collecting the data for the hours from ${utc(Math.max(open, from))} on, so those numbers may still change.`,
    );
  for (const a of anomaliesIn(ptDate(from - WEEK), ptDate(end))) notes.push(anomalyNote(a, "the hours compared"));
  const base = {
    property: sc.prop,
    after,
    before,
    change,
    hours,
    stillCollectingFrom: isNaN(open) ? null : iso(open),
    notes,
  };
  if (before.clicks < MIN_CLICKS)
    return {
      ...base,
      state: "too-little-data",
      text: `Too little data to tell: ${before.clicks} Google Search clicks in the same hours a week before, and a fair comparison needs at least ${MIN_CLICKS} (our own minimum). This isn't a drop. The ${span} had ${after.clicks} clicks and ${after.impressions} impressions.`,
    };
  if (change.clicks <= -DROP)
    return {
      ...base,
      state: "warning",
      text: `Google Search clicks fell ${-change.clicks}% in the ${span}: ${vs(after.clicks, before.clicks)}.${imp} A fall of ${DROP}% or more is our own line for this warning. Look at what the deploy changed, then check again in a few hours.`,
    };
  return {
    ...base,
    state: "ok",
    text: `Google Search clicks in the ${span}: ${vs(after.clicks, before.clicks, change.clicks)}.${imp}`,
  };
}

const LABEL = {
  ok: "OK",
  warning: "WARNING",
  blocker: "BLOCKER",
  skipped: "SKIPPED",
  "too-little-data": "INFO",
  info: "INFO",
};
const NOISY =
  "Hourly data is fresh and noisy: a slow hour, a holiday or a Google update can move it, so take it as a hint, not proof. This part never fails the deploy check.";
const KIND = { blocker: "error", warning: "warning", info: "notice" };
const row = (state, text, id, github) =>
  github && KIND[state]
    ? annotation(KIND[state], text, { title: `Deploy check (${id})` })
    : `  ${LABEL[state].padEnd(8)} ${text}`;
const hourlyOf = (h, github) => [
  "",
  "Google Search clicks, hour by hour, from your Search Console:",
  row(h.state, h.text, "Search Console", github),
  ...[...(h.notes || []), ...(h.state === "skipped" ? [] : [NOISY])].map(n => `           ${n}`),
];
/** The result as text; with format "github", blockers, warnings and information lines are GitHub Actions
 * annotations instead. */
export const textOf = (r, format = "text") =>
  [
    `Deploy check for ${r.site} (${r.seconds} s)`,
    ...r.checks.map(c => row(c.state, c.text, c.id, format === "github")),
    r.blockers
      ? `${r.blockers} blocker${r.blockers === 1 ? "" : "s"}${r.warnings ? ` and ${r.warnings} warning${r.warnings === 1 ? "" : "s"}` : ""}. A blocker can keep the site out of search: fix it now.`
      : r.warnings
        ? `No blockers, ${r.warnings} warning${r.warnings === 1 ? "" : "s"}. Fix ${r.warnings === 1 ? "it" : "them"} soon; a full audit gives the detail.`
        : "Everything checked is fine.",
    ...(r.searchConsole ? hourlyOf(r.searchConsole, format === "github") : []),
  ].join("\n");

const USAGE = `Usage: node deploy-check.mjs --site https://www.example.com [--json] [--search-console [--since 2026-11-21T14:30Z]]
       [--staging https://staging.example.com] [--404-paths /blog,/shop] [--format github]
The site's address must start with http:// or https://.
--format github prints blockers, warnings and information lines as GitHub Actions annotations.
A made-up URL is asked at the root and in the 3 sections the home page links to most, and should answer 404.
--404-paths names the sections to ask in instead.
--staging also checks that the staging copy can't be indexed: it should ask for a login, redirect, answer an error or
be noindex. It only warns.
--search-console also compares Google Search clicks since the deploy with the same hours a week before, from your own
Search Console (sign in first with node google.mjs connect). --since is when the deploy went out, with its time zone,
at most 2 days ago; without it, the last 24 hours. It only warns: it never fails the check.`;

if (isMain(import.meta.url)) {
  await runMain(async () => {
    const a = parseArgs(process.argv.slice(2), {
      flags: ["site", "since", "staging", "404-paths", "format"],
      booleans: ["json", "search-console"],
      positionals: 0,
      usage: USAGE,
    });
    const site = typeof a.site === "string" ? a.site : null,
      since = a.since === undefined ? null : typeof a.since === "string" ? a.since : "",
      gsc = a["search-console"] === true;
    let ok = false;
    try {
      ok = !!site && /^https?:$/.test(new URL(site).protocol);
    } catch {}
    if (since != null && !(gsc && SINCE.test(since) && !isNaN(Date.parse(since)))) ok = false;
    if (!ok) throw new Fail(USAGE);
    const staging = a.staging === undefined ? null : typeof a.staging === "string" ? a.staging : "";
    if (
      staging != null &&
      !(
        URL.canParse(staging) &&
        /^https?:$/.test(new URL(staging).protocol) &&
        new URL(staging).origin !== new URL(site).origin
      )
    )
      throw new Fail(
        `deploy-check: --staging needs the staging copy's full address, other than --site's (got “${staging}”).`,
      );
    const paths =
      a["404-paths"] === undefined ? null : String(a["404-paths"] === true ? "" : a["404-paths"]).split(",");
    const badPath = paths?.find(p => !p.trim().startsWith("/"));
    if (badPath !== undefined)
      throw new Fail(`deploy-check: --404-paths takes paths that start with /, comma-separated (got “${badPath}”).`);
    const notFoundPaths = paths && [...new Set(paths.map(p => p.trim().replace(/\/+$/, "")).filter(Boolean))];
    const format = a.format ?? "text";
    if (!["text", "github"].includes(format) || (format === "github" && a.json))
      throw new Fail("deploy-check: --format takes text or github, and doesn't go with --json.");
    warnProxy();
    const [r, hourly] = await Promise.all([
      deployCheck(site, { staging, notFoundPaths }),
      gsc ? searchHourly({ site, since }) : null,
    ]);
    if (hourly) r.searchConsole = hourly;
    console.log(a.json ? JSON.stringify(r, null, 2) : textOf(r, format));
    return r.blockers ? 1 : 0; // blockers only: the Search Console part never changes it
  });
}
