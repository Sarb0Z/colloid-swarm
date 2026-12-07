import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";

const O = "https://site.example";
const COPY =
  "Our engineers fix leaks, radiators and hot water faults across the city every day of the week, with a clear written estimate before any work starts. ".repeat(
    2,
  );
const page = (title, body = "", head = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>${title}</title>${head}</head><body><main><h1>${title}</h1><p>${COPY}</p>${body}</main></body></html>`;
const links = (...paths) => paths.map(p => `<a href="${p}">${p}</a>`).join(" ");
const urlset = (...paths) => ({
  type: "application/xml",
  body: Buffer.from(
    `<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${paths.map(p => `<url><loc>${O}${p}</loc></url>`).join("")}</urlset>`,
  ),
});

// Pages ({ "/path/": html }) served from a temp folder and crawled as O.
async function crawlSite(pages, { robots = "User-agent: *\nAllow: /\n", args = [], env, ...serveOpts } = {}) {
  const dir = tmp(),
    out = join(tmp(), "crawl.json");
  for (const [p, html] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), html);
  }
  if (robots != null) writeFileSync(join(dir, "robots.txt"), robots);
  const site = await serve(dir, serveOpts);
  try {
    await node(
      [join(SCRIPTS, "seo-crawl.mjs"), "--url", site.url, "--site-origin", O, "--out", out, ...args],
      env ? { env: { ...process.env, ...env } } : {},
    );
  } finally {
    await site.close();
  }
  return JSON.parse(readFileSync(out, "utf8"));
}
const findingOf = (r, check) => r.findings.find(f => f.check === check);
const pathsOf = (r, check) => (findingOf(r, check)?.evidence || []).map(e => new URL(e.url).pathname).sort();

test("pages robots.txt blocks for Googlebot are judged as blocked, not as content", async () => {
  const pages = {
    "/": page("Boiler repairs in Leeds", links("/cart/", "/account/", "/app/", "/hidden/")),
    "/cart/": page("Your basket"),
    "/account/": page("Your basket"),
    // Drawn by JavaScript, but Google never fetches it.
    "/app/": `<!doctype html><html><head><title>App</title></head><body><div id="root"></div><script src="/app.js"></script></body></html>`,
    "/hidden/": page("Hidden", "", '<meta name="robots" content="noindex">'),
  };
  const robots = "User-agent: *\nDisallow: /cart/\nDisallow: /account/\nDisallow: /app/\nDisallow: /hidden/\n";
  const r = await crawlSite(pages, { robots, files: { "/sitemap.xml": urlset("/", "/cart/") } });
  for (const check of ["title-dup", "thin-page", "desc-missing", "canonical-missing", "client-rendered", "h1-missing"])
    assert.deepEqual(
      pathsOf(r, check).filter(p => p !== "/"),
      [],
      check,
    );
  assert.deepEqual(pathsOf(r, "desc-missing"), ["/"], "the pages Google can crawl are still checked");
  assert.deepEqual(pathsOf(r, "noindex-blocked"), ["/hidden/"]);
  assert.deepEqual(pathsOf(r, "sitemap-url-disallowed"), ["/cart/"]);
  const note = r.notes.find(n => /robots\.txt blocks for Googlebot/.test(n)) || "";
  assert.match(note, /^4 crawled page/);
  assert.match(note, /The site links to 3 of them that have no noindex, e\.g\. \S+\/(cart|account|app)\//);
  // A staging copy that blocks everything is still checked page by page.
  const staging = await crawlSite(pages, { robots: "User-agent: *\nDisallow: /\n" });
  assert.ok(findingOf(staging, "robots-blocks-all"));
  assert.deepEqual(pathsOf(staging, "title-dup"), ["/account/", "/cart/"]);
});

test("pages Search Console shows that robots.txt blocks for Googlebot are search-page-blocked", async () => {
  const { gscFindings } = await import("../skills/seo-supervisor/scripts/gsc-import.mjs");
  const L = "http://localhost:3000",
    T = (clicks, impressions) => ({ clicks, impressions, ctr: 0, position: 5 });
  const traffic = {
    "/live/": T(90, 900),
    "/cart/": T(3, 65),
    "/account/": T(8, 30),
    "/shoes?sort=price": T(0, 40),
    "/quiet/": T(0, 0),
  };
  const urls = Object.fromEntries(Object.keys(traffic).map(p => [p, "https://example.com" + p]));
  const crawlOf = robots => ({
    stats: { capped: false },
    options: { includeQuery: false },
    pages: [L + "/live/", L + "/cart/"].map(url => ({ url, status: 200 })),
    robotsTxt: { status: 200, text: robots },
  });
  const of = robots => Object.fromEntries(gscFindings(traffic, {}, urls, crawlOf(robots), []).map(f => [f.check, f]));
  // Googlebot has its own group, so the `*` group's Disallow: / isn't Google's.
  const f = of(
    "User-agent: *\nDisallow: /\n\nUser-agent: Googlebot\nDisallow: /cart/\nDisallow: /account/\nDisallow: /*?sort=\nDisallow: /quiet/\n",
  );
  assert.deepEqual(
    f["search-page-blocked"].evidence.map(e => [new URL(e.url).pathname + new URL(e.url).search, e.detail]),
    [
      ["/account/", "8 clicks and 30 impressions in Search Console"],
      ["/cart/", "3 clicks and 65 impressions in Search Console"],
      ["/shoes?sort=price", "0 clicks and 40 impressions in Search Console"],
    ],
  );
  assert.deepEqual(
    [f["search-page-blocked"].rule, f["search-page-blocked"].severity, f["search-page-blocked"].category],
    ["CRAWL-01", "high", "Crawling & indexing"],
  );
  assert.ok(!f["search-page-unreached"], "a blocked page the crawl never met is blocked, not unreached");
  assert.ok(
    !of("User-agent: Googlebot\nDisallow: /\n")["search-page-blocked"],
    "a site blocked whole is robots-blocks-all's",
  );
  assert.ok(!of(null)["search-page-blocked"]);
});

test("robots-blocks-assets tests the files pages load: CSS and JS for Googlebot, images for Googlebot-Image", async () => {
  const pages = {
    "/": page(
      "Boiler repairs in Leeds",
      '<img src="/uploads/a.png" alt="A"> <img src="/media/b.png" alt="B">' + links("/cart/"),
      '<link rel="stylesheet" href="/static/site.css"><script src="/_next/static/app.js" defer></script>',
    ),
    // Blocked, so what it loads doesn't count.
    "/cart/": page("Your basket", "", '<link rel="stylesheet" href="/static/cart.css">'),
  };
  // Googlebot has its own group, so the `*` rules aren't its; Googlebot-Image has none, so they're its.
  const r = await crawlSite(pages, {
    robots:
      "User-agent: *\nDisallow: /uploads/\nDisallow: /_next/\nDisallow: /assets/\n\nUser-agent: Googlebot\nDisallow: /static/\nDisallow: /media/\nDisallow: /cart/\n",
  });
  const f = findingOf(r, "robots-blocks-assets");
  assert.deepEqual(
    f.evidence.map(e => [new URL(e.url).pathname, e.detail.replace(/https?:\/\/[^/]+/, "")]),
    [
      ["/", "stylesheet /static/site.css"],
      ["/", "image /uploads/a.png, by User-agent: *, which Googlebot-Image follows when it has no group of its own"],
    ],
  );
  assert.deepEqual([f.rule, f.severity], ["MAP-05", "medium"]);
  // Googlebot-Image's own group keeps images out of Google Images on purpose.
  const own = await crawlSite(pages, {
    robots: "User-agent: Googlebot-Image\nDisallow: /uploads/\n\nUser-agent: *\nAllow: /\n",
  });
  assert.ok(!findingOf(own, "robots-blocks-assets"));
});

test("files on the site's other hosts are judged by those hosts' robots.txt, read only with --outside", async () => {
  const text = s => ({ type: "text/plain", body: Buffer.from(s) });
  // The same host on another port stands in for a CDN; localhost is another site's host.
  const cdn = await serve(tmp(), {
    files: { "/robots.txt": text("User-agent: *\nDisallow: /\n\nUser-agent: Googlebot\nDisallow: /css/\n") },
  });
  const other = cdn.url.replace("127.0.0.1", "localhost");
  try {
    const pages = {
      "/": page(
        "Boiler repairs in Leeds",
        `<img src="${cdn.url}/img/a.png" alt="A">`,
        `<link rel="stylesheet" href="${cdn.url}/css/site.css"><script src="${cdn.url}/js/app.js" defer></script><script src="${other}/css/widget.js" defer></script>`,
      ),
    };
    const off = await crawlSite(pages);
    assert.ok(!findingOf(off, "robots-blocks-assets"), "the site's own robots.txt doesn't cover another host");
    assert.match(
      off.notChecked.find(n => /other hosts/.test(n.area))?.reason || "",
      new RegExp(`1 other host.*${cdn.url}.*--outside`),
    );
    const on = await crawlSite(pages, {
      args: ["--outside", "--psi-endpoint", "http://127.0.0.1:9/runPagespeed"],
      env: { CHROME_PATH: process.execPath },
    });
    assert.deepEqual(
      findingOf(on, "robots-blocks-assets")?.evidence.map(e => e.detail),
      [
        `stylesheet ${cdn.url}/css/site.css (${cdn.url}/robots.txt)`,
        `image ${cdn.url}/img/a.png (${cdn.url}/robots.txt), by User-agent: *, which Googlebot-Image follows when it has no group of its own`,
      ],
    );
    assert.ok(!on.notChecked.some(n => /other hosts/.test(n.area)));
  } finally {
    await cdn.close();
  }
});

test("an hreflang link to a page robots.txt blocks for Googlebot is the low hreflang-target-blocked", async () => {
  const { checkHreflang, CHECKS } = await import("../skills/seo-supervisor/scripts/checks/hreflang.mjs");
  const L = "http://127.0.0.1:4000",
    versions = [
      { lang: "en", href: "https://example.com/en/" },
      { lang: "de", href: "https://example.com/de/" },
      { lang: "x-default", href: "https://example.com/en/" },
    ];
  const found = [];
  checkHreflang(
    ["/en/", "/de/"].map(p => ({ finalUrl: L + p, status: 200, noindex: false, canonicals: [], hreflang: versions })),
    {
      add: (key, url, detail) => found.push([key, new URL(url).pathname, detail]),
      canonicalFor: () => null,
      statusOf: () => 200,
      origin: "https://example.com",
      blocked: u => new URL(u).pathname.startsWith("/de/"),
    },
  );
  assert.deepEqual(found, [["hreflang-target-blocked", "/en/", "de → https://example.com/de/"]]);
  assert.deepEqual(CHECKS["hreflang-target-blocked"].slice(0, 2), ["META-08", "low"]);
  assert.match(CHECKS["hreflang-target-blocked"][3], /inferred/);
  // In a crawl, the blocked version's own hreflang isn't judged: Google never reads it.
  const head = versions
    .map(v => `<link rel="alternate" hreflang="${v.lang}" href="${v.href.replace("https://example.com", O)}">`)
    .join("");
  const r = await crawlSite(
    {
      "/": page("Boiler repairs", links("/en/", "/de/")),
      "/en/": page("Boilers", "", head),
      "/de/": page("Kessel", "", head),
    },
    { robots: "User-agent: *\nDisallow: /de/\n" },
  );
  assert.deepEqual(pathsOf(r, "hreflang-target-blocked"), ["/en/"]);
  assert.ok(!findingOf(r, "hreflang-no-return"));
});

test("Bingbot follows its own group, else User-agent: *, and robots-blocks-bing says when that keeps Bing out", async () => {
  const { checkRobots } = await import("../skills/seo-supervisor/scripts/checks/robots.mjs");
  const { CHECKS } = await import("../skills/seo-supervisor/scripts/crawl/catalog.mjs");
  const found = txt => {
    const out = [];
    checkRobots(
      { status: 200, body: txt, chain: [] },
      { add: (k, u, d) => out.push([k, d]), evalRules: () => {}, startOrigin: O },
    );
    return out.filter(([k]) => /^robots-blocks/.test(k));
  };
  assert.deepEqual(found("User-agent: *\nDisallow: /\n\nUser-agent: Googlebot\nAllow: /\n"), [
    [
      "robots-blocks-bing",
      "User-agent: *, which Bingbot follows as it has no group of its own, is not allowed to crawl /",
    ],
  ]);
  assert.deepEqual(found("User-agent: *\nAllow: /\n\nUser-agent: bingbot\nDisallow: /\n"), [
    ["robots-blocks-bing", "Bingbot's own group (User-agent: Bingbot) is not allowed to crawl /"],
  ]);
  // Bingbot's own group lets it in; a site Google can't crawl either is robots-blocks-all's alone.
  assert.deepEqual(
    found("User-agent: *\nDisallow: /\n\nUser-agent: Bingbot\nAllow: /\n").map(([k]) => k),
    ["robots-blocks-all"],
  );
  assert.deepEqual(
    found("User-agent: *\nDisallow: /\n").map(([k]) => k),
    ["robots-blocks-all"],
  );
  assert.deepEqual(CHECKS["robots-blocks-bing"].slice(0, 2), ["CRAWL-01", "high"]);
});

test("a Bing-only noindex is bing-noindex, and noindex-blocked checks Bingbot's group too", async () => {
  const meta = (name, content = "noindex") => `<meta name="${name}" content="${content}">`;
  const r = await crawlSite(
    {
      "/": page("Boiler repairs in Leeds", links("/a/", "/b/", "/c/", "/d/", "/e/")),
      "/a/": page("Boiler servicing", "", meta("bingbot")),
      "/b/": page("Radiator repairs"),
      "/c/": page("Gas safety checks", "", meta("robots")),
      "/d/": page("Hot water repairs", "", meta("googlebot")),
      "/e/": page("Boiler installs", "", meta("bingbot", "nosnippet")),
    },
    {
      // Bingbot has its own group, so the `*` rule for /d/ is Googlebot's alone.
      robots: "User-agent: *\nDisallow: /d/\n\nUser-agent: Bingbot\nDisallow: /a/\nDisallow: /c/\n",
      headers: { "/b/": { "X-Robots-Tag": "bingbot: noindex" } },
    },
  );
  assert.deepEqual(pathsOf(r, "bing-noindex"), ["/a/", "/b/"]);
  assert.deepEqual([findingOf(r, "bing-noindex").rule, findingOf(r, "bing-noindex").severity], ["CRAWL-02", "medium"]);
  assert.deepEqual(
    findingOf(r, "noindex-blocked")
      .evidence.map(e => [new URL(e.url).pathname, e.detail])
      .sort(),
    [
      ["/a/", "blocked for Bingbot"],
      ["/c/", "blocked for Bingbot"],
      ["/d/", "blocked for Googlebot"],
    ],
  );
});

test("Crawl-delay in the group Bingbot obeys caps its URLs a day; medium once the site has more", async () => {
  const { bingDelay, parseRobots } = await import("../skills/seo-supervisor/scripts/checks/robots.mjs");
  const { CHECKS } = await import("../skills/seo-supervisor/scripts/crawl/catalog.mjs");
  const run = (txt, urls) => {
    const found = [],
      notes = [];
    bingDelay(parseRobots(txt), { add: (k, u, d) => found.push([k, d]), notes, startOrigin: O, urls });
    return { found, notes };
  };
  assert.deepEqual(run("User-agent: Bingbot\nCrawl-delay: 10\nDisallow: /cart/\n", 12000), {
    found: [
      [
        "bing-crawl-delay",
        "Crawl-delay: 10 in Bingbot's own group (User-agent: Bingbot): at most 8,640 URLs a day, and the crawl knew of 12,000",
      ],
    ],
    notes: [],
  });
  const small = run("User-agent: *\nCrawl-delay: 30\nDisallow: /cart/\n", 500);
  assert.deepEqual(small.found, []);
  assert.match(small.notes[0] || "", /Crawl-delay: 30 .*User-agent: \*.* 2,880 URLs a day.*Crawl Control/);
  // Bing ignores the `*` group's Crawl-delay once Bingbot has a group of its own.
  assert.deepEqual(
    run("User-agent: *\nCrawl-delay: 10\nDisallow: /tmp/\n\nUser-agent: bingbot\nDisallow: /x/\n", 99999),
    { found: [], notes: [] },
  );
  assert.deepEqual(CHECKS["bing-crawl-delay"].slice(0, 2), ["CRAWL-12", "medium"]);
});

test("robots.txt paths and URLs are compared percent-encoded, so Disallow: /über/ covers /%C3%BCber/", async () => {
  const { allowedBy, groupOf, parseRobots } = await import("../skills/seo-supervisor/scripts/lib/robots.mjs");
  const g = groupOf(
    parseRobots("User-agent: *\nDisallow: /über/\nDisallow: /caf%c3%a9/\nDisallow: /%62az/\nAllow: /über/frei/\n")
      .google,
    "googlebot",
  );
  for (const [path, allowed] of [
    ["/%C3%BCber/a", false],
    ["/über/a", false],
    ["/caf%C3%A9/", false],
    ["/café/", false],
    // %62 is "b", an unreserved character, so it's compared decoded (RFC 9309, figure 4).
    ["/baz/", false],
    ["/uber/", true],
    ["/%C3%BCber/frei/x", true],
  ])
    assert.equal(allowedBy(g, path), allowed, path);
});

test("a Content-Signals: line is told the field is Content-Signal, singular", async () => {
  const { robotsLint } = await import("../skills/seo-supervisor/scripts/checks/robots.mjs");
  assert.deepEqual(robotsLint("User-agent: *\nContent-Signals: search=yes, ai-train=no\nAllow: /\n"), [
    [
      "robots-line-ignored",
      'line 2: "Content-Signals: search=yes, ai-train=no" is spelt Content-Signals, but the field is Content-Signal, singular, so crawlers skip it',
    ],
  ]);
});

test("a path both disallowed and allowed in one group is flagged: Google applies the Allow", async () => {
  const { robotsLint } = await import("../skills/seo-supervisor/scripts/checks/robots.mjs");
  const hits = robotsLint(
    "User-agent: *\nDisallow: /cart/\nAllow: /cart/\n\nUser-agent: Googlebot\nDisallow: /cart/\n\nUser-agent: Bingbot\nAllow: /cart/\n",
  ).filter(([id]) => id === "robots-allow-disallow");
  assert.deepEqual(hits, [
    [
      "robots-allow-disallow",
      'line 2: "Disallow: /cart/" and line 3: "Allow: /cart/" in one group: Google uses the least restrictive rule, so /cart/ stays crawlable',
    ],
  ]);
});

test("an AI search crawler kept out of a section Googlebot can crawl is a needs-decision, listing the pages", async () => {
  const r = await crawlSite(
    {
      "/": page("Boiler repairs in Leeds", '<a href="/blog/a/">Guide</a> <a href="/shop/">Shop</a>'),
      "/blog/a/": page("How to bleed a radiator"),
      "/shop/": page("Boiler parts"),
    },
    { robots: "User-agent: *\nAllow: /\n\nUser-agent: OAI-SearchBot\nDisallow: /blog/\n" },
  );
  const f = findingOf(r, "ai-search-path-blocked");
  assert.ok(f, JSON.stringify(r.findings.map(x => x.check)));
  assert.equal(f.severity, "needs-decision");
  assert.deepEqual(
    f.evidence.map(e => e.detail),
    ["OAI-SearchBot can't crawl 1 indexable page that Googlebot can, e.g. /blog/a/"],
  );
});

test("robots.txt with old Mac line endings (a bare CR) is read line by line, as RFC 9309 says", async () => {
  const {
    parseRobots: parse,
    groupOf: group,
    allowedBy: allowed,
  } = await import("../skills/seo-supervisor/scripts/lib/robots.mjs");
  const g = group(parse("User-agent: *\rDisallow: /private/\r"), "googlebot");
  assert.equal(allowed(g, "/private/x"), false);
  assert.equal(allowed(g, "/public/"), true);
});
