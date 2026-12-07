#!/usr/bin/env node
// @ts-check
// Reads an unzipped Search Console Performance export, and the AI report exports, into traffic per page and findings.
// google.mjs builds the same output from the API and reuses addTraffic() and gscFindings().
import { readFileSync, writeFileSync, mkdirSync, existsSync, readdirSync, statSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { isMain } from "./lib/is-main.mjs";
import { parseCsv } from "./lib/csv.mjs";
import { parseArgs } from "./lib/args.mjs";
import { Fail, runMain } from "./lib/cli.mjs";
import { foundOn } from "./lib/findings.mjs";
import { FILE_EXT } from "./lib/html.mjs";
import { allowedBy, groupOf, parseRobots } from "./lib/robots.mjs";
import { bare, slashKey } from "./google/search-console.mjs";
import { hasBrand, withSiteName } from "./links-import.mjs";
import { crawlSuggester } from "./lib/suggest.mjs";

// http/https and www variants of a page add up; position is weighted by impressions.
export function addTraffic(traffic, path, m) {
  const t = traffic[path];
  if (!t) {
    traffic[path] = m;
    return;
  }
  const clicks = t.clicks + m.clicks,
    impressions = t.impressions + m.impressions;
  traffic[path] = {
    clicks,
    impressions,
    ctr: impressions ? Math.round((clicks / impressions) * 10000) / 10000 : 0,
    position: impressions
      ? Math.round(((t.position * t.impressions + m.position * m.impressions) / impressions) * 10) / 10
      : m.position,
  };
}

// A URL's or path's key: path and query, trailing slash loose.
const keyOf = u => {
  try {
    const x = new URL(u, "https://site.invalid");
    return slashKey(x.pathname + x.search);
  } catch {
    return null;
  }
};

// traffic and pageQueries are keyed by path; urls gives each path's full URL for the evidence. crawl, a parsed
// seo-crawl.json, adds the findings that hold Search Console's pages against it; notes gets what it couldn't judge.
// brand: the brand names, "Acme|Acme Ltd", whose searches don't count as competing.
export function gscFindings(traffic, pageQueries, urls, crawl = null, notes = [], brand = "") {
  const findings = [];
  const fmtN = n => n.toLocaleString("en-US"),
    pct = x => `${Math.round(x * 1000) / 10}%`;
  const finding = (check, rule, severity, title, why, fix, evidence, category = "Search intent") => {
    if (!evidence.length) return;
    const ex = evidence[0];
    findings.push({
      check,
      rule,
      severity,
      category,
      title,
      what: foundOn(evidence.length, ex),
      why,
      fix,
      count: evidence.length,
      evidence,
      source: "search-console",
      status: severity === "needs-decision" ? "needs-decision" : "open",
    });
  };
  // Low CTR: under half the median CTR of pages at a similar position (needs 3+ such pages to compare against).
  const bucket = p => (p < 4 ? "1-3" : p < 8 ? "4-7" : p <= 10 ? "8-10" : p <= 20 ? "11-20" : "21+");
  const groups = {};
  for (const [path, t] of Object.entries(traffic))
    if (t.impressions >= 100) (groups[bucket(t.position)] ||= []).push([path, t]);
  const median = xs => {
    const s = [...xs].sort((a, b) => a - b),
      m = s.length >> 1;
    return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
  };
  const lowCtr = [];
  for (const list of Object.values(groups)) {
    if (list.length < 3) continue;
    const med = median(list.map(([, t]) => t.ctr));
    for (const [path, t] of list)
      if (t.ctr < med / 2)
        lowCtr.push({
          url: urls[path],
          detail: `CTR ${pct(t.ctr)} at position ${t.position}, similar pages ${pct(med)}, ${fmtN(t.impressions)} impressions`,
        });
  }
  finding(
    "low-ctr",
    "INTENT-03",
    "low",
    `${lowCtr.length} page(s) get far fewer clicks than similar pages at the same position`,
    "Search Console shows these pages appearing often but rarely clicked: half the click rate or less of the site's other pages at a similar position. The title and description usually decide that click.",
    "Rewrite the title and meta description to match what people searching want, using the page's top queries. Keep them accurate.",
    lowCtr,
  );
  const nearTop = Object.entries(traffic)
    .filter(([, t]) => t.position >= 8 && t.position <= 20 && t.impressions >= 50)
    .sort((a, b) => b[1].impressions - a[1].impressions)
    .map(([path, t]) => ({ url: urls[path], detail: `position ${t.position}, ${fmtN(t.impressions)} impressions` }));
  finding(
    "almost-page-one",
    "INTENT-04",
    "low",
    `${nearTop.length} page(s) rank just below the top results (position 8–20)`,
    "These pages already get impressions and sit at the bottom of page one or on page two, where a small improvement brings them into view.",
    "Work on these first: match the main query's intent, strengthen the content and add internal links from related pages.",
    nearTop,
  );
  // Competing pages (per-page exports only): two or more pages each with a real share of one query's impressions.
  // Left out: the home page (it shows for brand queries by design), brand queries, the long tail (under 10
  // impressions), pages at position 20 or worse, a page's hreflang alternates, and two pages both in the top 2.
  // https://developers.google.com/search/docs/specialty/international/localized-versions
  const alternates = new Map();
  for (const p of crawl?.pages || []) {
    const group = [p.url, ...(p.hreflang || []).map(h => h.href)].map(keyOf).filter(Boolean);
    for (const k of group) alternates.set(k, new Set([...(alternates.get(k) || []), ...group]));
  }
  const isAlternate = (a, b) => alternates.get(keyOf(a))?.has(keyOf(b));
  const byQuery = {};
  for (const [path, list] of Object.entries(pageQueries))
    for (const q of list)
      if (q.impressions >= 10 && q.position < 20 && path !== "/" && !hasBrand(q.query, brand))
        (byQuery[q.query.toLowerCase()] ||= []).push([path, q]);
  const competing = Object.values(byQuery)
    .map(l =>
      l
        .sort((a, b) => b[1].impressions - a[1].impressions)
        .reduce((kept, x) => (kept.some(([p]) => isAlternate(p, x[0])) ? kept : [...kept, x]), []),
    )
    .filter(
      l =>
        l.length > 1 &&
        l[1][1].impressions >= 0.2 * l.reduce((n, [, q]) => n + q.impressions, 0) &&
        !(l[0][1].position <= 2 && l[1][1].position <= 2),
    )
    .map(l => ({
      url: urls[l[0][0]],
      detail: `“${l[0][1].query}”: ${l.map(([p, q]) => `${p} (${fmtN(q.impressions)} impressions, position ${q.position})`).join(" · ")}`,
    }));
  finding(
    "query-competition",
    "INTENT-02",
    "medium",
    `${competing.length} quer${competing.length === 1 ? "y has" : "ies have"} two or more of the site's pages competing`,
    "Search Console shows several of the site's pages getting impressions for the same query, so they split clicks and links and none ranks as well as one page would. Counted, by our own cut-offs: pages with 10 or more impressions for the query at an average position under 20, the second with at least 20% of the query's impressions. Brand searches, the home page, language versions of one page joined by hreflang, and two pages both in the top 2 (a double listing, which helps) are left out.",
    "Pick one page per query and make it the clear answer. Link the others to it, and merge or refocus pages that cover the same thing.",
    competing,
  );
  // Site search, sort and filter pages, by their parameters' names.
  // https://developers.google.com/search/docs/crawling-indexing/crawling-managing-faceted-navigation
  /** @type {[string, RegExp][]} */
  const KINDS = [
    ["site search", /^(q|s|search|query|keywords?|term|search_query|searchterm)$/i],
    ["sort order", /^(sort|sortby|sort_by|order|orderby|order_by|dir)$/i],
    [
      "filter",
      /^(filters?|filter_\w+|facets?|pa_\w+|colou?r|size|price|min_price|max_price|price_min|price_max|brand|rating|material)$/i,
    ],
  ];
  const generated = [];
  for (const [path, t] of Object.entries(traffic)) {
    const keys = [...new URLSearchParams(path.split("?")[1] || "").keys()];
    for (const [kind, re] of KINDS) {
      const hit = [...new Set(keys.filter(k => re.test(k)))];
      if (!hit.length || !(t.impressions > 0)) continue;
      generated.push({
        url: urls[path] || path,
        impressions: t.impressions,
        detail: `${kind}: ${hit.join(", ")} · ${fmtN(t.impressions)} impressions, ${fmtN(t.clicks)} click${t.clicks === 1 ? "" : "s"}`,
      });
      break;
    }
  }
  finding(
    "filter-url-in-search",
    "CRAWL-10",
    "low",
    `${generated.length} site search, sort or filter URL(s) show in Google Search`,
    "Search Console shows these addresses in Google Search: the site's own search results, or list pages sorted or filtered by a URL parameter. Google says filter and sort URLs can make endless variations of a list, which crawlers spend their time on instead of new and useful pages. Site search results are the same kind of page (inferred). Which parameters count as a search, a sort or a filter is our own list.",
    "To take them out of Google Search, give sort and filter versions a canonical to the plain list page, and site search results noindex, built from the page type. Keep them crawlable until they drop out, as a robots.txt block would hide those tags. On a large site, then block the parameters in robots.txt, as Google's faceted navigation guide suggests. If a filtered page is one people search for (red running shoes, say), give it a clean address and content of its own instead.",
    generated.sort((a, b) => b.impressions - a.impressions).map(({ url, detail }) => ({ url, detail })),
    "Crawling & indexing",
  );
  if (crawl?.pages?.length) {
    crawlStatus(traffic, urls, crawl, notes, finding, fmtN);
    // A local or staging copy may lack pages the live site has, such as ones its CMS serves.
    const site = Object.values(urls)[0],
      host = crawl.startUrl && new URL(crawl.startUrl).host;
    if (host && site && bare(new URL(crawl.startUrl).hostname) !== bare(new URL(site).hostname))
      notes.push(
        `The crawl is of ${host}, not ${bare(new URL(site).hostname)}, so a page with search clicks that it found dead or never reached may only be missing from that copy. Crawl the live site to confirm.`,
      );
  }
  findings.forEach((f, i) => {
    f.id = "G-" + String(i + 1).padStart(3, "0");
  });
  return findings;
}

// A partial crawl (--max, one section, 500 redirects kept) can't tell a page it never met from one it skipped, so
// that's a note. Files and ?query pages, which the crawl doesn't fetch, are left out.
// https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes
// https://developers.google.com/search/docs/crawling-indexing/robots/intro
function crawlStatus(traffic, urls, crawl, notes, finding, fmtN) {
  const met = new Map([
    ...(crawl.redirects || []).map(r => [keyOf(r.from), r.status]),
    ...crawl.pages.map(p => [keyOf(p.url), p.status ?? 200]),
    ...(crawl.errors || []).map(e => [keyOf(e.url), e.busy ? null : e.status]), // busy: rate-limited, so not judged
  ]);
  // The crawl file keeps the first 50 KB of robots.txt, so a line cut there is dropped.
  const txt = crawl.robotsTxt?.text,
    google = txt
      ? groupOf(parseRobots(txt.length >= 50 * 1024 ? txt.slice(0, txt.lastIndexOf("\n")) : txt).google, "googlebot")
      : null,
    blockedAt = path => !!google && allowedBy(google, "/") && !allowedBy(google, path);
  const crawled = new Map(crawl.pages.map(p => [keyOf(p.url), p]));
  const dead = [],
    unreached = [],
    ignored = [],
    noindexed = [],
    blocked = [],
    suggest = crawlSuggester(crawl);
  const n = (x, word) => `${fmtN(x)} ${word}${x === 1 ? "" : "s"}`;
  for (const [path, t] of Object.entries(traffic)) {
    const p = crawled.get(keyOf(path)),
      isBlocked = blockedAt(path);
    if (isBlocked && (t.clicks > 0 || t.impressions > 0))
      blocked.push({
        url: urls[path] || path,
        clicks: t.clicks,
        impressions: t.impressions,
        detail: `${n(t.clicks, "click")} and ${n(t.impressions, "impression")} in Search Console`,
      });
    // Search Console files a page's data under the canonical Google picked. A few stray impressions, or a canonical
    // added mid-period, don't show Google's choice, so 50 in the period is a local floor.
    // https://support.google.com/webmasters/answer/17011259
    if (p && !p.noindex && p.canonical && keyOf(p.canonical) !== keyOf(path) && t.impressions >= 50)
      ignored.push({
        url: urls[path] || path,
        impressions: t.impressions,
        detail: `canonical names ${p.canonical} · ${fmtN(t.impressions)} impressions in Search Console under this URL`,
      });
    const s = met.get(keyOf(path)),
      clicks = `${fmtN(t.clicks)} click${t.clicks === 1 ? "" : "s"} in Search Console`,
      row = { url: urls[path] || path, clicks: t.clicks, impressions: t.impressions };
    if (
      s === undefined &&
      t.impressions > 0 &&
      !isBlocked &&
      !FILE_EXT.test(path.split("?")[0]) &&
      (crawl.options?.includeQuery || !path.includes("?"))
    )
      unreached.push({
        ...row,
        detail: t.clicks > 0 ? clicks : `${fmtN(t.impressions)} impressions, no clicks, in Search Console`,
      });
    if (!(t.clicks > 0)) continue;
    if (p?.noindex && !crawl.options?.ignoreNoindex) noindexed.push({ ...row, detail: `noindex · ${clicks}` });
    if (s === 404 || s === 410 || s >= 500) {
      const to = suggest(new URL(path, crawl.siteOrigin || "https://site.invalid").href);
      dead.push({ ...row, detail: `answers ${s} · ${clicks}${to ? ` · suggested: ${to}` : ""}` });
    }
  }
  const top = list =>
    list
      .sort((a, b) => b.clicks - a.clicks || b.impressions - a.impressions)
      .map(({ url, detail }) => ({ url, detail }));
  finding(
    "search-page-dead",
    "URL-07",
    "high",
    `${dead.length} page(s) that get search clicks now answer 404, 410 or a server error`,
    "Search Console shows clicks to these pages, but the crawl found them dead. Every visitor from search now lands on an error, and the page's rankings fade.",
    "Bring the page back, or 301 it to its closest live page, never just the home page. Where a crawled page's address or title shares most of the dead URL's words, the evidence names it as suggested: our own guess, so check it first. A 5xx is a server fault to fix (CRAWL-05). A page gone for good with nothing close can stay 404 or 410.",
    top(dead),
    "URLs & canonicals",
  );
  finding(
    "canonical-ignored",
    "URL-04",
    "low",
    `${ignored.length} page(s) name another page as canonical but still show in Google Search under their own URL`,
    "Search Console counts clicks and impressions under the URL Google picked as the canonical. These pages name another URL as their canonical, yet Search Console shows them under their own, so Google may have picked them instead (our own reading of Search Console's data). Links and ranking signals then gather on the copy.",
    "Open each page in Search Console's URL Inspection: it shows the canonical Google chose. If it chose this page, make the signals agree: link to the canonical page, list only it in the sitemap, and give the two pages the same main content, or remove the canonical if the pages really differ. A canonical added during the period also leaves the earlier impressions under the old URL.",
    ignored.sort((a, b) => b.impressions - a.impressions).map(({ url, detail }) => ({ url, detail })),
    "URLs & canonicals",
  );
  // https://developers.google.com/search/docs/crawling-indexing/block-indexing
  finding(
    "search-page-noindex",
    "CRAWL-02",
    "needs-decision",
    `${noindexed.length} noindex page(s) still get clicks from Google Search`,
    "These pages tell Google not to index them, yet Search Console shows clicks to them in the period. Once Google crawls them again, it drops them from its results, and the visitors they bring stop. Either the noindex is a mistake, or that traffic is meant to go.",
    "Decide for each page. If it should rank, remove the noindex and request indexing in Search Console's URL Inspection. If it should stay hidden, keep the noindex and make sure the page that should rank instead is linked from it and from the rest of the site.",
    top(noindexed),
    "Crawling & indexing",
  );
  finding(
    "search-page-blocked",
    "CRAWL-01",
    "high",
    `${blocked.length} page(s) that show in Google's results are blocked by robots.txt`,
    "Search Console shows these pages in Google's results, but the robots.txt group Googlebot obeys doesn't let it crawl them. Google can still list a blocked URL that other pages link to, but without a description, and it can't see a noindex or any change made to the page.",
    "If the page should rank, remove the Disallow rule that covers it, then use Request a recrawl in Search Console's robots.txt report so Google reads the new rules sooner. If it should stay out of search, let Googlebot crawl it and add noindex, or put it behind a login: robots.txt doesn't keep a URL out of Google.",
    blocked
      .sort((a, b) => b.clicks - a.clicks || b.impressions - a.impressions)
      .map(({ url, detail }) => ({ url, detail })),
    "Crawling & indexing",
  );
  const partial = crawl.stats?.capped
    ? "stopped at --max"
    : crawl.section
      ? "covered one section"
      : crawl.redirects?.length >= 500
        ? "kept only its first 500 redirects"
        : null;
  // Unknown pages may be injected: Google's hacked-site help names a site: search and URL Inspection, as some hacks
  // show only to Googlebot.
  // https://support.google.com/webmasters/answer/9044101
  if (partial && unreached.length)
    notes.push(
      `${unreached.length} page(s) that show in Google Search weren't reached by the crawl, which ${partial}, so whether a link leads there wasn't judged, e.g. ${top(unreached)[0].url}.`,
    );
  else
    finding(
      "search-page-unreached",
      "LINK-02",
      "medium",
      `${unreached.length} page(s) that show in Google Search weren't reached by the crawl`,
      "Search Console shows these pages in Google Search, but no link or sitemap entry on the site leads to them, so the crawl never met them. Most are old pages that should redirect, or live pages nothing links to. Some may be pages you never made: a hacked site can carry injected pages that only Google is shown. Finding them this way, from Search Console's pages against the crawl, is our own check, not Google's.",
      "Test them: list them for the crawler (old-urls.mjs --google writes the list) and crawl with --urls, then read Search Console again, and the dead ones show as dead. Don't link a page you don't recognise. Search Google for site: and your domain to find pages you didn't create, and open them in Search Console's URL Inspection, since some hacks show only to Google; if they're spam, see Search Console's Security issues report. Link each live page of your own from its hub and related pages, and list it in the sitemap; redirect the gone ones.",
      top(unreached),
      "Internal linking",
    );
}

// Search Console's AI export has the page column, then Impressions (and Clicks and CTR since Dec 2026), with "~" and "-"
// downloaded as zeros. Bing doesn't document its columns, so the number is the column named like `metric`, else the
// first number column after the pages. `extra` is a second count kept when its column is there (Google's clicks).
// https://support.google.com/webmasters/answer/16984139
const toCount = s => {
  const d = String(s ?? "").replace(/\D/g, "");
  return d ? Number(d) : NaN;
};
function aiReport(rows, metric, host, extra = null) {
  const cols = Object.keys(rows[0] || {}),
    isUrl = v => /^https?:\/\//i.test(v || "");
  const page = cols.find(c => rows.some(r => isUrl(r[c])));
  const value =
    cols.find(c => c !== page && new RegExp(metric, "i").test(c)) ||
    cols.slice(cols.indexOf(page) + 1).find(c => rows.every(r => !r[c] || !isNaN(toCount(r[c]))));
  if (!page || !value) return null;
  const more = extra && cols.find(c => c !== page && c !== value && new RegExp(extra, "i").test(c));
  const pages = {};
  for (const r of rows) {
    let u;
    try {
      u = new URL(r[page]);
    } catch {
      continue;
    }
    const n = toCount(r[value]),
      key = u.pathname + u.search;
    if (n > 0 && (!host || u.hostname.replace(/^www\./, "") === host)) {
      const was = pages[key];
      pages[key] = { [metric]: (was?.[metric] || 0) + n };
      if (more) pages[key][extra] = (was?.[extra] || 0) + (toCount(r[more]) || 0);
    }
  }
  const sorted = Object.entries(pages).sort((a, b) => b[1][metric] - a[1][metric]),
    sum = k => sorted.reduce((s, [, v]) => s + v[k], 0);
  return { [metric]: sum(metric), ...(more && { [extra]: sum(extra) }), pages: Object.fromEntries(sorted) };
}

// The export's Chart.csv beside the pages file: one row a day, oldest first, for the AI trend.
function aiDaily(pagesFile) {
  const file = join(dirname(resolve(pagesFile)), "Chart.csv");
  if (!existsSync(file)) return null;
  const rows = parseCsv(readFileSync(file, "utf8")),
    cols = Object.keys(rows[0] || {}),
    col = re => cols.find(c => re.test(c));
  const date = col(/date/i),
    clicks = col(/click/i),
    impressions = col(/impression/i);
  if (!date || !impressions) return null;
  const days = rows
    .filter(r => /^\d{4}-\d{2}-\d{2}$/.test(r[date] || ""))
    .map(r => ({ date: r[date], clicks: toCount(r[clicks]) || 0, impressions: toCount(r[impressions]) || 0 }))
    .sort((a, b) => a.date.localeCompare(b.date));
  return days.length ? days : null;
}

// --site is the other scripts' name for --site-origin.
const USAGE =
  'usage: node gsc-import.mjs --pages Pages.csv [--queries Queries.csv] [--page-queries dir/] [--site-origin https://x] [--crawl seo-audit/seo-crawl.json] [--brand "Acme|Acme Ltd"] [--out seo-audit/gsc.json]\n       node gsc-import.mjs --ai-google Pages.csv [--ai-bing ai-pages.csv] [--site-origin https://x] [--out seo-audit/ai-reports.json]';
function main(argv) {
  const args = parseArgs(argv, {
    flags: ["pages", "queries", "page-queries", "site-origin", "out", "ai-google", "ai-bing", "crawl", "brand"],
    aliases: { site: "site-origin" },
    positionals: 0,
    usage: USAGE,
  });
  const AI = [
    ["ai-google", "google", "impressions", "Search Console Generative AI performance", "then Impressions"],
    ["ai-bing", "bing", "citations", "Bing Webmaster Tools AI Performance", "and a Citations column"],
  ].filter(([flag]) => typeof args[flag] === "string");
  if (typeof args.pages !== "string" && !AI.length) throw new Fail(USAGE);
  const OUT = resolve(
    typeof args.out === "string"
      ? args.out
      : typeof args.pages === "string"
        ? "seo-audit/gsc.json"
        : "seo-audit/ai-reports.json",
  );
  let host = null;
  if (typeof args["site-origin"] === "string")
    try {
      host = new URL(args["site-origin"]).hostname.replace(/^www\./, "");
    } catch {
      throw new Fail(
        `gsc-import: --site-origin must be the site's address, like https://www.example.com (got ${args["site-origin"]}).`,
      );
    }
  const aiReports = AI.length
    ? Object.fromEntries(
        AI.map(([flag, id, metric, what, cols]) => {
          const r = aiReport(
            parseCsv(readFileSync(args[flag], "utf8")),
            metric,
            host,
            id === "google" ? "clicks" : null,
          );
          if (!r)
            throw new Fail(
              `gsc-import: ${args[flag]} isn't a ${what} export of pages. Expected a column of page addresses ${cols}, as the report's download writes them.`,
            );
          const daily = id === "google" && aiDaily(args[flag]);
          return [id, daily ? { ...r, daily } : r];
        }),
      )
    : null;
  if (typeof args.pages !== "string") {
    mkdirSync(dirname(OUT), { recursive: true });
    writeFileSync(OUT, JSON.stringify({ source: "ai-reports", aiReports }, null, 2));
    console.log(
      `gsc-import: AI reports for ${Object.values(aiReports)
        .map(r => Object.keys(r.pages).length)
        .join(" and ")} pages · wrote ${OUT}`,
    );
    return 0;
  }

  // Search Console writes the dimension, Clicks, Impressions, CTR and Position in that order in every UI language,
  // so columns are read by position. Counts drop every separator ("10.000", "1 234"); CTR and position take
  // "," or "." as the decimal mark ("5,1 %" -> 5.1).
  const count = s => {
    const d = String(s ?? "").replace(/\D/g, "");
    return d ? Number(d) : NaN;
  };
  const decimal = s => {
    s = String(s ?? "").replace(/[\s %]/g, "");
    const i = Math.max(s.lastIndexOf("."), s.lastIndexOf(","));
    return Number(i < 0 ? s : s.slice(0, i).replace(/[.,]/g, "") + "." + s.slice(i + 1));
  };
  const metrics = v => ({
    clicks: count(v[1]),
    impressions: count(v[2]),
    ctr: Math.round(decimal(v[3]) * 100) / 10000,
    position: decimal(v[4]),
  });
  const rowsOf = file => parseCsv(readFileSync(file, "utf8")).map(r => Object.values(r));
  const notExport = (file, what) => {
    throw new Fail(
      `gsc-import: ${file} isn't a Search Console ${what} export. Expected ${what === "Pages" ? "a URL" : "a query"}, then Clicks, Impressions, CTR and Position, comma-separated, as Search Console's "Export → Download CSV" writes them.`,
    );
  };
  const pathOf = u => {
    try {
      const x = new URL(u);
      return host && x.hostname.replace(/^www\./, "") !== host ? null : x.pathname + x.search;
    } catch {
      return null;
    }
  };
  // Filters.csv: rows of (filter, value) in the UI's language; the page filter's value is a URL.
  const filters = file => (existsSync(file) ? rowsOf(file) : []);
  const periodOf = rows => rows.find(v => /dat|fecha|p[ée]riod/i.test(v[0] || ""))?.[1] ?? null;

  const traffic = {},
    urls = {};
  const pageRows = rowsOf(args.pages);
  if (
    !pageRows.length ||
    pageRows.some(v => v.length < 5 || !/^https?:\/\//i.test(v[0]) || isNaN(count(v[1])) || isNaN(count(v[2])))
  )
    notExport(args.pages, "Pages");
  for (const v of pageRows) {
    const path = pathOf(v[0]);
    if (!path) continue;
    urls[path] ||= v[0];
    addTraffic(traffic, path, metrics(v));
  }
  const queryRows = typeof args.queries === "string" ? rowsOf(args.queries) : [];
  if (queryRows.some(v => v.length < 5 || isNaN(count(v[2])))) notExport(args.queries, "Queries");
  const queries = queryRows.map(v => ({ query: v[0], ...metrics(v) }));
  const period = periodOf(filters(join(dirname(resolve(args.pages)), "Filters.csv")));

  // Per-page exports: each folder's Filters.csv names the page its Queries.csv belongs to.
  const pageQueries = {};
  if (typeof args["page-queries"] === "string") {
    for (const d of readdirSync(args["page-queries"])) {
      const dir = join(args["page-queries"], d);
      if (!statSync(dir).isDirectory() || !existsSync(join(dir, "Queries.csv"))) continue;
      const page = filters(join(dir, "Filters.csv")).find(v => /^https?:\/\//i.test(v[1] || ""))?.[1] || "",
        path = pathOf(page);
      if (path) urls[path] ||= page;
      if (path)
        pageQueries[path] = rowsOf(join(dir, "Queries.csv"))
          .filter(v => v.length >= 5)
          .map(v => ({ query: v[0], ...metrics(v) }));
    }
  }

  let crawl = null;
  if (typeof args.crawl === "string")
    try {
      crawl = JSON.parse(readFileSync(args.crawl, "utf8"));
    } catch (e) {
      throw new Fail(`gsc-import: --crawl ${args.crawl} isn't a readable seo-crawl.json (${e.code || e.message}).`);
    }
  const brand = typeof args.brand === "string" ? args.brand : crawl?.options?.brand;
  const notes = [],
    findings = gscFindings(
      traffic,
      pageQueries,
      urls,
      crawl,
      notes,
      host ? withSiteName(brand, host) : String(brand ?? ""),
    );
  mkdirSync(dirname(OUT), { recursive: true });
  writeFileSync(
    OUT,
    JSON.stringify(
      {
        source: "search-console",
        period,
        traffic,
        queries,
        pageQueries,
        findings,
        ...(notes.length && { notes }),
        ...(aiReports && { aiReports }),
      },
      null,
      2,
    ),
  );
  console.log(
    `gsc-import: ${Object.keys(traffic).length} pages, ${queries.length} queries, ${Object.keys(pageQueries).length} per-page exports, ${findings.length} findings · wrote ${OUT}`,
  );
  for (const n of notes) console.log("note: " + n);
  return 0;
}

if (isMain(import.meta.url)) await runMain(() => main(process.argv.slice(2)));
