// @ts-check
// The light read of a page fetched again, and the robots-tag rules it shares with analyze() in page.mjs.
import { blankComments, headEndOf, stripNonContent, tagsOf, textOf, wordsOf } from "../lib/html.mjs";
import { urlOr } from "./fetch.mjs";
import { canonicalsOf, relIs } from "./canonical.mjs";
import { VALUED } from "../checks/agents.mjs";
import { linkHreflang } from "../checks/hreflang.mjs";

// Google's rules from one robots meta content or X-Robots-Tag line. A "<crawler>:" prefix holds for the rules after it,
// and only unprefixed and googlebot rules count (bot's, for another crawler). "none" is noindex plus nofollow. A comma
// before a digit is inside an unavailable_after date ("Wed, 03 Nov 2021"), so it doesn't split rules.
// https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag
export const agentRule = t => {
  const m = /^\s*([a-z][\w-]*)\s*:\s*(.*)$/.exec(t);
  return m && !VALUED.test(m[1]) ? m : null;
};
export function googleRobots(s, bot = "googlebot") {
  let agent = null;
  const out = [];
  for (let t of (s || "").toLowerCase().split(/,(?!\s*\d)/)) {
    const m = agentRule(t);
    if (m) [, agent, t] = m;
    t = t.trim().replace(/\s*:\s*/, ":");
    if (t && (!agent || agent === bot)) out.push(...(t === "none" ? ["noindex", "nofollow"] : [t]));
  }
  return out;
}
export const TITLE = /<title\b[^>]*>([\s\S]*?)<\/title>/i;
// A "Load more" button or a link that goes nowhere: paging that needs a click. English wording only.
export const LOAD_MORE =
  /^(?:load more|(?:load|show|view|see) more (?:results|posts|articles|products|items|stories|news|projects|jobs|listings))$/i;
export const LANG_ATTR = /<html\b[^>]*\blang\s*=\s*["']?([\w-]+)/i;
// A light read for pages fetched again (the bot comparisons, hreflang return links), each field read as analyze()
// reads it.
export function readLight(html, url, headers = new Headers()) {
  html = blankComments(html); // as analyze() reads it: Google ignores comments
  const headEnd = html.search(/<\/head>/i),
    head = headEnd > 0 ? html.slice(0, headEnd) : html,
    googleHead = headEndOf(html).at;
  const bodyStart = html.search(/<body\b/i),
    body = stripNonContent(bodyStart >= 0 ? html.slice(bodyStart) : html);
  const titleM = head.match(TITLE) || body.match(TITLE),
    links = googleHead < 0 ? tagsOf(html, "link") : tagsOf(html.slice(0, googleHead), "link");
  const canonical = canonicalsOf(links, headers.get("link"), url, url).list[0];
  return {
    title: titleM ? textOf(titleM[1]) : null,
    lang: html.match(LANG_ATTR)?.[1] || null,
    canonical: canonical ? (urlOr(canonical, url)?.href ?? canonical) : null,
    robots: [
      ...tagsOf(html, "meta")
        .filter(m => ["robots", "googlebot"].includes((m.name || "").toLowerCase()))
        .flatMap(m => googleRobots(m.content)),
      ...googleRobots(headers.get("x-robots-tag")),
    ],
    words: wordsOf(textOf(body)).length,
    hreflang: [
      ...links
        .filter(l => relIs(l, "alternate") && l.hreflang && l.href)
        .map(l => ({ lang: l.hreflang, href: l.href })),
      ...linkHreflang(headers.get("link")),
    ],
  };
}
