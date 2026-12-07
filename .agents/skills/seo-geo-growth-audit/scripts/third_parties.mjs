#!/usr/bin/env node
// @ts-check
// third_parties.mjs: the outside hosts each sampled page asks for, read in the engine's guarded Chrome.
//
// Usage: node third_parties.mjs --site URL --out-dir DIR --budget N [--local]
//
// Samples up to MAX_PAGES indexable pages from DIR/seo-crawl.json (the home page first), loads each in a fresh
// isolated tab, and records every request the page makes to a host outside the site's www/apex pair, with its
// resource type, before the request goes out. Requests to analytics and ads hosts, and the site's own analytics
// proxy paths, are recorded and then refused (engine lib/analytics-block.mjs), so the audit is never counted as a
// visit; a host that only a refused script would have loaded next is therefore not seen. --local (a loopback site)
// refuses every request off the loopback host after recording it, so nothing outside the machine is contacted.
// Writes DIR/third-parties.json with a `coverage` list (AA-30); each page loaded goes to DIR/addresses.txt.
// Exit 0 when it ran, 2 on a usage error.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import { findBrowser, openSession } from "../engine/checks/render.mjs";
import { isAnalyticsRequest } from "../engine/lib/analytics-block.mjs";

const MAX_PAGES = 10;
const LOAD_MS = 30000;
const SETTLE_MS = 3000;
const LOOPBACK = /^(localhost|127(\.\d{1,3}){3}|\[?::1\]?)$/i;
const pairOf = host => host.toLowerCase().replace(/^www\./, "");

function usage(msg) {
  process.stderr.write(`third_parties.mjs: ${msg}\nUsage: node third_parties.mjs --site URL --out-dir DIR --budget N [--local]\n`);
  process.exit(2);
}

/** Up to n indexable pages from the crawl (its `pages` are the HTML pages it read), the home page first. */
export function samplePages(crawl, site, n) {
  const pages = (Array.isArray(crawl?.pages) ? crawl.pages : []).filter(
    p => p && typeof p.url === "string" && p.status === 200 && !p.noindex,
  );
  const home = new URL("/", site).href;
  const urls = [...new Set([home, ...pages.map(p => p.url)])];
  return urls.slice(0, n);
}

async function loadOne(session, url, siteOrigin, local) {
  const page = await session.newPage({ isolated: true });
  const seen = new Map();
  const pair = pairOf(new URL(siteOrigin).hostname);
  try {
    page.on("Fetch.requestPaused", ({ requestId, request, resourceType }) => {
      let u;
      try {
        u = new URL(request.url);
      } catch {
        return void page.send("Fetch.continueRequest", { requestId }).catch(() => {});
      }
      const web = /^(https?|wss?):$/.test(u.protocol);
      const outside = web && pairOf(u.hostname) !== pair;
      const analytics = isAnalyticsRequest(request.url, siteOrigin, resourceType);
      if (outside) {
        const row = seen.get(u.hostname) || { host: u.hostname, requests: 0, types: new Set(), refused: false };
        row.requests++;
        row.types.add(resourceType);
        row.refused ||= analytics || local;
        seen.set(u.hostname, row);
      }
      const refuse = analytics || (local && outside && !LOOPBACK.test(u.hostname));
      (refuse ? Promise.resolve(null) : web ? session.checkAddress(u.hostname) : Promise.resolve(true))
        .then(ok =>
          page.send(
            ok ? "Fetch.continueRequest" : "Fetch.failRequest",
            ok ? { requestId } : { requestId, errorReason: "BlockedByClient" },
          ),
        )
        .catch(() => {});
    });
    await page.send("Fetch.enable", { patterns: [{ urlPattern: "*" }] });
    await page.send("Page.enable");
    const loaded = new Promise(ok => page.on("Page.loadEventFired", ok));
    const nav = await page.send("Page.navigate", { url });
    if (nav.errorText) return { url, error: nav.errorText, hosts: [] };
    const timedOut = await Promise.race([
      loaded.then(() => false),
      new Promise(ok => setTimeout(ok, LOAD_MS, true)),
    ]);
    await new Promise(ok => setTimeout(ok, SETTLE_MS));
    const hosts = [...seen.values()]
      .map(r => ({ ...r, types: [...r.types].sort() }))
      .sort((a, b) => a.host.localeCompare(b.host));
    return { url, ...(timedOut ? { note: `no load event within ${LOAD_MS / 1000} s; hosts seen so far` } : {}), hosts };
  } finally {
    await page.close().catch(() => {});
  }
}

async function main() {
  let args;
  try {
    ({ values: args } = parseArgs({
      options: {
        site: { type: "string" },
        "out-dir": { type: "string" },
        budget: { type: "string" },
        local: { type: "boolean", default: false },
      },
    }));
  } catch (e) {
    usage(e.message);
  }
  const outDir = args["out-dir"];
  if (!args.site || !URL.canParse(args.site) || !outDir || !existsSync(outDir)) usage("--site and an existing --out-dir");
  const site = new URL(args.site),
    budget = Number(args.budget ?? MAX_PAGES);
  const out = join(outDir, "third-parties.json"),
    crawlFile = join(outDir, "seo-crawl.json");
  const crawl = existsSync(crawlFile) ? JSON.parse(readFileSync(crawlFile, "utf8")) : null;
  const urls = samplePages(crawl, site.href, Math.max(0, Math.min(MAX_PAGES, budget)));
  const command = `node third_parties.mjs --site ${site.href}${args.local ? " --local" : ""}`;
  let browser = null,
    why = "no Chrome, Edge or Chromium found";
  try {
    browser = findBrowser();
  } catch (e) {
    why = String(e.message || e);
  }
  if (!browser) {
    const coverage = [
      {
        check: "AA-30",
        source: "probe:third-parties",
        state: "not-obtained",
        tried: [`\`${command}\` — ${why}`],
        needs: "operator: Chrome installed, or CHROME_PATH naming a Chromium build",
      },
    ];
    writeFileSync(out, JSON.stringify({ site: site.href, pages: [], coverage }, null, 2) + "\n");
    return;
  }
  const session = await openSession(browser, site.href);
  const pages = [];
  try {
    for (const url of urls) {
      appendFileSync(join(outDir, "addresses.txt"), url + "\n");
      pages.push(await loadOne(session, url, site.origin, args.local).catch(e => ({ url, error: String(e.message || e), hosts: [] })));
    }
  } finally {
    await session.close();
  }
  const read = pages.filter(p => !p.error);
  const coverage = read.length
    ? [
        {
          check: "AA-30",
          source: "probe:third-parties",
          state: "ran",
          evidence: `third-parties.json#/pages (${read.length} page(s) loaded)`,
        },
      ]
    : [
        {
          check: "AA-30",
          source: "probe:third-parties",
          state: "not-obtained",
          tried: [`\`${command}\` — ${pages[0]?.error || "no page to load: the crawl listed none"}`],
          needs: "vantage: the site answering this machine's browser",
        },
      ];
  writeFileSync(out, JSON.stringify({ site: site.href, local: args.local, pages, coverage }, null, 2) + "\n");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
