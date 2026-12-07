#!/usr/bin/env node
// @ts-check
// index_status.mjs: what search engines show for each of the site's hosts, read from their result pages.
//
// Usage: node index_status.mjs --site URL --out-dir DIR --budget N [--local]
//
// For each host in DIR/hosts.json (the site's own host when that file is missing), at most MAX_HOSTS, asks Bing and
// DuckDuckGo's HTML page for `site:<host>` in the engine's guarded Chrome, one page each, and records the result
// count Bing prints and the result URLs both list. A page that shows a challenge, a CAPTCHA or no result list at all
// is recorded as a bot wall with what it showed, never as "not indexed". Each result page read goes to
// DIR/addresses.txt; each search engine is another site, read at most 2 × MAX_HOSTS times here. --local (a loopback
// site) asks nothing: a local address is in no index. Writes DIR/index-status.json with a `coverage` list (TS-54).
// Exit 0 when it ran, 2 on a usage error.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import { findBrowser, openSession } from "../engine/checks/render.mjs";

const MAX_HOSTS = 10;
const LOAD_MS = 30000;
const WALL = /captcha|unusual traffic|are you a robot|verify you are human|challenge|access denied|blocked/i;
// Each engine: its result page for a query, and the script that reads it in the page. The script returns
// { title, results: [urls], count: text or null, list: whether the result list element exists, text }.
const ENGINES = {
  bing: {
    url: q => `https://www.bing.com/search?q=${encodeURIComponent(q)}&count=50&setlang=en`,
    read: `(() => ({
      title: document.title,
      results: [...document.querySelectorAll("#b_results li.b_algo h2 a")].map(a => a.href),
      count: document.querySelector(".sb_count")?.textContent?.trim() || null,
      list: !!document.querySelector("#b_results"),
      none: !!document.querySelector("#b_results .b_no"),
      text: (document.body?.innerText || "").slice(0, 400),
    }))()`,
  },
  duckduckgo: {
    url: q => `https://html.duckduckgo.com/html/?q=${encodeURIComponent(q)}`,
    read: `(() => ({
      title: document.title,
      results: [...document.querySelectorAll("a.result__a")].map(a => a.href),
      count: null,
      list: !!document.querySelector("#links, .results"),
      none: !!document.querySelector(".no-results"),
      text: (document.body?.innerText || "").slice(0, 400),
    }))()`,
  },
};

function usage(msg) {
  process.stderr.write(`index_status.mjs: ${msg}\nUsage: node index_status.mjs --site URL --out-dir DIR --budget N [--local]\n`);
  process.exit(2);
}

/** What one result page shows: results, none, or a wall with its evidence. */
export function judge(seen) {
  if (seen.results.length) return { state: "results", results: seen.results, count: seen.count };
  if (seen.none) return { state: "none", count: seen.count };
  if (!seen.list || WALL.test(seen.title) || WALL.test(seen.text))
    return { state: "wall", title: seen.title, text: seen.text.slice(0, 200) };
  return { state: "none", count: seen.count };
}

async function ask(session, engine, query) {
  const page = await session.newPage({ isolated: true });
  try {
    await page.send("Page.enable");
    const loaded = new Promise(ok => page.on("Page.loadEventFired", ok));
    const nav = await page.send("Page.navigate", { url: ENGINES[engine].url(query) });
    if (nav.errorText) return { state: "error", error: nav.errorText };
    await Promise.race([loaded, new Promise(ok => setTimeout(ok, LOAD_MS))]);
    const { result } = await page.send("Runtime.evaluate", { expression: ENGINES[engine].read, returnByValue: true });
    return judge(result.value);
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
    out = join(outDir, "index-status.json");
  const command = `node index_status.mjs --site ${site.href}`;
  if (args.local) {
    const evidence = `${site.hostname} is a loopback address, which no search engine indexes`;
    writeFileSync(
      out,
      JSON.stringify({ site: site.href, queries: [], coverage: [{ check: "TS-54", source: "probe:index-status", state: "not-applicable", evidence }] }, null, 2) + "\n",
    );
    return;
  }
  const hostsFile = join(outDir, "hosts.json");
  const listed = existsSync(hostsFile) ? JSON.parse(readFileSync(hostsFile, "utf8")).hosts : null;
  const hosts = [
    ...new Set([site.hostname, ...(Array.isArray(listed) ? listed.map(h => h?.host).filter(h => typeof h === "string") : [])]),
  ].slice(0, MAX_HOSTS);
  let browser = null,
    why = "no Chrome, Edge or Chromium found";
  try {
    browser = findBrowser();
  } catch (e) {
    why = String(e.message || e);
  }
  const queries = [];
  if (browser) {
    const session = await openSession(browser, "https://www.bing.com/");
    try {
      for (const host of hosts)
        for (const engine of Object.keys(ENGINES)) {
          const query = `site:${host}`;
          appendFileSync(join(outDir, "addresses.txt"), ENGINES[engine].url(query) + "\n");
          const got = await ask(session, engine, query).catch(e => ({ state: "error", error: String(e.message || e) }));
          queries.push({ host, engine, query, page: ENGINES[engine].url(query), ...got });
        }
    } finally {
      await session.close();
    }
  }
  const answered = new Set(queries.filter(q => q.state === "results" || q.state === "none").map(q => q.host));
  const walls = queries.filter(q => q.state === "wall" || q.state === "error");
  const coverage =
    browser && answered.size === hosts.length
      ? [{ check: "TS-54", source: "probe:index-status", state: "ran", evidence: `index-status.json#/queries (${hosts.length} host(s))` }]
      : [
          {
            check: "TS-54",
            source: "probe:index-status",
            state: "not-obtained",
            tried:
              browser && walls.length
                ? walls.slice(0, 4).map(q => `\`${command}\` — ${q.engine} for ${q.query}: ${q.state === "wall" ? `bot wall (“${q.title}”)` : q.error}`)
                : [`\`${command}\` — ${browser ? "no result page answered" : why}`],
            needs: "operator: a Search Console service account (URL Inspection) for the hosts no result page answered",
          },
        ];
  writeFileSync(out, JSON.stringify({ site: site.href, hosts, queries, coverage }, null, 2) + "\n");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
