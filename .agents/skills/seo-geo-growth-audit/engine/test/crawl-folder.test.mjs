// @ts-check
import { test } from "node:test";
import assert from "node:assert/strict";
import { request } from "node:http";
import { mkdirSync, readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { serveFolder } from "../skills/seo-supervisor/scripts/crawl/folder.mjs";

const page = (title, body = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title></head><body><main><h1>${title}</h1>${body}</main></body></html>`;
// A build folder inside a parent that holds a file the server must never hand out.
function build(files) {
  const parent = tmp(),
    dir = join(parent, "out");
  writeFileSync(join(parent, "secret.txt"), "TOP SECRET");
  for (const [p, body] of Object.entries(files)) {
    mkdirSync(join(dir, p, ".."), { recursive: true });
    writeFileSync(join(dir, p), body);
  }
  return dir;
}
// The path is sent as written: fetch() would resolve the dot segments first.
const raw = (origin, path, method = "GET") =>
  new Promise((ok, fail) => {
    const u = new URL(origin);
    request({ host: u.hostname, port: u.port, path, method }, res => {
      let body = "";
      res.on("data", c => (body += c)).on("end", () => ok({ status: res.statusCode, headers: res.headers, body }));
    })
      .on("error", fail)
      .end();
  });

test("the folder server answers like a static host, and never outside the folder", async t => {
  const dir = build({
    "index.html": page("Home"),
    "about/index.html": page("About"),
    "contact.html": page("Contact"),
    "404.html": page("Not found"),
    "style.css": "body{}",
    "sitemap.xml": "<urlset/>",
  });
  try {
    symlinkSync(join(dir, "..", "secret.txt"), join(dir, "linked.txt"));
  } catch {} // creating links needs extra rights on Windows
  const site = await serveFolder(dir);
  t.after(() => site.close());
  const get = async (path, method) => raw(site.origin, path, method);
  assert.match(site.origin, /^http:\/\/127\.0\.0\.1:\d+$/);
  const home = await get("/");
  assert.equal(home.status, 200);
  assert.equal(home.headers["content-type"], "text/html; charset=utf-8");
  assert.match(home.body, /<title>Home</);
  const dirNoSlash = await get("/about?x=1");
  assert.deepEqual([dirNoSlash.status, dirNoSlash.headers.location], [301, "/about/?x=1"]);
  assert.match((await get("/about/")).body, /About/);
  assert.match((await get("/contact")).body, /Contact/, "an address without .html finds the .html file");
  assert.equal((await get("/style.css")).headers["content-type"], "text/css; charset=utf-8");
  assert.equal((await get("/sitemap.xml")).headers["content-type"], "application/xml");
  const missing = await get("/no-such-page/");
  assert.deepEqual([missing.status, /Not found/.test(missing.body)], [404, true], "the folder's own 404 page");
  for (const path of ["/../secret.txt", "/%2e%2e/secret.txt", "/..%2fsecret.txt", "/..%5csecret.txt", "/linked.txt"]) {
    const r = await get(path);
    assert.equal(r.status, 404, path);
    assert.doesNotMatch(r.body, /TOP SECRET/, path);
  }
  const head = await get("/", "HEAD");
  assert.deepEqual([head.status, head.body], [200, ""]);
  assert.equal((await get("/", "POST")).status, 405);
});

test("--dir crawls the folder and lists the server's part as not checked", async () => {
  const dir = build({
    "index.html": page("Home", '<a href="/about/">About us</a> <a href="/contact">Contact us</a>'),
    "about/index.html": page("About", '<a href="/">Home</a>'),
    "contact.html": page("Contact", '<a href="/">Home</a>'),
    "robots.txt": "User-agent: *\nAllow: /\n",
  });
  const out = join(tmp(), "crawl.json");
  const { stdout } = await node([
    join(SCRIPTS, "seo-crawl.mjs"),
    "--dir",
    dir,
    "--site-origin",
    "https://www.example.com",
    "--out",
    out,
  ]);
  const r = JSON.parse(readFileSync(out, "utf8"));
  assert.match(r.startUrl, /^http:\/\/127\.0\.0\.1:\d+\/$/);
  assert.deepEqual(r.pages.map(p => new URL(p.url).pathname).sort(), ["/", "/about/", "/contact"]);
  assert.ok(
    r.notes.some(n => /Crawled the build folder “out”/.test(n)),
    r.notes.join("\n"),
  );
  assert.match(stdout, /wrote /);
  // A folder server sends no security headers; a host usually adds them.
  for (const check of ["sec-headers", "csp-weak", "no-hsts"])
    assert.ok(!r.findings.some(f => f.check === check), `${check} isn't the folder's to judge`);
  const areas = r.notChecked.map(n => n.area);
  for (const re of [/^TRUST-01 Security headers/, /^CRAWL-05 /, /^CRAWL-08 /, /^URL-02 /, /^TRUST-07 /, /^URL-03 /])
    assert.ok(
      areas.some(a => re.test(a)),
      `${re}: ${areas.join(" | ")}`,
    );
  for (const rule of ["TRUST-07", "URL-03"])
    assert.match(r.notChecked.find(n => n.rule === rule).reason, /build folder/);
  const passed = new Set(r.passed.map(p => p.rule));
  assert.deepEqual(
    r.notChecked.filter(n => passed.has(n.rule)).map(n => n.rule),
    [],
    "a rule is passed or not checked, never both",
  );
});

test("--dir needs a folder and stands in for --url and the live checks", async () => {
  const dir = build({ "index.html": page("Home") });
  for (const [args, re] of [
    [["--dir", dir, "--url", "http://localhost:3000"], /--dir or --url, not both/],
    [["--dir", join(dir, "nope")], /--dir needs a folder/],
    [["--dir", join(dir, "index.html")], /--dir needs a folder/],
    [["--dir", dir, "--check-live"], /--check-live checks the live site/],
    [["--dir", dir, "--urls", "old.txt"], /--urls tests redirects/],
    [["--dir", dir, "--redirect-rules", "_redirects"], /--redirect-rules tests redirects/],
  ]) {
    const e = await node([join(SCRIPTS, "seo-crawl.mjs"), ...args, "--out", join(tmp(), "c.json")]).catch(x => x);
    assert.equal(e.code, 2, args.join(" "));
    assert.match(e.stderr, re);
  }
});
