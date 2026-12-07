// @ts-check
// Probes run after the crawl: soft 404, llms.txt, Markdown negotiation, security.txt and security headers.
import { clean, devServer, isLocal, urlOr } from "../crawl/fetch.mjs";
import { pool } from "../crawl/queue.mjs";
import { quote } from "../lib/findings.mjs";
import { tagsOf } from "../lib/html.mjs";
import { challengeOf } from "./bots.mjs";
import { rateLimited } from "./crawl.mjs";

const noindexed = r =>
  /\b(noindex|none)\b/i.test(r.headers?.get?.("x-robots-tag") || "") ||
  tagsOf(r.body || "", "meta").some(
    m => /^(robots|googlebot)$/i.test(m.name || "") && /\b(noindex|none)\b/i.test(m.content || ""),
  );

// RFC 9116: Contact at least once, Expires exactly once as an RFC 3339 date and time and not past, text/plain, over
// https. Under a year ahead is only recommended, so it isn't checked. A body that wasn't read (another content type)
// isn't judged for its fields.
// https://www.rfc-editor.org/rfc/rfc9116#section-2.5
const RFC3339 = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)$/i;
export function securityTxtProblems({ body = "", ct = "", finalUrl = "" }, { now = Date.now(), local = false } = {}) {
  const plain = /^text\/plain\s*(;|$)/i.test(ct),
    fields = body.split(/\r?\n/).flatMap(l => {
      const m = /^([a-z][\w-]*):[ \t]*(.*?)\s*$/i.exec(l);
      return m ? [[m[1].toLowerCase(), m[2]]] : [];
    });
  const all = name => fields.filter(([k]) => k === name).map(([, v]) => v),
    contact = all("contact"),
    expires = all("expires"),
    when = expires.length === 1 && RFC3339.test(expires[0]) ? Date.parse(expires[0].toUpperCase()) : NaN;
  return [
    !plain && `served as ${ct || "no content type"}, not text/plain`,
    !local && finalUrl.startsWith("http:") && "served over http://, not https://",
    ...(body || plain
      ? [
          !contact.length && "no Contact field",
          !expires.length
            ? "no Expires field"
            : expires.length > 1
              ? `Expires appears ${expires.length} times; it must appear once`
              : isNaN(when)
                ? `Expires isn't an RFC 3339 date and time: ${quote(expires[0])}`
                : when < now && `expired on ${expires[0]}, so RFC 9116 calls the file stale`,
        ]
      : []),
  ].filter(Boolean);
}

const LLMS_ASK = 20; // local cap
// llms.txt's links to this site: from the crawl when it reached them, else asked once (up to LLMS_ASK). A rate limit
// or a bot challenge isn't judged, nor a noindex on a Markdown copy, which keeps it from duplicating its page. Returns
// the Markdown links, for site-hygiene.mjs markdownCopies.
const isMarkdown = (u, r) => /\.(md|markdown)$/i.test(new URL(u).pathname) || /^text\/(x-)?markdown/i.test(r?.ct || "");
async function llmsLinks(body, { at, origin, pages, follow, toCrawl, conc, add, notes }) {
  const own = new Map();
  for (const [, href] of body.matchAll(/\]\(\s*<?([^)\s>]+)/g)) {
    const x = urlOr(href, at),
      u = x && /^https?:$/.test(x.protocol) ? clean(toCrawl(x.href)) : null;
    if (u && new URL(u).origin === origin && u !== at && !own.has(u)) own.set(u, href);
  }
  const ask = [...own.keys()].filter(u => !pages.has(u));
  if (ask.length > LLMS_ASK)
    notes.push(
      `llms.txt links to ${ask.length} pages on the site that the crawl didn't reach; the first ${LLMS_ASK} were checked (our own cap).`,
    );
  const asked = new Map(await pool(ask.slice(0, LLMS_ASK), conc, async u => [u, await follow(u)]));
  for (const [u, href] of own) {
    const r = pages.get(u) ?? asked.get(u);
    if (!r || rateLimited(r) || (r.headers && challengeOf(r))) continue;
    if (!r.status || r.status >= 400)
      add("llms-txt-links", at, `links to ${href}: ${r.status ? `status ${r.status}` : `no answer (${r.error})`}`);
    else if (r.chain?.length > 1) add("llms-txt-links", at, `links to ${href}, which redirects to ${r.finalUrl}`);
    else if (!isMarkdown(u, r) && (r.noindex ?? noindexed(r)))
      add("llms-txt-links", at, `links to ${href}, which is noindex`);
  }
  return [...own.keys()].filter(u => isMarkdown(u, pages.get(u) ?? asked.get(u)));
}

// Returns the start page's Markdown, or null, for site-hygiene.mjs markdownCheck, and llms.txt's Markdown links for
// markdownCopies. checkLive is --check-live, which reads HSTS on the live origin itself; pages (the crawl's records)
// give the top sections to probe.
export async function probeSite({
  start: START,
  startOrigin: START_ORIGIN,
  expectOrigin: EXPECT_ORIGIN,
  checkLive: CHECK_LIVE,
  conc: CONC = 1,
  home,
  add,
  evalRules,
  skip,
  notes,
  follow,
  get,
  toCrawl = u => u,
  pages = new Map(),
}) {
  evalRules("CRAWL-05", "URL-02", "TRUST-01");
  // A made-up URL at the root and in up to 10 top sections (local cap), largest first, since a dynamic route
  // (/blog/[slug]) can answer 200 for any slug. Once the root answers 200 the sections would only repeat it. A 200 with
  // noindex is low: Google accepts noindex on error pages where a real status is impractical.
  // https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics
  const id = Date.now().toString(36),
    sections = new Map();
  for (const p of pages.values()) {
    const s = p.html && p.finalUrl && new URL(p.finalUrl).pathname.split("/").filter(Boolean);
    if (s?.length > 1) sections.set(s[0], (sections.get(s[0]) || 0) + 1);
  }
  for (const path of [
    "",
    ...[...sections]
      .sort((a, b) => b[1] - a[1])
      .slice(0, 10)
      .map(([s]) => `/${s}`),
  ]) {
    const probe = await follow(`${START_ORIGIN}${path}/seo-supervisor-404-probe-${id}`);
    if (probe.status !== 200) continue;
    add(
      noindexed(probe) ? "soft-404-noindex" : "soft-404",
      probe.chain[0].url,
      probe.chain.length > 1 ? `redirected to ${probe.finalUrl} (200)` : "returned 200",
    );
    if (!path) break;
  }
  // The Markdown request isn't followed, so only the crawled URL's own answer counts.
  const [llms, md, sectxt] = await pool(
    [
      () => get(START_ORIGIN + "/llms.txt", { manual: false }),
      () => get(START.href, { accept: "text/markdown", text: /^text\/markdown/i }),
      () => get(START_ORIGIN + "/.well-known/security.txt", { manual: false }),
    ],
    CONC,
    f => f(),
  );
  // A missing llms.txt is only low and never a ranking fix: Google says it neither harms nor helps rankings. An HTML
  // page there counts as missing, but a 403, a 406 or a bot challenge is the crawler being refused, so it's not checked.
  const wall = llms.headers && challengeOf(llms),
    refused = wall
      ? `answered with a bot challenge (from ${wall})`
      : [403, 406].includes(llms.status)
        ? `answered ${llms.status}`
        : "";
  if (!refused) evalRules("MAP-07");
  let llmsMarkdown = [];
  if (refused)
    skip(
      "MAP-07",
      `/llms.txt wasn't checked: the server ${refused} to the crawler, so the file may be there for other visitors. Open ${START_ORIGIN}/llms.txt in a browser, or let the crawler through, then run it again.`,
    );
  else if (llms.status !== 200 || /<html/i.test(llms.body || ""))
    add(
      "llms-txt-missing",
      START_ORIGIN + "/llms.txt",
      llms.status === 200 ? "returns an HTML page instead" : `status ${llms.status}`,
    );
  else {
    const problems = [
      !/^# \S/.test(llms.body.replace(/^\uFEFF/, "").trimStart()) && "no # heading first",
      !/\[[^\]]+\]\([^)\s]+\)/.test(llms.body) && "no Markdown links",
    ].filter(Boolean);
    if (problems.length) add("llms-structure", START_ORIGIN + "/llms.txt", problems.join(", "));
    llmsMarkdown = await llmsLinks(llms.body, {
      at: START_ORIGIN + "/llms.txt",
      origin: START_ORIGIN,
      pages,
      follow,
      toCrawl,
      conc: CONC,
      add,
      notes,
    });
  }
  // A Markdown response must vary on Accept so caches keep it apart from the HTML. AI-05 counts as checked only when
  // the site serves Markdown; otherwise the code-level check decides it. mdHome saves markdownCheck a second fetch.
  /** @type {string | null} */
  let mdHome = null;
  const isMd = /^text\/markdown/i.test(md.ct);
  if (isMd) evalRules("AI-05");
  const vary = (md.headers?.get("vary") || "")
    .toLowerCase()
    .split(",")
    .map(v => v.trim()); // Accept-Encoding isn't Accept
  if (isMd && !vary.includes("accept") && !vary.includes("*"))
    add("markdown-no-vary", START.href, `Vary: ${md.headers?.get("vary") || "(none)"}`);
  if (md.status === 200 && isMd && !md.over) mdHome = md.body;
  // A refusal, rate limit or server error says nothing about the file. The top-level /security.txt is for legacy
  // compatibility only; RFC 9116 keeps the file under /.well-known/.
  // https://www.rfc-editor.org/rfc/rfc9116#section-3
  const sectxtAt = START_ORIGIN + "/.well-known/security.txt";
  if ([0, 401, 403, 429].includes(sectxt.status) || sectxt.status >= 500)
    skip(
      "TRUST-02",
      `/.well-known/security.txt answered ${sectxt.status || `nothing (${sectxt.error})`}, so whether the site has one wasn't checked. Open it in a browser to see.`,
    );
  else if (sectxt.status !== 200 || /<html/i.test(sectxt.body || "")) {
    evalRules("TRUST-02");
    const legacy = await get(START_ORIGIN + "/security.txt", { manual: false });
    add(
      "security-txt",
      sectxtAt,
      legacy.status === 200 && /^text\/plain/i.test(legacy.ct) && legacy.body
        ? "only at /security.txt, the legacy place; RFC 9116 asks for /.well-known/security.txt"
        : sectxt.status === 200
          ? "returns an HTML page instead (soft 404)"
          : `status ${sectxt.status}`,
    );
  } else {
    evalRules("TRUST-02");
    // An http:// crawl of a staging copy says nothing about the https:// site.
    const problems = securityTxtProblems(sectxt, {
      local: devServer(START) || (START_ORIGIN.startsWith("http:") && EXPECT_ORIGIN.startsWith("https:")),
    });
    if (problems.length) add("security-txt-invalid", sectxtAt, problems.join("; "));
  }
  if (home && home.headers) {
    const h = home.headers,
      missing = [];
    if (
      !CHECK_LIVE &&
      EXPECT_ORIGIN.startsWith("https") &&
      START_ORIGIN.startsWith("https") &&
      !h.get("strict-transport-security")
    )
      add("no-hsts", home.finalUrl); // one id with or without --check-live (checks/tls.mjs)
    if (!h.get("x-content-type-options")) missing.push("X-Content-Type-Options");
    if (!h.get("referrer-policy")) missing.push("Referrer-Policy");
    // A Report-Only policy monitors without enforcing, so it doesn't count as a CSP.
    // https://www.w3.org/TR/CSP3/#cspro-header
    if (!h.get("content-security-policy"))
      missing.push(
        h.get("content-security-policy-report-only")
          ? "Content-Security-Policy (only a Report-Only policy, which blocks nothing)"
          : "Content-Security-Policy",
      );
    if (!h.get("x-frame-options") && !/frame-ancestors/i.test(h.get("content-security-policy") || ""))
      missing.push("X-Frame-Options or CSP frame-ancestors");
    for (const m of missing) add("sec-headers", home.finalUrl, m);
    if (isLocal(START_ORIGIN))
      notes.push(
        "Security headers were read from a local server; production headers set by a CDN or proxy may differ.",
      );
  }
  // One conditional request, as Google's crawlers revalidate, to the first page that sent a validator. A local build
  // isn't asked: production servers and CDNs often add or strip validators.
  // https://developers.google.com/search/blog/2024/12/crawling-december-caching
  const tagged =
    !devServer(START) &&
    [home, ...pages.values()].find(p => p?.html && (p.headers?.has("etag") || p.headers?.has("last-modified")));
  if (tagged) {
    const etag = tagged.headers.get("etag"),
      since = tagged.headers.get("last-modified"),
      asked = etag ? "If-None-Match" : "If-Modified-Since";
    const r = await get(tagged.finalUrl, {
      text: false,
      headers: { ...(etag ? { "if-none-match": etag } : {}), ...(since ? { "if-modified-since": since } : {}) },
    });
    const now = r.headers?.get("etag");
    if (r.status === 304)
      notes.push(
        `A conditional request for ${quote(tagged.finalUrl)} (${asked}) got 304 Not Modified, so Google's crawlers can check the site's pages without downloading them again.`,
      );
    else if (r.status === 200)
      add(
        "html-no-304",
        tagged.finalUrl,
        etag && now && now !== etag
          ? `the ETag changed between two requests (${etag} → ${now}), so it can never match`
          : `asked with ${asked}: ${etag ?? since}, it sent the whole page again (200) instead of 304 Not Modified`,
      );
  }
  return { mdHome, llmsMarkdown };
}
