import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { CHECKS } from "../skills/seo-supervisor/scripts/crawl/catalog.mjs";
import { oldDomainNamed, oldUrls } from "../skills/seo-supervisor/scripts/checks/links.mjs";
import { readRedirectRules } from "../skills/seo-supervisor/scripts/checks/redirect-rules.mjs";
import { deployCheck } from "../skills/seo-supervisor/scripts/deploy-check.mjs";
import { suggester } from "../skills/seo-supervisor/scripts/lib/suggest.mjs";

const O = "https://site.example";
const store = () => {
  const findings = new Map(),
    notes = [];
  return {
    findings,
    notes,
    evalRules: () => {},
    add: (k, url, detail) => {
      const f = findings.get(k) || findings.set(k, { count: 0, evidence: [] }).get(k);
      f.count++;
      f.evidence.push(detail == null ? { url } : { url, detail });
    },
  };
};
// routes: URL or path -> [status, target]; any other URL answers 200 itself.
const stubFollow = routes => async u => {
  const r = routes[u] ?? routes[new URL(u).pathname];
  if (!r) return { status: 200, finalUrl: u, chain: [{ url: u, status: 200 }] };
  const to = new URL(r[1], u).href;
  return {
    status: 200,
    finalUrl: to,
    chain: [
      { url: u, status: r[0] },
      { url: to, status: 200 },
    ],
  };
};
async function run(lines, routes, { earlier, oldOrigin, ...extra } = {}) {
  const list = join(tmp(), "old.txt");
  writeFileSync(list, lines.join("\n"));
  const st = store();
  await oldUrls(
    {
      pages: new Map(),
      all: [],
      byPage: new Map(),
      add: st.add,
      evalRules: st.evalRules,
      notes: st.notes,
      startOrigin: O,
      expectOrigin: O,
      toCrawl: u => u,
      follow: stubFollow(routes),
      indexable: p => !p.noindex,
      ...extra,
    },
    { urlList: list, nextManifest: null, earlier, oldOrigin },
  );
  const at = k => (st.findings.get(k)?.evidence || []).map(e => e.url.replace(O, ""));
  return { ...st, at };
}

test("each old URL that redirects to the home page is flagged once; the home page's own addresses aren't", async () => {
  const r = await run(["/old-a", "/old-b/", "/index.html", "/home", "/en/", "/"], {
    "/old-a": [301, "/"],
    "/old-a/": [301, "/"],
    "/old-b": [301, "/"],
    "/old-b/": [301, "/"],
    "/index.html": [301, "/"],
    "/home": [301, "/"],
    "/home/": [301, "/"],
    "/en/": [301, "/"],
    "/en": [301, "/"],
  });
  assert.deepEqual(r.at("old-url-to-home"), ["/old-a", "/old-b/"]);
  assert.match(r.findings.get("old-url-to-home").evidence[0].detail, /^301 → 200 → https:\/\/site\.example\/$/);
  assert.deepEqual(CHECKS["old-url-to-home"].slice(0, 2), ["URL-07", "medium"]);
  assert.ok(!r.findings.has("old-urls-same-target"), "the home page is judged URL by URL");
});

test("a home page that redirects to /en/ is still the home page", async () => {
  const home = { finalUrl: O + "/en/" };
  const r = await run(["/old-a"], { "/old-a": [301, "/en/"], "/old-a/": [301, "/en/"] }, { home, start: new URL(O) });
  assert.deepEqual(r.at("old-url-to-home"), ["/old-a"]);
});

test("5 old URLs landing on one other page are a catch-all; 4 are a merge", async () => {
  const five = Array.from({ length: 5 }, (_, i) => `/m${i}`),
    four = Array.from({ length: 4 }, (_, i) => `/t${i}`);
  const routes = {};
  for (const p of five) routes[p] = routes[p + "/"] = [301, "/merged/"];
  for (const p of four) routes[p] = routes[p + "/"] = [301, "/two/"];
  const r = await run([...five, ...four, "/kept"], { ...routes, "/kept": [301, "/kept/"] });
  assert.deepEqual(r.at("old-urls-same-target"), ["/merged/"]);
  assert.match(r.findings.get("old-urls-same-target").evidence[0].detail, /^5 old URLs redirect here, e\.g\. \/m0/);
  assert.match(CHECKS["old-urls-same-target"][3], /5 or more old URLs \(our own line\)/);
});

test("old,new pairs: a redirect to another page and an old URL still answering itself are flagged", async () => {
  const r = await run(
    ["old,new,clicks", "/a,/new-a,40", "/b,/new-b", '"/c",/new-c', "/d,https://site.example/new-d", "/e,,12", "/f,/f/"],
    {
      "/a": [301, "/new-a"],
      "/a/": [301, "/new-a"],
      "/b": [301, "/other"],
      "/b/": [301, "/other"],
      "/d": [308, "/new-d/"],
      "/d/": [308, "/new-d/"],
      "/f": [301, "/f/"],
    },
  );
  assert.deepEqual(r.at("redirect-wrong-target"), ["/b"]);
  assert.match(
    r.findings.get("redirect-wrong-target").evidence[0].detail,
    /\/other, not https:\/\/site\.example\/new-b$/,
  );
  assert.deepEqual(r.at("old-url-not-redirected"), ["/c"], "/e has no new URL, and /f's new URL is itself");
  assert.match(
    r.findings.get("old-url-not-redirected").evidence[0].detail,
    /^answers 200 itself; its new URL is .*\/new-c$/,
  );
  assert.deepEqual(
    ["redirect-wrong-target", "old-url-not-redirected"].map(k => CHECKS[k].slice(0, 2)),
    [
      ["URL-07", "medium"],
      ["URL-07", "high"],
    ],
  );
});

test("old,new pairs from JSON: from/to, source/destination and an object of old to new", async () => {
  for (const json of [
    [
      { from: "/b", to: "/new-b" },
      { source: "/c", destination: "/new-c" },
    ],
    { "/b": "/new-b", "/c": { status: 301 } },
  ]) {
    const list = join(tmp(), "old.json");
    writeFileSync(list, JSON.stringify(json));
    const st = store();
    await oldUrls(
      {
        pages: new Map(),
        all: [],
        byPage: new Map(),
        ...st,
        startOrigin: O,
        expectOrigin: O,
        toCrawl: u => u,
        indexable: () => true,
        follow: stubFollow({ "/b": [301, "/elsewhere"], "/b/": [301, "/elsewhere"] }),
      },
      { urlList: list, nextManifest: null },
    );
    assert.equal(st.findings.get("redirect-wrong-target")?.count, 1, JSON.stringify(json));
    assert.equal(st.findings.get("old-url-not-redirected")?.count, Array.isArray(json) ? 1 : undefined);
  }
});

test("redirect rules from vercel.json, netlify.toml, _redirects and Next's manifest: fixed paths only", () => {
  const dir = tmp(),
    put = (name, text) => (writeFileSync(join(dir, name), text), join(dir, name));
  const vercel = put(
    "vercel.json",
    JSON.stringify({
      redirects: [
        { source: "/me", destination: "/profile", permanent: false },
        { source: "/user", destination: "https://site.example/account", statusCode: 301 },
        { source: "/blog/:path*", destination: "/news/:path*" },
        { source: "/uk", destination: "/en-gb", has: [{ type: "header", key: "x-vercel-ip-country", value: "GB" }] },
      ],
    }),
  );
  assert.deepEqual(readRedirectRules(vercel), {
    rules: [
      { from: "/me", to: "/profile" },
      { from: "/user", to: "https://site.example/account" },
    ],
    skipped: 2,
  });
  const toml = put(
    "netlify.toml",
    [
      '[build]\n  command = "npm run build"',
      '[[redirects]]\n  from = "/old"  # moved in 2025\n  to = "/new"',
      "[[redirects]]\n  from = '/kept'\n  to = '/kept-new'\n  status = 302\n  force = true",
      '[[redirects]]\n  from = "/app/*"\n  to = "/index.html"\n  status = 200',
      '[[redirects]]\n  from = "/store"\n  to = "/shop"\n  query = {id = ":id"}',
      '[[redirects]]\n  from = "/fr"\n  to = "/fr/"\n  [redirects.conditions]\n  Language = ["fr"]',
      '[[headers]]\n  for = "/*"\n  [headers.values]\n  from = "/not-a-rule"',
    ].join("\n"),
  );
  assert.deepEqual(readRedirectRules(toml), {
    rules: [
      { from: "/old", to: "/new" },
      { from: "/kept", to: "/kept-new" },
    ],
    skipped: 2,
  });
  const lines = put(
    "_redirects",
    [
      "# moved pages",
      "/home              /",
      "/blog/my-post      /news/my-post   302",
      "/forced            /target         301!",
      "/news/*            /blog/:splat",
      "/store id=:id      /blog/:id       301",
      "/                  /anz            302  Country=au,nz",
      "/spa/app           /index.html     200",
      "https://old.example/x  /x  301",
      "",
    ].join("\n"),
  );
  assert.deepEqual(readRedirectRules(lines), {
    rules: [
      { from: "/home", to: "/" },
      { from: "/blog/my-post", to: "/news/my-post" },
      { from: "/forced", to: "/target" },
    ],
    skipped: 4,
  });
  const manifest = put(
    "routes-manifest.json",
    JSON.stringify({
      redirects: [
        { source: "/:path+/", destination: "/:path+", internal: true, statusCode: 308 },
        { source: "/old-blog", destination: "/blog", statusCode: 308 },
      ],
    }),
  );
  assert.deepEqual(readRedirectRules(manifest), { rules: [{ from: "/old-blog", to: "/blog" }], skipped: 0 });
  assert.throws(() => readRedirectRules(put("package.json", '{"name":"x"}')), /no redirects list/);
});

// routes: path -> [status, location]; a 3xx is followed, anything else answers, and any other path answers 200.
const walk = routes => async u => {
  const chain = [];
  for (let cur = u; chain.length <= 10;) {
    const [status, to] = routes[new URL(cur).pathname] ?? [200];
    chain.push({ url: cur, status });
    if (status < 300 || status >= 400) return { status, finalUrl: cur, chain };
    cur = new URL(to, cur).href;
  }
  return { status: 0, error: "too many redirects", finalUrl: chain.at(-1).url, chain };
};
async function runRules(rules, routes, { origin = O, follow = walk(routes) } = {}) {
  const file = join(tmp(), "_redirects");
  writeFileSync(file, rules.join("\n"));
  const st = store(),
    evaluated = [];
  await oldUrls(
    {
      pages: new Map(),
      all: [],
      byPage: new Map(),
      ...st,
      evalRules: (...ids) => evaluated.push(...ids),
      startOrigin: origin,
      expectOrigin: origin,
      toCrawl: u => u,
      follow,
    },
    { urlList: null, nextManifest: null, redirectRules: file },
  );
  const at = k => (st.findings.get(k)?.evidence || []).map(e => [e.url.replace(origin, ""), e.detail]);
  return { ...st, evaluated, at };
}

test("each redirect rule must be one permanent hop to its own target, with no chain inside the rules", async () => {
  const r = await runRules(
    ["/a /new-a", "/b /new-b", "/c /new-c 302", "/d /e", "/e /f", "/f /g", "/x /y", "/y /x", "/gone /missing"],
    {
      "/a": [301, "/new-a"],
      "/a/": [301, "/new-a"],
      "/b": [301, "/elsewhere"],
      "/b/": [301, "/elsewhere"],
      "/c": [302, "/new-c"],
      "/c/": [302, "/new-c"],
      "/gone": [301, "/missing"],
      "/gone/": [301, "/missing"],
      "/missing": [404],
    },
  );
  assert.deepEqual(r.at("redirect-wrong-target"), [
    ["/b", "301 → 200 → https://site.example/elsewhere, not https://site.example/new-b"],
  ]);
  assert.deepEqual(
    r.at("old-url-temporary").map(([u]) => u),
    ["/c"], // the rule's own URL; its other slash form, which the crawl added, isn't counted again
  );
  assert.deepEqual(r.at("redirect-chain"), [
    ["/d", "in _redirects: /d → /e → /f → /g"],
    ["/e", "in _redirects: /e → /f → /g"],
  ]);
  assert.deepEqual(
    r.at("redirect-broken").map(([u, d]) => [u, d.replace(/ \(.*/, "")]),
    [
      ["/x", "in _redirects: /x → /y → /x, a loop"],
      ["/y", "in _redirects: /y → /x → /y, a loop"],
      ["/gone", "301 → 404 → https://site.example/missing"], // once: /gone/ is the form the crawl added
    ],
  );
});

test("on this computer, a rules file the server doesn't apply is a note, and its chains are still checked", async () => {
  const local = "http://127.0.0.1:4000",
    notFound = async u => ({ status: 404, finalUrl: u, chain: [{ url: u, status: 404 }] });
  const r = await runRules(["/a /new-a", "/b /c", "/c /d"], {}, { origin: local, follow: notFound });
  assert.deepEqual([...r.findings.keys()], ["redirect-chain"], "no 404 for rules this server never ran");
  assert.deepEqual(r.evaluated, [], "and URL-07 doesn't pass untested");
  assert.ok(
    r.notes.some(n => /None of the redirects in _redirects redirected/.test(n) && /netlify dev/.test(n)),
    r.notes.join("\n"),
  );
  const applied = await runRules(
    ["/a /new-a", "/b /new-b"],
    { "/a": [301, "/new-a"], "/a/": [301, "/new-a"] },
    { origin: local },
  );
  assert.deepEqual(
    applied.at("old-url-not-redirected").map(([u]) => u),
    ["/b"],
    "once one rule redirects, the server applies the file",
  );
  assert.deepEqual(applied.evaluated, ["URL-07"]);
});

test("--next-manifest keeps each redirect's destination, so a wrong target is flagged", async () => {
  const file = join(tmp(), "routes-manifest.json");
  writeFileSync(file, JSON.stringify({ redirects: [{ source: "/old-blog", destination: "/blog", statusCode: 308 }] }));
  const st = store();
  await oldUrls(
    {
      pages: new Map(),
      all: [],
      byPage: new Map(),
      ...st,
      startOrigin: O,
      expectOrigin: O,
      toCrawl: u => u,
      follow: stubFollow({ "/old-blog": [308, "/"], "/old-blog/": [308, "/"] }),
    },
    { urlList: null, nextManifest: file },
  );
  assert.ok(!st.findings.has("old-url-to-home"), "the rule names its target");
  assert.equal(st.findings.get("redirect-wrong-target")?.count, 1);
});

const newPage = (path, over = {}) => [
  O + path,
  { finalUrl: O + path, html: true, title: "", headings: [], h1Count: 0, types: [], noindex: false, ...over },
];
test("a new page that lost its old page's title, H1, structured data or indexing is flagged, from an earlier crawl", async () => {
  const earlier = [
    { pages: [{ url: "https://old.example/x", status: 200, title: "X", h1: 1, schema: ["Product"] }] },
    {
      pages: [
        {
          url: "https://old.example/a/",
          status: 200,
          title: "Boiler A",
          h1: 1,
          schema: ["Product", "BreadcrumbList", "HowTo"],
          noindex: false,
        },
        { url: "https://old.example/b", status: 200, title: "B", h1: 1, schema: [] },
      ],
    },
  ];
  const byPage = new Map([
    newPage("/new-a", { types: ["BreadcrumbList"], noindex: true }),
    newPage("/new-b", { title: "B", h1Count: 1, headings: [{ level: 1, text: "B" }] }),
  ]);
  const routes = {
    "/a": [301, "/new-a"],
    "/a/": [301, "/new-a"],
    "/b": [301, "/new-b"],
    "/b/": [301, "/new-b"],
    "/x": [301, "/new-x"],
  };
  const r = await run(["/a,/new-a", "/b", "/x"], routes, { byPage, earlier: () => earlier });
  assert.deepEqual(r.at("moved-page-lost"), ["/new-a"], "HowTo is retired; /new-x wasn't crawled");
  assert.equal(
    r.findings.get("moved-page-lost").evidence[0].detail,
    "replaces /a; lost the title, the H1, Product structured data, and it's noindex now",
  );
  assert.deepEqual(CHECKS["moved-page-lost"].slice(0, 2), ["URL-07", "medium"]);
  const pre = await run(["/a"], routes, { byPage, earlier: () => earlier, ignoreNoindex: true });
  assert.doesNotMatch(pre.findings.get("moved-page-lost").evidence[0].detail, /noindex/, "expected before launch");
});

const html = (title, h1 = title, body = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>${title}</title></head><body><main>${h1 ? `<h1>${h1}</h1>` : ""}<p>${"Boiler repairs and servicing across the city, with a written price first. ".repeat(8)}</p>${body}</main></body></html>`;
// Pages ({ "/path/": html }) served from a temp folder, with redirects ({ path: [status, to] }), crawled as O. started
// gets the server's address before the crawl.
async function crawl(pages, redirects, args, out = join(tmp(), "seo-crawl.json"), started = u => u) {
  const dir = tmp();
  for (const [p, body] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), body);
  }
  writeFileSync(join(dir, "robots.txt"), "User-agent: *\nAllow: /\n");
  const site = await serve(dir, {
    before(req, res) {
      const to = redirects[new URL(req.url, "http://x").pathname];
      if (!to) return false;
      res.writeHead(to[0], { Location: to[1] }).end();
      return true;
    },
  });
  started(site.url);
  try {
    await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", site.url, "--site-origin", O, "--out", out, ...args]);
  } finally {
    await site.close();
  }
  return JSON.parse(readFileSync(out, "utf8"));
}

test("--redirect-rules tests the site's own _redirects file against the running server", async () => {
  const rules = join(tmp(), "_redirects");
  writeFileSync(rules, "/old-a  /a/\n/old-b  /b/  301\n/blog/*  /news/:splat\n");
  const r = await crawl(
    { "/": html("Boiler repairs in Leeds", undefined, '<a href="/a/">A</a><a href="/b/">B</a>'), "/a/": html("A") },
    { "/old-a": [301, "/a/"], "/old-a/": [301, "/a/"], "/old-b": [301, "/a/"], "/old-b/": [301, "/a/"] },
    ["--redirect-rules", rules],
  );
  const f = r.findings.find(x => x.check === "redirect-wrong-target");
  assert.deepEqual(
    f?.evidence.map(e => new URL(e.url).pathname),
    ["/old-b"],
  );
  assert.match(r.notes.join("\n"), /_redirects has 1 redirect\(s\) with a pattern/);
});

test("an old URL's instant meta refresh counts as a permanent redirect, and a delayed one as a temporary redirect", async () => {
  const list = join(tmp(), "old.csv"),
    refresh = (delay, to) => html("Moved", "", `<meta http-equiv="refresh" content="${delay}; url=${to}">`);
  writeFileSync(list, "old,new\n/old-a/,/a/\n/old-b/,/b/\n/old-c/,\n");
  const r = await crawl(
    {
      "/": html(
        "Boiler repairs in Leeds",
        undefined,
        '<a href="/a/">A</a><a href="/b/">B</a><a href="/old-b/">Old</a>',
      ),
      "/a/": html("A"),
      "/b/": html("B"),
      "/old-a/": refresh(0, "/a/"),
      "/old-b/": refresh(5, "/b/"),
      "/old-c/": refresh(0, "/"),
    },
    {},
    ["--urls", list],
  );
  const on = k => (r.findings.find(f => f.check === k)?.evidence || []).map(e => [new URL(e.url).pathname, e.detail]);
  assert.deepEqual(on("old-url-not-redirected"), [], "a meta refresh to the new URL is a redirect there");
  assert.deepEqual(
    on("old-url-temporary").filter(([p]) => p.endsWith("/")),
    [["/old-b/", `meta refresh after 5 s → 200 → ${r.startUrl}b/`]],
  );
  assert.deepEqual(on("old-url-to-home"), [["/old-c/", `meta refresh → 200 → ${r.startUrl}`]]);
  assert.deepEqual(on("meta-refresh"), [["/old-b/", "→ /b/ after 5 s, which Google treats as a temporary redirect"]]);
});

test("a suggested new URL shares most of the old address's words, is never the home page, and isn't given on a tie", () => {
  const pick = suggester([
    { url: O + "/", title: "Boilers" },
    { url: O + "/boilers/combi/", title: "Combi boilers" },
    { url: O + "/boilers/", title: "All our boilers" },
    { url: O + "/about-us/", title: "About us" },
    { url: O + "/about/team/", title: "Our team" },
    { url: O + "/files/price-list.pdf" },
    { url: O + "/blog/a/", title: "Same" },
    { url: O + "/blog/b/", title: "Same" },
  ]);
  assert.equal(pick("https://old.example/best-combi-boilers-2019.html"), O + "/boilers/combi/");
  assert.equal(pick("https://old.example/about"), O + "/about-us/", "the fewest extra words");
  assert.equal(pick("https://old.example/boilers"), O + "/boilers/", "the same path first");
  assert.equal(pick("https://old.example/downloads/price-list-2024.pdf"), O + "/files/price-list.pdf");
  assert.equal(pick("https://old.example/price-list"), null, "a page isn't sent to a file");
  assert.equal(pick("https://old.example/contact"), null);
  assert.equal(pick("https://old.example/x", "Same"), null, "a tie");
});

test("a dead old URL, or one whose new URL the crawl didn't find, names a suggested new URL", async () => {
  const byPage = new Map([
    newPage("/boilers/combi/", { title: "Combi boilers" }),
    newPage("/contact/", { title: "Contact us" }),
  ]);
  const earlier = [{ pages: [{ url: "https://old.example/zzz", status: 200, title: "Combi boilers" }] }];
  const r = await run(
    ["/combi-boilers", "/zzz", "/qqq", "/contact-page,/contact-us/"],
    {},
    {
      byPage,
      indexable: p => !p.noindex,
      earlier: () => earlier,
      follow: async u =>
        /contact/.test(u)
          ? { status: 200, finalUrl: u, chain: [{ url: u, status: 200 }] }
          : { status: 404, finalUrl: u, chain: [{ url: u, status: 404 }] },
    },
  );
  const broken = Object.fromEntries(
    r.findings.get("redirect-broken").evidence.map(e => [e.url.replace(O, ""), e.detail]),
  );
  assert.equal(broken["/combi-boilers"], `404 → ${O}/combi-boilers; suggested: ${O}/boilers/combi/`);
  assert.equal(broken["/zzz"], `404 → ${O}/zzz; suggested: ${O}/boilers/combi/`, "by the old page's title");
  assert.equal(broken["/zzz/"], undefined, "its added slash form isn't counted again");
  assert.equal(broken["/qqq"], `404 → ${O}/qqq`);
  assert.deepEqual(
    r.findings.get("old-url-not-redirected").evidence.map(e => e.detail),
    [`answers 200 itself; its new URL is ${O}/contact-us/, not a page this crawl found; suggested: ${O}/contact/`],
  );
  assert.match(CHECKS["redirect-broken"][4], /suggested.*our own guess/);
});

test("a moved page that lost its old page's Google tag is a note; a new tag ID is fine", async () => {
  const earlier = [
    {
      pages: [
        { url: "https://old.example/a", status: 200, title: "A", h1: 1, googleTags: ["G-OLD1234567"] },
        { url: "https://old.example/b", status: 200, title: "B", h1: 1, googleTags: ["G-OLD1234567"] },
        { url: "https://old.example/c", status: 200, title: "C", h1: 1 },
      ],
    },
  ];
  const tagged = tags => ({ title: "x", h1Count: 1, hygieneSignals: { tags } });
  const byPage = new Map([
    newPage("/new-a", tagged([])),
    newPage("/new-b", tagged(["G-NEW7654321"])),
    newPage("/new-c", tagged([])),
  ]);
  const routes = Object.fromEntries(
    ["a", "b", "c"].flatMap(x => [
      [`/${x}`, [301, `/new-${x}`]],
      [`/${x}/`, [301, `/new-${x}`]],
    ]),
  );
  const r = await run(["/a", "/b", "/c"], routes, { byPage, earlier: () => earlier });
  const lost = r.notes.filter(n => /Google tag/.test(n));
  assert.equal(lost.length, 1, r.notes.join("\n"));
  assert.match(
    lost[0],
    /^1 moved page\(s\) lost the Google tag their old page had \(G-OLD1234567\), e\.g\. ".*\/new-a"/,
  );
  assert.ok(!r.findings.has("moved-page-lost"), "information only; /c's old crawl didn't record its tags");
});

test("a new column still marked suggested isn't the old URL's target until the owner confirms it", async () => {
  const r = await run(["old,new,clicks", "/a,suggested: https://site.example/new-a,4", "/b,/new-b"], {});
  assert.deepEqual(r.at("old-url-not-redirected"), ["/b"]);
  assert.ok(
    r.notes.some(n => /^1 old URL\(s\) in --urls have only a suggested new URL/.test(n)),
    r.notes.join("\n"),
  );
});

test("the crawl compares a moved page with the old page in the crawl it replaces, then files that crawl", async () => {
  const out = join(tmp(), "seo-crawl.json"),
    list = join(tmp(), "old.csv");
  writeFileSync(
    out,
    JSON.stringify({
      crawledAt: "2026-10-01T00:00:00.000Z",
      pages: [{ url: `${O}/boilers.html`, status: 200, title: "Boilers", h1: 1, schema: ["Product"] }],
    }),
  );
  writeFileSync(list, `old,new\n${O}/boilers.html,${O}/boilers/\n`);
  const r = await crawl(
    {
      "/": html("Boiler repairs in Leeds", undefined, '<a href="/boilers/">Boilers</a>'),
      "/boilers/": html("Boilers", ""),
    },
    { "/boilers.html": [301, "/boilers/"] },
    ["--urls", list],
    out,
  );
  const f = r.findings.find(x => x.check === "moved-page-lost");
  assert.deepEqual(
    f?.evidence.map(e => [new URL(e.url).pathname, e.detail]),
    [["/boilers/", "replaces /boilers.html; lost the H1, Product structured data"]],
  );
  assert.ok(existsSync(join(out, "..", "history", "2026-10-01-seo-crawl.json")), "the replaced crawl is in history/");
});

const OLD = "https://old.example";
test("--old-origin asks each old path on the old domain, which must redirect to the same path or its new URL", async () => {
  const asked = [],
    all = [];
  const routes = {
    [OLD + "/a"]: [301, O + "/a"],
    [OLD + "/b"]: [301, O + "/"],
    [OLD + "/d"]: [301, O + "/new-d"],
    [OLD + "/e"]: [302, O + "/e"],
    [OLD + "/f"]: [301, O + "/f"],
  };
  const follow = stubFollow(routes);
  const r = await run(["/a", "/b", "/c", "/d,/new-d", "/e", `${OLD}/f`, "/g"], routes, {
    oldOrigin: OLD,
    all,
    follow: async u => {
      asked.push(u);
      if (!u.startsWith(OLD + "/")) return { status: 0, error: "ENOTFOUND", chain: [{ url: u, status: 0 }] };
      return u.endsWith("/g") ? { status: 0, error: "old.example isn't a public address", chain: [] } : follow(u);
    },
  });
  assert.deepEqual(
    asked.slice(0, 7),
    ["/a", "/b", "/c", "/d", "/e", "/f", "/g"].map(p => OLD + p),
    "the old domain first, each path as listed",
  );
  const urls = k => (r.findings.get(k)?.evidence || []).map(e => e.url);
  assert.deepEqual(urls("redirect-wrong-target"), [OLD + "/b"]);
  assert.match(
    r.findings.get("redirect-wrong-target").evidence[0].detail,
    /site\.example\/, not https:\/\/site\.example\/b$/,
  );
  assert.deepEqual(urls("old-url-not-redirected"), [OLD + "/c"]);
  assert.deepEqual(urls("old-url-temporary"), [OLD + "/e"]);
  assert.ok(!r.findings.has("redirect-broken"), "a refused address isn't an error page");
  assert.ok(
    r.notes.some(n => /old\.example\/g/.test(n) && /public address/.test(n)),
    r.notes.join("\n"),
  );
  assert.deepEqual(all, [], "the old domain's answers stay out of this site's records");
});

test("--old-origin also asks each path's http:// and www forms, and skips a form that doesn't answer", async () => {
  const asked = [];
  const r = await run(
    ["/a", "/b"],
    {},
    {
      oldOrigin: OLD,
      follow: async u => {
        asked.push(u);
        const x = new URL(u),
          to = O + x.pathname;
        if (x.host === "www.old.example" && x.protocol === "http:")
          return { status: 0, error: "ENOTFOUND", chain: [{ url: u, status: 0 }], finalUrl: u };
        if (u === "http://old.example/a")
          return {
            status: 200,
            finalUrl: to,
            chain: [
              { url: u, status: 301 },
              { url: OLD + "/a", status: 301 },
              { url: to, status: 200 },
            ],
          };
        if (u === "https://www.old.example/a" || u === "http://old.example/b" || u === "https://www.old.example/b")
          return { status: 200, finalUrl: u, chain: [{ url: u, status: 200 }] };
        return {
          status: 200,
          finalUrl: to,
          chain: [
            { url: u, status: 301 },
            { url: to, status: 200 },
          ],
        };
      },
    },
  );
  const urls = k => (r.findings.get(k)?.evidence || []).map(e => e.url);
  assert.deepEqual(urls("redirect-chain"), ["http://old.example/a"]);
  assert.deepEqual(
    urls("old-url-not-redirected"),
    ["https://www.old.example/a", "http://old.example/b"],
    "each path once a check",
  );
  assert.ok(!r.findings.has("redirect-broken"), "a form that doesn't answer isn't broken");
  assert.equal(asked.filter(u => u.startsWith("http://www.")).length, 1, "tried once, then left");
  assert.match(r.notes.join("\n"), /Tested 2 old URLs on https:\/\/old\.example, and 4 on its other forms/);
  assert.match(r.notes.join("\n"), /http:\/\/www\.old\.example \(ENOTFOUND\) didn't answer/);
});

test("--old-origin end to end: the old server is asked, and its redirects are judged against the crawled site", async () => {
  const dir = tmp(),
    list = join(tmp(), "old.txt");
  writeFileSync(list, "/a/\n/c/\n");
  let newOrigin = "";
  const old = await serve(dir, {
    before(req, res) {
      if (req.url === "/a/") res.writeHead(301, { Location: newOrigin + "/a/" }).end();
      else res.writeHead(200, { "Content-Type": "text/html" }).end(html("Old page C"));
      return true;
    },
  });
  try {
    const r = await crawl(
      { "/": html("Boiler repairs in Leeds", undefined, '<a href="/a/">A</a>'), "/a/": html("Boilers") },
      {},
      ["--urls", list, "--old-origin", old.url],
      undefined,
      u => (newOrigin = u),
    );
    const urls = k => (r.findings.find(f => f.check === k)?.evidence || []).map(e => e.url);
    assert.deepEqual(urls("old-url-not-redirected"), [old.url + "/c/"]);
    assert.deepEqual(urls("redirect-wrong-target"), []);
    assert.match(r.notes.join("\n"), new RegExp(`Tested 2 old URLs on ${old.url.replace(/[.]/g, "\\.")}`));
  } finally {
    await old.close();
  }
});

test("--old-origin flags pages that still name the old domain in links, hreflang, og:url or structured data", async () => {
  const list = join(tmp(), "old.txt");
  writeFileSync(list, "/a/\n");
  let newOrigin = "";
  const old = await serve(tmp(), {
    before(req, res) {
      res.writeHead(301, { Location: newOrigin + req.url }).end();
      return true;
    },
  });
  try {
    const head = `<meta property="og:url" content="${old.url}/"><link rel="alternate" hreflang="de" href="${old.url}/de/"><script type="application/ld+json">{"@type":"Organization","url":"${O}/","logo":{"@type":"ImageObject","url":"${old.url}/logo.png"}}</script></head>`;
    const r = await crawl(
      {
        "/": html(
          "Boiler repairs in Leeds",
          undefined,
          `<a href="/a/">A</a><a href="${old.url}/a/">Old A</a><a href="${old.url}/b/">Old B</a><a href="${old.url}/b/">Again</a>`,
        ).replace("</head>", head),
        "/a/": html("Boilers"),
      },
      {},
      ["--urls", list, "--old-origin", old.url],
      undefined,
      u => (newOrigin = u),
    );
    const f = r.findings.find(x => x.check === "old-domain-named");
    assert.deepEqual(
      f?.evidence.map(e => [new URL(e.url).pathname, e.detail]),
      [
        [
          "/",
          `${new URL(old.url).host} in 2 links, the hreflang for de, og:url and structured data, e.g. ${old.url}/a/`,
        ],
      ],
    );
    assert.deepEqual(CHECKS["old-domain-named"].slice(0, 2), ["URL-07", "medium"]);
  } finally {
    await old.close();
  }
});

test("a move from www to the bare domain flags only the old www host", () => {
  const page = (path, hrefs) => ({
    finalUrl: O + path,
    base: O + path,
    anchors: hrefs.map(href => ({ href, text: "x" })),
    hreflang: [],
    ogUrl: null,
    oldSchemaUrls: [],
  });
  const htmlPages = [page("/", ["https://site.example/a", "/b"]), page("/c", ["http://www.site.example/c"])];
  const named = old => {
    const st = store();
    oldDomainNamed(
      { htmlPages, add: st.add, startOrigin: O, expectOrigin: O, bareHost: h => h.replace(/^www\./, "") },
      old,
    );
    return (st.findings.get("old-domain-named")?.evidence || []).map(e => e.url);
  };
  assert.deepEqual(named("https://www.site.example"), [O + "/c"]);
  assert.deepEqual(named("http://site.example"), [], "an http-to-https move has no other domain to look for");
});

test("the crawl lists the site's own images, PDFs, videos, stylesheets and scripts, without build-hashed files", async () => {
  const files =
    '<img src="/img/boiler.jpg" alt="A boiler"><a href="/docs/prices.pdf">Prices</a><video src="/v/tour.mp4"></video>' +
    '<img src="https://cdn.other.example/x.png" alt="x">';
  const r = await crawl(
    {
      "/": html("Boiler repairs in Leeds", undefined, files).replace(
        "</head>",
        '<link rel="stylesheet" href="/css/site.css"><script src="/js/app.js"></script><script src="/_next/static/chunks/main-4f9a1c2e7b.js"></script></head>',
      ),
    },
    {},
    [],
  );
  assert.deepEqual(
    r.files.map(f => [new URL(f.url).pathname, f.kind]),
    [
      ["/css/site.css", "css"],
      ["/docs/prices.pdf", "pdf"],
      ["/img/boiler.jpg", "image"],
      ["/js/app.js", "js"],
      ["/v/tour.mp4", "video"],
    ],
  );
});

test("an old file's URL is asked as listed, not again with a trailing slash", async () => {
  const asked = [];
  await run(
    ["/docs/prices.pdf", "/a"],
    {},
    {
      follow: async u => {
        asked.push(u.replace(O, ""));
        return { status: 200, finalUrl: u, chain: [{ url: u, status: 200 }] };
      },
    },
  );
  assert.deepEqual(asked, ["/docs/prices.pdf", "/a", "/a/"]);
});

test("--old-origin needs --urls, and a full address that isn't the crawled site", async () => {
  for (const [args, why] of [
    [["--old-origin", OLD], /--old-origin needs --urls/],
    [["--old-origin", "old.example", "--urls", "x.txt"], /--old-origin needs a full web address/],
  ])
    await assert.rejects(
      node([join(SCRIPTS, "seo-crawl.mjs"), "--url", "http://127.0.0.1:9", ...args], { cwd: tmp() }),
      e => e.code === 2 && why.test(e.stderr),
      args.join(" "),
    );
});

test("with no earlier crawl of the old pages, a note says the pages weren't compared", async () => {
  const r = await run(["/a"], { "/a": [301, "/new-a"], "/a/": [301, "/new-a"] }, { earlier: () => [] });
  assert.ok(
    r.notes.some(n => /weren't compared/.test(n) && /before the move/.test(n)),
    r.notes.join("\n"),
  );
});

// ---------- deploy-check --staging ----------
// sites: origin -> path -> [status, body, headers]; a missing origin doesn't resolve.
const fakeWeb = sites => async url => {
  const x = new URL(url);
  if (!sites[x.origin]) throw Object.assign(new TypeError("fetch failed"), { cause: { code: "ENOTFOUND" } });
  const r = sites[x.origin][x.pathname];
  return new Response(r ? r[1] : "", {
    status: r ? r[0] : 404,
    headers: { "content-type": "text/html", ...(r?.[2] || {}) },
  });
};
const LIVE = {
  "/": [200, `<html><head><link rel="canonical" href="http://site.test/"></head></html>`],
  "/robots.txt": [200, "User-agent: *\nAllow: /\n"],
};
const stagingOf = async (home, robots = "User-agent: *\nAllow: /\n") => {
  const r = await deployCheck("http://site.test", {
    staging: "http://staging.test/some/page",
    fetchFn: fakeWeb({
      "http://site.test": LIVE,
      ...(home && { "http://staging.test": { "/": home, "/robots.txt": [200, robots] } }),
    }),
  });
  return r.checks.find(c => c.id === "staging");
};
test("deploy-check --staging warns while the staging copy can still be indexed", async () => {
  const open = await stagingOf([200, "<html><title>Staging</title></html>"]);
  assert.equal(open.state, "warning");
  assert.match(open.text, /\(http:\/\/staging\.test\) answers 200 and can be indexed/);
  assert.match(open.text, /login/);
  const blocked = await stagingOf([200, "<html></html>"], "User-agent: *\nDisallow: /\n");
  assert.equal(blocked.state, "warning", "robots.txt alone doesn't keep a page out of Google");
  assert.match(blocked.text, /robots\.txt blocks Googlebot, but/);
});

test("deploy-check --staging is fine when the staging copy is gone, behind a login, redirected or noindex", async () => {
  const cases = [
    [null, /doesn't answer/],
    [[401, ""], /asks for a login \(401\)/],
    [[410, ""], /answers 410/],
    [[301, "", { location: "http://site.test/" }], /redirects to http:\/\/site\.test\//],
    [[200, '<meta name="robots" content="noindex, nofollow">'], /is noindex: a meta tag/],
    [[200, "<html></html>", { "x-robots-tag": "noindex" }], /is noindex: the X-Robots-Tag header/],
    [[200, '<form><input name="p" type="password"></form>'], /shows a login form/],
  ];
  for (const [home, text] of cases) {
    const c = await stagingOf(home);
    assert.equal(c.state, "ok", c.text);
    assert.match(c.text, text);
  }
  const none = await deployCheck("http://site.test", { fetchFn: fakeWeb({ "http://site.test": LIVE }) });
  assert.ok(!none.checks.some(c => c.id === "staging"), "only with --staging");
});

test("deploy-check --staging needs another full address", async () => {
  const cli = join(SCRIPTS, "deploy-check.mjs");
  for (const s of ["staging.example.com", "https://www.example.com/x"])
    await assert.rejects(
      node([cli, "--site", "https://www.example.com", "--staging", s], { cwd: tmp() }),
      e => e.code === 2 && /--staging needs/.test(e.stderr),
      s,
    );
});
