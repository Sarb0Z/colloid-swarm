// @ts-check
import { test } from "node:test";
import assert from "node:assert/strict";
import { join } from "node:path";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { deployCheck, textOf } from "../skills/seo-supervisor/scripts/deploy-check.mjs";

const SITE = "http://site.test";
// routes: path -> [status, body, headers]; any other path answers 404.
const web = routes => async url => {
  const r = routes[new URL(url).pathname];
  return new Response(r ? r[1] : "no", {
    status: r ? r[0] : 404,
    headers: { "content-type": "text/html", ...(r?.[2] || {}) },
  });
};
const run = (routes, opts = {}) => deployCheck(SITE, { fetchFn: web(routes), ...opts });
const checkOf = async (routes, id, opts) => (await run(routes, opts)).checks.find(c => c.id === id);
const ROBOTS = [200, "User-agent: *\nAllow: /\n", { "content-type": "text/plain" }];
const home = (head = "", body = "", headers = {}) => ({
  "/": [200, `<!doctype html><html><head><title>Home</title>${head}</head><body>${body}</body></html>`, headers],
  "/robots.txt": ROBOTS,
});

test("deploy-check reads the home page's canonical from the Link header too", async () => {
  const self = `<${SITE}/>; rel="canonical"`,
    other = `<${SITE}/other/>; rel="canonical"`,
    tag = `<link rel="canonical" href="${SITE}/">`;
  let c = await checkOf(home("", "", { link: self }), "canonical");
  assert.equal(c.state, "ok", c.text);
  c = await checkOf(home("", "", { link: other }), "canonical");
  assert.equal(c.state, "warning");
  assert.match(c.text, /points to http:\/\/site\.test\/other\//);
  c = await checkOf(home(tag, "", { link: self }), "canonical");
  assert.equal(c.state, "ok", "the same URL in both is one canonical");
  c = await checkOf(home(tag, "", { link: other }), "canonical");
  assert.equal(c.state, "warning");
  assert.match(c.text, /2 canonicals/);
  c = await checkOf(home("", tag), "canonical");
  assert.equal(c.state, "warning", "Google reads a canonical only in the head");
  assert.match(c.text, /no canonical/);
  assert.match(c.text, /Link header/);
});

test("deploy-check judges Bing by Bingbot's own robots.txt group, else User-agent: *", async () => {
  const state = txt => checkOf({ ...home(), "/robots.txt": [200, txt, ROBOTS[2]] }, "robots");
  let c = await state("User-agent: *\nDisallow: /\n\nUser-agent: Googlebot\nAllow: /\n");
  assert.equal(c.state, "warning");
  assert.match(c.text, /Bingbot/);
  c = await state("User-agent: *\nDisallow: /\n\nUser-agent: Googlebot\nAllow: /\n\nUser-agent: Bingbot\nAllow: /\n");
  assert.equal(c.state, "warning", "other search engines are still kept out");
  assert.match(c.text, /Googlebot and Bingbot have their own groups/);
  c = await state("User-agent: *\nAllow: /\n\nUser-agent: bingbot\nDisallow: /\n");
  assert.equal(c.state, "warning", "Bing's own group blocks it even when * allows everything");
  assert.match(c.text, /blocks Bingbot from the whole site \(its own User-agent: Bingbot group\)/);
  c = await state("User-agent: *\nDisallow: /private\n");
  assert.equal(c.state, "ok");
});

test("deploy-check warns on a noindex that only Bing obeys", async () => {
  const noindex = (head, headers) => checkOf(home(head, "", headers), "noindex");
  let c = await noindex('<meta name="bingbot" content="noindex">');
  assert.equal(c.state, "warning");
  assert.match(c.text, /noindex for Bing only: a meta tag says <meta name="bingbot"/);
  c = await noindex("", { "x-robots-tag": "bingbot: noindex" });
  assert.equal(c.state, "warning");
  assert.match(c.text, /the X-Robots-Tag header says bingbot: noindex/);
  c = await noindex('<meta name="robots" content="noindex">');
  assert.equal(c.state, "blocker", "everyone's noindex is still a blocker");
  c = await noindex('<meta name="googlebot" content="noindex"><meta name="bingbot" content="noindex">');
  assert.equal(c.state, "blocker");
  c = await noindex('<meta name="bingbot" content="nosnippet">');
  assert.equal(c.state, "ok");
});

// answer(path) gives a route for paths routes doesn't hold, such as a catch-all; asked collects every path fetched.
const site404 = (routes, answer = () => null) => {
  const asked = [],
    fetchFn = async url => {
      const p = new URL(url).pathname;
      asked.push(p);
      return web(answer(p) ? { ...routes, [p]: answer(p) } : routes)(url);
    };
  return {
    asked,
    fetchFn,
    probes: () => asked.filter(p => p.includes("404-probe")).map(p => p.replace(/[\w-]+$/, "")),
  };
};
const LINKS =
  '<a href="/blog/a">a</a><a href="blog/b">b</a><a href="/shop/x">x</a><a href="/about">About</a>' +
  '<a href="http://other.test/elsewhere/">o</a><a href="/feed.xml">feed</a><a href="#top">top</a>';

test("deploy-check asks a made-up URL at the root and in the 3 sections the home page links to most", async () => {
  const s = site404(home("", LINKS));
  const r = await deployCheck(SITE, { fetchFn: s.fetchFn, now: Date.parse("2026-11-26T00:00:00Z") });
  const c = r.checks.find(c => c.id === "not-found");
  assert.equal(c.state, "ok", c.text);
  assert.match(c.text, /\/ answers 404, \/blog\/ answers 404/);
  assert.deepEqual(s.probes(), ["/", "/blog/", "/shop/", "/about/"]);
  assert.ok(
    s.asked.includes(`/blog/seo-supervisor-404-probe-${Date.parse("2026-11-26T00:00:00Z").toString(36)}`),
    s.asked.join(" "),
  );
});

test("deploy-check warns when a made-up URL answers 200, and stops at the root when the root does", async () => {
  let s = site404(home("", LINKS), p => (p.startsWith("/blog/") ? [200, "<html><title>Post</title></html>"] : null));
  let c = (await deployCheck(SITE, { fetchFn: s.fetchFn })).checks.find(c => c.id === "not-found");
  assert.equal(c.state, "warning");
  assert.match(c.text, /http:\/\/site\.test\/blog\/seo-supervisor-404-probe-\w+ answers 200/);
  assert.doesNotMatch(c.text, /site\.test\/seo-supervisor/, "only the section that answered 200");
  s = site404(home("", LINKS), p => (p.includes("probe") ? [200, "<html><title>Home</title></html>"] : null));
  c = (await deployCheck(SITE, { fetchFn: s.fetchFn })).checks.find(c => c.id === "not-found");
  assert.equal(c.state, "warning");
  assert.deepEqual(s.probes(), ["/"], "the sections would only repeat the root");
  s = site404(home("", LINKS), p =>
    p.includes("probe") ? [200, '<html><head><meta name="robots" content="noindex"></head></html>'] : null,
  );
  c = (await deployCheck(SITE, { fetchFn: s.fetchFn })).checks.find(c => c.id === "not-found");
  assert.equal(c.state, "ok", "Google accepts noindex on an error page");
  assert.match(c.text, /\/ answers 200 with noindex/);
});

test("deploy-check asks only the root and the sections --404-paths names", async () => {
  const s = site404(home("", LINKS));
  await deployCheck(SITE, { fetchFn: s.fetchFn, notFoundPaths: ["/docs", "/help/faq"] });
  assert.deepEqual(s.probes(), ["/", "/docs/", "/help/faq/"]);
  const cli = join(SCRIPTS, "deploy-check.mjs");
  await assert.rejects(
    node([cli, "--site", SITE, "--404-paths", "docs"], { cwd: tmp() }),
    e => e.code === 2 && /--404-paths takes paths that start with \//.test(e.stderr),
  );
});

test("deploy-check notes a robots.txt cached for more than a day, and never counts it", async () => {
  const cached = cc =>
    run({
      ...home(`<link rel="canonical" href="${SITE}/">`),
      "/robots.txt": [200, `${ROBOTS[1]}Sitemap: ${SITE}/sitemap.xml\n`, { ...ROBOTS[2], "cache-control": cc }],
      "/sitemap.xml": [200, "<urlset/>"],
    });
  let r = await cached("public, max-age=604800");
  const c = r.checks.find(c => c.id === "robots-cache");
  assert.equal(c?.state, "info", JSON.stringify(r.checks));
  assert.match(c.text, /max-age=604800 \(7 days\)/);
  assert.match(c.text, /up to 24 hours/);
  assert.equal(r.warnings + r.blockers, 0);
  assert.match(textOf(r), /INFO +robots\.txt is sent with/);
  assert.match(textOf(r), /Everything checked is fine/);
  for (const cc of ["max-age=86400", "s-maxage=604800", "no-cache"]) {
    r = await cached(cc);
    assert.ok(!r.checks.some(c => c.id === "robots-cache"), cc);
  }
});

test("deploy-check --format github turns blockers, warnings and information into annotations", async () => {
  const r = {
    site: SITE,
    seconds: 1,
    blockers: 1,
    warnings: 1,
    checks: [
      { id: "home", state: "ok", text: "The home page answers 200." },
      { id: "noindex", state: "blocker", text: "The home page is noindex: x." },
      { id: "canonical", state: "warning", text: "No canonical, 50%." },
      { id: "robots-cache", state: "info", text: "Cached." },
    ],
    searchConsole: { state: "warning", text: "Clicks fell.", notes: [] },
  };
  const lines = textOf(r, "github").split("\n");
  assert.ok(lines.includes("  OK       The home page answers 200."), lines.join("\n"));
  assert.ok(lines.includes("::error title=Deploy check (noindex)::The home page is noindex: x."));
  assert.ok(lines.includes("::warning title=Deploy check (canonical)::No canonical, 50%25."));
  assert.ok(lines.includes("::notice title=Deploy check (robots-cache)::Cached."));
  assert.ok(lines.includes("::warning title=Deploy check (Search Console)::Clicks fell."));
  assert.doesNotMatch(textOf(r), /^::/m);
  const cli = join(SCRIPTS, "deploy-check.mjs");
  for (const bad of [
    ["--format", "github", "--json"],
    ["--format", "xml"],
  ])
    await assert.rejects(
      node([cli, "--site", SITE, ...bad], { cwd: tmp() }),
      e => e.code === 2 && /--format/.test(e.stderr),
      bad.join(" "),
    );
});

test("deploy-check reads robots meta tags only outside comments and scripts", async () => {
  let c = await checkOf(home('<!-- <meta name="robots" content="noindex"> -->'), "noindex");
  assert.equal(c.state, "ok", c.text);
  c = await checkOf(home('<script>var t = \'<meta name="robots" content="noindex">\';</script>'), "noindex");
  assert.equal(c.state, "ok", c.text);
  c = await checkOf(home('<meta name="robots"\n  content="noindex">'), "noindex");
  assert.equal(c.state, "blocker");
  assert.doesNotMatch(c.text, /\n/, "the quoted tag stays on one line");
});

test("deploy-check reads a robots.txt past 5 redirects as no rules, as Google does, not as a blocker", async () => {
  const hops = Object.fromEntries(
    ["/robots.txt", "/r1", "/r2", "/r3", "/r4", "/r5"].map((p, i) => [p, [301, "", { location: `/r${i + 1}` }]]),
  );
  const c = await checkOf({ ...home(), ...hops, "/r6": ROBOTS }, "robots");
  assert.equal(c.state, "warning", c.text);
  assert.match(c.text, /redirects more than 5 times.*no rules/);
});

test("deploy-check judges the staging copy's robots.txt as Googlebot reads it", async () => {
  const fetchFn = async url => {
    const u = new URL(url);
    if (u.host === "staging.test")
      return u.pathname === "/robots.txt"
        ? new Response("User-agent: *\nDisalow: /\n", { headers: { "content-type": "text/plain" } })
        : new Response("<html><head></head><body>Copy</body></html>", { headers: { "content-type": "text/html" } });
    return web(home())(url);
  };
  const c = (await deployCheck(SITE, { fetchFn, staging: "http://staging.test" })).checks.find(x => x.id === "staging");
  assert.match(c.text, /robots\.txt blocks Googlebot/, c.text);
});

test("a firewall's bot challenge or block page is a warning to check, not a blocker or a noindex", async () => {
  const wall =
    '<!doctype html><html><head><title>Just a moment...</title><meta name="robots" content="noindex,nofollow"></head><body><script>window._cf_chl_opt={}</script></body></html>';
  for (const [routes, by] of [
    [{ "/": [403, wall, { "cf-mitigated": "challenge" }], "/robots.txt": ROBOTS }, /Cloudflare's bot challenge/],
    [{ "/": [200, wall], "/robots.txt": ROBOTS }, /Cloudflare's bot challenge/],
    [{ "/": [403, "<p>Error 1020 Access denied</p>", { "cf-ray": "1" }], "/robots.txt": ROBOTS }, /Error 1020/],
  ]) {
    const r = await run(routes),
      c = id => r.checks.find(c => c.id === id);
    assert.equal(c("home").state, "warning", c("home").text);
    assert.match(c("home").text, by);
    assert.equal(c("noindex").state, "skipped", "the challenge's own noindex isn't the site's");
    assert.ok(!r.checks.some(c => c.state === "blocker"), JSON.stringify(r.checks.filter(c => c.state === "blocker")));
  }
  const robots = await checkOf({ ...home(), "/robots.txt": [403, wall, { "cf-mitigated": "challenge" }] }, "robots");
  assert.equal(robots.state, "skipped");
  // A plain 403 is still a blocker.
  assert.equal((await checkOf({ "/": [403, "Forbidden"], "/robots.txt": ROBOTS }, "home")).state, "blocker");
});
