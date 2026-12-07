#!/usr/bin/env node
// @ts-check
// Read-only SEO crawler: GET and HEAD only, plus a TLS handshake with --check-live.
// Regex HTML parsing is enough for audit evidence. Swap in a real parser if a site breaks it.

import { mkdirSync, writeFileSync, readFileSync, existsSync, statSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { createHash } from "node:crypto";
import { fileCrawl, filed } from "./seo-diff.mjs";
import { chromeProxyArgs } from "./lib/proxy.mjs";
import { parseArgs, profileArgs } from "./lib/args.mjs";
import { Fail, runMain, warnProxy } from "./lib/cli.mjs";
import { loopback } from "./lib/net.mjs";
import { redact, hideSecrets } from "./lib/redact.mjs";
import { createFindings, quote } from "./lib/findings.mjs";
import { RULES, CHECKS, HOST_OR_CDN } from "./crawl/catalog.mjs";
import {
  PAGE_MAX,
  clean,
  createFetcher,
  isLocal,
  isPublic,
  landing,
  mapOrigin,
  pathKey,
  readHeaderFile,
  sameSite,
  urlOr,
} from "./crawl/fetch.mjs";
import { POLITE, politeNotes, politeRules } from "./crawl/polite.mjs";
import { createCrawler } from "./crawl/queue.mjs";
import { serveFolder } from "./crawl/folder.mjs";
import {
  checkRobots,
  versionedNote,
  aiBotAccess,
  aiRobotRules,
  allowedBy,
  blockedFiles,
  bingDelay,
  groupOf,
} from "./checks/robots.mjs";
import { findSitemaps, checkSitemapFiles, checkSitemapEntries, crossDeclared } from "./checks/sitemap.mjs";
import { probeSite } from "./checks/probes.mjs";
import { checkPages } from "./checks/site-pages.mjs";
import { checkAssets, imageList, schemaImages, mediaData } from "./checks/assets.mjs";
import {
  checkLinks,
  linkUrls,
  checkSkipped,
  slashStyle,
  oldUrls,
  oldDomainNamed,
  siteFiles,
  outboundLinks,
  linkedOnce,
  linkStrength,
  pageWords,
  otherSites,
} from "./checks/links.mjs";
import { compareGooglebot, aiBotProbe, compareLanguages, readPage } from "./checks/bots.mjs";
import { cookiesAndPolicies, securityHeaders } from "./checks/site-security.mjs";
import { agentData, bingAiPrefs, landmarks } from "./checks/site-agents.mjs";
import {
  pageMarkup,
  descStartsWithTitle,
  pageSignals,
  shopChecks,
  templateGaps,
  contentChecks,
  localData,
} from "./checks/site-content.mjs";
import { hygieneChecks, markdownCheck, markdownCopies } from "./checks/site-hygiene.mjs";
import { privateSitemapPaths, servingChecks } from "./checks/serving.mjs";
import { checkCoverage } from "./checks/coverage.mjs";
import { checkLanguages, otherSiteTargets, linksBack } from "./checks/hreflang.mjs";
import { checkLive } from "./checks/tls.mjs";
import { sampleUrls, speedTrend, labLcpBreakdown } from "./checks/speed.mjs";
import { findBrowser } from "./checks/render.mjs";
import { siteTrust } from "./checks/trust.mjs";
import { checkBusinessType, detectBusinessType } from "./checks/business-type.mjs";
import { blockNotes, cacheNote, emptyCrawlNote, rateLimited, slowNote } from "./checks/crawl.mjs";
import { maskKeys } from "./checks/hygiene.mjs";
import { realUserSpeed, renderChecks, browserLoads, lighthouseRun } from "./crawl/outside.mjs";
import { markNotChecked } from "./crawl/not-checked.mjs";
import { USAGE, FLAGS, BOOLEANS } from "./crawl/options.mjs";

warnProxy(); // once, before any request

const VERSION = "3.0.0";
const UA = "seo-supervisor-crawler/" + VERSION;

// ---------- args ----------
// An unknown option or unusable value stops the crawl (exit 2) before anything is asked of the site.
/** @type {{ args: ReturnType<typeof parseArgs>, browser: string | null, headers: Record<string, string> | null, fromProfile: Record<string, string> } | undefined} */
let options;
await runMain(() => {
  const a = parseArgs(process.argv.slice(2), { flags: FLAGS, booleans: BOOLEANS, positionals: 0, usage: USAGE });
  if (typeof a.url !== "string" && !("dir" in a))
    throw new Fail(
      `${USAGE.slice(0, USAGE.indexOf("\n"))}\n--url is required (or --dir <folder>). Every option: node seo-crawl.mjs --help`,
    );
  const no = (k, why) => {
    throw new Fail(`seo-crawl: --${k} ${why}`);
  };
  if ("dir" in a) {
    if ("url" in a) no("dir", "crawls a folder instead of an address: pass --dir or --url, not both.");
    let folder = false;
    try {
      folder = typeof a.dir === "string" && statSync(a.dir).isDirectory();
    } catch {}
    if (!folder) no("dir", `needs a folder, like out/ or dist/ (got “${a.dir}”).`);
    if (a["check-live"])
      no("check-live", "checks the live site, which a build folder isn't. Crawl the deployed site with it instead.");
    for (const k of ["urls", "redirect-rules", "next-manifest"])
      if (k in a) no(k, "tests redirects, which a build folder doesn't have. Crawl the running site with it instead.");
  }
  for (const k of ["url", "site-origin", "old-origin"])
    if (k in a && !(URL.canParse(a[k]) && /^https?:$/.test(new URL(a[k]).protocol)))
      no(k, `needs a full web address, like http://localhost:3000 (got “${a[k]}”).`);
  if ("old-origin" in a && !["urls", "redirect-rules", "next-manifest"].some(k => typeof a[k] === "string"))
    no("old-origin", "needs --urls: the old addresses to ask the old domain for.");
  if (
    "old-origin" in a &&
    [a.url, a["site-origin"]].some(u => u && new URL(u).origin === new URL(a["old-origin"]).origin)
  )
    no("old-origin", "is the site being crawled; give the old domain the site moved from.");
  for (const k of ["max", "concurrency"])
    if (k in a && !/^[1-9]\d*$/.test(a[k]))
      no(k, `needs a whole number of 1 or more, like --${k} ${k === "max" ? 1000 : 4}.`);
  for (const k of ["banned", "verify"])
    if (typeof a[k] === "string")
      try {
        new RegExp(a[k], "i");
      } catch (e) {
        no(k, `isn't a valid pattern (${e.message}).`);
      }
  let headers = null;
  if ("header-file" in a) {
    const u = typeof a.url === "string" ? new URL(a.url) : null; // --dir is served on this computer
    if (typeof a["header-file"] !== "string") no("header-file", 'needs a file of "Name: value" lines.');
    if (u && u.protocol !== "https:" && !loopback(u.hostname))
      no(
        "header-file",
        `sends its headers only over https:// or to this computer, so a password never travels in plain text (--url is ${u.origin}).`,
      );
    try {
      headers = readHeaderFile(readFileSync(a["header-file"], "utf8"));
    } catch (e) {
      if (e.code) throw e; // a file that can't be opened: runMain says why
      throw new Fail(`seo-crawl: --header-file: ${e.message}.`);
    }
  }
  // With --outside, find the browser first: a CHROME_PATH that points at nothing stops the crawl before it starts.
  let browser = null;
  if (a.outside)
    try {
      browser = findBrowser();
    } catch (e) {
      throw new Fail(`seo-crawl: ${e.message}`);
    }
  // What the command line leaves out comes from the profile in settings.json, beside the crawl file.
  const fromProfile = profileArgs(dirname(resolve(typeof a.out === "string" ? a.out : "seo-audit/seo-crawl.json")));
  options = { args: a, browser, headers, fromProfile };
});
if (!options) process.exit(); // runMain said why and set the exit code; nothing has been asked of the site yet
const { args, browser, headers: HEADERS, fromProfile } = options;
const flag = k => (typeof args[k] === "string" ? args[k] : fromProfile[k]);
const DIR = typeof args.dir === "string" ? args.dir : null;
const folder = DIR ? await serveFolder(DIR) : null; // up until the crawl file is written
const GIVEN = new URL(folder ? folder.origin + "/" : args.url);
const LANDED = folder ? null : await landing(GIVEN, { ua: UA, headers: HEADERS || {}, fresh: !!args.fresh });
// The start URL's path on the origin it lands on, which then redirects within its own origin as usual.
const START = LANDED && sameSite(GIVEN, LANDED) ? new URL(GIVEN.pathname + GIVEN.search, LANDED.origin) : GIVEN;
const START_ORIGIN = START.origin;
const MAX = Number(args.max || (args.polite ? POLITE.max : 1000)); // --polite: a site you don't own, crawl/polite.mjs
const IGNORE_NOINDEX = !!args["ignore-noindex"];
const BANNED = flag("banned") ? new RegExp(flag("banned"), "i") : null;
const VERIFY = flag("verify") ? new RegExp(flag("verify"), "i") : null;
const URL_LIST = typeof args.urls === "string" ? args.urls : null;
const NEXT_MANIFEST = typeof args["next-manifest"] === "string" ? args["next-manifest"] : null;
const REDIRECT_RULES = typeof args["redirect-rules"] === "string" ? args["redirect-rules"] : null;
const OLD_ORIGIN = typeof args["old-origin"] === "string" ? new URL(args["old-origin"]).origin : null;
// Locally the server's own speed is the limit, so 8 at once; 4 against any other server.
const CONC = Math.min(Number(args.concurrency || (loopback(START.hostname) ? 8 : 4)), args.polite ? POLITE.conc : 64);
const SLASH = ["always", "never"].includes(flag("trailing-slash")) ? flag("trailing-slash") : "auto";
const BRAND = flag("brand") || "";
const INCLUDE_QUERY = !!args["include-query"];
const CHECK_LIVE = !!args["check-live"];
const OUTSIDE = !!args.outside; // nothing leaves the machine without it
const LIGHTHOUSE_ALL = args.lighthouse === "all"; // --lighthouse all, or --lighthouse=all
const LIGHTHOUSE = !!args.lighthouse;
const RENDER_ALL = args.render === "all"; // with --outside: every indexable page, not the sample
const DESKTOP = !!args.desktop; // a separate opt-in: it sends the sample URLs to Google a second time
const OUT = resolve(typeof args.out === "string" ? args.out : "seo-audit/seo-crawl.json");
let SITE_ORIGIN = typeof args["site-origin"] === "string" ? new URL(args["site-origin"]).origin : "";
// Public-origin URLs mapped onto the crawl origin. SITE_ORIGIN may still be found while the crawl runs (robots.txt's
// Sitemap: line, the sitemap, the home page's canonical), so every module gets this function, never the value.
const toCrawl = u => mapOrigin(u, SITE_ORIGIN, START_ORIGIN);
const { get, follow, firstBytes, fetchSitemap, xRobotsLines, blocked, slow, withSite, hideSent, polite } =
  createFetcher({
    polite: !!args.polite,
    fresh: !!args.fresh,
    startOrigin: START_ORIGIN,
    ua: UA,
    toCrawl,
    headers: HEADERS || {},
  });
const notes = [];
const profileUsed = Object.keys(fromProfile).filter(k => typeof args[k] !== "string");
if (profileUsed.length)
  notes.push(
    `From the profile in settings.json: ${profileUsed.map(k => `--${k}`).join(", ")}. A flag on the command line wins.`,
  );
if (LANDED)
  notes.push(
    START === GIVEN
      ? `The start URL ${GIVEN.href} redirects to ${LANDED.href}, another site, so only that one page was read. Crawl the site it redirects to with --url instead.`
      : `The start URL ${GIVEN.href} redirects to ${LANDED.origin}, the same site on another address, so the crawl started at ${START.href}: the crawler follows links on one address only.`,
  );
if (DIR)
  notes.push(`Crawled the build folder “${basename(resolve(DIR))}”, served on this computer at ${START_ORIGIN}.`);
// --include and --exclude: comma-separated path prefixes, so one crawl can cover one section such as /blog/.
const pathList = k =>
  typeof args[k] === "string"
    ? args[k]
        .split(",")
        .map(s => s.trim())
        .filter(Boolean)
        .map(s => "/" + s.replace(/^\/+/, ""))
    : [];
const INCLUDE = pathList("include"),
  EXCLUDE = pathList("exclude"),
  SECTION = INCLUDE.length > 0 || EXCLUDE.length > 0;
const inSection = path =>
  (!INCLUDE.length || INCLUDE.some(p => path.startsWith(p))) && !EXCLUDE.some(p => path.startsWith(p));
const AI_PROBE = !!args["ai-bot-probe"];
const RENDER_PAGE = typeof args["render-page"] === "string" ? args["render-page"] : null;
const RENDER_STEPS = typeof args["render-steps"] === "string" ? args["render-steps"] : "";
const CLEAN_SHOTS = !!args["clean-screenshots"];
// Every finding's URL and detail is scrubbed of secret keys, secret query values and home folders, whichever check adds
// it, so no secret reaches the crawl file through another check's evidence. Notes and notChecked reasons get the same
// scrub on output, emails included.
const { findings, add, evaluated, evalRules, notChecked, skip, list } = createFindings(
  CHECKS,
  s => redact(maskKeys(s), { emails: false }),
  RULES,
);

// Sitemap <xhtml:link> hreflang by crawl URL, built on first use: `sm` is only read later, before the crawl starts.
let smHreflang;
const sitemapHreflang = u =>
  (smHreflang ||= new Map(sm.entries.filter(e => e.hreflang).map(e => [clean(toCrawl(e.loc)), e.hreflang]))).get(
    clean(u),
  ) || [];
// analyze()'s context (crawl/page.mjs). toCrawl and sitemapHreflang are passed as functions: their data arrives later.
const page = {
  start: START,
  startOrigin: START_ORIGIN,
  banned: BANNED,
  verify: VERIFY,
  toCrawl,
  sitemapHreflang,
  oldHost: OLD_ORIGIN && new URL(OLD_ORIGIN).host,
};

// ---------- crawl ----------
const crawler = createCrawler({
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
  ...(polite && { allowed: u => polite.allow(u), stopped: () => polite.gaveUp }),
});
const { pages, queue, seen, enqueue } = crawler;

// ---------- main ----------
const t0 = Date.now();
const robotsRes = await follow(START_ORIGIN + "/robots.txt", undefined, 5); // Google stops after 5 hops here, 10 for pages
const { robots, robotsDown, star } = checkRobots(robotsRes, { add, evalRules, startOrigin: START_ORIGIN });
if (polite)
  Object.assign(polite, (({ allow, delay, keepOut }) => ({ allow, gap: delay, keepOut }))(politeRules(robotsRes)));
const smUrls = robots && robots.sitemaps.length ? robots.sitemaps : [START_ORIGIN + "/sitemap.xml"];
const firstSm = smUrls[0];
// Guess the public origin only for a crawl of another host; on the public site, another form of it is a finding.
// robots.txt's Sitemap: line counts only locally: live, it may point at a CDN.
const publicOf = o => {
  const bare = h => h.replace(/^www\./, "");
  return o !== START_ORIGIN && !isLocal(o) && bare(new URL(o).hostname) !== bare(START.hostname) ? o : "";
};
if (!SITE_ORIGIN && isLocal(START_ORIGIN)) {
  try {
    SITE_ORIGIN = publicOf(new URL(firstSm).origin);
  } catch {}
}
const smListed = !!(robots && robots.sitemaps.length);
const sm = await findSitemaps(smUrls, smListed, {
  startOrigin: START_ORIGIN,
  notes,
  fetchSitemap,
  toCrawl,
  conc: CONC,
});
if (!SITE_ORIGIN && sm.entries.length) {
  try {
    SITE_ORIGIN = publicOf(new URL(sm.entries[0].loc).origin);
  } catch {}
}
checkSitemapFiles(sm, smUrls, { add, findings, evaluated, skip });
// The home page goes first: its canonical may give the public origin.
enqueue(START.href);
await crawler.run();
const home = pages.get(START.href);
if (!SITE_ORIGIN && home && home.canonicals && home.canonicals[0]) {
  try {
    SITE_ORIGIN = publicOf(new URL(home.canonicals[0], home.base).origin);
  } catch {}
}
const EXPECT_ORIGIN = SITE_ORIGIN || START_ORIGIN;
if (SITE_ORIGIN && SITE_ORIGIN !== START_ORIGIN)
  notes.push(`Public origin ${SITE_ORIGIN} was mapped onto ${START_ORIGIN} for crawling.`);
const smSet = checkSitemapEntries(sm, firstSm, {
  add,
  declared: await crossDeclared(sm, EXPECT_ORIGIN, fetchSitemap, OUTSIDE || !loopback(START.hostname)),
  notes,
  evalRules,
  expectOrigin: EXPECT_ORIGIN,
  startOrigin: START_ORIGIN,
  toCrawl,
  inSection,
  crawler: { seen, queue },
});
await crawler.run();
const { fetched, capped } = crawler; // final from here: the queue runs no more
if (polite) notes.push(...politeNotes(polite, crawler, robotsRes.status));
if (args.fresh) notes.push(...[cacheNote([...pages.values()])].filter(Boolean)); // --fresh
notes.unshift(...[emptyCrawlNote(pages.get(START.href), crawler, UA)].filter(Boolean));
// A page over the read limit (crawl/queue.mjs) isn't read, but it's surely past Googlebot's 2 MB too (REND-08).
for (const p of pages.values())
  if (p.over) add("html-over-2mb", p.finalUrl, `over ${PAGE_MAX / 1048576} MB once unpacked, so it wasn't read`);
notes.push(...blockNotes(crawler, UA));

// Soft 404, llms.txt, Markdown, security.txt and the home page's security headers.
const { mdHome, llmsMarkdown } = await probeSite({
  start: START,
  startOrigin: START_ORIGIN,
  expectOrigin: EXPECT_ORIGIN,
  checkLive: CHECK_LIVE,
  conc: CONC,
  home: DIR ? null : home, // its headers are the folder server's, not the host's
  add,
  evalRules,
  skip,
  notes,
  follow,
  get,
  toCrawl,
  pages,
});

// ---------- per-page checks ----------
evalRules(
  "AI-01",
  "REND-08",
  "CONTENT-04",
  "REND-04",
  "CONTENT-09",
  "CRAWL-02",
  "CRAWL-06",
  "CRAWL-07",
  "CRAWL-08",
  "URL-01",
  "URL-04",
  "URL-05",
  "REND-01",
  "META-01",
  "META-02",
  "META-04",
  "META-05",
  "CONTENT-01",
  "CONTENT-02",
  "CONTENT-05",
  "CONTENT-08",
  "SCHEMA-01",
  "SCHEMA-02",
  "SCHEMA-03",
  "SCHEMA-04",
  "SCHEMA-05",
  "SCHEMA-07",
  "MAP-03",
  "LINK-01",
  "LINK-02",
  "LINK-05",
  "LINK-06",
  "PERF-03",
  "PERF-04",
  "PERF-06",
  "REND-09",
  "META-06",
  "MEDIA-03",
);
if (BRAND) evalRules("META-03");
if (BANNED || VERIFY) evalRules("CONTENT-10");
const all = [...pages.values()];
const byFinal = new Map();
for (const p of all) if (p.finalUrl) byFinal.set(p.finalUrl, p);
// One record per page: a link or canonical to a URL that redirects fetches its page again, so the direct fetch is kept.
const byPage = new Map();
for (const p of all) if (p.html && (!byPage.has(p.finalUrl) || p.url === p.finalUrl)) byPage.set(p.finalUrl, p);
const htmlPages = [...byPage.values()];
// One page read and no other known: everything below judges that page alone.
// https://developers.google.com/search/docs/crawling-indexing/links-crawlable
if (htmlPages.length === 1 && !sm.entries.length && MAX > 1)
  notes.push(
    "The crawl reached only the start page: it has no links the crawler can follow, and no sitemap lists other pages, so every result here is about that one page. If the site has more pages, its links are probably built by JavaScript (Google follows only <a href> links); real links or a sitemap would let crawlers, Google's included, find them.",
  );
const finalOf = u => pages.get(u)?.finalUrl || u;
const isHome = p => new URL(p.finalUrl).pathname === "/";

const canonicalFor = p => {
  const c = p.canonicals && p.canonicals[0];
  return c ? (urlOr(c, p.base)?.href ?? null) : null;
};
const samePath = (a, b) => new URL(a).pathname === new URL(b).pathname;
// A page robots.txt keeps Googlebot out of is judged as blocked, not as content. Off when Googlebot may not crawl / at
// all, as on a staging copy, so its pages are still checked.
const googlebot = robots && groupOf(robots.google, "googlebot");
const robotsBlocked = u => !!googlebot && allowedBy(googlebot, "/") && !allowedBy(googlebot, pathKey(u));
const indexable = p =>
  p.html &&
  !robotsBlocked(p.finalUrl) &&
  (IGNORE_NOINDEX || !p.noindex) &&
  (() => {
    const c = canonicalFor(p);
    return !c || samePath(toCrawl(c), p.finalUrl);
  })();
// The site's own hosts, with or without www: on an HTTPS site an http:// link to them costs a redirect.
const bareHost = h => h.replace(/^www\./, "");
const selfHosts = new Set([START_ORIGIN, EXPECT_ORIGIN].map(o => bareHost(new URL(o).host)));
const extra = {}; // data for the report, filled by the site-wide checks below
if (crawler.platform) extra.platform = crawler.platform; // a guess the owner confirms (checks/platform.mjs)
// Shared context for the site-wide checks. From here on only the page records' own fields, `all` (old URLs join it),
// extra, notes, notChecked and the finding store change.
const site = {
  all,
  pages,
  byPage,
  byFinal,
  htmlPages,
  home,
  smSet,
  // smSet keeps one entry per URL, which may not be its video sitemap entry.
  videoListed: new Set(sm.entries.filter(e => e.videos).map(e => clean(toCrawl(e.loc)))),
  robots,
  star,
  add,
  evalRules,
  evaluated,
  findings,
  notes,
  notChecked,
  extra,
  busy: [], // URLs still rate-limited after the pause, from any check
  ignoreNoindex: IGNORE_NOINDEX,
  brand: BRAND,
  start: START,
  startOrigin: START_ORIGIN,
  expectOrigin: EXPECT_ORIGIN,
  conc: CONC,
  toCrawl,
  get,
  follow,
  firstBytes,
  withSite,
  finalOf,
  isHome,
  canonicalFor,
  samePath,
  indexable,
  robotsBlocked,
  bareHost,
  selfHosts,
};
const { checkedPages, images, shareImages, titleWords, brandWords, acronyms, localBusiness } = checkPages(site);
await blockedFiles(site, { outside: OUTSIDE });
// Runs before the Googlebot test. Each image is asked once; extra.images reuses the rows.
const { imageRows, imageInfo } = await checkAssets(site, { images, shareImages });
const { inbound } = checkLinks(site);
linkUrls(site);
await checkSkipped(site, {
  inSection,
  challenged: new Set(crawler.challenges.map(c => c.url)),
  cookie: !!HEADERS?.cookie,
});
const style = await slashStyle(site, SLASH);

// ---------- old URLs / redirect sources ----------
// Earlier crawls, newest first: the one this crawl replaces, then the 10 newest in history/.
const earlier = () => {
  let last = null;
  try {
    last = JSON.parse(readFileSync(OUT, "utf8"));
  } catch {}
  return [
    last,
    ...filed(join(dirname(OUT), "history"))
      .slice(-10)
      .reverse(),
  ];
};
const redirectSources = await oldUrls(site, {
  urlList: URL_LIST,
  nextManifest: NEXT_MANIFEST,
  redirectRules: REDIRECT_RULES,
  oldOrigin: OLD_ORIGIN,
  earlier,
});
if (site.busy.length)
  notes.push(
    `${site.busy.length} address(es) still answered 429 (too many requests), or 503 with Retry-After (server busy), after the crawler paused and asked again, e.g. ${quote(site.busy[0])}, so they weren't checked and aren't reported as broken. Run the crawl again later, or with a lower --concurrency.${crawler.platform?.name === "Shopify" ? " Shopify gives crawlers that don't sign their requests its strictest limits: the store's owner can create a crawler signature (Online Store > Preferences > Crawler access) and pass its three headers with --header-file." : ""}`,
  );
if (OLD_ORIGIN) oldDomainNamed(site, OLD_ORIGIN);

// ---------- live origin: certificate, http→https and other-host redirects, HSTS ----------
// One deeper page tests whether the other host's redirect keeps the path.
const live =
  CHECK_LIVE && EXPECT_ORIGIN.startsWith("https:") && isPublic(EXPECT_ORIGIN)
    ? await checkLive(EXPECT_ORIGIN, {
        add,
        path: (p => p && new URL(p.finalUrl).pathname)(htmlPages.find(p => !isHome(p) && indexable(p))),
      })
    : null;
if (live) notes.push(...live.notes);
if (live && !live.unresolved) evalRules("TRUST-07", "URL-03");
else
  for (const rule of ["TRUST-07", "URL-03"])
    notChecked.push({
      rule,
      area: `${rule} ${RULES[rule][0]}`,
      reason: live
        ? `${new URL(EXPECT_ORIGIN).hostname} doesn't resolve in DNS yet; run --check-live once the site is live.`
        : DIR
          ? "A build folder has no HTTPS or host redirects. Crawl the deployed site with --check-live once it's live."
          : CHECK_LIVE
            ? "--check-live needs a public https:// origin; pass --site-origin."
            : "Pass --check-live once the site is live.",
    });

// ---------- outside checks: real-user speed ----------
/** @typedef {import("./crawl/outside.mjs").TrendResult} TrendResult */
let { speed, SPEED_ON, CRUX_KEY, CRUX_AT } = await realUserSpeed({
  add,
  args,
  OUTSIDE,
  EXPECT_ORIGIN,
  DESKTOP,
  htmlPages,
  indexable,
  evalRules,
  notes,
  notChecked,
});

// ---------- outside checks: what JavaScript changes ----------
const { renderSample, renderEvery, session, sessionError } = await renderChecks({
  browser,
  RENDER_ALL,
  RENDER_PAGE,
  OUTSIDE,
  START,
  get,
  add,
  byPage,
  htmlPages,
  indexable,
  evalRules,
  notes,
  notChecked,
});

// ---------- outside checks: phone and desktop loads, screenshots, lab speed ----------
const { labSpeed, more } = await browserLoads({
  browser,
  RENDER_PAGE,
  RENDER_STEPS,
  START,
  OUT,
  CLEAN_SHOTS,
  OUTSIDE,
  get,
  add,
  findings,
  checkedPages,
  htmlPages,
  renderSample,
  session,
  sessionError,
  evalRules,
  notes,
  notChecked,
});

// ---------- outside checks: Lighthouse, an optional add-on (scores only, no findings) ----------
const { lighthouse, lighthouseBin } = await lighthouseRun({
  args,
  LIGHTHOUSE,
  LIGHTHOUSE_ALL,
  OUTSIDE,
  browser,
  htmlPages,
  indexable,
  renderSample,
  notes,
});
// Which part of LCP takes longest: real visitors' (from the trend above), else a PageSpeed or Lighthouse lab run's.
const labLcp = speed?.lcpBreakdown
  ? null
  : labLcpBreakdown([...(speed?.samples || []).map(s => ({ url: s.url, ...s.lab })), ...(lighthouse || [])]);
if (labLcp) speed = { ...(speed || { strategy: "mobile", samples: [] }), lcpBreakdown: labLcp };

// ---------- site-wide checks and data, in this order (data for the report goes on `extra`) ----------

// Unnamed controls, WebMCP tools, agent files and writing notes.
await agentData(site, UA);

// A business type guessed from the home page and the schema, and a finding when the schema is too general.
extra.businessType = home?.html
  ? checkBusinessType(
      htmlPages.map(p => ({
        url: p.finalUrl,
        title: p.title,
        h1: p.headings.find(h => h.level === 1)?.text,
        text: p.bizText,
        types: [...p.types, ...p.schemaOther],
      })),
      add,
    )
  : detectBusinessType([]);

pageMarkup(site);
cookiesAndPolicies(site);
// Other sites are visited only with --outbound-links, a separate opt-in.
const OUTBOUND = !!args["outbound-links"];
const outbound = await outboundLinks(site, OUTBOUND);

descStartsWithTitle(site);

// hreflang sources that disagree, missing versions, lang against hreflang, untranslated versions, invalid lang values,
// and the Translate widget as the only translation.
checkLanguages(
  htmlPages.filter(p => indexable(p) && !p.clientOnly),
  { add, origin: EXPECT_ORIGIN },
);
await compareLanguages(site, { page });

imageList(site, { images, imageRows });

if (RENDER_ALL && !OUTSIDE)
  notes.push(
    "--render all runs only with outside checks on (--outside): rendering runs each page's own scripts, analytics included. It didn't run.",
  );
if (renderEvery?.note) notes.push(renderEvery.note);

// Kept for seo-diff.mjs. A redirect that never ends (a loop, or more than 10 hops) has no target.
{
  const body = robots ? robotsRes.body : null,
    met = all.filter(p => p.chain?.length > 1).sort((a, b) => (a.url < b.url ? -1 : 1));
  extra.robotsTxt = {
    status: robotsRes.status,
    hash: body == null ? null : createHash("sha256").update(body).digest("hex"),
    text: body?.slice(0, 50 * 1024) ?? null,
  };
  extra.redirects = met
    .slice(0, 500)
    .map(p => ({ from: p.url, to: p.error === "too many redirects" ? null : p.finalUrl, status: p.chain[0].status }));
  if (met.length > 500)
    notes.push(`The crawl met ${met.length} redirects; the first 500 are kept for the next audit's comparison.`);
}

securityHeaders(site);
for (const r of extra.redirects || []) {
  r.from = hideSecrets(r.from);
  if (r.to) r.to = hideSecrets(r.to);
}
// The browser's private-address guard can't run behind a proxy.
if ((browser || lighthouseBin) && chromeProxyArgs().length)
  notes.push(
    "A proxy is set (HTTPS_PROXY or HTTP_PROXY), so headless Chrome and Lighthouse went through it, and the guard that keeps them off private and cloud-metadata addresses didn't run for renders and Lighthouse. The proxy decides what they can reach.",
  );
if (HEADERS)
  notes.push(
    `Sent the --header-file headers (${Object.keys(HEADERS).join(", ")}) with every request to ${START_ORIGIN}, and nowhere else.${browser || lighthouseBin ? " Chrome and Lighthouse don't send them, so a page behind a login renders as its login screen there." : ""}`,
  );

versionedNote(robots, notes);
bingDelay(robots, { add, notes, startOrigin: START_ORIGIN, urls: Math.max(seen.size, sm.entries.length) });
checkCoverage(site, {
  section: SECTION,
  include: INCLUDE,
  exclude: EXCLUDE,
  crawler: {
    seen,
    fetched,
    capped,
    challenges: [...crawler.challenges, ...crawler.disallowed],
    keptOut: polite?.keepOut,
  },
  sm,
  gscIndexing: args["gsc-indexing"],
});
// Other sites' hreflang targets are visited only with --outside and --hreflang-other-sites: 20 at most, never a private
// address. A target must name the page back; a 404 or 410 is a bad target, anything else that isn't a page is a note.
{
  const others = otherSiteTargets(
      htmlPages.filter(p => indexable(p) && !p.clientOnly),
      EXPECT_ORIGIN,
    ),
    yes = !!args["hreflang-other-sites"];
  if (others.size && OUTSIDE && yes) {
    const list = [...others].slice(0, 20),
      away = [];
    for (let i = 0; i < list.length; i += CONC)
      await Promise.all(
        list.slice(i, i + CONC).map(async ([target, from]) => {
          // A page on another site that trips a check is "couldn't check", never the end of the crawl.
          const r = await follow(target),
            there = (() => {
              try {
                return readPage(r, page);
              } catch {
                return null;
              }
            })();
          if (r.status === 404 || r.status === 410)
            for (const f of from) add("hreflang-bad-target", f.url, `${f.lang} → ${target} (status ${r.status})`);
          else if (!there)
            away.push(`${quote(target)} (${r.error || `status ${r.status}`})`); // quoted: the target is site text
          else
            for (const f of from)
              if (!linksBack(there.hreflang, r.finalUrl, f.url, toCrawl))
                add("hreflang-no-return", f.url, `${f.lang} → ${target} doesn't link back`);
        }),
      );
    if (away.length)
      notes.push(
        `${away.length} hreflang target(s) on other sites couldn't be checked for a return link, e.g. ${away[0]}.`,
      );
    if (others.size > 20) notes.push(`hreflang on other sites: the first 20 of ${others.size} targets were checked.`);
  } else if (others.size) {
    if (yes)
      notes.push(
        "--hreflang-other-sites runs only with outside checks on (--outside), since it visits other sites. It didn't run.",
      );
    notChecked.push({
      rule: "META-08",
      area: "META-08 hreflang return links on other sites",
      reason: `${others.size} hreflang target(s) on other sites, e.g. ${others.keys().next().value}, weren't visited to see whether they link back: that contacts other sites, so it needs outside checks on (--outside) and the owner's own yes (--hreflang-other-sites).`,
    });
  }
}

aiBotAccess({ robots, robotsRes, star }, { add, extra, notes, startOrigin: START_ORIGIN });
bingAiPrefs(site);
servingChecks(site);
await privateSitemapPaths(site);
// Comment links, Back traps, paywalls, late head tags, site identity.
pageSignals(site, { capped, section: SECTION });

aiRobotRules({ robots, robotsRes }, { add, extra, startOrigin: START_ORIGIN });

// Also #fragment links.
linkedOnce(site, { section: SECTION, capped });

// Duplicate analytics, secret keys in pages and scripts, hidden links, app files, PDFs.
await hygieneChecks(site, UA);

await markdownCheck(site, { mdHome, renderSample });
await markdownCopies(site, { llmsMarkdown });

linkStrength(site, { section: SECTION, capped });

// The page-words file for keyword-ideas.mjs.
pageWords(site, { out: OUT, stamp: t0 });

// Click-only elements and missing landmarks.
landmarks(site);
// ---------- the bot probes, the last requests to the site: a firewall may ban the address that sent them ----------
// The home page and up to 9 sample pages as Googlebot, then a few as AI search crawlers with --ai-bot-probe. Every
// other request to the site, schema images and browser loads included, has already gone.
// Pages new since the last audit or missing from the sitemap go first: a hacked or cloaked page shows up there.
const pathOf = u => (x => x && x.pathname + x.search)(urlOr(u)),
  lastPaths = new Set((earlier()[0]?.pages || []).map(p => pathOf(p.url))),
  unlisted = u => (lastPaths.size > 0 && !lastPaths.has(pathOf(u))) || (sm.entries.length > 0 && !smSet.has(u));
const botSample = sampleUrls(
  htmlPages.map(p => p.url),
  10,
  unlisted,
);
// Local patch P2 (FORK.md): --polite crawls a site that isn't the owner's, where sending a Googlebot user agent is
// impersonation the audit has no standing for, so the comparison is skipped and the notes say why.
const botCompared = args.polite ? 0 : await compareGooglebot(site, { page, botSample });
if (args.polite)
  notes.push(
    "The Googlebot comparison was skipped: --polite crawls a site you don't own, so no request went out as Googlebot.",
  );
await aiBotProbe(site, { page, botSample, aiProbe: AI_PROBE, outside: OUTSIDE });
// After every request this crawl makes: what the private-address guard stopped, and whether the crawler slowed down.
if (blocked.size)
  notes.push(
    `The crawler didn't fetch ${blocked.size} address(es) outside the crawled site that are private, local or cloud-metadata addresses: ${[
      ...blocked,
    ]
      .slice(0, 3)
      .map(([u, why]) => `${quote(u)} (${why})`)
      .join("; ")}. A redirect there is reported as the redirect itself.`,
  );
const slowed = slowNote(slow);
if (slowed) notes.push(slowed);

// Also schema placeholders and deprecated types.
await schemaImages(site);

shopChecks(site);
templateGaps(site);

mediaData(site, { speed, lighthouse, labSpeed, imageInfo });
// Only once the phone trend came back: a site without it has no tablet or page data either. A 404 is no news.
if (SPEED_ON && CRUX_KEY && speed?.trend) {
  const [tab, homeT] = /** @type {TrendResult[]} */ ([
    await speedTrend(EXPECT_ORIGIN, { key: CRUX_KEY, endpoint: CRUX_AT, formFactor: "TABLET" }).catch(e => ({
      note: `CrUX history (tablet) failed (${e.message}).`,
    })),
    await speedTrend(EXPECT_ORIGIN + "/", { key: CRUX_KEY, endpoint: CRUX_AT, page: true }).catch(e => ({
      note: `CrUX history for the home page failed (${e.message}).`,
    })),
  ]);
  for (const t of [tab, homeT]) if (t.note && !/not enough Chrome visits/.test(t.note)) notes.push(t.note);
  if (tab.trend) speed.tablet = { trend: tab.trend, ...(tab.lcpBreakdown ? { lcpBreakdown: tab.lcpBreakdown } : {}) };
  if (homeT.trend) speed.pageTrend = { url: EXPECT_ORIGIN + "/", trend: homeT.trend };
}

// REND-11 data from the browser loads above, and --render-page's result.
if (RENDER_PAGE && !OUTSIDE)
  notes.push(
    "--render-page runs only with outside checks on (--outside): rendering runs the page's own scripts, analytics included. It didn't run.",
  );
let moreReason = OUTSIDE
  ? "Chrome or Edge isn't installed (or set CHROME_PATH), so the phone menu and ads couldn't be checked."
  : "Outside checks are off. With the owner's go-ahead, --outside loads sample pages in headless Chrome at phone size (running the site's own scripts) to try the menu button and measure ads.";
if (more) {
  notes.push(...more.notes);
  if (more.pages.length) extra.renderSample = more.pages;
  if (more.chosen) extra.renderedPage = more.chosen;
  if (more.checked) {
    evalRules("REND-11");
    moreReason = null;
  } else
    moreReason = `The browser at ${browser} couldn't load the sample pages at phone size (${more.notes[0] || "no pages to load"}).`;
}
if (moreReason) notChecked.push({ rule: "REND-11", area: `REND-11 ${RULES["REND-11"][0]}`, reason: moreReason });

// Descriptions against their pages, templated descriptions, stale guides, keyword use.
contentChecks(site, { titleWords, brandWords, acronyms });

localData(site, localBusiness);

otherSites(site, outbound);
siteFiles(site);

extra.trustSignals = siteTrust(htmlPages, { findings, home, EXPECT_ORIGIN, START_ORIGIN });

// ---------- what the crawler cannot check ----------
markNotChecked({
  findings,
  evaluated,
  skip,
  sm,
  robotsRes,
  robotsDown,
  redirectSources,
  botCompared,
  DIR,
  BANNED,
  VERIFY,
  IGNORE_NOINDEX,
  START_ORIGIN,
});
// ---------- output ----------
const out = list({ source: "crawler", prefix: "C" });
for (const f of out) if (HOST_OR_CDN.has(f.check)) f.fixBy = "host";
const failedRules = new Set(out.map(f => f.rule));
const passed = [...evaluated]
  .filter(r => !failedRules.has(r))
  .sort()
  .map(r => ({ rule: r, title: RULES[r][0], category: RULES[r][1], source: "crawler" }));
// Every note and every notChecked reason, whichever check wrote it and whenever, through one scrub.
const scrubText = s => redact(maskKeys(hideSent(String(s))));
const noteList = notes.map(scrubText);
const report = {
  tool: "seo-supervisor-crawler",
  version: VERSION,
  crawledAt: new Date().toISOString(),
  durationMs: Date.now() - t0,
  startUrl: START.href,
  siteOrigin: EXPECT_ORIGIN,
  options: {
    max: MAX,
    concurrency: CONC,
    ignoreNoindex: IGNORE_NOINDEX,
    banned: BANNED ? String(BANNED) : null,
    verify: VERIFY ? String(VERIFY) : null,
    redirectSources: redirectSources.length,
    trailingSlash: SLASH,
    detectedSlashStyle: style,
    includeQuery: INCLUDE_QUERY,
    brand: BRAND || null,
    polite: !!polite,
  },
  // capped: stopped at --max. sitemapComplete: every sitemap file answered 200 and none went unread past a limit.
  // seo-diff.mjs compares internal links and sitemap listing only when they say the crawl and the sitemap were whole.
  stats: {
    fetched,
    capped,
    htmlPages: htmlPages.length,
    sitemapUrls: sm.entries.length,
    sitemapFiles: sm.files,
    sitemapComplete: !sm.cut && sm.files.every(f => f.status === 200),
    robotsTxt: robotsRes.status,
  },
  notes: noteList,
  findings: out,
  passed,
  notChecked: notChecked.map(n => ({ ...n, reason: scrubText(n.reason) })),
  ...extra,
  ...(speed ? { speed } : {}),
  ...(labSpeed ? { labSpeed } : {}),
  ...(lighthouse ? { lighthouse } : {}),
  errors: all
    .filter(p => !p.html && (p.status >= 400 || p.status === 0))
    .map(p => ({ url: p.url, status: p.status, ...(rateLimited(p) ? { busy: true } : {}) })),
  pages: htmlPages.map(p => ({
    url: p.finalUrl,
    status: p.status,
    depth: p.depth ?? null,
    inSitemap: smSet.has(p.url),
    noindex: p.noindex,
    canonical: canonicalFor(p),
    title: p.title,
    description: p.description,
    ogTitle: p.ogTitle,
    ogImage: p.ogImage,
    h1Text: p.headings.find(h => h.level === 1)?.text ?? null,
    words: p.words,
    mainWords: p.mainWords,
    // For seo-diff.mjs: the sitemap's date, and a fingerprint of the main text to tell a real edit from a moved date.
    lastmod: (smSet.get(p.url) || smSet.get(p.finalUrl))?.lastmod ?? null,
    ...(p.mainWordsText ? { textHash: createHash("sha256").update(p.mainWordsText).digest("hex").slice(0, 16) } : {}),
    h1: p.h1Count,
    schema: p.types,
    schemaOther: p.schemaOther,
    schemaProps: p.schemaProps,
    linksOut: p.links.length,
    linksIn: inbound.get(p.finalUrl) || 0,
    h2s: p.headings
      .filter(h => h.level === 2)
      .map(h => h.text)
      .slice(0, 50),
    h3s: p.headings
      .filter(h => h.level === 3)
      .map(h => h.text)
      .slice(0, 50),
    ogDescription: p.ogDescription,
    ogUrl: p.ogUrl,
    hreflang: (p.hreflang || []).map(h => ({ lang: h.lang, href: h.href })),
    ...(p.shortlink ? { shortlink: p.shortlink } : {}),
    googleTags: p.hygieneSignals?.tags ?? [],
  })),
};
mkdirSync(dirname(OUT), { recursive: true });
// File the previous seo-crawl.json in history/ before replacing it, so "Since last audit" still has it. Other --out
// names (a branch crawl, say) stay out of the history.
if (basename(OUT) === "seo-crawl.json" && existsSync(OUT))
  try {
    fileCrawl(join(dirname(OUT), "history"), OUT, JSON.parse(readFileSync(OUT, "utf8")));
  } catch (e) {
    console.log(`note: the previous ${OUT} couldn't be filed in history/ (${e.message})`);
  }
writeFileSync(OUT, hideSent(JSON.stringify(report, null, 2)));
const counts = out.reduce((m, f) => ((m[f.severity] = (m[f.severity] || 0) + 1), m), {});
console.log(
  `seo-crawl: ${htmlPages.length} HTML pages (${fetched} fetched), ${sm.entries.length} sitemap URLs, ${out.length} findings ` +
    JSON.stringify(counts) +
    `, ${passed.length} rules passed`,
);
for (const n of noteList) console.log("note: " + n);
console.log("wrote " + OUT);
folder?.close();
