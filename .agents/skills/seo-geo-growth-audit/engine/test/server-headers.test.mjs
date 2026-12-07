// @ts-check
// Compression and cache validators on the HTML a staging or live server sends.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { SCRIPTS, node, tmp } from "./helpers.mjs";

const COPY = "Our engineers repair boilers, radiators and leaking pipes across Leeds with a written estimate first. ";
const page = (title, links = "", repeat = 120) =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title></head><body><main><h1>${title}</h1><p>${COPY.repeat(repeat)}</p>${links}</main></body></html>`;
// /: compressed with an ETag. /plain/: 12 KB sent as is, with a Last-Modified. /small/: under 10 KB, no validator.
// /cf/: no validator, through Cloudflare.
const PAGES = {
  "/": [
    page("Boiler repairs in Leeds", '<a href="/plain/">Plain</a> <a href="/small/">Small</a> <a href="/cf/">CF</a>'),
    { ETag: '"a1"' },
  ],
  "/plain/": [page("Boiler servicing"), { "Last-Modified": "Mon, 23 Nov 2026 10:00:00 GMT" }],
  "/small/": [page("Radiator repairs", "", 5), {}],
  "/cf/": [page("Hot water faults", "", 5), { "cf-ray": "8e1f2a3b4c5d6e7f-LHR", Server: "cloudflare" }],
};

// conditional: "ignore" sends the page again, "honour" answers 304, "change" sends a new ETag each time.
async function crawl(t, host, conditional = "ignore") {
  let askedGzip = false,
    n = 0;
  const server = createServer((req, res) => {
    const path = new URL(req.url || "/", "http://x").pathname;
    let [html, headers] = PAGES[path] || [];
    if (!html) return res.writeHead(404, { "Content-Type": "text/plain" }).end("Not found");
    if (path === "/" && conditional === "change") headers = { ETag: `"a${++n}"` };
    if (path === "/" && conditional === "honour" && req.headers["if-none-match"] === headers.ETag)
      return res.writeHead(304, { ETag: headers.ETag }).end();
    const gzip = path === "/" && /gzip/.test(String(req.headers["accept-encoding"]));
    askedGzip ||= gzip;
    res
      .writeHead(200, {
        "Content-Type": "text/html; charset=utf-8",
        ...headers,
        ...(gzip ? { "Content-Encoding": "gzip" } : {}),
      })
      .end(gzip ? gzipSync(html) : html);
  });
  try {
    await new Promise((ok, fail) => server.once("error", fail).listen(0, host, () => ok(null)));
  } catch {
    t.skip(`${host} isn't available here`);
    return null;
  }
  const out = join(tmp(), "crawl.json");
  try {
    const { port } = /** @type {import("node:net").AddressInfo} */ (server.address());
    await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", `http://${host}:${port}`, "--out", out]);
  } finally {
    await new Promise(ok => server.close(ok));
  }
  return { askedGzip, ...JSON.parse(readFileSync(out, "utf8")) };
}
const paths = (r, key) =>
  (r.findings.find(f => f.check === key)?.evidence || []).map(e => new URL(e.url).pathname).sort();

test("on a staging or live server, HTML of 10 KB or more sent uncompressed and HTML with no ETag or Last-Modified are flagged", async t => {
  const r = await crawl(t, "127.0.0.2");
  if (!r) return;
  assert.ok(r.askedGzip, "the crawler asks for compression, and / answers gzipped");
  assert.deepEqual(paths(r, "html-uncompressed"), ["/plain/"]);
  assert.deepEqual(paths(r, "html-no-validators"), ["/cf/", "/small/"]);
  const [gz, val, no304] = ["html-uncompressed", "html-no-validators", "html-no-304"].map(k =>
    r.findings.find(f => f.check === k),
  );
  assert.deepEqual([gz.rule, gz.severity, val.rule, val.severity], ["PERF-06", "low", "CRAWL-12", "low"]);
  assert.match(gz.evidence[0].detail, /^\d+ KB, with no Content-Encoding$/);
  assert.match(gz.why, /our own/);
  assert.match(val.why, /ETag/);
  assert.deepEqual(val.evidence.map(e => [new URL(e.url).pathname, e.detail ?? null]).sort(), [
    ["/cf/", "served through Cloudflare, which drops an ETag when one of its features changes the page"],
    ["/small/", null],
  ]);
  assert.match(val.fix, /Respect Strong ETags/);
  assert.deepEqual([no304?.rule, no304?.severity, no304?.count], ["CRAWL-12", "low", 1]);
  assert.deepEqual(
    no304.evidence.map(e => [new URL(e.url).pathname, e.detail]),
    [["/", 'asked with If-None-Match: "a1", it sent the whole page again (200) instead of 304 Not Modified']],
    "one conditional request, to the first page with a validator",
  );
});

test("a staging or live server that answers the conditional request with 304 gets a note; one whose ETag changes on every request is flagged", async t => {
  const ok = await crawl(t, "127.0.0.2", "honour");
  if (!ok) return;
  assert.ok(!ok.findings.some(f => f.check === "html-no-304"));
  assert.ok(
    ok.notes.some(n => /^A conditional request for ".*\/" \(If-None-Match\) got 304 Not Modified/.test(n)),
    ok.notes.join("\n"),
  );
  const changed = await crawl(t, "127.0.0.2", "change");
  assert.match(
    changed?.findings.find(f => f.check === "html-no-304")?.evidence[0].detail ?? "",
    /^the ETag changed between two requests \("a\d+" → "a\d+"\), so it can never match/,
  );
});

test("a local dev server's missing compression and validators aren't flagged: production often adds them", async t => {
  const r = await crawl(t, "127.0.0.1");
  if (!r) return;
  for (const key of ["html-uncompressed", "html-no-validators", "html-no-304"])
    assert.deepEqual(paths(r, key), [], key);
  assert.ok(!r.notes.some(n => /conditional request/.test(n)), "nor is a conditional request sent");
});
