// @ts-check
// Share images X can't show (SVG, AVIF), and Open Graph URLs that aren't absolute.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { CHECKS } from "../skills/seo-supervisor/scripts/crawl/catalog.mjs";

const O = "https://site.example";
const COPY = "Our engineers fix leaks, radiators and hot water faults across the city every day of the week. ".repeat(
  4,
);
const page = (title, og) =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>${title}</title><meta property="og:title" content="${title}">${og}<meta name="twitter:card" content="summary_large_image"></head><body><main><h1>${title}</h1><p>${COPY}</p><a href="/">Home</a> <a href="/svg/">SVG</a> <a href="/avif/">AVIF</a> <a href="/cdn/">CDN</a> <a href="/rel/">Relative</a></main></body></html>`;
const image = src => `<meta property="og:image" content="${src}">`;
const png = Buffer.alloc(33);
png.write("\x89PNG\r\n\x1a\n", 0, "latin1");
png.write("IHDR", 12, "latin1");
png.writeUInt32BE(1200, 16);
png.writeUInt32BE(630, 20);
const avif = Buffer.concat([Buffer.from("\0\0\0\x1cftypavif", "latin1"), Buffer.alloc(40)]);

test("an SVG or AVIF share image is flagged, by file name or by its bytes; og:image and og:url must be absolute", async () => {
  const dir = tmp(),
    out = join(tmp(), "crawl.json");
  const pages = {
    "": page("Boiler repairs in Leeds", image(`${O}/ok.png`) + `<meta property="og:url" content="${O}/">`),
    svg: page("Boiler servicing", image(`${O}/og.svg`)),
    avif: page("Radiator repairs", image(`${O}/og-card`)),
    cdn: page("Hot water faults", image("https://cdn.example/share.avif")),
    rel: page("Leak detection", image("/ok.png") + '<meta property="og:url" content="/rel/">'),
  };
  for (const [p, html] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), html);
  }
  writeFileSync(join(dir, "robots.txt"), "User-agent: *\nAllow: /\n");
  const site = await serve(dir, {
    files: {
      "/ok.png": { type: "image/png", body: png },
      "/og.svg": { type: "image/svg+xml", body: Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"/>') },
      "/og-card": { type: "image/avif", body: avif },
    },
  });
  try {
    await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", site.url, "--site-origin", O, "--out", out]);
  } finally {
    await site.close();
  }
  const r = JSON.parse(readFileSync(out, "utf8")),
    on = check =>
      (r.findings.find(f => f.check === check)?.evidence || []).map(e => [new URL(e.url).pathname, e.detail]).sort();
  assert.deepEqual(on("og-image-format"), [
    ["/avif/", `${O}/og-card · AVIF`],
    ["/cdn/", "https://cdn.example/share.avif · AVIF"],
    ["/svg/", `${O}/og.svg · SVG`],
  ]);
  assert.deepEqual(on("og-not-absolute"), [["/rel/", "og:image /ok.png · og:url /rel/"]]);
  for (const id of ["og-image-format", "og-not-absolute"]) assert.deepEqual(CHECKS[id].slice(0, 2), ["META-04", "low"]);
  assert.match(CHECKS["og-image-format"][3], /JPG, PNG, WEBP and GIF/);
  assert.ok(!r.findings.some(f => f.check === "og-image-broken"), "an SVG or AVIF image isn't broken");
});
