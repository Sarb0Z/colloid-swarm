// What a crawl sees the server and pages hand visitors: error traces, maintenance answers, redirects whose target
// says otherwise, a viewport that stops zooming and an og:type the Open Graph protocol doesn't define.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { errorTraceOf } from "../skills/seo-supervisor/scripts/checks/serving.mjs";

const page = (title, body = "", head = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>${title}</title>${head}</head><body><h1>${title}</h1>${body}</body></html>`;

test("error traces: the usual server and framework traces, never code samples in pre or code", () => {
  assert.equal(
    errorTraceOf('<p>Traceback (most recent call last):<br> File "/app/x.py", line 4</p>'),
    "a Python traceback",
  );
  assert.equal(
    errorTraceOf("<div><b>Fatal error</b>: Uncaught Error in /var/www/a.php on line 12</div>"),
    "a PHP error",
  );
  assert.equal(errorTraceOf("<p>SQLSTATE[42S02]: Base table or view not found</p>"), "a database error");
  assert.equal(errorTraceOf("<h1>Server Error in '/' Application.</h1>"), "an ASP.NET error page");
  assert.equal(
    errorTraceOf("<pre>Traceback (most recent call last):</pre><p>Here's how to read a traceback.</p>"),
    null,
  );
  assert.equal(errorTraceOf("<p>Our plumbers fix fatal errors in boilers on line 3 of the manual.</p>"), null);
});

test("serving checks from a crawl: error page, maintenance, zoom, og:type and redirect targets", async () => {
  const dir = tmp(),
    out = join(tmp(), "crawl.json");
  const pages = {
    "": page(
      "Home",
      '<a href="/err/">e</a> <a href="/soon/">s</a> <a href="/down/">d</a> <a href="/zoom/">z</a> <a href="/og/">o</a> <a href="/moved/">m</a> <a href="/hidden-move/">h</a>',
    ),
    err: page("Report", "<p>Warning: include(x.php): failed to open stream in /var/www/html/index.php on line 7</p>"),
    soon: page("We'll be back soon"),
    zoom: page(
      "Zoom",
      "",
      '<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">',
    ),
    og: page("OG", "", '<meta property="og:type" content="webpage">'),
    target: page("Target", "", '<link rel="canonical" href="https://site.example/moved/">'),
    quiet: page("Quiet", "", '<meta name="robots" content="noindex">'),
  };
  for (const [p, html] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), html);
  }
  writeFileSync(join(dir, "robots.txt"), "User-agent: *\nAllow: /\n");
  const site = await serve(dir, {
    before: (req, res) => {
      if (req.url === "/down/") return (res.writeHead(503).end("down"), true);
      if (req.url === "/moved/") return (res.writeHead(301, { Location: "/target/" }).end(), true);
      if (req.url === "/hidden-move/") return (res.writeHead(301, { Location: "/quiet/" }).end(), true);
      return false;
    },
  });
  try {
    await node([
      join(SCRIPTS, "seo-crawl.mjs"),
      "--url",
      site.url,
      "--site-origin",
      "https://site.example",
      "--out",
      out,
    ]);
  } finally {
    await site.close();
  }
  const r = JSON.parse(readFileSync(out, "utf8"));
  const at = check =>
    (r.findings.find(f => f.check === check)?.evidence || []).map(
      e => new URL(e.url).pathname + " " + (e.detail || ""),
    );
  assert.match(at("error-page-shown").join(), /\/err\/ .*PHP/);
  assert.match(at("maintenance-page").join(), /\/soon\//);
  assert.match(at("maintenance-no-retry").join(), /\/down\//);
  assert.match(at("zoom-blocked").join(), /\/zoom\/ .*user-scalable=no/);
  assert.match(at("og-type-unknown").join(), /\/og\/ .*webpage/);
  assert.match(at("redirect-canonical-loop").join(), /\/moved\/ .*\/target\//);
  assert.match(at("redirect-to-noindex").join(), /\/hidden-move\/ .*\/quiet\//);
});

test("sitemap URLs on admin, staging or draft paths that answer 200 are flagged, unless the site answers 200 to anything", async () => {
  const run = async catchAll => {
    const dir = tmp(),
      out = join(tmp(), "crawl.json");
    for (const p of ["", "staging/new-home", "blog/drafts"]) {
      mkdirSync(join(dir, p), { recursive: true });
      writeFileSync(join(dir, p, "index.html"), page(p || "Home"));
    }
    writeFileSync(join(dir, "robots.txt"), "User-agent: *\nAllow: /\nSitemap: https://site.example/sitemap.xml\n");
    const loc = p => `<url><loc>https://site.example/${p}</loc></url>`;
    const site = await serve(dir, {
      files: {
        "/sitemap.xml": {
          type: "application/xml",
          body: `<?xml version="1.0"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${loc("")}${loc("staging/new-home/")}${loc("blog/drafts/")}</urlset>`,
        },
      },
      before: (req, res) =>
        catchAll && req.url.startsWith("/seo-supervisor-")
          ? (res.writeHead(200, { "Content-Type": "text/html" }).end(page("Anything")), true)
          : false,
    });
    try {
      await node([
        join(SCRIPTS, "seo-crawl.mjs"),
        "--url",
        site.url,
        "--site-origin",
        "https://site.example",
        "--out",
        out,
      ]);
    } finally {
      await site.close();
    }
    const r = JSON.parse(readFileSync(out, "utf8"));
    return (r.findings.find(f => f.check === "sitemap-private-path")?.evidence || [])
      .map(e => new URL(e.url).pathname)
      .sort();
  };
  assert.deepEqual(await run(false), ["/blog/drafts/", "/staging/new-home/"]);
  assert.deepEqual(await run(true), [], "a site that answers 200 to any address says nothing about these");
});

test("Product markup only JavaScript adds carries Google's Shopping caveat; other late schema doesn't", async () => {
  const { renderFindings } = await import("../skills/seo-supervisor/scripts/checks/render.mjs");
  const ld = t =>
    `<script type="application/ld+json">{"@context":"https://schema.org","@type":"${t}","name":"Kettle"}</script>`;
  const html = (head = "") =>
    `<!doctype html><html><head><title>T</title>${head}</head><body><h1>Kettle</h1><p>A kettle.</p></body></html>`;
  const detail = rendered => {
    const found = [];
    renderFindings("https://x.example/k/", html(), rendered, { add: (c, u, d) => found.push([c, d]) });
    return found.find(([c]) => c === "render-adds-content")?.[1] || "";
  };
  assert.match(detail(html(ld("Product"))), /Shopping crawls less frequent and less reliable/);
  assert.doesNotMatch(detail(html(ld("Organization"))), /Shopping/);
});

test("blocked by the site's own CSP: each directive with the hosts it blocked", async () => {
  const { cspDetail, CHECKS } = await import("../skills/seo-supervisor/scripts/checks/render.mjs");
  // csp-blocks fires in the Chrome suite (test/browser/render-details.test.mjs); its words are checked here.
  assert.deepEqual(CHECKS["csp-blocks"].slice(0, 2), ["TRUST-01", "medium"]);
  assert.equal(
    cspDetail([
      ["script-src-elem", "https://www.googletagmanager.com/gtag/js?id=G-1"],
      ["script-src-elem", "https://www.googletagmanager.com/gtm.js"],
      ["img-src", "https://cdn.example.net/a.png"],
      ["script-src-elem", "inline"],
    ]),
    "script-src-elem blocked https://www.googletagmanager.com, inline; img-src blocked https://cdn.example.net",
  );
});
