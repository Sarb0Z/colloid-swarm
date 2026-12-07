// @ts-check
// A suggested new URL for an old one: the live page whose address and title share most of the old address's words.
// The scoring is a heuristic, so every caller labels its answer "suggested".
import { FILE_EXT } from "./html.mjs";

// Words that say nothing about a page's topic.
const STOP = new Set(["www", "html", "htm", "php", "asp", "aspx", "index", "amp", "page", "the", "and", "for", "of"]);
const wordsOf = s =>
  (s || "")
    .normalize("NFKD")
    .replace(/\p{M}/gu, "")
    .toLowerCase()
    .split(/[^\p{L}\p{N}]+/u)
    .filter(w => w.length > 1 && !/^\d+$/.test(w) && !STOP.has(w))
    .map(w => (w.length > 3 ? w.replace(/s$/, "") : w));
const parts = u => {
  try {
    const x = new URL(u);
    return { path: x.pathname, query: x.search, ext: (FILE_EXT.exec(x.pathname)?.[1] || "").toLowerCase() };
  } catch {
    return null;
  }
};

/** Builds the matcher once for a set of live pages (or files), each { url, title }.
 * @param {{ url: string, title?: string | null }[]} pages
 * @returns {(old: string, title?: string | null) => string | null} */
export function suggester(pages) {
  const known = pages.flatMap(p => {
    const x = parts(p.url);
    if (!x || (x.path === "/" && !x.query)) return []; // never the home page: Google may treat that as a soft 404
    return [
      {
        url: p.url,
        ext: x.ext,
        slash: x.path.replace(/(.)\/$/, "$1") + x.query,
        words: new Set([...wordsOf(x.path), ...wordsOf(p.title)]),
      },
    ];
  });
  return (old, title = null) => {
    const x = parts(old);
    if (!x) return null;
    const slash = x.path.replace(/(.)\/$/, "$1") + x.query,
      same = known.filter(k => k.ext === x.ext && k.url !== old);
    const exact = same.find(k => k.slash === slash);
    if (exact) return exact.url;
    const want = new Set([...wordsOf(x.path), ...wordsOf(title)]);
    if (!want.size) return null;
    let best = null,
      top = [0, 0],
      tie = false;
    for (const k of same) {
      const shared = [...want].filter(w => k.words.has(w)).length;
      if (!shared) continue;
      // Most of the old words first, then the fewest extra words.
      const s = [shared / want.size, shared / (want.size + k.words.size - shared)];
      if (s[0] > top[0] || (s[0] === top[0] && s[1] > top[1])) [best, top, tie] = [k, s, false];
      else if (s[0] === top[0] && s[1] === top[1]) tie = true;
    }
    // Half the old words at least (a local cut-off); a tie is no suggestion.
    return best && top[0] >= 0.5 && !tie ? best.url : null;
  };
}

/** The same over a crawl file (seo-crawl.json): its pages that answer 200, aren't noindex and aren't canonical to
 * another page, and its own files. The answer is an address on origin, by default the crawl's public origin.
 * @returns {(old: string, title?: string | null) => string | null} */
export function crawlSuggester(crawl, origin = crawl?.siteOrigin) {
  const at = u => {
    try {
      return new URL(u);
    } catch {
      return null;
    }
  };
  const live = (crawl?.pages || []).filter(
    p =>
      at(p.url) &&
      (p.status ?? 200) === 200 &&
      !p.noindex &&
      (!p.canonical || at(p.canonical)?.pathname === at(p.url).pathname),
  );
  const files = Array.isArray(crawl?.files) ? crawl.files.filter(f => at(f?.url)) : [];
  const pick = suggester([...live.map(p => ({ url: p.url, title: p.title })), ...files.map(f => ({ url: f.url }))]);
  return (old, title) => {
    const s = at(pick(old, title) || "");
    return s && new URL(s.pathname + s.search, origin || s.origin).href;
  };
}
