// @ts-check
import { urlOr } from "./fetch.mjs";

/** @param {{ rel?: string }} l @param {string} r */
export const relIs = (l, r) => (l.rel || "").toLowerCase().split(/\s+/).includes(r);

// Google takes a canonical link only from the head, takes the Link header too, and warns the two can disagree, so a
// header naming another URL is a second canonical (canonical-multiple). relative is the first one written without a
// scheme, since Google recommends absolute URLs.
// https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
const LINK = /<([^>]*)>((?:\s*;\s*[\w*.-]+\s*(?:=\s*(?:"[^"]*"|[^\s;,]*))?)*)/g,
  LINK_REL = /;\s*rel\s*=\s*(?:"([^"]*)"|([^\s;,]*))/i; // Link header entries, as checks/hreflang.mjs reads them
/**
 * @param {{ rel?: string, href?: string }[]} headLinks @param {string | null | undefined} linkHeader
 * @param {string} url @param {string} base
 */
export function canonicalsOf(headLinks, linkHeader, url, base) {
  const html = headLinks.filter(l => relIs(l, "canonical")).map(l => l.href);
  const header = [...(linkHeader || "").matchAll(LINK)]
    .filter(([, , p]) => {
      const r = LINK_REL.exec(p);
      return (r?.[1] ?? r?.[2] ?? "").toLowerCase().split(/\s+/).includes("canonical");
    })
    .map(([, h]) => h.trim());
  const named = new Set(html.map(c => (c && urlOr(c, base)?.href) ?? c)),
    more = header.map(h => urlOr(h, url)?.href ?? h).filter(h => !named.has(h));
  return {
    list: [...html, ...more],
    relative:
      [...html, ...header].find(h => typeof h === "string" && h.trim() && !/^[a-z][a-z\d+.-]*:/i.test(h.trim())) ??
      null,
  };
}
