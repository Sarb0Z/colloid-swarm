#!/usr/bin/env node
// @ts-check
// third_parties.mjs: the outside hosts each sampled page asks for, read in the engine's guarded Chrome.
//
// Usage: node third_parties.mjs --site URL --out-dir DIR --budget N [--page URL ...] [--local]
//
// Samples up to MAX_PAGES pages: each --page URL on the site (the profile's lead pages), then the crawl's pages that
// carry a form, then the home page, then the rest of DIR/seo-crawl.json's indexable pages. The crawl records no forms,
// so the first FORM_SCAN crawled pages are read once over plain HTTP (no scripts run) and searched for `<form`. Each
// sampled page loads in a fresh isolated tab, and every request to a host outside the site's www/apex pair is recorded
// with its resource type and the frame that made it, before the request goes out. Cross-site iframes run in their own
// process, so the tab auto-attaches to each one (and to theirs) and records their requests the same way. Requests to
// analytics and ads hosts, and the site's own analytics proxy paths, are recorded and then refused (engine
// lib/analytics-block.mjs), so the audit is never counted as a visit; a host that only a refused script would have
// loaded next is therefore not seen. --local (a loopback site) refuses every request off the loopback host after
// recording it, so nothing outside the machine is contacted. --budget is the own-site pages left; with none left the
// probe reads nothing and AA-30 is not-obtained. Writes DIR/third-parties.json with a `coverage` list (AA-30); each
// page read goes to DIR/addresses.txt. Exit 0 when it ran, 2 on a usage error.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { findBrowser, openSession } from "../engine/checks/render.mjs";
import { isAnalyticsRequest } from "../engine/lib/analytics-block.mjs";
import { isMain } from "../engine/lib/is-main.mjs";

const MAX_PAGES = 10;
const FORM_SCAN = 60;
const SCAN_MS = 15000;
const SCAN_BYTES = 1024 * 1024;
const LOAD_MS = 30000;
const SETTLE_MS = 3000;
// A lead page or a page with a form waits longer after its load event: a payment or form script can load its
// vendor seconds later (a 15 s wait on a live access-request page showed js.stripe.com, which 3 s missed).
const FOCUS_SETTLE_MS = 12000;
const LOOPBACK = /^(localhost|127(\.\d{1,3}){3}|\[?::1\]?)$/i;
const FORM = /<form[\s>]/i;
const BUDGET_NEED = "operator: a new task to read past the page budget";
const pairOf = host => host.toLowerCase().replace(/^www\./, "");

function usage(msg) {
  process.stderr.write(
    `third_parties.mjs: ${msg}\nUsage: node third_parties.mjs --site URL --out-dir DIR --budget N [--page URL ...] [--local]\n`,
  );
  process.exit(2);
}

/** The crawl's indexable pages (its `pages` are the HTML pages it read), in crawl order. */
export function crawlPages(crawl) {
  return (Array.isArray(crawl?.pages) ? crawl.pages : [])
    .filter(p => p && typeof p.url === "string" && p.status === 200 && !p.noindex)
    .map(p => p.url);
}

/** Up to n pages: the lead pages given, then the crawl's pages with a form, then the home page, then the rest. */
export function samplePages(crawl, site, n, leadPages, withForm) {
  const pages = crawlPages(crawl);
  const home = new URL("/", site).href;
  return [...new Set([...leadPages, ...pages.filter(u => withForm.has(u)), home, ...pages])].slice(0, n);
}

/** The pages among urls whose HTML has a form, read once each without scripts or redirects. Real effect: GETs. */
async function pagesWithForm(urls, log) {
  const found = new Set();
  for (const url of urls) {
    log(url);
    try {
      const res = await fetch(url, { redirect: "manual", signal: AbortSignal.timeout(SCAN_MS) });
      if (res.status !== 200 || !/html/i.test(res.headers.get("content-type") || "")) {
        await res.body?.cancel();
        continue;
      }
      const reader = res.body?.getReader();
      let html = "";
      while (reader && html.length < SCAN_BYTES) {
        const { done, value } = await reader.read();
        if (done) break;
        html += Buffer.from(value).toString("utf8");
      }
      await reader?.cancel();
      if (FORM.test(html)) found.add(url);
    } catch (e) {
      process.stderr.write(`third_parties.mjs: form scan of ${url}: ${e.message || e}\n`);
    }
  }
  return found;
}

/** Record and gate every request of one target (the tab, or an iframe attached under it), and attach to the iframes it
 * opens in turn. frameUrl: the target's own address, for requests whose frame never navigated in view. */
async function watchTarget(page, target, frameUrl, ctx) {
  const frames = new Map();
  target.on("Page.frameNavigated", ({ frame }) => frames.set(frame.id, frame.url));
  target.on("Fetch.requestPaused", ({ requestId, request, resourceType, frameId }) => {
    let u;
    try {
      u = new URL(request.url);
    } catch {
      return void target.send("Fetch.continueRequest", { requestId }).catch(e => ctx.notes.push(String(e.message || e)));
    }
    const web = /^(https?|wss?):$/.test(u.protocol);
    const outside = web && pairOf(u.hostname) !== ctx.pair;
    const analytics = isAnalyticsRequest(request.url, ctx.siteOrigin, resourceType);
    if (outside) {
      const row = ctx.seen.get(u.hostname) || { host: u.hostname, requests: 0, types: new Set(), frames: new Set(), refused: false };
      row.requests++;
      row.types.add(resourceType);
      row.frames.add(frames.get(frameId) || frameUrl);
      row.refused ||= analytics || ctx.local;
      ctx.seen.set(u.hostname, row);
    }
    const refuse = analytics || (ctx.local && outside && !LOOPBACK.test(u.hostname));
    (refuse ? Promise.resolve(null) : web ? ctx.checkAddress(u.hostname) : Promise.resolve(true))
      .then(ok =>
        target.send(
          ok ? "Fetch.continueRequest" : "Fetch.failRequest",
          ok ? { requestId } : { requestId, errorReason: "BlockedByClient" },
        ),
      )
      .catch(e => ctx.notes.push(`a request to ${u.hostname} was not resumed: ${e.message || e}`));
  });
  target.on("Target.attachedToTarget", ({ sessionId, targetInfo }) => {
    const child = page.child(sessionId);
    const setup =
      targetInfo.type === "iframe" ? watchTarget(page, child, targetInfo.url, ctx) : Promise.resolve();
    setup
      .catch(e => ctx.notes.push(`the ${targetInfo.type} at ${targetInfo.url} was not watched: ${e.message || e}`))
      .then(() => child.send("Runtime.runIfWaitingForDebugger"))
      .catch(e => ctx.notes.push(`the ${targetInfo.type} at ${targetInfo.url} was not resumed: ${e.message || e}`));
  });
  await target.send("Fetch.enable", { patterns: [{ urlPattern: "*" }] });
  await target.send("Page.enable");
  await target.send("Target.setAutoAttach", { autoAttach: true, flatten: true, waitForDebuggerOnStart: true });
}

async function loadOne(session, url, siteOrigin, local, settleMs) {
  const page = await session.newPage({ isolated: true });
  const ctx = {
    seen: new Map(),
    notes: [],
    pair: pairOf(new URL(siteOrigin).hostname),
    siteOrigin,
    local,
    checkAddress: session.checkAddress,
  };
  try {
    await watchTarget(page, page, url, ctx);
    const loaded = new Promise(ok => page.on("Page.loadEventFired", ok));
    const nav = await page.send("Page.navigate", { url });
    if (nav.errorText) return { url, error: nav.errorText, hosts: [] };
    const timedOut = await Promise.race([
      loaded.then(() => false),
      new Promise(ok => setTimeout(ok, LOAD_MS, true)),
    ]);
    await new Promise(ok => setTimeout(ok, settleMs));
    const hosts = [...ctx.seen.values()]
      .map(r => ({ ...r, types: [...r.types].sort(), frames: [...r.frames].sort() }))
      .sort((a, b) => a.host.localeCompare(b.host));
    if (timedOut) ctx.notes.push(`no load event within ${LOAD_MS / 1000} s; hosts seen so far`);
    return { url, ...(ctx.notes.length ? { notes: ctx.notes } : {}), hosts };
  } finally {
    await page.close().catch(() => {});
  }
}

function write(out, data) {
  writeFileSync(out, JSON.stringify(data, null, 2) + "\n");
}

async function main() {
  let args;
  try {
    ({ values: args } = parseArgs({
      options: {
        site: { type: "string" },
        "out-dir": { type: "string" },
        budget: { type: "string" },
        page: { type: "string", multiple: true, default: [] },
        local: { type: "boolean", default: false },
      },
    }));
  } catch (e) {
    usage(e.message);
  }
  const outDir = args["out-dir"];
  if (!args.site || !URL.canParse(args.site) || !outDir || !existsSync(outDir)) usage("--site and an existing --out-dir");
  const budget = Number(args.budget);
  if (!Number.isInteger(budget) || budget < 0) usage("--budget is the own-site pages left, a whole number");
  const site = new URL(args.site),
    pair = pairOf(site.hostname);
  const onSite = u => URL.canParse(u, site) && pairOf(new URL(u, site).hostname) === pair;
  const leadPages = args.page.filter(onSite).map(u => new URL(u, site).href);
  const out = join(outDir, "third-parties.json"),
    crawlFile = join(outDir, "seo-crawl.json");
  const command = `node third_parties.mjs --site ${site.href}${args.local ? " --local" : ""}`;
  const base = { site: site.href, local: args.local, leadPages, ignoredPages: args.page.filter(u => !onSite(u)) };
  const notObtained = (why, needs) => [
    { check: "AA-30", source: "probe:third-parties", state: "not-obtained", tried: [`\`${command}\` → ${why}`], needs },
  ];
  if (budget === 0) {
    write(out, { ...base, pages: [], coverage: notObtained("not read: the own-site page budget is spent (--budget 0)", BUDGET_NEED) });
    return;
  }
  let browser = null,
    why = "no Chrome, Edge or Chromium found";
  try {
    browser = findBrowser();
  } catch (e) {
    why = String(e.message || e);
  }
  if (!browser) {
    write(out, { ...base, pages: [], coverage: notObtained(why, "operator: Chrome installed, or CHROME_PATH naming a Chromium build") });
    return;
  }
  const log = url => appendFileSync(join(outDir, "addresses.txt"), url + "\n");
  const crawl = existsSync(crawlFile) ? JSON.parse(readFileSync(crawlFile, "utf8")) : null;
  const scanned = crawlPages(crawl).filter(onSite).slice(0, FORM_SCAN);
  const withForm = await pagesWithForm(scanned, log);
  const urls = samplePages(crawl, site.href, Math.min(MAX_PAGES, budget), leadPages, withForm);
  const session = await openSession(browser, site.href);
  const pages = [];
  try {
    for (const url of urls) {
      log(url);
      const settle = withForm.has(url) || leadPages.includes(url) ? FOCUS_SETTLE_MS : SETTLE_MS;
      const got = await loadOne(session, url, site.origin, args.local, settle).catch(e => ({ url, error: String(e.message || e), hosts: [] }));
      pages.push({ ...got, form: withForm.has(url), lead: leadPages.includes(url) });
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
          evidence: `third-parties.json#/pages (${read.length} page(s) loaded, ${read.filter(p => p.form).length} with a form)`,
        },
      ]
    : notObtained(pages[0]?.error || "no page to load: the crawl listed none", "vantage: the site answering this machine's browser");
  write(out, { ...base, formScan: { read: scanned.length, withForm: [...withForm] }, pages, coverage });
}

if (isMain(import.meta.url)) await main();
