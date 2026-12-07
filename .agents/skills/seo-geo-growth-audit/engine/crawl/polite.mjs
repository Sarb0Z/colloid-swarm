// @ts-check
// --polite: auditing a site you don't own. Its robots.txt is obeyed for this crawler's name, else `User-agent: *`, and
// one that fails to load (5xx, 429, no answer) means keep out, as RFC 9309 asks of every crawler. The crawl stops at
// 200 pages, asks 2 at a time, waits out Crawl-delay, and gives up when the site keeps refusing.
// https://www.rfc-editor.org/rfc/rfc9309#section-2.3.1.4
import { allowedBy, groupOf, parseRobots } from "../lib/robots.mjs";

// Our own limits for someone else's site; the owner's page cap is 200.
export const POLITE = { max: 200, conc: 2, giveUp: 5, token: "seo-supervisor-crawler" };

/** What robots.txt lets this crawler open. @param {{ status: number, body?: string, over?: boolean }} res */
export function politeRules(res) {
  if (!res.status || res.status === 429 || res.status >= 500) return { keepOut: true, allow: () => false, delay: 0 };
  // A 4xx other than 429 means no rules; a file too big to read is treated the same way.
  const g = res.status === 200 && !res.over ? groupOf(parseRobots(res.body || ""), POLITE.token) : null;
  return {
    keepOut: false,
    allow: (/** @type {string} */ url) => {
      const u = new URL(url);
      return u.pathname === "/robots.txt" || allowedBy(g, u.pathname + u.search);
    },
    delay: (g?.delay || 0) * 1000,
  };
}

/**
 * The notes on how the crawl held back. @param {{ keepOut?: boolean, gap: number, gaveUp?: boolean, streak: number }} p
 * @param {{ disallowed: string[], fetched: number }} crawler @param {number} robotsStatus
 */
export function politeNotes(p, crawler, robotsStatus) {
  if (p.keepOut)
    return [
      `robots.txt answered ${robotsStatus || "nothing"}, so the crawl kept out, as the robots.txt standard (RFC 9309) asks when the file can't be read: nothing else was checked. Try again later.`,
    ];
  const n = crawler.disallowed.length;
  const notes = [
    `Crawled politely, as a visitor to a site you don't own: robots.txt was obeyed (${n} address(es) it keeps out weren't opened), at most ${POLITE.max} pages, ${POLITE.conc} requests at a time${p.gap ? `, ${p.gap / 1000} s apart as its Crawl-delay asks` : ""}.`,
  ];
  if (p.gaveUp)
    notes.push(
      `The site kept answering 429 (too many requests), so the crawler gave up after ${POLITE.giveUp} refusals in a row, having read ${crawler.fetched} page(s); the rest weren't checked. Try again later.`,
    );
  return notes;
}
