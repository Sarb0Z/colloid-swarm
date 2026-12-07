#!/usr/bin/env node
// @ts-check
// index_status.mjs: what search engines show for each of the site's hosts, read from their result pages.
//
// Usage: node index_status.mjs --site URL --out-dir DIR [--local]
//
// For each host in DIR/hosts.json (the site's own host when that file is missing), at most MAX_HOSTS (the apex and
// www first, then the hosts serving a login page, then the rest), asks Google, then Bing, then DuckDuckGo's HTML page
// for `site:<host>` in the engine's guarded Chrome: one query per engine per host. Each answer is judged as
// `results` (result URLs parsed), `none` (the engine's own no-results message), `blocked` (a challenge, CAPTCHA or
// consent page) or `unreadable` (anything else), never as "not indexed" without the engine saying so. `none` from one
// engine is evidence for that engine only. Each result page read goes to DIR/addresses.txt; each search engine is
// another site, read at most MAX_HOSTS times here. --local (a loopback site) asks nothing: a local address is in no
// index. Writes DIR/index-status.json with a `coverage` list (TS-54), host by host: ran for the hosts some engine
// answered readably; not-obtained, with each engine and its state, for each host no engine did; not-obtained for
// each host past MAX_HOSTS, never asked. Exit 0 when it ran, 2 on a usage error.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { findBrowser, openSession } from "../engine/checks/render.mjs";
import { isMain } from "../engine/lib/is-main.mjs";

const MAX_HOSTS = 10;
const LOAD_MS = 30000;
const WALL =
  /captcha|unusual traffic|are you a robot|verify you are human|not a robot|bots use duckduckgo|before you continue|consent|challenge|access denied/i;
const WALL_URL = /\/sorry\/|consent\.|\/challenge|captcha/i;
// Each engine, in the order asked: its result page for a query, and the script that reads it in the page. The script
// returns { href, title, results: [urls], count: text or null, none: whether the engine's no-results message shows,
// text }.
export const ENGINES = {
  google: {
    url: q => `https://www.google.com/search?q=${encodeURIComponent(q)}&num=50&hl=en`,
    read: `(() => ({
      href: location.href,
      title: document.title,
      results: [...document.querySelectorAll("#search a:has(h3)")].map(a => a.href),
      count: document.querySelector("#result-stats")?.textContent?.trim() || null,
      none: /did not match any documents|No results found for/i.test(document.querySelector("#topstuff, #search, #botstuff")?.innerText || ""),
      text: (document.body?.innerText || "").slice(0, 400),
    }))()`,
  },
  bing: {
    url: q => `https://www.bing.com/search?q=${encodeURIComponent(q)}&count=50&setlang=en`,
    read: `(() => ({
      href: location.href,
      title: document.title,
      results: [...document.querySelectorAll("#b_results li.b_algo h2 a")].map(a => a.href),
      count: document.querySelector(".sb_count")?.textContent?.trim() || null,
      none: !!document.querySelector("#b_results .b_no"),
      text: (document.body?.innerText || "").slice(0, 400),
    }))()`,
  },
  duckduckgo: {
    url: q => `https://html.duckduckgo.com/html/?q=${encodeURIComponent(q)}`,
    read: `(() => ({
      href: location.href,
      title: document.title,
      results: [...document.querySelectorAll("a.result__a")].map(a => a.href),
      count: null,
      none: !!document.querySelector(".no-results"),
      text: (document.body?.innerText || "").slice(0, 400),
    }))()`,
  },
};

function usage(msg) {
  process.stderr.write(`index_status.mjs: ${msg}\nUsage: node index_status.mjs --site URL --out-dir DIR [--local]\n`);
  process.exit(2);
}

/** A result link as the result's own address: Bing's /ck/a click wrapper carries it base64url-encoded in `u` after
 * an "a1" prefix, Google's /url wrapper in `q` or `url`. Anything else is returned as it is. @param {string} href */
export function unwrap(href) {
  let u;
  try {
    u = new URL(href);
  } catch {
    return href;
  }
  if (/(^|\.)bing\.com$/.test(u.hostname) && u.pathname === "/ck/a") {
    const v = u.searchParams.get("u") || "";
    if (v.startsWith("a1")) {
      const target = Buffer.from(v.slice(2), "base64url").toString("utf8");
      if (URL.canParse(target)) return target;
    }
    return href;
  }
  if (/(^|\.)google\.[a-z.]+$/.test(u.hostname) && u.pathname === "/url") {
    const target = u.searchParams.get("q") || u.searchParams.get("url");
    if (target && URL.canParse(target)) return target;
  }
  return href;
}

/** What one result page shows: results (parsed URLs), none (the engine's no-results message), blocked (a challenge,
 * CAPTCHA or consent page) or unreadable (none of these, so nothing can be said about the index). */
export function judge(seen) {
  const results = (seen.results || []).map(unwrap);
  if (results.length) return { state: "results", results, count: seen.count };
  if (seen.none) return { state: "none", count: seen.count };
  if (WALL_URL.test(seen.href || "") || WALL.test(seen.title || "") || WALL.test(seen.text || ""))
    return { state: "blocked", title: seen.title, text: (seen.text || "").slice(0, 200) };
  return { state: "unreadable", title: seen.title, text: (seen.text || "").slice(0, 200) };
}

/** The hosts to ask about, at most MAX_HOSTS: the site's host, its apex and www, then hosts.json's hosts serving a
 * login page, then the rest in hosts.json's order. */
export function orderedHosts(siteHost, listed) {
  const apex = siteHost.replace(/^www\./, "");
  const rows = Array.isArray(listed) ? listed.filter(h => typeof h?.host === "string") : [];
  const login = rows.filter(h => h.home?.login).map(h => h.host);
  return [...new Set([siteHost, apex, `www.${apex}`, ...login, ...rows.map(h => h.host)])];
}

export const hostsToAsk = (siteHost, listed) => orderedHosts(siteHost, listed).slice(0, MAX_HOSTS);

const readable = q => q.state === "results" || q.state === "none";

/** TS-54's coverage, host by host: one ran item for the hosts some engine answered readably (results or none), its
 * evidence naming each engine's states for them; one not-obtained item per host asked that no engine answered
 * readably, its tried naming each engine and its state (why: the reason an engine was never asked); one per host
 * past MAX_HOSTS, never asked. */
export function coverageByHost(queries, command, why, past) {
  const hosts = [...new Set(queries.map(q => q.host))];
  const answered = hosts.filter(h => queries.some(q => q.host === h && readable(q)));
  const items = [];
  if (answered.length) {
    const byEngine = Object.keys(ENGINES).map(engine => {
      const counts = {};
      for (const q of queries.filter(q => q.engine === engine && answered.includes(q.host)))
        counts[q.state] = (counts[q.state] || 0) + 1;
      const said = Object.entries(counts).map(([state, n]) => `${state} ${n}`);
      return `${engine}: ${said.join(", ") || "not asked"}`;
    });
    items.push({
      check: "TS-54",
      source: "probe:index-status",
      state: "ran",
      evidence: `index-status.json#/queries for ${answered.join(", ")} (${byEngine.join("; ")}; "none" is evidence for that engine only)`,
    });
  }
  for (const host of hosts.filter(h => !answered.includes(h)))
    items.push({
      check: "TS-54",
      source: "probe:index-status",
      state: "not-obtained",
      tried: Object.keys(ENGINES).map(engine => {
        const q = queries.find(q => q.host === host && q.engine === engine);
        if (!q) return `\`${command}\` → ${engine} for site:${host}: ${why || "not asked"}`;
        const what = q.state === "error" ? q.error : q.title ? `${q.state} (“${q.title}”)` : q.state;
        return `\`${command}\` → ${engine} for ${q.query}: ${what}`;
      }),
      needs: `operator: a Search Console service account (URL Inspection) to read ${host}'s index state`,
    });
  for (const host of past || [])
    items.push({
      check: "TS-54",
      source: "probe:index-status",
      state: "not-obtained",
      tried: [`\`${command}\` → site:${host} not asked: past the ${MAX_HOSTS} hosts one run asks about`],
      needs: `operator: a new task to ask the search engines about ${host}`,
    });
  return items;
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
  const ordered = orderedHosts(site.hostname, listed),
    hosts = ordered.slice(0, MAX_HOSTS);
  let browser = null,
    why = "no Chrome, Edge or Chromium found";
  try {
    browser = findBrowser();
  } catch (e) {
    why = String(e.message || e);
  }
  const queries = [];
  if (browser) {
    const session = await openSession(browser, "https://www.google.com/");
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
  } else
    for (const host of hosts)
      for (const engine of Object.keys(ENGINES)) queries.push({ host, engine, query: `site:${host}`, state: "error", error: why });
  const past = ordered.slice(MAX_HOSTS);
  const coverage = coverageByHost(queries, command, null, past);
  writeFileSync(out, JSON.stringify({ site: site.href, hosts, notAsked: past, queries, coverage }, null, 2) + "\n");
}

if (isMain(import.meta.url)) await main();
