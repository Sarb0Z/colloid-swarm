// @ts-check
// Public-origin guessing: only for a crawl of another host.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";

test("robots.txt naming localhost while the crawl runs on 127.0.0.1 doesn't make every correct URL a finding", async () => {
  const dir = tmp(),
    out = join(tmp(), "c.json");
  const server = await serve(dir);
  const origin = server.url,
    alias = origin.replace("127.0.0.1", "localhost");
  try {
    const page = p =>
      `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Page ${p} | Acme</title>` +
      `<link rel="canonical" href="${origin}${p}"></head><body><main><h1>Page ${p}</h1>` +
      `<p>${"Plumbing help in Leeds with a written estimate first. ".repeat(10)}</p><a href="/a/">A</a></main></body></html>`;
    writeFileSync(join(dir, "index.html"), page("/"));
    const sub = join(dir, "a");
    mkdirSync(sub);
    writeFileSync(join(sub, "index.html"), page("/a/"));
    writeFileSync(join(dir, "robots.txt"), `User-agent: *\nAllow: /\nSitemap: ${alias}/sitemap.xml\n`);
    writeFileSync(
      join(dir, "sitemap.xml"),
      `<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">` +
        `<url><loc>${origin}/</loc></url><url><loc>${origin}/a/</loc></url></urlset>`,
    );
    await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", origin, "--out", out]);
  } finally {
    await server.close();
  }
  const r = JSON.parse(readFileSync(out, "utf8"));
  assert.equal(r.siteOrigin, origin, "the crawl's own origin, not the alias");
  for (const check of ["canonical-origin", "sitemap-origin"])
    assert.ok(!r.findings.some(f => f.check === check), `${check} on correct URLs`);
});
