// @ts-check
// The crawler's link checks and link data. site is the crawl's context (seo-crawl.mjs).
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { isIP } from "node:net";
import { basename, dirname } from "node:path";
import { TEMPORARY, clean, homeAlias, isLocal, slashOnly, urlOr } from "../crawl/fetch.mjs";
import { actionLink, pool } from "../crawl/queue.mjs";
import { challengeOf } from "./bots.mjs";
import { readLight } from "../crawl/page.mjs";
import { FILE_EXT, refreshOf, stripNonContent, tagsOf } from "../lib/html.mjs";
import { loopback } from "../lib/net.mjs";
import { checkOutbound } from "./outbound.mjs";
import { hasName, rateLimited } from "./crawl.mjs";
import { pageRank, scale as strengthScale } from "./link-strength.mjs";
import { quote } from "../lib/findings.mjs";
import { parseCsv } from "../lib/csv.mjs";
import { RETIRED } from "../seo-diff.mjs";
import { redact } from "../lib/redact.mjs";
import { suggester } from "../lib/suggest.mjs";
import { maskKeys } from "./hygiene.mjs";
import { readRedirectRules, ruleChains } from "./redirect-rules.mjs";

// An HTML sitemap page, by its path, H1 or title. It's a page of links reached from the footer, so the menu-only and
// too-many-links checks leave it alone.
const SITEMAP = /^site ?map$/i;
export const isHtmlSitemap = p =>
  /^\/sitemap\/?$/i.test(urlOr(p.finalUrl)?.pathname || "") ||
  SITEMAP.test((p.headings || []).find(h => h.level === 1)?.text?.trim() || "") ||
  SITEMAP.test((p.title || "").split(/\s[|–—·-]\s/)[0].trim());

// Google generally doesn't follow nofollow, ugc or sponsored links; a page-wide nofollow covers all of a page's links.
// https://developers.google.com/search/docs/crawling-indexing/qualify-outbound-links
const unfollowed = (p, l) => p.nofollow || /\b(nofollow|ugc|sponsored)\b/i.test(l.rel || "");
// A link that lands on a sign-in page (an account link, as on Shopify) has to redirect, so it isn't link-to-redirect.
// The path list is our own.
const LOGIN =
  /(?:^|\/)(?:log-?in|sign-?in|signon|auth|sso|session\/new|users\/sign_in|wp-login\.php|account\/(?:login|register))(?:[/.]|$)/i;

// Returns inbound (final URL -> followed links to it, the pages list's linksIn) and sets each page's depth. A bad
// link's evidence, here and for other sites below, is the page holding it, the one to fix; the detail names the target.
// Each target is reported once, from the first page found linking to it.
export function checkLinks(site) {
  const { pages, htmlPages, byFinal, home, smSet, add, finalOf, isHome, indexable } = site;
  const inbound = new Map(),
    bodyInbound = new Map(),
    nofollowIn = new Map(),
    brokenSeen = new Set(),
    redirSeen = new Set();
  for (const p of htmlPages)
    for (const l of p.mainLinks || []) {
      const fin = finalOf(l);
      if (fin !== p.finalUrl && !p.nofollow) bodyInbound.set(fin, (bodyInbound.get(fin) || 0) + 1);
    }
  for (const p of htmlPages) {
    // Google accepts nofollow on links to filtered results, so links with a query string are left out.
    // https://developers.google.com/crawling/docs/faceted-navigation
    const own = p.nofollow ? [] : p.links.filter(l => unfollowed(p, l) && !new URL(l.url).search);
    if (own.length)
      add("internal-nofollow", p.finalUrl, `${own.length} link(s), e.g. ${own[0].url} (rel="${own[0].rel}")`);
    for (const l of p.links) {
      const t = pages.get(l.url);
      const fin = finalOf(l.url);
      const counts = unfollowed(p, l) ? nofollowIn : inbound;
      if (fin !== p.finalUrl) counts.set(fin, (counts.get(fin) || 0) + 1);
      if (!t || rateLimited(t)) continue;
      // Reported as server-error on the page itself.
      if (t.status >= 400 && t.status < 500 && !brokenSeen.has(l.url)) {
        brokenSeen.add(l.url);
        // Name the redirect's target: that's the page that's gone.
        const via = t.chain?.length > 1 && t.finalUrl !== l.url ? `, which redirects to ${t.finalUrl}` : "";
        add("broken-internal-link", p.finalUrl, `links to ${l.url}${via}: status ${t.status}`);
      } else if (
        (t.offSite || t.chain?.length > 1) &&
        !redirSeen.has(l.url) &&
        !LOGIN.test(new URL(t.finalUrl).pathname)
      ) {
        redirSeen.add(l.url);
        add("link-to-redirect", p.finalUrl, `links to ${l.url}, which redirects to ${t.finalUrl}`);
      }
    }
  }
  for (const p of htmlPages) {
    const n = nofollowIn.get(p.finalUrl);
    if (n && !inbound.get(p.finalUrl) && !isHome(p) && indexable(p) && !new URL(p.finalUrl).search)
      add("nofollow-only-links", p.finalUrl, `linked only by ${n} nofollow link(s)`);
  }
  for (const [u, e] of smSet) {
    const p = pages.get(u);
    if (!p || !p.html || isHome(p)) continue;
    if (bodyInbound.get(p.finalUrl)) continue;
    const n = inbound.get(p.finalUrl);
    if (n && isHtmlSitemap(p)) continue;
    if (n) add("nav-only-links", e.loc, `only menu, footer or sidebar links (${n})`);
    else if (!nofollowIn.get(p.finalUrl)) add("orphan", e.loc, "no links at all");
  }
  if (home && home.html) {
    const depth = new Map([[home.finalUrl, 0]]);
    const q = [home.finalUrl];
    while (q.length) {
      const cur = q.shift();
      const p = byFinal.get(cur);
      if (!p || !p.links) continue;
      for (const l of p.links) {
        const f = finalOf(l.url);
        if (!depth.has(f) && !unfollowed(p, l)) {
          depth.set(f, depth.get(cur) + 1);
          q.push(f);
        }
      }
    }
    for (const p of htmlPages) {
      const d = depth.get(p.finalUrl);
      if (d > 3 && indexable(p)) add("deep-page", p.finalUrl, `${d} clicks`);
      if (d === undefined) p.depth = null;
      else p.depth = d;
    }
  }
  return { inbound };
}

// The site's own link addresses: a repeated folder name (a misplaced parent-relative link's infinite space), a session
// ID, or another case or index file of a crawled page's address. Number-only folders (dates) don't count as repeats.
// https://developers.google.com/search/docs/crawling-indexing/url-structure
const SESSION_KEY = "session_?id|sess_?id|sid|phpsessid|jsessionid|aspsessionid\\w*",
  SESSION = new RegExp(`^(?:${SESSION_KEY})$`, "i"),
  // A session ID in a report would hand over the session, so its value is masked.
  SESSION_VALUE = new RegExp(`([?&;](?:${SESSION_KEY})=)[^&;/?#]*`, "gi");
export function linkUrls(site) {
  const { pages, htmlPages, add } = site;
  const crawled = new Set(htmlPages.map(p => p.finalUrl));
  const plain = u => {
    const x = new URL(u);
    x.pathname = x.pathname.toLowerCase().replace(/\/(?:index|default)\.(?:html?|php|aspx?)$/, "/");
    return x.href;
  };
  for (const p of htmlPages) {
    const repeated = [],
      session = [],
      variant = [];
    for (const url of new Set(p.links.map(l => l.url))) {
      const x = new URL(url),
        folders = x.pathname
          .toLowerCase()
          .split("/")
          .filter(s => s && !/^\d+$/.test(s));
      if (new Set(folders).size < folders.length) repeated.push(url);
      if (/;jsessionid=/i.test(x.pathname) || [...x.searchParams].some(([k, v]) => SESSION.test(k) && v.length >= 16))
        session.push(url.replace(SESSION_VALUE, "$1…"));
      const t = pages.get(url),
        to = plain(url);
      if (to !== url && crawled.has(to) && !(t && (t.status !== 200 || t.chain?.length > 1)))
        variant.push(`${url} (the page is at ${to})`);
    }
    const u = p.finalUrl;
    if (repeated.length) add("url-repeated-segment", u, `${repeated.length} link(s), e.g. ${repeated[0]}`);
    if (session.length) add("link-session-id", u, `${session.length} link(s), e.g. ${session[0]}`);
    if (variant.length) add("link-url-variant", u, `${variant.length} link(s), e.g. ${variant[0]}`);
  }
}

const SKIPPED_MAX = 500; // local limit
// The site's own links the crawl doesn't open as pages (files such as PDFs, ?query pages, pages past --max), asked for
// their status only: HEAD, then a one-byte Range GET when HEAD gets an error, since some servers refuse HEAD. No cookie
// is sent, so with one in --header-file (cookie) a 401 or 403 may be the login. Action links, sections left out and
// pages a bot challenge answered aren't asked.
export async function checkSkipped(site, { inSection, challenged, cookie }) {
  const { htmlPages, pages, add, notes, get, toCrawl, startOrigin: START_ORIGIN, conc: CONC } = site;
  const from = new Map(); // link target -> the first page linking to it
  for (const p of htmlPages)
    for (const { url } of p.links) {
      const path = new URL(url).pathname;
      if (pages.has(url) || from.has(url) || challenged.has(url) || actionLink(url)) continue;
      if (path.startsWith("/cdn-cgi/") || !inSection(path)) continue;
      from.set(url, p.finalUrl);
    }
  if (!from.size) return;
  // A link's first HEAD answer, kept so later checks (the PDF size) don't ask again.
  site.heads ??= new Map();
  const statusOf = async u => {
    const link = u;
    for (let hop = 0; hop <= 10; hop++) {
      let r = await get(u, { method: "HEAD", text: false, cookie: false });
      if (hop === 0) site.heads.set(link, r);
      if (!r.status || r.status >= 400) r = await get(u, { range: "bytes=0-0", text: false, cookie: false });
      const to = r.status >= 300 && r.status < 400 && r.location ? urlOr(r.location, u) : null,
        next = to && clean(toCrawl(to.href));
      if (!next || new URL(next).origin !== START_ORIGIN || actionLink(next)) return { ...r, finalUrl: u };
      u = next;
    }
    return null; // a redirect loop, which isn't a broken link
  };
  const list = [...from].slice(0, SKIPPED_MAX),
    answers = await pool(list, CONC, ([u]) => statusOf(u)),
    unchecked = [];
  for (const [i, [u, page]] of list.entries()) {
    const r = answers[i];
    if (!(r?.status >= 400)) continue;
    if (rateLimited(r)) site.busy.push(u);
    else if (challengeOf(r) || (cookie && (r.status === 401 || r.status === 403))) unchecked.push(u);
    else add("broken-internal-link", page, `links to ${u}: status ${r.status}`);
  }
  notes.push(
    `Asked ${list.length} of the site's own links the crawl doesn't read as pages (files such as PDFs, ?query pages, pages past the page limit) for their status only${from.size > SKIPPED_MAX ? `: the first ${SKIPPED_MAX} of ${from.size}, our own limit` : ""}.`,
  );
  if (unchecked.length)
    notes.push(
      `${unchecked.length} of them answered with a bot challenge or a login, e.g. ${quote(unchecked[0])}, so they weren't checked.${cookie ? " The --header-file Cookie isn't sent with these status checks." : ""}`,
    );
}

// SLASH is --trailing-slash (auto, always or never). Returns the style found or set.
export async function slashStyle(site, SLASH) {
  const { htmlPages, add, notes, startOrigin: START_ORIGIN, get, isHome, toCrawl } = site;
  // File-like paths (/post.html) have no slash style.
  const styled = htmlPages.filter(
    p => p.status === 200 && !isHome(p) && !/\.[a-z0-9]{1,5}$/i.test(new URL(p.finalUrl).pathname),
  );
  const withS = styled.filter(p => new URL(p.finalUrl).pathname.endsWith("/")),
    withoutS = styled.filter(p => !new URL(p.finalUrl).pathname.endsWith("/"));
  let style = SLASH;
  if (SLASH === "auto") style = withS.length >= withoutS.length ? "always" : "never";
  const off = style === "always" ? withoutS : withS;
  if (SLASH !== "auto" || (withS.length && withoutS.length))
    for (const p of off)
      add(
        "trailing-slash-mixed",
        p.finalUrl,
        `expected ${style === "always" ? "a trailing slash" : "no trailing slash"}`,
      );
  const slashTemp = [];
  for (const p of styled.slice(0, 5)) {
    const x = new URL(p.finalUrl);
    x.pathname = x.pathname.endsWith("/") ? x.pathname.slice(0, -1) : x.pathname + "/";
    const r = await get(x.href);
    // Fine when the other form's canonical names this one.
    // https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
    const canonical = r.status === 200 && r.body ? readLight(r.body, x.href, r.headers).canonical : null;
    if (r.status === 200 && !(canonical && clean(toCrawl(canonical)) === clean(p.finalUrl)))
      add("slash-variant-no-redirect", x.href, `and ${p.finalUrl} both return 200`);
    else if (TEMPORARY.has(r.status) && urlOr(r.location || "", x.href)?.pathname === new URL(p.finalUrl).pathname)
      slashTemp.push([x.href, `${r.status} → ${p.finalUrl}`]);
  }
  // Dev servers often add the slash with a 302 (http-server does) where production doesn't, so locally it's a note.
  if (slashTemp.length && isLocal(START_ORIGIN))
    notes.push(
      `The local server adds or drops the trailing slash with a temporary redirect (${slashTemp[0][0]}: ${slashTemp[0][1]}). Development servers often do; check that production uses a 301 or 308.`,
    );
  else for (const [u, detail] of slashTemp) add("slash-redirect-temporary", u, detail);
  return style;
}

// Old URLs and redirect sources (URL-07), from --urls, --redirect-rules and --next-manifest, each tried with and
// without a trailing slash; their records join site.all. With oldOrigin (a domain move) each path is asked on the old
// domain and must land on its new URL or the same path here; those answers stay out of site.all, matched by path.
export async function oldUrls(
  site,
  {
    urlList: URL_LIST,
    nextManifest: NEXT_MANIFEST,
    redirectRules: RULES = null,
    oldOrigin: OLD = null,
    earlier = () => [],
  },
) {
  const { pages, all, byPage, home, start, add, evalRules, notes, follow, toCrawl, ignoreNoindex } = site;
  const { startOrigin: START_ORIGIN, expectOrigin: EXPECT_ORIGIN, conc: CONC } = site;
  const sources = [], // [old URL, its new URL or null, the rules file it's from]
    ruleSet = [];
  // Only an address counts as the new URL, so a CSV of old URLs and their clicks reads as old URLs alone.
  const newUrl = v => (typeof v === "string" && /^(https?:\/\/|\/)/i.test(v.trim()) ? v.trim() : null);
  if (URL_LIST) {
    try {
      const raw = readFileSync(URL_LIST, "utf8");
      let j = null;
      try {
        j = JSON.parse(raw);
      } catch {}
      if (j && typeof j === "object")
        sources.push(
          ...(Array.isArray(j)
            ? j.map(x =>
                typeof x === "string"
                  ? [x, null]
                  : [x?.source || x?.url || x?.from || x?.old, newUrl(x?.destination ?? x?.to ?? x?.target ?? x?.new)],
              )
            : Object.entries(j).map(([k, v]) => [k, newUrl(v)])),
        );
      else {
        const rows = parseCsv("old,new\n" + raw.replace(/^\uFEFF/, "")).filter(
          r => !r.old.startsWith("#") && !/^(url|source|from|old)$/i.test(r.old),
        );
        sources.push(...rows.map(r => [r.old, newUrl(r.new)]));
        // old-urls.mjs --suggest marks its guesses so they aren't tested as the redirect map.
        const guessed = rows.filter(r => /^suggested:/i.test(r.new || "")).length;
        if (guessed)
          notes.push(
            `${guessed} old URL(s) in --urls have only a suggested new URL, so it wasn't tested as their target. Check each one and delete “suggested: ” to make it the redirect map.`,
          );
      }
    } catch (e) {
      notes.push("Could not read --urls: " + e.message);
    }
  }
  for (const [file, flag] of [
    [RULES, "--redirect-rules"],
    [NEXT_MANIFEST, "--next-manifest"],
  ])
    if (file)
      try {
        const { rules, skipped } = readRedirectRules(file),
          name = basename(file);
        for (const r of rules) sources.push([r.from, r.to, name]);
        ruleSet.push(...rules.map(r => ({ ...r, file: name })));
        if (skipped)
          notes.push(
            `${name} has ${skipped} redirect(s) with a pattern, a condition or another host's address, which weren't tested. Check those by hand.`,
          );
      } catch (e) {
        notes.push(`Could not read ${flag}: ${e.message}`);
      }
  const valid = sources.filter(([o]) => typeof o === "string" && o),
    redirectSources = valid.map(([o]) => o);
  if (redirectSources.length) {
    // key: the old path with no trailing slash; file: the rules file it came from; form: the old domain's other
    // form it's asked on.
    /** @type {{ url: string, key: string, target: string | null, file?: string, form?: string, added?: boolean }[]} */
    const list = [],
      variants = [];
    const seenR = new Set(),
      forms = OLD ? oldForms(OLD) : [];
    const given = new Set(
      valid.map(([src]) => {
        const g = urlOr(src, START_ORIGIN);
        return g ? START_ORIGIN + g.pathname + g.search : "";
      }),
    );
    for (const [src, to, file] of valid) {
      let x;
      try {
        x = new URL(src, START_ORIGIN);
      } catch {
        continue;
      }
      const t = to && urlOr(to, START_ORIGIN),
        target = t ? toCrawl(t.href) : OLD ? START_ORIGIN + x.pathname + x.search : null;
      const p0 = x.pathname,
        alt = p0 === "/" || FILE_EXT.test(p0) ? p0 : p0.endsWith("/") ? p0.slice(0, -1) : p0 + "/",
        key = p0.replace(/(.)\/$/, "$1") + x.search;
      if (OLD) {
        list.push({ url: OLD + p0 + x.search, key, target, file });
        for (const form of forms) variants.push({ url: form + p0 + x.search, key, target, form });
        continue;
      }
      for (const path of [p0, alt]) {
        const full = START_ORIGIN + path + x.search;
        if (!seenR.has(full)) {
          seenR.add(full);
          list.push({ url: full, key, target, file, added: !given.has(full) });
        }
      }
    }
    // The old domain is often production: at most 4 requests at once there, as for any server but this machine.
    const conc = OLD && !loopback(new URL(OLD).hostname) ? Math.min(CONC, 4) : CONC;
    // The crawl's pool, read back in order.
    const tested = list.slice(0, 2000),
      answers = await pool(tested, conc, e => follow(e.url).then(r => viaRefresh(r, follow)));
    // Each other form is tried on its first path; one that doesn't answer was never served and isn't asked again.
    const probed = new Map(),
      live = new Set(),
      silent = [];
    for (const form of forms) {
      const e = variants.find(v => v.form === form);
      if (!e || tested.length >= 2000) break;
      const r = await follow(e.url).then(x => viaRefresh(x, follow));
      if (!r.status) silent.push(`${form} (${r.error || "no answer"})`);
      else {
        live.add(form);
        probed.set(e.url, r);
      }
    }
    const asked = variants.filter(v => live.has(v.form)),
      more = asked.slice(0, 2000 - tested.length);
    tested.push(...more);
    answers.push(...(await pool(more, conc, e => probed.get(e.url) ?? follow(e.url).then(x => viaRefresh(x, follow)))));
    // Google may treat old URLs redirected to one irrelevant page, such as the home page, as soft 404s. Any landing on
    // the home page counts, its own addresses aside; another from 5 old paths (local cut-off): merging a few is fine.
    // https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes
    const homePath = home && start?.pathname === "/" ? new URL(home.finalUrl).pathname : "/",
      isHomePath = p => p === "/" || p === homePath;
    const once = new Set(), // check and old path, so both slash forms are flagged once
      first = (check, key) => !once.has(`${check} ${key}`) && !!once.add(`${check} ${key}`);
    const landed = new Map(), // final URL -> old paths
      moved = [],
      refused = [];
    const ruleKey = u => {
      const x = urlOr(u, START_ORIGIN),
        y = x && urlOr(toCrawl(x.href));
      return y?.origin === START_ORIGIN ? y.pathname.replace(/(.)\/$/, "$1") + y.search : null;
    };
    for (const c of ruleChains(ruleSet, ruleKey)) {
      const check = c.loop ? "redirect-broken" : "redirect-chain";
      if (first(check, ruleKey(c.rule.from)))
        add(check, START_ORIGIN + c.rule.from, `in ${c.rule.file}: ${c.hops.join(" → ")}${c.loop ? ", a loop" : ""}`);
    }
    const byRules = new Set(once); // keys the rules files' own chains flagged
    // A framework's dev server doesn't run the host's rules, so on this computer a rules file none of whose sources
    // redirected is a note, not one finding per rule.
    const unapplied = new Set();
    if (isLocal(START_ORIGIN) && !OLD)
      for (const name of new Set(ruleSet.map(r => r.file)))
        if (
          !tested.some(
            (e, i) => e.file === name && answers[i].chain.length > 1 && !slashOnly(e.url, answers[i].chain[1].url),
          )
        ) {
          unapplied.add(name);
          notes.push(
            `None of the redirects in ${name} redirected on ${START_ORIGIN}, so this server doesn't apply them: a framework's dev server doesn't run the host's rules. Chains inside the file were still checked. To test each rule, crawl a deploy preview, or run the host's own dev server (vercel dev, netlify dev or wrangler pages dev).`,
          );
        }
    if (tested.some(e => !unapplied.has(e.file))) evalRules("URL-07");
    // A suggested new URL for an old one that ends in an error or whose new URL wasn't crawled, from the crawled pages
    // and the old page's title in an earlier crawl.
    const crawls = earlier().map(c => new Map((c?.pages || []).map(p => [keyOf(p.url), p]))),
      indexable = site.indexable ?? (p => !p.noindex),
      pick = suggester([...byPage.values()].filter(indexable).map(p => ({ url: p.finalUrl, title: p.title }))),
      crawled = u => byPage.has(u) || byPage.has(u.endsWith("/") ? u.slice(0, -1) : u + "/");
    const suggested = e => {
      const s = pick(e.url, crawls.map(m => m.get(e.key)).find(Boolean)?.title);
      return s ? `; suggested: ${EXPECT_ORIGIN}${new URL(s).pathname}${new URL(s).search}` : "";
    };
    for (const [i, e] of tested.entries()) {
      const r = answers[i],
        u = e.url;
      if (unapplied.has(e.file)) continue;
      // Forms the crawl added count only where the owner listed none, so one URL isn't reported twice.
      const flag = (check, detail) => {
        if (byRules.has(`${check} ${e.key}`)) return;
        if (first(check, e.key) || !(e.form || e.added)) add(check, u, detail);
      };
      // The private-address guard refused it before any request.
      if (!r.chain.length && r.error) {
        refused.push(`${u} (${r.error})`);
        continue;
      }
      // Kept with the crawl's records so the report lists it; links-import.mjs and seo-diff.mjs read it from there.
      const s = r.raw ?? r;
      if (!OLD && !pages.has(u))
        all.push({
          url: u,
          status: s.status,
          finalUrl: s.finalUrl,
          chain: s.chain,
          error: s.error || null,
          headers: s.headers,
        });
      const hop = c =>
          c.refresh == null ? c.status : c.refresh ? `meta refresh after ${c.refresh} s` : "meta refresh",
        trail = r.chain.map(hop).join(" → ") + ` → ${r.finalUrl}`;
      if (rateLimited(s)) {
        site.busy.push(u);
        continue;
      }
      if (r.status >= 400 || r.status === 0) {
        flag("redirect-broken", trail + (r.error ? ` (${r.error})` : "") + suggested(e));
        continue;
      }
      if (r.chain.length > 2) flag("redirect-chain", trail);
      if (
        r.chain.some(
          (c, i) => (TEMPORARY.has(c.status) || c.refresh > 0) && !slashOnly(c.url, r.chain[i + 1]?.url ?? r.finalUrl),
        )
      )
        flag("old-url-temporary", trail);
      const fin = toCrawl(r.finalUrl);
      if (r.status !== 200) continue;
      if (slashOnly(u, fin)) {
        if (e.target && !slashOnly(u, e.target) && first("old-url-not-redirected", e.key)) {
          const hint = crawled(e.target) ? "" : suggested(e);
          add(
            "old-url-not-redirected",
            u,
            `answers ${r.status} itself; its new URL is ${e.target}${hint && `, not a page this crawl found${hint}`}`,
          );
        }
        continue;
      }
      if (e.target && !slashOnly(fin, e.target)) {
        if (first("redirect-wrong-target", e.key)) add("redirect-wrong-target", u, `${trail}, not ${e.target}`);
        continue;
      }
      const from = new URL(u).pathname;
      if (new URL(fin).origin === START_ORIGIN && isHomePath(new URL(fin).pathname)) {
        if (!isHomePath(from) && !homeAlias(from) && first("old-url-to-home", e.key)) add("old-url-to-home", u, trail);
        continue;
      }
      if (e.form) continue;
      if (!e.target) (landed.get(fin) || landed.set(fin, new Set()).get(fin)).add(e.key);
      moved.push([e, fin]);
    }
    notes.push(
      OLD
        ? `Tested ${tested.length - more.length} old URLs on ${OLD}${more.length ? `, and ${more.length} on its other forms (${forms.filter(f => more.some(v => v.form === f)).join(", ")})` : ""}.`
        : `Tested ${tested.length} old/redirect URLs, each with and without a trailing slash.`,
    );
    if (silent.length)
      notes.push(
        `The old domain's other form(s) ${silent.join(", ")} didn't answer, so their paths weren't asked. That's fine for a form the old site never served.`,
      );
    if (more.length < asked.length)
      notes.push(
        `The old domain's other forms were asked for ${more.length} of ${asked.length} addresses: the crawl tests 2,000 old addresses at most, the old domain's own first.`,
      );
    if (refused.length)
      notes.push(
        `${refused.length} old URL(s) weren't asked, since the address isn't public or can't be reached safely, e.g. ${quote(refused[0])}.`,
      );
    for (const [to, from] of landed)
      if (from.size >= 5)
        add(
          "old-urls-same-target",
          to,
          `${from.size} old URLs redirect here, e.g. ${[...from].slice(0, 3).join(", ")}`,
        );
    if (moved.length) movedPagesLost(moved, { crawls, byPage, add, notes, ignoreNoindex, first });
  }
  return redirectSources;
}

// Google reads an instant meta refresh as a permanent redirect and a delayed one as a temporary redirect, so an old URL
// answering with one is followed on to its target. raw keeps the server's own answer.
// https://developers.google.com/search/docs/crawling-indexing/301-redirects#metarefresh
async function viaRefresh(r, follow) {
  const tag =
    r.status === 200 &&
    /html/i.test(r.ct || "") &&
    tagsOf(stripNonContent(r.body || ""), "meta").find(m => (m["http-equiv"] || "").toLowerCase() === "refresh");
  const m = tag ? refreshOf(tag.content) : null,
    x = m?.url ? urlOr(m.url, r.finalUrl) : null;
  if (!x || !/^https?:$/.test(x.protocol) || slashOnly(x.href, r.finalUrl)) return r;
  const next = await follow(x.href);
  return { ...next, chain: [...r.chain.slice(0, -1), { ...r.chain.at(-1), refresh: m.delay }, ...next.chain], raw: r };
}

// Pages still naming the old domain after a move. The guide names internal links and hreflang; og:url and JSON-LD
// are links too. An http to https move on one of the site's own hosts has no other domain to look for.
// https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes
export function oldDomainNamed(site, OLD) {
  const { htmlPages, add, startOrigin, expectOrigin, bareHost } = site;
  const old = new URL(OLD).host,
    own = [startOrigin, expectOrigin].map(o => new URL(o).host);
  if (own.includes(old)) return;
  const named = u => {
    const h = u && urlOr(u)?.host;
    return !!h && (h === old || (bareHost(h) === bareHost(old) && !own.some(o => bareHost(o) === bareHost(h))));
  };
  for (const p of htmlPages) {
    const at = s => (s ? urlOr(String(s).trim(), p.base)?.href : null),
      links = [...new Set(p.anchors.map(a => at(a.href)).filter(named))],
      hreflang = (p.hreflang || []).map(h => [h.lang, at(h.href)]).filter(([, u]) => named(u)),
      og = named(at(p.ogUrl)) ? at(p.ogUrl) : null,
      schema = (p.oldSchemaUrls || []).filter(named);
    const where = [
      links.length && `${links.length} link${links.length === 1 ? "" : "s"}`,
      hreflang.length && `the hreflang for ${[...new Set(hreflang.map(([l]) => l))].join(", ")}`,
      og && "og:url",
      schema.length && "structured data",
    ].filter(Boolean);
    const eg = [...links, ...hreflang.map(([, u]) => u), og, ...schema].find(Boolean);
    if (eg) add("old-domain-named", p.finalUrl, `${old} in ${new Intl.ListFormat("en-GB").format(where)}, e.g. ${eg}`);
  }
}

// The old origin's other forms, http:// and the www or bare host, which Google's guide has verified and moved too.
// None for an IP address, a single-label host or a port.
// https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes#prepare-new-site
function oldForms(old) {
  const o = new URL(old),
    h = o.hostname;
  if (o.port || isIP(h) || !h.includes(".")) return [];
  const other = h.startsWith("www.") ? h.slice(4) : "www." + h;
  return [...new Set([`http://${h}`, `${o.protocol}//${other}`, `http://${other}`])].filter(f => f !== o.origin);
}

const keyOf = u => {
  const x = urlOr(u);
  return x ? x.pathname.replace(/(.)\/$/, "$1") + x.search : null;
};
// Each moved page against its old page, by path, from the newest earlier crawl that has it. Lost is a title or H1 the
// old page had, a structured data type it had (retired ones aside), or indexing (expected before launch).
function movedPagesLost(moved, { crawls, byPage, add, notes, ignoreNoindex, first }) {
  let matched = 0;
  const untagged = [], // [new page, the old page's tag IDs]
    tagged = new Set();
  for (const [e, fin] of moved) {
    const o = crawls.map(m => m.get(e.key)).find(Boolean),
      n = byPage.get(fin);
    if (!o) continue;
    matched++;
    // A lost tag is a note, not a finding, and a new ID for the moved site is fine.
    if (o.googleTags?.length && n?.hygieneSignals && !n.hygieneSignals.tags?.length && !tagged.has(fin)) {
      tagged.add(fin);
      untagged.push([n.finalUrl, o.googleTags]);
    }
    if (!n?.html || !first("moved-page-lost", e.key)) continue;
    const types = new Set(n.types || []),
      gone = (o.schema || []).filter(t => !types.has(t) && !RETIRED.has(t));
    const lost = [
        o.title && !n.title && "the title",
        o.h1 > 0 && !(n.h1Count > 0) && "the H1",
        gone.length && `${gone.join(", ")} structured data`,
      ].filter(Boolean),
      noindex = !o.noindex && n.noindex && !ignoreNoindex;
    if (lost.length || noindex)
      add(
        "moved-page-lost",
        n.finalUrl,
        `replaces ${new URL(e.url).pathname + new URL(e.url).search}; ${lost.length ? `lost ${lost.join(", ")}${noindex ? ", and it's noindex now" : ""}` : "it's noindex now"}`,
      );
  }
  if (untagged.length)
    notes.push(
      `${untagged.length} moved page(s) lost the Google tag their old page had (${[...new Set(untagged.flatMap(([, t]) => t))].join(", ")}), e.g. ${quote(untagged[0][0])}, so visits to them aren't measured. Information only: a new tag ID for the new site is fine, but none isn't.`,
    );
  if (!matched)
    notes.push(
      "None of the old URLs that redirect is in an earlier crawl, so the old and new pages weren't compared. Crawl the old site once before the move: the next crawl then compares each old page's title, H1, structured data and noindex with its new page.",
    );
}

// Each page's distinct http(s) links to other sites, hash dropped, cached for outboundLinks and otherSites.
const awayOf = new WeakMap();
function linksAway(p, { selfHosts, bareHost }) {
  let away = awayOf.get(p);
  if (!away) {
    awayOf.set(p, (away = new Set()));
    for (const a of p.anchors) {
      const x = a.href && urlOr(a.href.trim(), p.base);
      if (!x || !/^https?:$/.test(x.protocol) || selfHosts.has(bareHost(x.host))) continue;
      x.hash = "";
      away.add(x.href);
    }
  }
  return away;
}

// Other sites are visited only with --outbound-links (OUTBOUND), since that contacts them.
export async function outboundLinks(site, OUTBOUND) {
  const { htmlPages, add, notes, notChecked, extra } = site;
  const outbound = new Map(); // another site's URL -> the first page linking to it
  for (const p of htmlPages)
    for (const href of linksAway(p, site)) if (!outbound.has(href)) outbound.set(href, p.finalUrl);
  // An own link redirecting off-site; the crawl never follows it.
  const offSite = new Map([...site.pages.values()].filter(t => t.offSite).map(t => [t.url, t.finalUrl]));
  if (offSite.size)
    for (const p of htmlPages)
      for (const l of p.links)
        if (offSite.has(l.url) && !outbound.has(offSite.get(l.url))) outbound.set(offSite.get(l.url), p.finalUrl);
  if (OUTBOUND) {
    const r = await checkOutbound([...outbound.keys()], { limit: 100 });
    for (const b of r.broken)
      add("outbound-broken", outbound.get(b.url), `links to ${b.url}: ${b.reason ?? `status ${b.status}`}`);
    for (const t of r.toHome || [])
      add("outbound-to-home", outbound.get(t.url), `links to ${t.url}, which now redirects to ${t.finalUrl}`);
    // Local patch P15 (FORK.md): asked lists every address the check requested, so an audit can count its reads.
    extra.outboundLinks = { checked: Math.min(outbound.size, 100), asked: [...outbound.keys()].slice(0, 100), ...r };
    if (r.unreachable.length)
      notes.push(
        `${r.unreachable.length} link(s) to other sites couldn't be checked (the site turned the visit away, didn't answer, or isn't a public address), e.g. ${quote(r.unreachable[0].url)}: ${r.unreachable[0].reason}. They aren't counted as broken; outboundLinks in seo-crawl.json lists them.`,
      );
    if (outbound.size > 100) notes.push(`Links to other sites: the first 100 of ${outbound.size} were checked.`);
    await sameAsProfiles(site, { urls: new Set([...outbound.keys()].slice(0, 100)), ...r });
  } else if (outbound.size)
    notChecked.push({
      rule: "CRAWL-07",
      area: "CRAWL-07 Links to other sites",
      reason: `The pages link to ${outbound.size} address(es) on other sites, which weren't visited: that contacts other sites, so it needs the owner's own yes. With it, --outbound-links checks up to 100 of them, 4 at a time, for broken links.`,
    });
  return outbound;
}

// The schema's sameAs profiles, with --outbound-links only. Ones the outbound check asked (checked: its urls and
// answers) aren't asked again; 20 more at most is a local limit. A 404 or 410 reads as a profile gone, a 401, 403 or
// 429 as the site turning the check away.
export async function sameAsProfiles(site, checked, { check = checkOutbound } = {}) {
  const { htmlPages, add, notes, extra, indexable, selfHosts, bareHost } = site;
  const profiles = new Map(); // profile URL -> the first page naming it
  for (const p of htmlPages)
    if (indexable(p) && !p.clientOnly)
      for (const s of p.sameAs || []) {
        const x = urlOr(s);
        if (!x || !/^https?:$/.test(x.protocol) || selfHosts.has(bareHost(x.host))) continue;
        x.hash = "";
        if (!profiles.has(x.href)) profiles.set(x.href, p.finalUrl);
      }
  const fresh = [...profiles.keys()].filter(u => !checked.urls.has(u));
  const r = fresh.length ? await check(fresh.slice(0, 20), { limit: 20 }) : { broken: [], unreachable: [] };
  // Local patch P15 (FORK.md): the profiles requested here, beside the outbound check's own list.
  if (fresh.length) extra.sameAsAsked = fresh.slice(0, 20);
  const broken = [...checked.broken, ...r.broken],
    away = [...checked.unreachable, ...r.unreachable],
    blocked = [];
  for (const [u, page] of profiles) {
    const b = broken.find(x => x.url === u);
    if (b) add("sameas-dead", page, `${u}: ${b.reason ?? `status ${b.status}`}`);
    else if (away.some(x => x.url === u && [401, 403, 429].includes(x.status))) blocked.push(u);
  }
  if (blocked.length)
    notes.push(
      `${blocked.length} sameAs profile(s) in the schema turned the check away (401, 403 or 429), as social sites often do with automated visits, so they weren't judged, e.g. ${quote(blocked[0])}.`,
    );
  if (fresh.length > 20)
    notes.push(`sameAs profiles: the first 20 of ${fresh.length} not linked from the pages were checked.`);
}

// SECTION: a one-section crawl (--include or --exclude); capped: the crawl stopped at --max.
export function linkedOnce(site, { section: SECTION, capped }) {
  const { htmlPages, byPage, add, extra, finalOf, isHome, indexable } = site;
  // Indexable pages exactly one other page links to, the first 20 listed. A one-section crawl doesn't know the links
  // from pages it leaves out, so it's skipped there.
  if (!SECTION) {
    const from = new Map();
    for (const p of htmlPages)
      for (const l of p.links) {
        const f = finalOf(l.url);
        if (f !== p.finalUrl) (from.get(f) || from.set(f, new Set()).get(f)).add(p.finalUrl);
      }
    const once = htmlPages.filter(p => indexable(p) && !isHome(p) && from.get(p.finalUrl)?.size === 1);
    if (once.length)
      extra.linkedOnce = {
        count: once.length,
        pages: once.slice(0, 20).map(p => ({ url: p.finalUrl, from: [...from.get(p.finalUrl)][0] })),
        ...(capped ? { capped: true } : {}),
      };
  }
  // A page#name link whose target lacks that id or <a name>, once each. Pages built only in the browser get their ids
  // from JavaScript, so they aren't judged, nor are pages the crawl didn't read.
  const done = new Set();
  for (const p of htmlPages)
    for (const [to, name] of p.fragLinks || []) {
      const t = byPage.get(finalOf(to)),
        key = t && `${t.finalUrl}#${name}`;
      if (!t || t.clientOnly || done.has(key) || hasName(t.anchorIds, name)) continue;
      done.add(key);
      add("link-fragment-missing", p.finalUrl, `links to ${key}, but that page has no such part`);
    }
}

// Each indexable page's link strength, 0–100, over the link checks' graph; noindex pages pass links on too. Keyed by
// path rather than a column on `pages`: leaner, and the report matches it to Search Console's paths. Skipped on a
// one-section crawl, as linkedOnce is.
export function linkStrength(site, { section: SECTION, capped }) {
  const { htmlPages, extra, finalOf, indexable } = site;
  if (!SECTION) {
    const { rank, base } = pageRank(new Map(htmlPages.map(p => [p.finalUrl, p.links.map(l => finalOf(l.url))])));
    const s = [
      ...strengthScale(
        rank,
        base,
        htmlPages.filter(p => indexable(p)).map(p => p.finalUrl),
      ),
    ].sort((a, b) => b[1] - a[1]);
    if (s.length)
      extra.linkStrength = {
        pages: Object.fromEntries(
          s.map(([u, v]) => {
            const x = new URL(u);
            return [x.pathname + x.search, v];
          }),
        ),
        median: s[s.length >> 1][1],
        ...(capped ? { capped: true } : {}),
      };
  }
}

// Each indexable page's words, main-text sentences and links (indexes into the same list) for keyword-ideas.mjs, in a
// file of its own so seo-crawl.json doesn't grow (up to some 30 KB a page). Both files carry t0 to catch a stale one.
export function pageWords(site, { out: OUT, stamp: t0 }) {
  const { htmlPages, extra, finalOf, indexable } = site;
  const kept = htmlPages.filter(p => indexable(p) && !p.clientOnly && typeof p.mainWordsText === "string"),
    at = new Map(kept.map((p, i) => [p.finalUrl, i]));
  const file = OUT.replace(/\.json$/i, "") + ".words.json",
    pathOf = u => {
      const x = new URL(u);
      return x.pathname + x.search;
    };
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(
    file,
    JSON.stringify({
      tool: "seo-supervisor-crawler-words",
      stamp: t0,
      pages: kept.map(p => ({
        path: pathOf(p.finalUrl),
        words: p.mainWordsText,
        links: [...new Set(p.links.map(l => at.get(finalOf(l.url))).filter(i => i !== undefined))],
        sections: scrubbed(p.mainSections || []),
        ...(p.mainNoSpace ? { nospace: true } : {}),
      })),
    }),
  );
  extra.pageWords = { file: basename(file), stamp: t0, pages: kept.length };
}
// Page text gets the scrub findings get, so no secret key or home folder reaches the words file. Checked once a page,
// as most pages have neither.
const scrub = s => redact(maskKeys(s), { emails: false });
const scrubbed = sections => {
  const all = sections.flatMap(x => [x.heading || "", ...x.sentences]).join("\n");
  return scrub(all) === all
    ? sections
    : sections.map(x => ({ heading: x.heading && scrub(x.heading), sentences: x.sentences.map(scrub) }));
};

// The site's own images, stylesheets, scripts, videos and linked files (PDFs and other downloads), which a move must
// redirect like its pages. A build hash in a script or stylesheet's name changes on every deploy, so those are left
// out. The first 5,000 (a local cap), for old-urls.mjs --crawl and seo-diff.mjs.
// https://developers.google.com/search/docs/crawling-indexing/site-move-with-url-changes#prepare-url-mapping
const HASHED = /[.-]([A-Za-z0-9_]{8,})\.(?:m?js|css)$/;
export function siteFiles(site) {
  const { htmlPages, extra, startOrigin: START_ORIGIN, toCrawl } = site;
  const files = new Map(); // crawl URL -> kind
  const put = (src, base, kind) => {
    const x = urlOr(String(src).trim(), base),
      c = x && /^https?:$/.test(x.protocol) ? clean(toCrawl(x.href)) : null,
      y = c && new URL(c);
    if (!y || y.origin !== START_ORIGIN || files.has(c)) return;
    const h = HASHED.exec(y.pathname)?.[1];
    if (h && /\d/.test(h) && /[a-z]/i.test(h)) return;
    files.set(c, kind ?? (/\.pdf$/i.test(y.pathname) ? "pdf" : "download"));
  };
  for (const p of htmlPages) {
    for (const i of p.imgs) if (i.src && !/^data:/i.test(i.src)) put(i.src, p.base, "image");
    for (const s of p.stylesheets || []) put(s, p.base, "css");
    for (const s of p.hygieneSignals?.js || []) put(s, p.base, "js");
    for (const s of p.mediaSrcs || []) put(s, p.base, "video");
    for (const a of p.anchors) {
      const x = a.href && urlOr(a.href.trim(), p.base);
      if (x && FILE_EXT.test(x.pathname)) put(x.href, p.base, null);
    }
  }
  const list = [...files].sort(([a], [b]) => a.localeCompare(b)).map(([url, kind]) => ({ url, kind }));
  extra.files = list.slice(0, 5000);
  if (list.length > 5000) extra.filesCut = true;
}

// Links to other sites, counted from the pages already read with no requests. pages: distinct addresses per page;
// domains: distinct addresses per host (www left off), the 1,000 most linked, which links-import.mjs crosses with
// Search Console's Top linking sites.
export function otherSites(site, outbound) {
  const { htmlPages, extra, bareHost } = site;
  const perPage = {},
    domains = {};
  for (const p of htmlPages) perPage[p.finalUrl] = linksAway(p, site).size;
  for (const u of outbound.keys()) {
    const h = bareHost(new URL(u).hostname);
    domains[h] = (domains[h] || 0) + 1;
  }
  extra.linksToOtherSites = {
    pages: perPage,
    domains: Object.fromEntries(
      Object.entries(domains)
        .sort((a, b) => b[1] - a[1])
        .slice(0, 1000),
    ),
  };
}
