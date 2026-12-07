// @ts-check
// Content checks shared by the crawler and content-scan.mjs. Thresholds are local unless a source is named.
import { decode, norm as normText } from "../lib/html.mjs";

const norm = s =>
  String(s ?? "")
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim();
const SENT = new Intl.Segmenter("en", { granularity: "sentence" });
const sentences = t => [...SENT.segment(String(t ?? ""))].map(s => s.segment.trim()).filter(Boolean);
const escRe = s => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

// The crawler's findings; content-scan.mjs defines its own.
export const CHECKS = {
  "desc-mismatch": [
    "META-02",
    "low",
    n => `${n} description(s) barely match their page`,
    "Fewer than a quarter of the description's main words are on the page. Google uses a description only when it may describe the page better than the page's own text, so this one is likely replaced in results, and visitors who click expect something else. It's usually a copied template or a description left over from an older page.",
    "Rewrite the description from what the page actually says and offers.",
  ],
  "desc-brand-tail": [
    "META-02",
    "low",
    n => `${n} description(s) end with the same brand as their title`,
    "The title already ends with the brand, and results show the title right above the description, so the brand at the end of the description spends space saying it again.",
    "End the description with what the visitor gets, and leave the brand to the title.",
  ],
  "templated-desc": [
    "META-02",
    "medium",
    n => `${n} description(s) end in a stock call to action or an ending other pages share`,
    "Descriptions built from one template (a closing “Learn more”, or the same last sentence on many pages) all read alike in results and give searchers no reason to pick this page.",
    "Write each description from what the page offers, in about 120–160 characters; leave calls to action to the page itself.",
  ],
  "stale-guide": [
    "CONTENT-07",
    "low",
    n => `${n} guide(s) were last dated over a year ago`,
    "CONTENT-07 asks for guides to be reviewed every 6 to 12 months, and this guide's newest date (schema dateModified or datePublished, a <time> tag, or a visible “updated” or “published” date) is older than that. Readers take an old date as a sign the advice may be out of date. The 12-month line is our own, not Google's.",
    "Check each fact, price and step in the guide against today. If one changed, update it and the page's date; if all still hold, add a “last reviewed” date. Never move a date without a real review (CONTENT-12).",
  ],
  // Sources at pageDates.
  "date-mismatch": [
    "CONTENT-12",
    "low",
    n => `${n} page(s) show a different date from their structured data`,
    "The date the article shows after “Updated” or “Published” and the matching date in its structured data (dateModified or datePublished) are more than a day apart (the day is our own margin, for time zones). Google asks for the visible and structured dates to match, and picks the date it shows in results from both, so it may show the wrong one or none. It usually means one of them is typed in or set when the site is built, while the other comes from the content.",
    "Fill both from the same field of the content record: the “Updated” date and dateModified from its last real edit, the published date and datePublished from when it first went live.",
  ],
  "date-future": [
    "CONTENT-12",
    "low",
    n => `${n} page(s) give a date in the future`,
    "The page's structured data (datePublished or dateModified), or the date it shows after “Updated” or “Published”, is more than two days after today (two days is our own margin, for time zones). Google says not to give future dates: a page's date says when it was published or updated, not when something it describes happens. It's usually a scheduled post's planned date or a wrong time zone setting.",
    "Use the real publish and last-edit dates. For an event or offer, put its date in the content, or in Event markup, not in datePublished.",
  ],
  "date-schema-only": [
    "CONTENT-12",
    "low",
    n => `${n} article(s) have a date in their structured data but show none`,
    "The article's structured data gives datePublished or dateModified, but no date shows on the page. Google asks for a date visitors can see, shown prominently and labelled “Published” or “Last updated”, as well as the structured one. Without it readers can't tell how current the article is, and nothing on the page backs up the date Google reads.",
    "Show the date near the title or byline, labelled, from the same field that fills the structured data.",
  ],
  "date-order": [
    "CONTENT-12",
    "low",
    n => `${n} article(s) say they were modified before they were published`,
    "The article's structured data gives a dateModified more than a day before its datePublished (the day is our own margin, for time zones). An article can't change before it first goes live, so one of the two is wrong, and Google may show the wrong date or none. It's usually a republished post that kept its old dateModified, or the two fields swapped in the template.",
    "Set datePublished from when the article first went live and dateModified from its last real edit, from the content record's own fields.",
  ],
  // https://developers.google.com/search/docs/fundamentals/creating-helpful-content
  "title-year-ahead": [
    "CONTENT-12",
    "low",
    n => `${n} page(s) name a year in the title or H1 that their dates don't reach`,
    "The title or H1 names a year, but the page's newest date (in its structured data, a <time> tag or a visible “updated” date) is more than three months before that year starts (the three months are our own margin, for a page written ahead of the year). Google asks whether pages change their date “to make them seem fresh when the content has not substantially changed”. A year in the title that the page doesn't live up to reads that way to visitors, and often comes from a template that adds the current year.",
    "Update the page for that year and its date with it, or take the year out of the title and H1. Never move a date without a real review.",
  ],
};

// ---------- titles ----------
// Results cut titles at a pixel width. CJK characters are about two Latin letters wide and combining marks take no
// room. A rough count, not Google's.
const WIDE = /[\p{scx=Han}\p{scx=Hira}\p{scx=Kana}\p{scx=Hang}　-〿！-｠￠-￦]/u;
export const titleWidth = t => [...String(t)].reduce((n, c) => n + (/\p{M}/u.test(c) ? 0 : WIDE.test(c) ? 2 : 1), 0);
export const widthText = t => {
  const n = [...t].length,
    w = titleWidth(t);
  return w === n ? `${n} chars` : `${n} characters, about as wide as ${w} Latin ones`;
};

// A title or description cut mid-word ends in "…" straight after a letter, where the page's own text carries on with
// more letters. Only those provable cuts count.
export function cutMidWord(value, pageText) {
  const head = String(value ?? "")
    .trim()
    .match(/^(.*[\p{L}\p{N}])(?:…|\.\.\.)$/su)?.[1];
  if (!head) return false;
  const words = normText(head),
    text = ` ${pageText} `,
    at = text.indexOf(` ${words}`);
  return words.split(" ").length >= 3 && at >= 0 && /[\p{L}\p{N}]/u.test(text[at + words.length + 1]);
}

// ---------- obsolete tags ----------
// Obsolete elements beyond the six the crawler already finds (frameset, frame, marquee, blink, font, center).
// https://html.spec.whatwg.org/multipage/obsolete.html
const OBSOLETE_MORE = /<(acronym|applet|basefont|bgsound|big|dir|isindex|nobr|spacer|strike|tt)(?=[\s>\/])/gi;
// The crawler passes noScripts when it has already stripped scripts, styles, templates and comments.
export const obsoleteMore = (
  html,
  noScripts = html.replace(/<(script|style|template)\b[\s\S]*?<\/\1>|<!--[\s\S]*?-->/gi, " "),
) => [...new Set([...noScripts.matchAll(OBSOLETE_MORE)].map(m => m[1].toLowerCase()))];

// ---------- descriptions ----------
const SEP = String.raw`(?:[|·•»–—-]|::)`;
// Returns the title's brand tail ("… | Brand") when the description also ends with it after a separator.
export function brandTail(title, desc) {
  const parts = String(title).split(new RegExp(`\\s+${SEP}\\s+`));
  const tail = parts.length > 1 ? parts.at(-1).trim() : "";
  if (tail.length < 2 || tail.length > 40) return null;
  return new RegExp(`(?:^|\\s)${SEP}\\s*${escRe(tail)}[\\s.!]*$`, "i").test(String(desc).trim()) ? tail : null;
}

const CTA =
  /(?:learn more|click here|contact us today|find out more|read more|discover more|find out how|see more|call (?:us )?(?:today|now)|contact us now|get in touch today|get started today|shop now|book now|order now)[.!…\s]*$/i;
// items: [{ url, desc, title? }]. Duplicate descriptions are left to desc-dup, and fewer than 3 hits isn't a template.
export function templatedDescs(items, { titleRepeat = false } = {}) {
  const uses = new Map();
  for (const x of items) {
    const k = String(x.desc ?? "").trim();
    if (k) uses.set(k, (uses.get(k) || 0) + 1);
  }
  const own = items
    .filter(x => uses.get(String(x.desc ?? "").trim()) === 1)
    .map(x => {
      const s = sentences(x.desc);
      return { ...x, d: String(x.desc).trim(), end: s.length > 1 ? s.at(-1) : null };
    });
  const endings = new Map();
  for (const x of own) {
    const k = x.end && norm(x.end);
    if (k && k.split(" ").length >= 3) endings.set(k, (endings.get(k) || 0) + 1);
  }
  const hits = [];
  for (const x of own) {
    const cta = x.d.match(CTA),
      shared = x.end ? endings.get(norm(x.end)) : 0,
      t = String(x.title ?? "").trim();
    if (cta) hits.push([x.url, `ends with “${cta[0].trim()}”`]);
    // A shared ending under a third of the description (a phone number, say) leaves it mostly the page's own: a local rule.
    else if (shared >= 3 && x.end.length * 3 >= x.d.length)
      hits.push([x.url, `ends with “${x.end}”, like ${shared - 1} other description(s)`]);
    else if (
      titleRepeat &&
      t.length >= 10 &&
      x.d.toLowerCase().startsWith(t.toLowerCase()) &&
      x.d
        .slice(t.length)
        .split(/\s+/)
        .filter(w => /[\p{L}\p{N}]/u.test(w)).length < 5
    )
      hits.push([x.url, `repeats the title “${t}”`]);
  }
  return hits.length >= 3 ? hits : [];
}

// A URL's first folder ("/locations/" for /locations/leeds/); a top-level page is in none.
export const sectionOf = u => {
  try {
    const p = new URL(u, "http://x").pathname.split("/").filter(Boolean);
    return p.length > 1 ? `/${p[0]}/` : "";
  } catch {
    return "";
  }
};
// items: [{ url, section }]. A cluster is a section where 3 or more pages and at least half of its pages are templated.
// Verdict: cluster when clusters hold 80% of the templated pages, site-wide when half the site is templated, else scattered.
export function templatedShare(items, hitUrls) {
  const hit = new Set(hitUrls),
    per = new Map();
  for (const x of items) {
    const s = per.get(x.section) || per.set(x.section, { section: x.section, pages: 0, templated: 0 }).get(x.section);
    s.pages++;
    if (hit.has(x.url)) s.templated++;
  }
  const templated = items.filter(x => hit.has(x.url)).length;
  const clusters = [...per.values()]
    .filter(s => s.section && s.templated >= 3 && s.templated >= s.pages / 2)
    .sort((a, b) => b.templated - a.templated);
  const inClusters = clusters.reduce((n, s) => n + s.templated, 0),
    share = items.length ? templated / items.length : 0;
  const verdict = !templated
    ? "none"
    : inClusters >= 0.8 * templated
      ? "cluster"
      : share >= 0.5
        ? "site-wide"
        : "scattered";
  return {
    pages: items.length,
    templated,
    share: Math.round(share * 100) / 100,
    clusters,
    outsideClusters: templated - inClusters,
    verdict,
  };
}

// ---------- keyword use ----------
// For English pages. The phrase is the 2- or 3-word run from the title's main part (most words of 4+ letters) that the
// text uses most. The 5% and 3% lines are local, from CONTENT-03's "no density targets above about 2–3%".
const EDGE = new Set(
  "a an and are as at be by for from in into is it of on or our the their to vs with we you your my".split(" "),
);
export function keywordUse({ title, headings = [], description = "", text }) {
  const words = norm(text).split(" ").filter(Boolean);
  if (words.length < 150) return null;
  const main = seg => seg.filter(w => w.length >= 4 && !EDGE.has(w)).length;
  const seg = String(title ?? "")
    .split(new RegExp(`\\s+${SEP}\\s+|:\\s+`))
    .map(s => norm(s).split(" ").filter(Boolean))
    .reduce((a, b) => (main(b) > main(a) ? b : a));
  const cands = [];
  for (const n of [3, 2])
    for (let i = 0; i + n <= seg.length; i++) {
      const w = seg.slice(i, i + n);
      if (!EDGE.has(w[0]) && !EDGE.has(w.at(-1)) && w.some(x => x.length >= 4)) cands.push(w.join(" "));
    }
  if (!cands.length) return null;
  const padded = ` ${words.join(" ")} `,
    count = p => padded.match(new RegExp(`(?<= )${p}(?= )`, "g"))?.length || 0;
  const phrase = cands.reduce((a, b) => (count(b) > count(a) ? b : a));
  const has = s => ` ${norm(s)} `.includes(` ${phrase} `),
    h1 = headings.find(h => h.level === 1)?.text || "";
  const subs = headings.filter(h => h.level > 1).map(h => h.text),
    inSubs = subs.filter(has).length;
  const first = ` ${words.slice(0, 100).join(" ")} `.includes(` ${phrase} `);
  const density = Math.round((1000 * count(phrase) * phrase.split(" ").length) / words.length) / 10;
  const spots = [
    has(title) && "title",
    has(h1) && "H1",
    first && "first paragraph",
    headings.some(h => h.level === 2 && has(h.text)) && "H2",
    has(description) && "description",
  ].filter(Boolean);
  const verdict =
    density > 5 || (inSubs >= 3 && inSubs > subs.length / 2)
      ? "forced"
      : density > 3
        ? "repetitive"
        : !has(h1) && !first
          ? "missing"
          : "natural";
  return { phrase, verdict, density, spots };
}

// ---------- guide dates ----------
export const isGuide = (url, title, types = []) => {
  let p = "";
  try {
    p = new URL(url).pathname;
  } catch {}
  return (
    /\/(?:guides?|how-?to|tutorials?)(?:\/|$)/i.test(p) ||
    /^how to\b|\bguide\b/i.test(title || "") ||
    types.includes("HowTo")
  );
};
const MONTHS = "jan feb mar apr may jun jul aug sep oct nov dec".split(" ");
const MON = String.raw`(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?`;
const DATE = String.raw`(\d{4}-\d{2}-\d{2}|\d{1,2}(?:st|nd|rd|th)?\s+${MON},?\s+\d{4}|${MON}\s+\d{1,2}(?:st|nd|rd|th)?,?\s+\d{4}|${MON}\s+\d{4})`;
const VISIBLE = new RegExp(String.raw`\b(?:updated|reviewed|modified|published|posted)(?:\s+on)?\s*:?\s*${DATE}`, "gi");
const timeOf = s => {
  if (/^\d{4}-\d{2}-\d{2}/.test(s)) return Date.parse(s.slice(0, 10));
  // Schema values can be anything ("N/A", "{{date}}"), so no four-digit year or no month name means NaN.
  const l = s.toLowerCase(),
    year = l.match(/\b\d{4}\b/)?.[0],
    month = MONTHS.findIndex(m => l.includes(m));
  if (!year || month < 0) return NaN;
  return Date.UTC(+year, month, +(l.match(/\b(\d{1,2})(?:st|nd|rd|th)?\b/)?.[1] || 1));
};
// The page's newest date from schema, <time datetime> or a visible "updated" date, ignoring dates over two days
// ahead. Returns { time, date, from } or null.
export function newestDate(html, nodes = [], now = Date.now()) {
  const found = [
    ...nodes.flatMap(n => ["dateModified", "datePublished"].filter(k => typeof n[k] === "string").map(k => [n[k], k])),
    ...[...html.matchAll(/<time\b[^>]*\bdatetime\s*=\s*["']?(\d{4}-\d{2}-\d{2})/gi)].map(m => [m[1], "<time>"]),
    ...[
      ...html
        .replace(/<[^>]+>/g, " ")
        .replace(/&nbsp;|&#160;/gi, " ")
        .matchAll(VISIBLE),
    ].map(m => [m[1], "a visible date"]),
  ]
    .map(([s, from]) => ({ time: timeOf(s), from }))
    .filter(x => x.time > Date.UTC(1995, 0, 1) && x.time <= now + 2 * 864e5);
  if (!found.length) return null;
  const best = found.reduce((a, b) => (b.time > a.time ? b : a));
  return { time: best.time, date: new Date(best.time).toISOString().slice(0, 10), from: best.from };
}

// The detail for the latest year (2000 to next year) a title or H1 names, when the page's newest date (newestDate) is
// before 1 October of the year before, else null. A price ("£2025") isn't a year.
export function yearAhead(texts, newest, now = Date.now()) {
  if (!newest) return null;
  const last = new Date(now).getUTCFullYear() + 1;
  const named = texts
    .flatMap(t => [...String(t ?? "").matchAll(/(?<![\d£$€])\b(20\d\d)\b/g)].map(m => ({ year: +m[1], text: t })))
    .filter(x => x.year <= last)
    .reduce((a, b) => (a && a.year >= b.year ? a : b), null);
  return named && newest.time < Date.UTC(named.year - 1, 9, 1)
    ? `“${named.text}” names ${named.year}; the page's newest date is ${newest.date}, from ${newest.from}`
    : null;
}

// ---------- dates that disagree (CONTENT-12) ----------
// Google asks for a visible, labelled date that matches the structured one, and no future dates. Only a page with one
// article is judged (an index lists many). Local margins: a day for time zones, a month for a date without its day.
// https://developers.google.com/search/docs/appearance/publication-dates
const ARTICLE = /(?:Article|BlogPosting)$/,
  DOC = /(?:Article|BlogPosting|Page)$/;
const LABELLED = new RegExp(String.raw`\b(updated|modified|published|posted)(?:\s+on)?\s*:?\s*${DATE}`, "gi");
const SHOWS_DATE = new RegExp(
  String.raw`${DATE}|\b\d{1,2}[/.]\d{1,2}[/.]\d{2,4}\b|\b\d+\s+(?:minutes?|hours?|days?|weeks?|months?|years?)\s+ago\b`,
  "i",
);
const isA = (n, re) => [].concat(n?.["@type"] || []).some(t => typeof t === "string" && re.test(t));
const dayOf = v => (typeof v === "string" && /^\d{4}-\d{2}-\d{2}/.test(v) ? v.slice(0, 10) : null);
const flatText = h =>
  h
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;|&#160;/gi, " ")
    .replace(/\s+/g, " ");
/** One page's dates for dateProblems and the sitemap lastmod check. */
export function pageDates(body, nodes = []) {
  const articles = nodes.filter(n => isA(n, ARTICLE)),
    docs = nodes.filter(n => isA(n, DOC));
  const zone =
    body.match(/<article\b[^>]*>([\s\S]*?)<\/article>/i)?.[1] ??
    body.match(/<main\b[^>]*>([\s\S]*?)<\/main>/i)?.[1] ??
    body.replace(/<(nav|footer|aside)\b[\s\S]*?<\/\1>/gi, " ");
  const shown = {};
  for (const m of flatText(zone).slice(0, 3000).matchAll(LABELLED))
    shown[/^(?:published|posted)$/i.test(m[1]) ? "published" : "updated"] ??= { text: m[0].trim(), date: m[2] };
  const one = articles.length === 1 ? articles[0] : null;
  return {
    article: one && { datePublished: dayOf(one.datePublished), dateModified: dayOf(one.dateModified) },
    schema: [
      ...new Set(
        docs.flatMap(n => ["datePublished", "dateModified"].filter(k => dayOf(n[k])).map(k => `${k} ${dayOf(n[k])}`)),
      ),
    ],
    modified:
      docs
        .map(n => dayOf(n.dateModified))
        .filter(Boolean)
        .sort()
        .at(-1) ?? null,
    shown,
    anyShown: /<time\b/i.test(body) || SHOWS_DATE.test(flatText(body)),
  };
}
/** [{ check, detail }] for date-mismatch, date-future, date-order and date-schema-only, from pageDates. */
export function dateProblems(d, now = Date.now()) {
  const out = [],
    a = d.article;
  const off = [];
  for (const [kind, key] of [
    ["updated", "dateModified"],
    ["published", "datePublished"],
  ]) {
    const s = d.shown[kind],
      v = a?.[key],
      t = s ? timeOf(s.date) : NaN;
    if (!v || isNaN(t)) continue;
    const differs = /^\d{4}-|\b\d{1,2}(?:st|nd|rd|th)?\b/.test(s.date)
      ? Math.abs(t - Date.parse(v)) > 864e5
      : new Date(t).toISOString().slice(0, 7) !== v.slice(0, 7);
    if (differs) off.push(`the page shows “${s.text}”, the schema's ${key} is ${v}`);
  }
  if (off.length) out.push({ check: "date-mismatch", detail: off.join("; ") });
  const ahead = now + 2 * 864e5;
  const future = [
    ...d.schema.filter(x => Date.parse(x.split(" ")[1]) > ahead).map(x => `the schema's ${x.replace(" ", " is ")}`),
    ...Object.values(d.shown)
      .filter(s => timeOf(s.date) > ahead)
      .map(s => `the page shows “${s.text}”`),
  ];
  if (future.length) out.push({ check: "date-future", detail: future.join("; ") });
  const given =
    a && (a.datePublished ? ["datePublished", a.datePublished] : a.dateModified && ["dateModified", a.dateModified]);
  if (a?.datePublished && a.dateModified && Date.parse(a.datePublished) - Date.parse(a.dateModified) > 864e5)
    out.push({
      check: "date-order",
      detail: `the schema's dateModified is ${a.dateModified}, before its datePublished ${a.datePublished}`,
    });
  if (given && !d.anyShown)
    out.push({
      check: "date-schema-only",
      detail: `the schema's ${given[0]} is ${given[1]}, and no date shows on the page`,
    });
  return out;
}

// ---------- placeholder-text (CONTENT-09) ----------
// Title-link names half-empty titles as a common problem. The patterns are a local list.
// https://developers.google.com/search/docs/appearance/title-link
// Two or more capitalised words, or a known field name; a lone short one ([PDF], a ticker) is ordinary text.
export const FIELD_RE = String.raw`\[(?:[A-Z]+(?:[ _][A-Z]+){1,4}|NAME|CITY|TOWN|STATE|PHONE|EMAIL|ADDRESS|DATE|PRICE|KEYWORD|BRAND|COMPANY|BUSINESS|LOCATION|PLACEHOLDER|TITLE|URL|LINK)\]`;
const PH = new RegExp(
  [
    // Not TBD: "Venue: TBD" is normal.
    String.raw`\b[Ll]orem [Ii]psum\b|\bTODO\b|\bFIXME\b|${FIELD_RE}`,
    String.raw`\{\{[^{}]{1,80}\}\}|\{%[^%]{0,80}%\}|\$\{[^{}]{1,80}\}|\[object [A-Z]\w*\]|[$€£¥]\s?NaN\b`,
    String.raw`�|\b(?:We|You|They|It|Don|Can|Isn|Won|Doesn|Didn|That|There)\?(?:ve|re|s|t|ll|d)\b`,
    // UTF-8 read as Windows-1252 or Latin-1 (’ shows as â€™, é as Ã©, © as Â©), and entities encoded twice
    // (&amp;nbsp; shows as &nbsp;).
    String.raw`â€.?|â‚¬|Ã[\u0080-\u009f¡-¿Œ-Ÿ–-™]|Â[\u0080-¿]`,
    String.raw`&(?:nbsp|amp|quot|lt|gt|apos|[lr][sd]quo|[mn]dash|hellip|copy|reg|trade|euro|pound|#\d{2,7}|#x[\da-fA-F]{2,6});`,
  ].join("|"),
);
// textOf drops <%= x %> as a tag, but browsers show it as text.
const SERVER_TAG = /<%[\s\S]{0,80}?%>|>\s*(?:undefined|NaN)\s*</;
// null is a word in prose and data tables, so it counts only as a whole field or title part.
const BARE = /^(?:undefined|null|NaN)$/;
// The parts of a title between separators ("Page not found | Acme").
export const TITLE_PARTS = /\s+[|:·•»–—-]\s+|\s*[|·•»]\s*/;
// "Your Company Name" is a fair headline ("How to pick your business name"), so it counts only as a whole element or
// title part, or after ©.
const STOCK_NAME = String.raw`(?:company|business|your) name here|your (?:company|business|brand|site|website|shop|store) name`,
  STOCK_PART = new RegExp(`^(?:${STOCK_NAME})$`, "i"),
  STOCK_TEXT = new RegExp(
    String.raw`\b(?:company|business|your) name here\b|>\s*(?:(?:©|&copy;)\s*(?:\d{4}\s*)?)?(?:${STOCK_NAME})\.?\s*<`,
    "i",
  );
/** Placeholder or template text, as the finding's detail: a field's whole value ("title “undefined | Acme”"), else
 * the first match in the visible text, or null. fields are [label, value]; html is the visible body. */
export function placeholderText(fields, text, html) {
  const stock = s => BARE.test(s.trim()) || STOCK_PART.test(s.trim());
  for (const [label, v] of fields)
    if (v && (PH.test(v) || v.split(TITLE_PARTS).some(stock))) return `${label} “${v.slice(0, 80)}”`;
  const m = text.match(PH);
  if (m) return `“${m[0]}”`;
  const h = html.match(SERVER_TAG) ?? html.match(STOCK_TEXT);
  return h ? `“${decode(h[0].replace(/^>\s*|\s*<$/g, ""))}”` : null;
}
// WordPress's sample post, sample page and old default tagline. Title-link asks titles to avoid boilerplate.
// https://developers.google.com/search/docs/appearance/title-link
const WP_PART = /^(?:hello world!|sample page)$/i,
  WP_TAGLINE = /\bjust another wordpress (?:site|weblog|blog)\b/i,
  WP_TEXT =
    /\bThis is your first post\. Edit or delete it\b|\bThis is an example page\. It[’']s different from a blog post\b/i;
/** WordPress starter content, as the finding's detail, or null. fields are [label, value]. */
export function wordpressStarter(fields, text) {
  for (const [label, v] of fields)
    if (v && (WP_TAGLINE.test(v) || v.split(TITLE_PARTS).some(s => WP_PART.test(s.trim()))))
      return `${label} “${v.slice(0, 80)}”`;
  const m = text.match(WP_TEXT);
  return m ? `“${m[0]}”` : null;
}

// ---------- placeholders beyond placeholder-text (CONTENT-09) ----------
// RFC 2606 reserves the example domains; NANPA keeps 555-0100 to 555-0199 for fiction. The rest is a local list.
// https://www.rfc-editor.org/rfc/rfc2606
// https://nanpa.com/numbering/555-line-numbers
const EXAMPLE_HOST = /(?:^|\.)example(?:\.(?:com|net|org))?$/i;
const EMAIL = /[\w.+-]+@((?:[\w-]+\.)+[\w-]+)/g;
const US_PHONE = /(?<![\d+])(?:\+?1[\s.-]?)?\(?[2-9]\d{2}\)?[\s.-]?\d{3}[\s.-]?\d{4}(?!\d)/g;
const fictional = s => /^\d{3}55501\d\d$/.test(s.replace(/\D/g, "").replace(/^1(?=\d{10}$)/, ""));
const MAIN_ST = /\b123\s+Main\s+St(?:reet)?\b/i;
// Ofcom keeps 1,000 numbers in each of 16 area codes, and blocks of mobile, freephone, premium-rate and UK-wide numbers,
// for TV and radio drama. Matched on the number without its 0 or +44.
// https://www.ofcom.org.uk/phones-and-broadband/phone-numbers/numbers-for-drama
const UK_PHONE = /(?<![\d+])(?:\+44[\s.-]?(?:\(0\)[\s.-]?)?\(?|\(?0)\d{2,4}\)?(?:[\s.-]?\d){6,8}(?!\d)/g;
const DRAMA =
  /^(?:1(?:1[3-8]|[2-6]1)4960|2079460|1914980|2896496|2920180|1632960|7700900|8081570|9098790|3069990)\d{3}$/;
const drama = s => DRAMA.test(s.replace(/\D/g, "").replace(/^440?|^0/, ""));
// A theme's sample social links: a network's home page, or a profile named like "yourpage" or "username".
const HANDLE = /(?<![\w@])@(?:your|my)[-_.]?(?:handle|username|user|name|page|account|company|brand|business)\b/gi;
const SOCIAL = /(?:^|\.)(?:facebook|fb|twitter|x|instagram|linkedin|youtube|tiktok|pinterest|threads)\.(?:com|net)$/i,
  SAMPLE_PROFILE =
    /^\/(?:(?:in|company|pages|channel|c|user)\/)?@?(?:(?:your|my)[-_.]?(?:page|handle|username|user|name|account|profile|company|business|brand|channel)?|username|example)?\/?$/i;
/** Made-up contact details in a page's text and link targets, as [{ text, host }]: host is the example domain, for the
 * caller to compare with the site's own, or null. */
export function fakeContact(text, hrefs = []) {
  const out = [];
  for (const m of text.matchAll(EMAIL)) if (EXAMPLE_HOST.test(m[1])) out.push({ text: m[0], host: m[1].toLowerCase() });
  for (const [m] of text.matchAll(US_PHONE)) if (fictional(m)) out.push({ text: m, host: null });
  const st = text.match(MAIN_ST);
  if (st) out.push({ text: st[0], host: null });
  for (const [m] of text.matchAll(UK_PHONE)) if (drama(m)) out.push({ text: m, host: null });
  for (const [m] of text.matchAll(HANDLE)) out.push({ text: m, host: null });
  for (const h of hrefs.map(h => (h || "").trim())) {
    const mail = /^mailto:([^?]+)/i.exec(h)?.[1],
      web = !mail && /^https?:\/\//i.test(h) && URL.canParse(h) ? new URL(h) : null,
      host = mail ? mail.split("@")[1] : (web?.hostname ?? null);
    if (host && EXAMPLE_HOST.test(host)) out.push({ text: mail || h, host: host.toLowerCase() });
    else if (/^tel:/i.test(h) && (fictional(h) || drama(h))) out.push({ text: h, host: null });
    else if (web && SOCIAL.test(web.hostname) && !web.search && SAMPLE_PROFILE.test(web.pathname))
      out.push({ text: h, host: null });
  }
  return [...new Map(out.map(x => [x.text.toLowerCase(), x])).values()];
}
export const PLACEHOLDER_IMG =
  /(?:^|\.)(?:placehold\.co|placehold\.it|placeholder\.com|dummyimage\.com|fakeimg\.pl|picsum\.photos|loremflickr\.com|lorempixel\.com|placekitten\.com|placeimg\.com)$/i;
// Markdown (**bold**, [text](url), ## headings, ``` fences), HTML escaped into text, and WordPress-style shortcodes
// left as text: with attributes, a closing tag, a page builder's prefix or a common plugin's name. WordPress shows an
// unregistered shortcode as plain text. A tag named in a sentence ("one <h1> per page") has no attributes or closing
// tag, so it doesn't count.
// https://developer.wordpress.org/apis/shortcode/
export const SHORTCODE = new RegExp(
  [
    String.raw`\[\/?(?:vc|et_pb|fusion|av|cs|ux|mk|tatsu)_[\w-]+(?:\s[^\]]{0,80})?\]`,
    String.raw`\[(?:contact-form-7|wpforms|gravityforms?|gallery|caption|embed|playlist|rev_slider|elementor-template|woocommerce_\w+)\b[^\]]{0,80}\]`,
    String.raw`\[[a-z][\w-]{1,40}\s+[a-z][\w-]*=(?:"[^"\]]*"|'[^'\]]*'|[^\s\]]+)[^\]]{0,80}\]`,
    String.raw`\[\/[a-z][\w-]{1,40}\]`,
  ].join("|"),
);
const MARKUP = new RegExp(
  [
    String.raw`\*\*[^\s*][^*]{0,60}?[^\s*]\*\*`,
    String.raw`!?\[[^\]]{1,80}\]\((?:https?:\/\/|\/|#)[^\s)]*\)`,
    String.raw`(?:^|(?<=\s))#{2,6} [A-ZÀ-ÖØ-Þ]\S*(?: \S+){0,2}|\`\`\``,
    String.raw`<(?<tag>p|div|span|strong|em|li|a|h[1-6]|blockquote|td)\b[^<>]{0,100}>[^<>]{1,200}<\/\k<tag>>`,
    String.raw`<(?:a|img|div|span|p|iframe|section)\s+(?:href|src|class|style|id)\s*=\s*["'][^<>]{0,100}>`,
    SHORTCODE.source,
  ].join("|"),
);
export const unrenderedMarkup = text => text.match(MARKUP)?.[0].slice(0, 80) ?? null;

// ---------- claims ----------
// One claim per sentence, the first kind that matches. Each pattern needs a figure, a trend or a named study, so
// prices, discounts ("save 20%"), opening hours and founding years aren't claims.
const PEOPLE = String.raw`(?:customers|clients|users|teams|companies|businesses|people|members|subscribers|downloads|installs|students|developers|brands|organi[sz]ations|patients|readers|visitors|homes|drivers|families|websites|stores|shops|merchants|creators)`;
const NAMED =
  /\b((?:(?:[A-Z][\w&.'’-]*|\d{4})\s+){1,4})(?:study|survey|report|poll|analysis|paper|research|data|researchers|analysts)\s+(?:found|finds|shows?|showed|suggests?|suggested|says|said|reveal(?:s|ed)|estimates?|estimated|predicts?|predicted|reports?|reported|conclude[sd]?)\b/;
const NOT_NAME = new Set(
  "a an the one our their his her its this that these those new recent latest independent further early earlier previous some many other more most several another major large small leading internal academic scientific industry market customer annual global national local official what why how when where who which so but and yet also then here there now today".split(
    " ",
  ),
);
const YEAR = String.raw`(?:19|20)\d{2}`;
const BY_YEAR = new RegExp(String.raw`\bby\s+(?:the\s+(?:end|start|middle)\s+of\s+)?${YEAR}\b`, "i"),
  IN_YEAR = new RegExp(String.raw`\b(?:in|since|from|between)\s+${YEAR}\b`, "i");
const FORECAST = /\b(?:will|(?:is|are)\s+(?:expected|projected|forecast|predicted|set|likely)\s+to)\b/i;
const TREND =
  /\b(?:doubled|tripled|quadrupled|halved|(?:grown|grew|risen|rose|fallen|fell|dropped|increased|decreased|declined|jumped|surged|soared)\s+(?:by\s+)?(?:\d|a\s+(?:third|quarter|half)|half|tenfold|twofold|threefold))/i;
const MEASURE = /\d|\b(?:half|a\s+third|a\s+quarter|double|twice|triple|majority|most|million|billion)\b/i;
/** @type {[string, RegExp | ((s: string) => boolean)][]} */
const KINDS = [
  [
    "named source",
    s => {
      const m = s.match(NAMED);
      return (
        m &&
        m[1]
          .trim()
          .split(/\s+/)
          .some(w => /^[A-Z]/.test(w) && !NOT_NAME.has(w.toLowerCase()))
      );
    },
  ],
  ["study", /\b(?:studies|research|surveys?)\s+(?:show|shows|suggests?|proves?|found|finds|has shown|have shown)\b/i],
  ["statistic", /\b\d{1,3}(?:\.\d+)?\s?%\s+of\b/i],
  [
    "percentage",
    /\b(?:grew|grow|grows|grown|rose|rise|rises|risen|increased?|increases|decreased?|decreases|fell|fall|falls|fallen|dropped|drops?|declined?|declines|jumped|jumps?|cuts?|reduced?|reduces|boost(?:s|ed)?|improved?|improves|lower(?:s|ed)?|raised?|raises|doubled)\s+(?:[\w'’-]+\s+){0,3}?(?:by\s+)?(?:up\s+to\s+|over\s+|more\s+than\s+|nearly\s+|almost\s+|about\s+|around\s+|roughly\s+)?\d+(?:\.\d+)?\s?%|\b\d+(?:\.\d+)?\s?%\s+(?:more|less|fewer|faster|slower|higher|lower|cheaper|better|bigger|smaller|increase|decrease|growth|drop|rise|reduction|improvement|boost|jump|gain)\b/i,
  ],
  [
    "multiplier",
    /\b(?:\d+(?:\.\d+)?\s?[x×]|(?:\d+(?:\.\d+)?|two|three|four|five|ten)\s+times)\s+(?:faster|slower|more|less|fewer|cheaper|better|higher|lower|bigger|smaller|quicker|larger|greater|safer|stronger|longer)\b/i,
  ],
  [
    "big number",
    new RegExp(
      String.raw`[$€£¥]\s?\d+(?:[.,]\d+)?\s?(?:million|billion|trillion|bn|m)\b|\b\d+(?:[.,]\d+)?\s?(?:million|billion|trillion)\b|\b(?:\d{2,3}(?:,\d{3})+|\d(?:,\d{3}){2,}|\d{5,}|[1-9]\d{1,2}k)\+?\s+(?:(?:happy|satisfied|active|paying|monthly|registered|loyal)\s+)?${PEOPLE}\b`,
      "i",
    ),
  ],
  [
    "dated claim",
    s =>
      (BY_YEAR.test(s) && FORECAST.test(s) && MEASURE.test(s.replace(new RegExp(`\\b${YEAR}\\b`, "g"), ""))) ||
      (IN_YEAR.test(s) && TREND.test(s)),
  ],
];
// A source counts in the claim's sentence or the next, unless the next is a claim with its own source. A named study
// already names its source, so "according to" isn't enough for it: it needs a link or footnote.
const LINKED = /https?:\/\/|\]\(|\[\^?\d+\]|\[\^[\w-]+\]|<a\s[^>]*href|\bsources?\s*:|\bvia\s*:/i;
const CITED = new RegExp(`${LINKED.source}|\\baccording to\\b`, "i");
const kindOf = x => KINDS.find(([, t]) => (typeof t === "function" ? t(x) : t.test(x)))?.[0];
export function claimsIn(text) {
  const s = [...SENT.segment(String(text ?? ""))].map(x => x.segment).filter(x => x.trim()),
    kinds = s.map(x => kindOf(x.trim())),
    out = [];
  s.forEach((raw, i) => {
    const x = raw.trim(),
      kind = kinds[i],
      next = i + 1 < s.length && !kinds[i + 1] ? s[i + 1] : "";
    // Joined untrimmed: a footnote's "[" can end one sentence and "^1]" start the next.
    if (kind)
      out.push({
        kind,
        claim: x.length > 200 ? x.slice(0, 199) + "…" : x,
        sourced: (kind === "named source" ? LINKED : CITED).test(raw + next),
      });
  });
  return out;
}

// ---------- hidden characters ----------
// Always hidden: zero-width space, word joiner, BOM, invisible maths operators (U+2061–2064), and tag characters
// (U+E0000–E007F) outside an emoji flag's tag sequence (🏴 + tag letters + cancel tag).
// https://www.unicode.org/reports/tr51/
// Soft hyphens and zero-width (non-)joiners count only inside Latin words, bidi controls only in text with no RTL
// script, the Hangul filler only with no other Hangul, and the Mongolian vowel separator only with no Mongolian.
const ALWAYS =
  /[​⁠﻿⁡-⁤]|[\u{E0000}-\u{E002F}\u{E003A}-\u{E0060}\u{E007B}-\u{E007E}]|(?<!\u{1F3F4}[\u{E0030}-\u{E0039}\u{E0061}-\u{E007A}]{0,6})[\u{E0030}-\u{E0039}\u{E0061}-\u{E007A}\u{E007F}]/u;
const IN_LATIN = /(?<=[A-Za-z])[­‌‍](?=[A-Za-z])/;
const BIDI = /[‎‏‪-‮⁦-⁩]/,
  RTL = /[\p{Script=Hebrew}\p{Script=Arabic}\p{Script=Syriac}\p{Script=Thaana}\p{Script=Nko}\p{Script=Adlam}]/u;
const NAMES = {
  "​": "zero-width space",
  "⁠": "word joiner",
  "﻿": "byte-order mark",
  "­": "soft hyphen",
  "‌": "zero-width non-joiner",
  "‍": "zero-width joiner",
  "⁡": "function application",
  "⁢": "invisible times",
  "⁣": "invisible separator",
  "⁤": "invisible plus",
  "‎": "left-to-right mark",
  "‏": "right-to-left mark",
  "‪": "left-to-right embedding",
  "‫": "right-to-left embedding",
  "‬": "pop directional formatting",
  "‭": "left-to-right override",
  "‮": "right-to-left override",
  "⁦": "left-to-right isolate",
  "⁧": "right-to-left isolate",
  "⁨": "first strong isolate",
  "⁩": "pop directional isolate",
  "ㅤ": "Hangul filler",
  "᠎": "Mongolian vowel separator",
};
// The first hidden character: { index, char, code, name } or null.
export function invisibleChar(text) {
  const t = String(text ?? "");
  const res = [
    ALWAYS,
    IN_LATIN,
    !RTL.test(t) && BIDI,
    !/[ᄀ-ᇿㄱ-ㅣㅥ-ㆎ가-힯]/.test(t) && /ㅤ/,
    !/[᠀-᠍᠏-᢯]/.test(t) && /᠎/,
  ].filter(Boolean);
  const m = res
    .map(re => re.exec(t))
    .filter(Boolean)
    .sort((a, b) => a.index - b.index)[0];
  if (!m) return null;
  const cp = m[0].codePointAt(0);
  return {
    index: m.index,
    char: m[0],
    code: `U+${cp.toString(16).toUpperCase().padStart(4, "0")}`,
    name: NAMES[m[0]] || "tag character",
  };
}
