// @ts-check
// Links to a #name the target page lacks, the crawler's back-off when a site asks it to slow down, and the notes on
// pages it couldn't read.
import { quote } from "../lib/findings.mjs";

export const CHECKS = {
  "link-fragment-missing": [
    "CRAWL-07",
    "low",
    n => `${n} link(s) jump to a part of a page that isn't there`,
    "A link that ends in `#name` should open its page at the element with `id=\"name\"`. When the page has no such element, the browser opens it at the top, and the visitor has to look for the part the link promised. This check reads the HTML the server sends: an id that the page's own JavaScript adds later isn't seen, so open one of these links in a browser before changing anything. Pages built only in the browser aren't checked, since their ids come from JavaScript.",
    'Give the section the id the link uses (`<h2 id="prices">`), or change the link to the id the section has. Ids must match exactly, capital letters included.',
  ],
};

// Tab, menu and dialog toggles: a script reads their #name, so they're skipped, as in visual.mjs.
const widget = a =>
  /^(button|tab)$/i.test((a.role || "").trim()) || ["aria-controls", "data-toggle", "data-bs-toggle"].some(k => k in a);
/** Links to a #name, as unique [page URL without the hash, name] pairs. Skips a bare # and #top (browsers read both
 * as the page top), router hashes (#/… and #!…) and non-http schemes. Of a text fragment, only the part before :~:
 * is a name.
 * @param {{ href?: string, role?: string }[]} anchors
 * @param {string} base
 * @returns {[string, string][]} */
export function fragmentLinks(anchors, base) {
  const out = new Map();
  for (const a of anchors) {
    if (!a.href?.includes("#") || widget(a)) continue;
    let u;
    try {
      u = new URL(a.href.trim(), base);
    } catch {
      continue;
    }
    const name = u.hash.slice(1).split(":~:")[0];
    if (!/^https?:$/.test(u.protocol) || !name || /^top$/i.test(name) || /^[!/]/.test(name)) continue;
    u.hash = "";
    out.set(`${u.href}#${name}`, [u.href, name]);
  }
  return [...out.values()];
}
/** Matches the #name as written or percent-decoded, as browsers try both. Ids are case-sensitive.
 * @param {Set<string>} ids
 * @param {string} name */
export const hasName = (ids, name) => {
  if (ids.has(name)) return true;
  try {
    return ids.has(decodeURIComponent(name));
  } catch {
    return false;
  }
};

/** Every fixed wait in the crawler, speed.mjs's PageSpeed retry included. SEO_SUPERVISOR_NO_PAUSES makes them 0 ms:
 * the tests' offline guard sets it, and it isn't a user setting.
 * @param {number} ms */
export const sleep = ms => new Promise(ok => setTimeout(ok, process.env.SEO_SUPERVISOR_NO_PAUSES ? 0 : ms));

// Back-off after a 429, 503 or no answer: `until` is when requests may resume, `ms` the total paused, `busy` and
// `silent` the causes. Pauses stop at PAUSE_CAP in total so a struggling site can't stall the crawl; `full` marks that.
export const PAUSE_CAP = 120000;
export function brake(cap = PAUSE_CAP) {
  const s = {
    until: 0,
    ms: 0,
    busy: 0,
    silent: 0,
    full: false,
    /** Pause every request until `ms` from `now`, within what's left of the cap. */
    pause(ms, now = Date.now()) {
      const from = Math.max(s.until, now),
        want = now + ms - from,
        more = Math.min(want, cap - s.ms);
      if (want > more) s.full = true;
      if (more > 0) {
        s.ms += more;
        s.until = from + more;
      }
    },
  };
  return s;
}
/** A 429, or a 503 with Retry-After, still there after the pause: the site rate-limited the crawl, which says nothing
 * about the page. Google reads a 429 as an overloaded server, not a broken page.
 * https://developers.google.com/search/docs/crawling-indexing/http-network-errors
 * @param {{ status?: number, headers?: Headers }} r */
export const rateLimited = r => r.status === 429 || (r.status === 503 && !!r.headers?.get("retry-after"));
// The crawl note, or null when nothing slowed the crawl. Google advises a 429 or 503 only for a few hours, two days at
// most (Search Central blog, "Moving to a CDN without overwhelming your origin", 11 Nov 2026).
/** @param {{ busy: number, silent: number, ms: number, full: boolean }} s */
export function slowNote({ busy, silent, ms, full }) {
  if (!busy && !silent) return null;
  const n = (k, one) => `${k} ${one}${k === 1 ? "" : "s"}`;
  const why = [
    busy && `the site sent ${n(busy, "answer")} of 429 (too many requests) or 503 (server busy)`,
    silent && `${n(silent, "request")} got no answer (the connection dropped or timed out)`,
  ]
    .filter(Boolean)
    .join(", and ");
  const time = ms >= 1000 ? `${Math.round(ms / 1000)} s` : "under a second";
  return `The crawler slowed down: ${why}. It paused every request to the site for ${time} in all, then asked each of those pages once more${full ? `. The pauses stopped at ${PAUSE_CAP / 60000} minutes in all, our own limit, so later ones were asked again at once` : ""}. ${busy ? "A page still answering 429, or 503 with Retry-After, isn't reported as broken (another note lists them); one that failed another way is a server error." : "A page that still failed is reported as a server error."}${busy ? " Google says to answer 429 or 503 only for a short time (a few hours, 1 to 2 days at most), so if this happens on the live site, check the server's or CDN's rate limits." : ""}`;
}

// Pages a bot challenge or a firewall block answered instead (crawl/queue.mjs): not checked, and not reported as
// broken either. Also the action links the crawler left unopened.
/** @param {{ challenges: { url: string, by: string, block?: boolean }[], actions: string[] }} crawler @param {string} UA */
export function blockNotes(crawler, UA) {
  const notes = [];
  const who = list => new Intl.ListFormat("en-GB").format([...new Set(list.map(c => c.by))].sort()),
    challenged = crawler.challenges.filter(c => !c.block),
    blocked = crawler.challenges.filter(c => c.block);
  if (challenged.length)
    notes.push(
      `${challenged.length} page(s) answered with a bot challenge (from ${who(challenged)}) instead of the page, e.g. ${quote(challenged[0].url)}, so they weren't checked. Let the crawler through (allow this machine's address, or the user agent ${UA}) or crawl a staging copy, then run it again.`,
    );
  if (blocked.length)
    notes.push(
      `${blocked.length} page(s) were blocked by ${who(blocked)} instead of answering, e.g. ${quote(blocked[0].url)}, so they weren't checked, nor reported as broken. Find the rule that blocked them (Cloudflare's Security Events list each block by its Ray ID; Vercel's Firewall tab lists denied requests), let this machine's address or the user agent ${UA} through, then run it again.`,
    );
  if (crawler.actions.length)
    notes.push(
      `${crawler.actions.length} link(s) look like actions rather than pages (log out, delete or remove, add to cart, a one-time token), e.g. ${quote(crawler.actions[0])}, so the crawler didn't open them: a visit could change the site or end the login it crawls with.`,
    );
  return notes;
}

/**
 * Why a crawl read no page, from what the start page answered, or null when it read one. First among the notes, since
 * nothing else in the report means much without it.
 * @param {any} home the start page's record @param {{ challenges: { url: string, by: string }[] }} crawler @param {string} UA
 */
export function emptyCrawlNote(home, crawler, UA) {
  if (!home || home.html) return null;
  const s = home.status,
    lead = "The crawl read no page, so nothing below judges the site:";
  const by = crawler.challenges[0]?.by;
  if (by)
    return `${lead} the start page answered with a bot challenge or a block from ${by}. Let the crawler through (this machine's address, or the user agent ${UA}) or crawl a staging copy.`;
  if (!s)
    return `${lead} the start address didn't answer (${home.error || "no answer"}). Check the address, that the server is running, and the network or proxy.`;
  if (rateLimited(home))
    return `${lead} the site answered ${s} (too many requests) from the start. Try again later, or with --concurrency 1.`;
  if (s === 401 || s === 403)
    return `${lead} the start page answered ${s} (${s === 401 ? "a login is needed" : "access refused"}). For a site behind a login, pass its login header with --header-file; for a firewall, allow this machine's address or the user agent ${UA}.`;
  if (s >= 400) return `${lead} the start page answered ${s}. Check the address, or crawl a page that answers 200.`;
  if (s >= 300) return null; // a redirect: the start-URL note says where it went
  return `${lead} the start page isn't an HTML page (${home.headers?.get?.("content-type") || "no content type"}).`;
}

/** With --fresh: the pages a cache answered anyway (an Age header, or cf-cache-status or x-cache saying HIT), or
 * null. A fix there may not show until the cache is purged or expires. @param {any[]} pages */
export function cacheNote(pages) {
  const hit = pages.filter(p => {
    const h = p.headers;
    return (
      h &&
      (Number(h.get("age")) > 0 ||
        /^(?:hit|stale)/i.test(h.get("cf-cache-status") || "") ||
        /\bhit\b/i.test(h.get("x-cache") || ""))
    );
  });
  if (!hit.length) return null;
  const h = hit[0].headers,
    shown = [
      h.get("age") && `Age ${h.get("age")}`,
      h.get("cf-cache-status") && `cf-cache-status ${h.get("cf-cache-status")}`,
      h.get("x-cache") && `x-cache ${h.get("x-cache")}`,
    ].filter(Boolean);
  return `Asked with Cache-Control: no-cache, but a cache still answered ${hit.length} page(s), e.g. ${quote(hit[0].url)} (${shown.join(", ")}). A fix there may not show yet: purge the cache, or wait for it to expire, and crawl again.`;
}
