import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { pageOf } from "../skills/seo-supervisor/scripts/crawl/fetch.mjs";

const ORIGIN = "https://site.example";
const COPY =
  "Our engineers fix leaks, radiators and hot water faults across the city every day of the week, with a clear written estimate before any work starts and a tidy finish afterwards. ".repeat(
    2,
  );
const canonical = path => `<link rel="canonical" href="${ORIGIN}${path}">`;
const page = (title, { head = "", body = "" } = {}) =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title>${head}</head><body><main><h1>${title}</h1><p>${COPY}</p>${body}</main></body></html>`;
const links = paths => paths.map(p => `<a href="${p}">Go to ${p}</a>`).join(" ");

// Pages by path and query ({ "/list/?page=2": html }), crawled as ORIGIN.
async function crawlSite(pages, { args = [] } = {}) {
  const out = join(tmp(), "crawl.json");
  const site = await serve(tmp(), {
    before: (req, res) => {
      if (req.url === "/robots.txt")
        res.writeHead(200, { "Content-Type": "text/plain" }).end("User-agent: *\nAllow: /\n");
      else if (pages[req.url]) res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" }).end(pages[req.url]);
      else res.writeHead(404, { "Content-Type": "text/html" }).end("<!doctype html><title>Not found</title>");
      return true;
    },
  });
  try {
    await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", site.url, "--site-origin", ORIGIN, "--out", out, ...args]);
  } finally {
    await site.close();
  }
  return JSON.parse(readFileSync(out, "utf8"));
}
const findingOf = (r, check) => r.findings.find(f => f.check === check);
const where = e => {
  const u = new URL(e.url);
  return u.pathname + u.search;
};
const pathsOf = (r, check) => (findingOf(r, check)?.evidence || []).map(where).sort();

test("most pages naming one URL as their canonical is one site-wide blocker, not a canonical-not-self per page", async () => {
  const r = await crawlSite({
    "/": page("Boiler repairs and servicing in Leeds", { head: canonical("/"), body: links(["/a/", "/b/", "/c/"]) }),
    "/a/": page("Boiler servicing for landlords", { head: canonical("/") }),
    "/b/": page("Emergency radiator repairs", { head: canonical("/") }),
    "/c/": page("Hot water cylinder fitting", { head: canonical("/") }),
  });
  assert.deepEqual(pathsOf(r, "canonical-one-url-sitewide"), ["/a/", "/b/", "/c/"]);
  const f = findingOf(r, "canonical-one-url-sitewide");
  assert.deepEqual([f.rule, f.severity], ["URL-04", "blocker"]);
  assert.match(f.evidence[0].detail, /→ https:\/\/site\.example\/$/);
  assert.ok(!findingOf(r, "canonical-not-self"));
  // 3 of 5 other pages is under 80%: each stays a canonical-not-self.
  const some = await crawlSite({
    "/": page("Boiler repairs and servicing in Leeds", {
      head: canonical("/"),
      body: links(["/a/", "/b/", "/c/", "/d/", "/e/"]),
    }),
    "/a/": page("Boiler servicing for landlords", { head: canonical("/") }),
    "/b/": page("Emergency radiator repairs", { head: canonical("/") }),
    "/c/": page("Hot water cylinder fitting", { head: canonical("/") }),
    "/d/": page("Gas safety certificates", { head: canonical("/d/") }),
    "/e/": page("Underfloor heating installs", { head: canonical("/e/") }),
  });
  assert.ok(!findingOf(some, "canonical-one-url-sitewide"));
  assert.deepEqual(pathsOf(some, "canonical-not-self"), ["/a/", "/b/", "/c/"]);
});

test("pageOf reads the page number from ?page=, ?pg=, ?paged= or /page/N/, and the first page's URL", () => {
  const O = "https://s.example";
  assert.deepEqual(pageOf(`${O}/blog/?page=3`), { n: 3, first: `${O}/blog/` });
  for (const k of ["pg", "paged", "PAGE"]) assert.equal(pageOf(`${O}/list?${k}=2`)?.n, 2, k);
  assert.deepEqual(pageOf(`${O}/news/page/4/`), { n: 4, first: `${O}/news/` });
  assert.deepEqual(pageOf(`${O}/page/2`), { n: 2, first: `${O}/` });
  assert.deepEqual(pageOf(`${O}/shop/?sort=new&page=2#top`), { n: 2, first: `${O}/shop/?sort=new` });
  // WordPress's /?p=123 is a post shortlink, not page 123.
  for (const u of [`${O}/?p=123`, `${O}/blog/`, `${O}/list/?page=two`, `${O}/pages/2/`, `${O}/page/`, "not a url"])
    assert.equal(pageOf(u), null, u);
});

const DESC =
  "Plain advice from our Leeds heating engineers on boilers, radiators and hot water, written for homeowners.";
const listing = (title, head, body = "") =>
  page(title, { head: `<meta name="description" content="${title}. ${DESC}">${head}`, body });
test("pagination: page-number links are followed, and pages 2 on aren't title or description copies; a canonical to page 1 and a noindex are URL-08's", async () => {
  const blog = "Heating advice from our engineers",
    shop = "Shop boilers and radiators";
  const r = await crawlSite({
    "/": page("Boiler repairs and servicing in Leeds", {
      head: canonical("/"),
      body: links(["/blog/", "/shop/", "/?p=123"]),
    }),
    "/?p=123": page("Boiler servicing guide", { head: canonical("/boiler-servicing/") }),
    "/blog/": listing(blog, canonical("/blog/"), links(["/blog/page/2/"])),
    "/blog/page/2/": listing(blog, canonical("/blog/"), links(["/blog/page/3/"])),
    "/blog/page/3/": listing(blog, canonical("/blog/page/3/") + '<meta name="robots" content="noindex">'),
    "/shop/": listing(shop, canonical("/shop/"), links(["/shop/?page=2", "/shop/?sort=price"])),
    "/shop/?page=2": listing(shop, canonical("/shop/?page=2"), links(["/shop/?page=3"])),
    "/shop/?page=3": listing(shop, canonical("/shop/")),
  });
  const crawled = r.pages.map(where);
  assert.ok(crawled.includes("/shop/?page=3"), crawled.join(" "));
  assert.ok(!crawled.includes("/shop/?sort=price"), "other queries still need --include-query");
  assert.ok(!crawled.includes("/?p=123"), "a WordPress shortlink needs --include-query too");
  assert.deepEqual(pathsOf(r, "pagination-canonical-first"), ["/blog/page/2/", "/shop/?page=3"]);
  assert.deepEqual(
    ["pagination-canonical-first", "pagination-noindex"].map(k => [findingOf(r, k).rule, findingOf(r, k).severity]),
    [
      ["URL-08", "medium"],
      ["URL-08", "low"],
    ],
  );
  assert.deepEqual(pathsOf(r, "canonical-not-self"), []);
  assert.deepEqual(pathsOf(r, "pagination-noindex"), ["/blog/page/3/"]);
  assert.ok(!findingOf(r, "noindex-review"));
  // A page-number query in a page's own canonical is how Google asks for it.
  assert.ok(!findingOf(r, "canonical-query"));
  // Google: "You can use the same titles and descriptions for all pages in the sequence".
  assert.ok(!findingOf(r, "title-dup") && !findingOf(r, "desc-dup"));
});

test("a list page with no <a href> to its next page: one the crawl found, its rel=next, or a Load more button", async () => {
  const r = await crawlSite({
    "/": page("Boiler repairs and servicing in Leeds", {
      head: canonical("/"),
      body: links(["/blog/", "/news/", "/news/page/2/", "/shop/", "/jobs/"]) + "<button>Show more</button>",
    }),
    "/blog/": page("Heating advice from our engineers", { head: canonical("/blog/"), body: links(["/blog/page/2/"]) }),
    "/blog/page/2/": page("Heating advice, page 2", { head: canonical("/blog/page/2/"), body: links(["/blog/"]) }),
    "/news/": page("Company news and updates", { head: canonical("/news/") }),
    "/news/page/2/": page("Company news, page 2", { head: canonical("/news/page/2/") }),
    "/shop/": page("Shop boilers and radiators", {
      head: canonical("/shop/") + '<link rel="next" href="/shop/?page=2">',
    }),
    "/jobs/": page("Jobs at our Leeds office", {
      head: canonical("/jobs/"),
      body: '<a href="#" class="more">Load more jobs</a>',
    }),
  });
  assert.deepEqual(pathsOf(r, "pagination-no-link"), ["/jobs/", "/news/", "/shop/"]);
  const f = findingOf(r, "pagination-no-link");
  assert.deepEqual([f.rule, f.severity], ["URL-08", "medium"]);
  const detail = path => f.evidence.find(e => where(e) === path).detail;
  assert.match(detail("/news/"), /no link to \S+\/news\/page\/2\/$/);
  assert.match(detail("/shop/"), /no link to \S+\/shop\/\?page=2$/);
  assert.match(detail("/jobs/"), /“Load more jobs”/);
});

test("a canonical naming a page whose own canonical names a third is a chain", async () => {
  const r = await crawlSite({
    "/": page("Boiler repairs and servicing in Leeds", { head: canonical("/"), body: links(["/old/"]) }),
    "/old/": page("Boiler servicing, old guide", { head: canonical("/new/") }),
    "/new/": page("Boiler servicing, new guide", { head: canonical("/final/") }),
    "/final/": page("Boiler servicing guide", { head: canonical("/final/") }),
  });
  assert.deepEqual(pathsOf(r, "canonical-chain"), ["/old/"]);
  const f = findingOf(r, "canonical-chain");
  assert.deepEqual([f.rule, f.severity], ["URL-04", "low"]);
  assert.equal(f.evidence[0].detail, `${ORIGIN}/new/ → ${ORIGIN}/final/`);
});

test("an internal link to a page whose canonical names another page is listed once; filter, sort and later list pages aren't", async () => {
  const r = await crawlSite(
    {
      "/": page("Boiler repairs and servicing in Leeds", {
        head: canonical("/"),
        body: links(["/old/", "/about/", "/shop/?sort=price", "/blog/", "/blog/page/2/"]),
      }),
      "/about/": page("About our Leeds heating engineers", { head: canonical("/about/"), body: links(["/old/"]) }),
      "/old/": page("Boiler servicing, old guide", { head: canonical("/new/") }),
      "/new/": page("Boiler servicing guide", { head: canonical("/new/") }),
      "/shop/": page("Shop boilers and radiators", { head: canonical("/shop/") }),
      "/shop/?sort=price": page("Shop boilers and radiators", { head: canonical("/shop/") }),
      "/blog/": page("Heating advice from our engineers", { head: canonical("/blog/") }),
      "/blog/page/2/": page("Heating advice from our engineers", { head: canonical("/blog/") }),
    },
    { args: ["--include-query"] },
  );
  const f = findingOf(r, "link-to-noncanonical");
  assert.deepEqual([f?.rule, f?.severity], ["URL-04", "low"]);
  assert.deepEqual(
    f.evidence.map(e => [where(e), e.detail.replace(/https?:\/\/[^/]+/g, "")]),
    [["/", "links to /old/, whose canonical is /new/"]],
  );
});

test("a canonical with a #fragment is flagged; the page still names itself", async () => {
  const r = await crawlSite({
    "/": page("Boiler repairs and servicing in Leeds", { head: canonical("/"), body: links(["/guide/"]) }),
    "/guide/": page("Boiler servicing guide", { head: canonical("/guide/#top") }),
  });
  assert.deepEqual(pathsOf(r, "canonical-fragment"), ["/guide/"]);
  const f = findingOf(r, "canonical-fragment");
  assert.deepEqual([f.rule, f.severity, f.evidence[0].detail], ["URL-04", "low", `${ORIGIN}/guide/#top`]);
  assert.ok(!findingOf(r, "canonical-not-self"));
});
