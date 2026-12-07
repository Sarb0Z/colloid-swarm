// @ts-check
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { actionLink } from "../skills/seo-supervisor/scripts/crawl/queue.mjs";
import { sameSite } from "../skills/seo-supervisor/scripts/crawl/fetch.mjs";
import { CHECKS, RULES } from "../skills/seo-supervisor/scripts/crawl/catalog.mjs";
import { createFindings } from "../skills/seo-supervisor/scripts/lib/findings.mjs";
import { checkOutbound } from "../skills/seo-supervisor/scripts/checks/outbound.mjs";
import {
  checkSitemapEntries,
  checkSitemapFiles,
  findSitemaps,
} from "../skills/seo-supervisor/scripts/checks/sitemap.mjs";

const ORIGIN = "https://site.example";
const COPY =
  "Our engineers fix leaks, radiators and hot water faults across the city every day of the week, with a clear written estimate before any work starts and a tidy finish afterwards. ".repeat(
    2,
  );
const page = (title, body = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title></head><body><main><h1>${title}</h1><p>${COPY}</p>${body}</main></body></html>`;
const links = (...hrefs) => hrefs.map(h => `<a href="${h.replace(/&/g, "&amp;")}">Read more</a>`).join(" ");
const xml = body => ({ type: "application/xml", body: Buffer.from(`<?xml version="1.0" encoding="UTF-8"?>${body}`) });

/** Pages ({ "/path/": html }) served from a temp folder and crawled as ORIGIN.
 * @param {Record<string, string>} pages
 * @param {{ robots?: string, args?: string[], url?: (origin: string) => string, before?: Function, files?: any }} [o] */
async function crawlSite(pages, { robots = "User-agent: *\nAllow: /\n", args = [], url = u => u, ...serveOpts } = {}) {
  const dir = tmp(),
    out = join(tmp(), "crawl.json");
  for (const [p, html] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), html);
  }
  writeFileSync(join(dir, "robots.txt"), robots);
  const site = await serve(dir, serveOpts);
  try {
    await node([
      join(SCRIPTS, "seo-crawl.mjs"),
      "--url",
      url(site.url),
      "--site-origin",
      ORIGIN,
      "--out",
      out,
      ...args,
    ]);
  } finally {
    await site.close();
  }
  return JSON.parse(readFileSync(out, "utf8"));
}
const pathOf = u => {
  const x = new URL(u, "http://x");
  return x.pathname + x.search;
};

test("links that act rather than show a page are recognised by path or query", () => {
  for (const u of [
    "/logout",
    "/account/log-out/",
    "/auth/signout",
    "/user/sign_out.php",
    "/logoff.aspx",
    "/cart/delete/12",
    "/wishlist/remove/",
    "/add-to-cart/",
    "/shop/?add-to-cart=99",
    "/cart/add?id=123",
    "/cart/?remove_item=abc&_wpnonce=f00",
    "/wp-login.php?action=logout",
    "/page?do=delete",
    "/verify?token=abc123",
    "/reset?reset_token=abc",
    "/?logout=1",
  ])
    assert.ok(actionLink(`https://site.example${u}`), u);
  for (const u of [
    "/",
    "/blog/how-to-remove-stains/",
    "/blog/sign-out-of-every-device/",
    "/deleted-scenes/",
    "/cart/",
    "/tokens/",
    "/products/?sort=price",
    "/search?q=logout",
  ])
    assert.ok(!actionLink(`https://site.example${u}`), u);
});

test("the crawl never asks for a log-out, delete, add-to-cart or token link, and says what it left out", async () => {
  const asked = [];
  let loggedIn = true;
  const r = await crawlSite(
    {
      "/": page(
        "Boiler repairs in Leeds",
        links("/about/", "/account/logout/", "/basket/remove/", "/shop/?add-to-cart=7", "/confirm/?token=abc123"),
      ),
      "/about/": page("About our Leeds heating engineers"),
      "/account/logout/": page("Signed out"),
      "/basket/remove/": page("Removed"),
      "/shop/": page("Shop"),
      "/confirm/": page("Confirmed"),
    },
    {
      args: ["--include-query"],
      robots: `User-agent: *\nAllow: /\nSitemap: ${ORIGIN}/sitemap.xml\n`,
      files: {
        "/sitemap.xml": xml(
          `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>${ORIGIN}/</loc></url><url><loc>${ORIGIN}/account/logout/</loc></url></urlset>`,
        ),
      },
      before: req => {
        asked.push(req.url);
        if (/logout/.test(req.url)) loggedIn = false;
        return false;
      },
    },
  );
  assert.ok(loggedIn, `a log-out link was asked for: ${asked.join(", ")}`);
  assert.deepEqual(
    asked.filter(u => /logout|remove|add-to-cart|token/.test(u)),
    [],
  );
  assert.ok(r.pages.some(p => pathOf(p.url) === "/about/"));
  assert.ok(!r.findings.some(f => f.check === "broken-internal-link"));
  const note = r.notes.find(n => /look like actions/.test(n)) ?? assert.fail(r.notes.join("\n"));
  assert.match(note, /^4 link\(s\)/);
  assert.match(note, /account\/logout/);
});

test("a 429, or a 503 with Retry-After, the crawl still gets after its pause is a note, not a broken page", async () => {
  const urls = join(tmp(), "old.txt");
  writeFileSync(urls, "/old-page/\n");
  const r = await crawlSite(
    { "/": page("Boiler repairs in Leeds", links("/a/", "/b/", "/c/")) },
    {
      args: ["--urls", urls],
      robots: `User-agent: *\nAllow: /\nSitemap: ${ORIGIN}/sitemap.xml\n`,
      files: {
        "/sitemap.xml": xml(
          `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${["/", "/a/", "/b/", "/c/"].map(p => `<url><loc>${ORIGIN}${p}</loc></url>`).join("")}</urlset>`,
        ),
      },
      before: (req, res) => {
        const p = pathOf(req.url);
        if (p === "/a/" || p.startsWith("/old-page")) return !!res.writeHead(429, { "Retry-After": "1" }).end();
        if (p === "/b/") return !!res.writeHead(503, { "Retry-After": "120" }).end();
        if (p === "/c/") return !!res.writeHead(503).end();
        return false;
      },
    },
  );
  const found = check => r.findings.find(f => f.check === check)?.evidence || [];
  assert.deepEqual(
    found("server-error").map(e => pathOf(e.url)),
    ["/c/"],
  );
  assert.deepEqual(
    found("sitemap-bad-status").map(e => pathOf(e.url)),
    ["/c/"],
  );
  assert.deepEqual(found("broken-internal-link"), [], "a 503 page is server-error on itself, not a broken link too");
  assert.deepEqual(found("redirect-broken"), [], "the old URL was rate-limited, not broken");
  const note = r.notes.find(n => /still answered 429/.test(n)) ?? assert.fail(r.notes.join("\n"));
  assert.match(note, /^4 address\(es\)/, "the two pages and both forms of the old URL");
  assert.match(note, /weren't checked/);
  assert.doesNotMatch(r.notes.find(n => /slowed down/.test(n)) || "", /reported as a server error/);
  assert.deepEqual(
    r.errors
      .filter(e => !/old-page/.test(e.url))
      .map(e => [pathOf(e.url), e.status, !!e.busy])
      .sort(),
    [
      ["/a/", 429, true],
      ["/b/", 503, true],
      ["/c/", 503, false],
    ],
  );
  const { gscFindings } = await import("../skills/seo-supervisor/scripts/gsc-import.mjs");
  const traffic = Object.fromEntries(
    ["/a/", "/b/", "/c/"].map(p => [p, { clicks: 5, impressions: 100, ctr: 0.05, position: 3 }]),
  );
  assert.deepEqual(
    gscFindings(traffic, {}, {}, r, [])
      .find(f => f.check === "search-page-dead")
      ?.evidence.map(e => pathOf(e.url)),
    ["/c/"],
    "a page the crawl was rate-limited on isn't dead in search either",
  );
});

test("a crawl stopped at --max judges no page an orphan, since the pages past the limit may link to it", async () => {
  // /hub/, past the limit, is the only page linking to /leaf/.
  const pages = {
    "/": page("Boiler repairs in Leeds"),
    "/leaf/": page("Radiator bleeding in Leeds"),
    "/list/": page("All our services", links("/hub/")),
    "/hub/": page("Heating services", links("/leaf/")),
  };
  const opts = {
    robots: `User-agent: *\nAllow: /\nSitemap: ${ORIGIN}/sitemap.xml\n`,
    files: {
      "/sitemap.xml": xml(
        `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${["/", "/leaf/", "/list/"].map(p => `<url><loc>${ORIGIN}${p}</loc></url>`).join("")}</urlset>`,
      ),
    },
  };
  const whole = await crawlSite(pages, opts),
    capped = await crawlSite(pages, { ...opts, args: ["--max", "3"] });
  const orphans = r => (r.findings.find(f => f.check === "orphan")?.evidence || []).map(e => pathOf(e.url));
  assert.deepEqual(orphans(whole), ["/list/"]);
  assert.ok(capped.stats.capped);
  assert.deepEqual(
    capped.findings.filter(f => f.rule === "LINK-02"),
    [],
  );
  assert.ok(!capped.passed.some(p => p.rule === "LINK-02"));
  assert.match(capped.notChecked.find(n => n.rule === "LINK-02")?.reason || "", /--max/);
});

test("a start URL that redirects to the same site on another host is crawled from where it lands, with a note", async () => {
  let other = 0;
  const r = await crawlSite(
    {
      "/": page("Boiler repairs in Leeds", links("/about/")),
      "/about/": page("About our Leeds heating engineers", links("/")),
    },
    {
      // localhost stands in for the bare domain, 127.0.0.1 for www: the test can't resolve real names.
      url: u => u.replace("127.0.0.1", "localhost"),
      before: (req, res) => {
        if (!/^localhost:/.test(req.headers.host || "")) return false;
        other++;
        return !!res.writeHead(301, { Location: `http://127.0.0.1:${req.headers.host.split(":")[1]}${req.url}` }).end();
      },
    },
  );
  assert.deepEqual(r.pages.map(p => pathOf(p.url)).sort(), ["/", "/about/"]);
  assert.equal(new URL(r.startUrl).hostname, "127.0.0.1");
  assert.equal(other, 1, "only the start URL was asked on the host it redirects from");
  assert.match(
    r.notes.find(n => /redirects to/.test(n) && /the crawl started at/.test(n)) ?? assert.fail(r.notes.join("\n")),
    /localhost/,
  );
});

test("the same site is www added or dropped, http upgraded to https, or another address on this computer", () => {
  const same = (a, b) => sameSite(new URL(a), new URL(b));
  assert.ok(same("https://example.com/", "https://www.example.com/"));
  assert.ok(same("https://www.example.com/", "https://example.com/en/"));
  assert.ok(same("http://example.com/", "https://www.example.com/"));
  assert.ok(same("http://localhost:3000/", "http://127.0.0.1:3000/"));
  assert.ok(!same("https://example.com/", "http://example.com/"), "never down to http");
  assert.ok(!same("https://example.com/", "https://example.org/"));
  assert.ok(!same("https://example.com/", "https://shop.example.com/"));
});

test("the site's own links the crawl doesn't open (files, ?query pages, pages past --max) are asked for their status", async () => {
  const headerFile = join(tmp(), "headers.txt");
  writeFileSync(headerFile, "Cookie: session=s3cret-session-id\nX-Staging: let-me-in-please\n");
  const asked = [];
  const pdf = { type: "application/pdf", body: Buffer.from("%PDF-1.4 a small file") };
  const r = await crawlSite(
    {
      "/": page(
        "Boiler repairs in Leeds",
        links(
          "/a/",
          "/b/",
          "/guide.pdf",
          "/brochure.pdf",
          "/search?q=boilers",
          "/products/?sort=price",
          "/no-head.pdf",
          "/head-wrong.pdf",
          "/old-file.pdf",
          "/busy.pdf",
          "/members.pdf",
          "/cdn-cgi/l/email-protection",
        ),
      ),
      "/a/": page("Boiler servicing in Leeds"),
      "/products/": page("Our boilers"),
    },
    {
      args: ["--max", "2", "--header-file", headerFile],
      files: { "/brochure.pdf": pdf, "/no-head.pdf": pdf, "/head-wrong.pdf": pdf },
      before: (req, res) => {
        const p = pathOf(req.url);
        if (/\.pdf|\?|^\/b\/$|cdn-cgi/.test(p))
          asked.push(`${req.method} ${p} ${req.headers.cookie ? "cookie" : ""}`.trim());
        if (p === "/no-head.pdf" && req.method === "HEAD") return !!res.writeHead(405).end();
        if (p === "/head-wrong.pdf" && req.method === "HEAD") return !!res.writeHead(404).end();
        if (p === "/search?q=boilers") return !!res.writeHead(500).end();
        if (p === "/old-file.pdf") return !!res.writeHead(301, { Location: "/files/new.pdf" }).end();
        if (p === "/busy.pdf") return !!res.writeHead(429, { "Retry-After": "1" }).end();
        if (p === "/members.pdf" && !req.headers.cookie) return !!res.writeHead(403).end();
        return false;
      },
    },
  );
  const origin = new URL(r.startUrl).origin;
  assert.deepEqual(
    (r.findings.find(f => f.check === "broken-internal-link")?.evidence || []).map(e => e.detail).sort(),
    [
      `links to ${origin}/b/: status 404`,
      `links to ${origin}/guide.pdf: status 404`,
      `links to ${origin}/old-file.pdf: status 404`,
      `links to ${origin}/search?q=boilers: status 500`,
    ],
  );
  assert.ok(!asked.some(a => /cdn-cgi/.test(a)), asked.join("\n"));
  assert.ok(!asked.some(a => / cookie$/.test(a)), `no cookie goes with a status check:\n${asked.join("\n")}`);
  assert.equal(
    asked.find(a => a.includes("/brochure.pdf")),
    "HEAD /brochure.pdf",
    "a file that answers HEAD isn't downloaded",
  );
  assert.ok(
    asked.includes("GET /no-head.pdf") && asked.includes("GET /head-wrong.pdf"),
    "a failed HEAD is asked again",
  );
  const note = r.notes.find(n => /for their status only/.test(n)) ?? assert.fail(r.notes.join("\n"));
  assert.match(note, /^Asked 10 /);
  assert.match(r.notes.find(n => /login/.test(n) && /members\.pdf/.test(n)) ?? "", /weren't checked/);
  assert.match(r.notes.find(n => /still answered 429/.test(n)) ?? "", /busy\.pdf/);
});

test("an HTML page that answers 200 with nothing in it is a soft 404", async () => {
  const r = await crawlSite({
    "/": page("Boiler repairs in Leeds", links("/empty/", "/blank/", "/about/")),
    "/empty/": "",
    "/blank/": " \n\t\n",
    "/about/": page("About our Leeds heating engineers"),
  });
  const f = r.findings.find(x => x.check === "empty-page") ?? assert.fail(r.findings.map(x => x.check).join(", "));
  assert.deepEqual(f.evidence.map(e => pathOf(e.url)).sort(), ["/blank/", "/empty/"]);
  assert.deepEqual([f.rule, f.severity], ["CRAWL-05", "high"]);
  assert.ok(!r.pages.some(p => pathOf(p.url) === "/blank/"), "a body of only spaces isn't read as a page");
});

// The sitemap reading and checks as the crawler runs them. files: URL -> body, or a status number.
async function sitemapRun(files, urls = [ORIGIN + "/sitemap.xml"]) {
  const store = createFindings(CHECKS, s => s, RULES),
    notes = [],
    queue = [];
  store.evalRules("MAP-01"); // as checks/robots.mjs does when robots.txt answers
  const fetchSitemap = async u =>
    typeof files[u] === "string" ? { status: 200, body: files[u] } : { status: files[u] ?? 404 };
  const sm = await findSitemaps(urls, true, { startOrigin: ORIGIN, notes, fetchSitemap, toCrawl: u => u });
  checkSitemapFiles(sm, urls, store);
  checkSitemapEntries(sm, urls[0], {
    ...store,
    notes,
    expectOrigin: ORIGIN,
    startOrigin: ORIGIN,
    toCrawl: u => u,
    inSection: () => true,
    crawler: { seen: new Set(), queue },
  });
  return { ...store, sm, queue };
}

test("a sitemap whose root has a namespace prefix (<ns0:urlset>) is read like any other", async () => {
  const NS = 'xmlns:ns0="http://www.sitemaps.org/schemas/sitemap/0.9"';
  const r = await sitemapRun({
    [ORIGIN + "/sitemap.xml"]:
      `<?xml version="1.0"?><ns0:sitemapindex ${NS}><ns0:sitemap><ns0:loc>${ORIGIN}/pages.xml</ns0:loc></ns0:sitemap></ns0:sitemapindex>`,
    [ORIGIN + "/pages.xml"]:
      `<?xml version="1.0"?><ns0:urlset ${NS}><ns0:url><ns0:loc>${ORIGIN}/a/</ns0:loc><ns0:lastmod>2026-11-01</ns0:lastmod></ns0:url><ns0:url><ns0:loc>${ORIGIN}/b/</ns0:loc></ns0:url></ns0:urlset>`,
  });
  assert.deepEqual(
    r.sm.entries.map(e => [e.loc, e.lastmod]),
    [
      [ORIGIN + "/a/", "2026-11-01"],
      [ORIGIN + "/b/", null],
    ],
  );
  assert.deepEqual([...r.findings.keys()], []);
  assert.deepEqual(r.queue, [ORIGIN + "/a/", ORIGIN + "/b/"]);
});

test("sitemap-lastmod-same leaves out news entries and dates that give no day", async () => {
  const urls = (n, lastmod, news = "") =>
    Array.from(
      { length: n },
      (_, i) => `<url><loc>${ORIGIN}/p${i}/</loc><lastmod>${lastmod}</lastmod>${news}</url>`,
    ).join("");
  const set = body =>
    `<?xml version="1.0"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:news="http://www.google.com/schemas/sitemap-news/0.9">${body}</urlset>`;
  const news =
    "<news:news><news:publication><news:name>The Leeds Post</news:name><news:language>en</news:language></news:publication><news:publication_date>2026-11-25</news:publication_date><news:title>A story</news:title></news:news>";
  const same = async body =>
    (await sitemapRun({ [ORIGIN + "/sitemap.xml"]: set(body) })).findings.get("sitemap-lastmod-same");
  assert.ok(await same(urls(10, "2026-11-25")), "one build date on every page still counts");
  assert.equal(await same(urls(10, "2026-11-25", news)), undefined, "a day's news shares its date");
  assert.equal(await same(urls(10, "2026")), undefined, "a year isn't a day");
  assert.equal(await same(urls(10, "2026-11")), undefined, "nor is a month");
});

test("a sitemap that answers 403 wasn't checked; one that answers 404 is missing", async () => {
  const refused = await sitemapRun({ [ORIGIN + "/sitemap.xml"]: 403 });
  assert.ok(!refused.findings.has("sitemap-missing"));
  assert.ok(!refused.evaluated.has("MAP-01"));
  assert.match(
    refused.notChecked.find(n => n.rule === "MAP-01")?.reason || "",
    /answered 403[^]*\/sitemap\.xml|\/sitemap\.xml[^]*403/,
  );
  const missing = await sitemapRun({});
  assert.ok(missing.findings.has("sitemap-missing"));
  assert.deepEqual(missing.notChecked, []);
});

test("a link to another site whose host name doesn't exist is broken, unless no host resolved at all", async () => {
  const other = await serve(tmp(), { before: (req, res) => !!res.writeHead(200).end() });
  const nxdomain = (name, opts, cb) =>
    cb(Object.assign(new Error(`getaddrinfo ENOTFOUND ${name}`), { code: "ENOTFOUND" }));
  try {
    const o = { allow: async () => true, dns: nxdomain };
    const r = await checkOutbound([`${other.url}/fine`, "https://closed-shop.example/offer"], o);
    assert.deepEqual(r.broken, [
      { url: "https://closed-shop.example/offer", status: null, reason: "its host name has no DNS record" },
    ]);
    assert.deepEqual(r.unreachable, []);
    const offline = await checkOutbound(["https://closed-shop.example/offer", "https://elsewhere.example/"], o);
    assert.deepEqual(offline.broken, [], "every lookup failing is this computer's network, not dead links");
    assert.equal(offline.unreachable.length, 2);
  } finally {
    await other.close();
  }
});
