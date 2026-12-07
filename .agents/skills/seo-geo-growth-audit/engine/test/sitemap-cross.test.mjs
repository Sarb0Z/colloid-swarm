// A sitemap may list another host's URLs when that host's robots.txt names the sitemap (sitemaps.org cross-submits).
import { test } from "node:test";
import assert from "node:assert/strict";
import { crossDeclared } from "../skills/seo-supervisor/scripts/checks/sitemap.mjs";

test("sitemap-origin: a host of the same site whose robots.txt names the sitemap may be listed; others aren't asked", async () => {
  const SM = "https://www.example.com/sitemap.xml";
  const entries = [
    { loc: "https://blog.example.com/a", sitemap: SM },
    { loc: "https://blog.example.com/b", sitemap: SM },
    { loc: "https://shop.example.com/c", sitemap: SM },
    { loc: "https://example.com/d", sitemap: SM }, // the apex twin: a wrong address, never a cross-submit
    { loc: "http://www.example.com/e", sitemap: SM },
    { loc: "https://other.org/f", sitemap: SM }, // another site: asking it would contact it
  ];
  const asked = [];
  const fetchText = async url => {
    asked.push(url);
    return url === "https://blog.example.com/robots.txt"
      ? { status: 200, body: `User-agent: *\nAllow: /\nSitemap: ${SM}\n` }
      : { status: 200, body: "User-agent: *\nAllow: /\n" };
  };
  const declared = await crossDeclared({ entries, files: [{ url: SM }] }, "https://www.example.com", fetchText);
  assert.deepEqual(asked.sort(), ["https://blog.example.com/robots.txt", "https://shop.example.com/robots.txt"]);
  assert.deepEqual([...declared], ["https://blog.example.com"]);
  // A country-code second level (example.co.uk) counts as one site too.
  const uk = await crossDeclared(
    { entries: [{ loc: "https://news.example.co.uk/x" }], files: [{ url: "https://www.example.co.uk/s.xml" }] },
    "https://www.example.co.uk",
    async () => ({ status: 200, body: "Sitemap: https://www.example.co.uk/s.xml" }),
  );
  assert.ok(uk.has("https://news.example.co.uk"));
});
