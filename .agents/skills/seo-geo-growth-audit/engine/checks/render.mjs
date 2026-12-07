// @ts-check
// Renders pages in an installed Chrome or Edge and compares the result with the raw HTML. The page's own scripts,
// analytics included, run behind a guard that keeps them off private addresses.
import { execFile } from "node:child_process";
import { lookup } from "node:dns";
import { existsSync, mkdtempSync } from "node:fs";
import { createServer, request as httpRequest } from "node:http";
import { connect, isIP } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CHROME_FLAGS, containerArgs, launchChrome, ownProxyArgs, quietProfile, removeProfile } from "../lib/cdp.mjs";
import { isAnalyticsHost, isAnalyticsRequest } from "../lib/analytics-block.mjs";
import { chromeProxyArgs } from "../lib/proxy.mjs";
import { redact } from "../lib/redact.mjs";
import { installedBrowser } from "../lib/settings-dir.mjs";
import { decode as htmlDecode, jsonLdNodes, norm, stripNonContent, textOf, typesOf, wordsOf } from "../lib/html.mjs";
import { privateIp } from "./outbound.mjs";
import { hashRoutes } from "./page.mjs";
import { challengeOf } from "./challenge.mjs";

export const CHECKS = {
  // Google asks sites not to change the canonical with JavaScript, and not all bots run it.
  // https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics
  "render-changes-head": [
    "REND-06",
    "high",
    n => `JavaScript changes the canonical or robots tag on ${n} page(s)`,
    "Search engines read the raw HTML first and the rendered page later. When the two disagree, which value wins isn't predictable, and a robots or canonical change can drop a page. Google asks sites not to change the canonical with JavaScript.",
    "Output the final canonical and robots tag in the server HTML and don't change them in client code.",
  ],
  // Low: Google accepts a title or description set by JavaScript, so this matters only to crawlers that don't run it.
  "render-changes-text": [
    "REND-06",
    "low",
    n => `JavaScript changes the title, meta description or H1 on ${n} page(s)`,
    "Google runs the page's JavaScript and uses what it sets, and says setting or changing the title or meta description this way is fine. Crawlers that don't run JavaScript, most AI crawlers among them, only ever see the server's title, description and H1, so they get a different summary of the page.",
    "If the server HTML's title, description or H1 is a placeholder or out of date, output the final one in the server HTML. If both versions are fine, nothing needs to change.",
  ],
  "csp-blocks": [
    "TRUST-01",
    "medium",
    n => `${n} page(s) have parts the site's own security policy blocks`,
    "While the page loaded in Chrome, its Content-Security-Policy blocked scripts, images, frames or connections the page asks for. What it blocks never works for visitors either: analytics that never count, embeds and maps that stay blank, images that don't show.",
    "Add each blocked address to the directive that names it (for example `script-src https://www.googletagmanager.com`), or remove the code that loads it if it isn't wanted.",
  ],
  "render-adds-content": [
    "REND-01",
    "medium",
    n => `${n} page(s) get their H1, schema or many links only after JavaScript runs`,
    "Crawlers that don't run JavaScript (most AI crawlers, and Google's first pass) miss whatever only appears after rendering.",
    "Render the H1, JSON-LD and navigation links on the server; keep client JavaScript for interactivity.",
  ],
  // Google indexes the rendered HTML, so text a script takes away isn't indexed.
  // https://developers.google.com/search/docs/crawling-indexing/javascript/javascript-seo-basics
  "render-removes-text": [
    "REND-06",
    "medium",
    n => `${n} page(s) lose most of their text when JavaScript runs`,
    "The HTML the server sends holds more than twice the words the page has once its JavaScript has run, and at least 100 more (our own lines). Google indexes the page as rendered, and says that content which isn't in the rendered HTML can't be indexed, so the text a script removes or replaces counts for nothing. A framework that fails to hydrate and swaps the page for an error message or an empty shell is the usual cause. Crawlers that don't run JavaScript still read the server's text, so they and Google see different pages.",
    "Open the page with JavaScript on and compare it with View Source. Fix the script error that clears the content (the browser console usually names it), and make the client render the same content as the server.",
  ],
  // Google: use a JavaScript redirect only when a server-side or meta refresh one can't be done.
  // https://developers.google.com/search/docs/crawling-indexing/301-redirects
  "js-redirect": [
    "CRAWL-08",
    "low",
    n => `${n} page(s) redirect with JavaScript`,
    "When Chrome loaded these pages, a script sent the browser on to another address (by setting `window.location`, for example). Google says to use a JavaScript redirect only if a server-side or meta refresh redirect can't be done: it renders pages later, and if rendering fails it might never see the redirect, so the old address can stay in search and its links aren't passed on. Crawlers that don't run JavaScript never follow it.",
    'Redirect on the server or the CDN with a 301 or 308 to the final address. Where only the page itself can redirect, an instant meta refresh (`<meta http-equiv="refresh" content="0; url=…">`), which Google reads as a permanent redirect, comes next.',
  ],
};

/** Where a script sent the page: the last document navigation after the first (main-frame URLs, in order) when it
 * left that address, else null. History API and #fragment changes aren't navigations, and a reload stays put.
 * @param {string} url @param {string[]} navigated */
export function scriptRedirect(url, navigated) {
  const bare = u => u.split("#")[0],
    [first, ...later] = navigated.filter(u => /^https?:/i.test(u)).map(bare);
  const to = later.at(-1);
  return to && to !== first ? to : null;
}

// A CHROME_PATH with no file there (a typo, or a Git Bash /c/... path on Windows) throws rather than quietly running a
// browser nobody chose.
export function findBrowser(env = process.env, platform = process.platform, exists = existsSync) {
  if (env.CHROME_PATH && !exists(env.CHROME_PATH))
    throw new Error(
      `CHROME_PATH is set to “${env.CHROME_PATH}”, but there's no file there, so that browser can't start. Set it to the full path of Chrome or Edge, or unset it to use the installed one.`,
    );
  const pf = env.PROGRAMFILES ?? env.ProgramFiles,
    pf86 = env["PROGRAMFILES(X86)"] ?? env["ProgramFiles(x86)"],
    local = env.LOCALAPPDATA ?? env.LocalAppData;
  const candidates =
    {
      win32: [pf, pf86, local]
        .filter(Boolean)
        .flatMap(base => [
          `${base}\\Google\\Chrome\\Application\\chrome.exe`,
          `${base}\\Microsoft\\Edge\\Application\\msedge.exe`,
        ]),
      darwin: [
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
        "/Applications/Chromium.app/Contents/MacOS/Chromium",
      ],
      linux: [
        "/usr/bin/google-chrome",
        "/usr/bin/google-chrome-stable",
        "/usr/bin/chromium",
        "/usr/bin/chromium-browser",
        "/usr/bin/microsoft-edge",
        "/snap/bin/chromium",
      ],
    }[platform] || [];
  // Last, the browser `npx seo-supervisor --with-browser` installed in the settings folder.
  return [env.CHROME_PATH, ...candidates].find(p => p && exists(p)) || installedBrowser(env) || null;
}

// Why Chrome showed something other than the site's page, or null. Compared as is, an error page would read as a
// JavaScript title change. Newer Chrome prints "Page load failed" and dumps nothing; older ones dump an error page.
// The markers are tag attributes, which page text can't fake: the dump escapes text's "<" as "&lt;".
export function chromeError(dom, stderr = "") {
  const failed = stderr.match(/Page load failed: (net::ERR_\w+)/);
  if (failed) return failed[1];
  if (
    /<[a-z][^>]*="chrome-error:\/\/|<div\b[^>]*\bid="main-frame-error"|<body\b[^>]*\bclass="[^"]*\bneterror\b/i.test(
      dom,
    )
  )
    return dom.match(/\b(?:net::)?ERR_[A-Z_]+\b/)?.[0] || "Chrome's error page";
  return dom.trim() ? null : "an empty page";
}

// When given, guard's flags replace launchChrome's proxy flags. host ({ platform, uid, env, exists }) is for tests.
export const renderArgs = (profile, url, host = {}, guard = null) => [
  "--headless=new",
  "--disable-gpu",
  "--no-first-run",
  "--no-default-browser-check",
  "--disable-extensions",
  ...CHROME_FLAGS,
  ...containerArgs(host),
  ...(guard || ownProxyArgs(host.env)),
  `--user-data-dir=${profile}`,
  "--virtual-time-budget=5000",
  "--dump-dom",
  url,
];

// ---------- the browser guard ----------
// Page scripts must not reach private addresses or the cloud metadata service (169.254.169.254), whose answers could
// end up in the report. The site's own addresses stay open (a local build's API on another port), as does loopback
// for a local site. Every address a name resolves to is checked, so a public name for a private address is refused.
// The returned check resolves to the host's addresses, or null when the host is refused.
export async function addressCheck(siteUrl, { dns = lookup } = {}) {
  const resolve = host =>
    isIP(host)
      ? Promise.resolve([host])
      : new Promise((ok, fail) => dns(host, { all: true }, (e, list) => (e ? fail(e) : ok(list.map(a => a.address)))));
  const bare = h => h.replace(/^\[|\]$/g, "");
  const own = new Set(await resolve(bare(new URL(siteUrl).hostname)).catch(() => []));
  if ([...own].some(a => /^127\.|^::1$/.test(a))) own.add("127.0.0.1").add("::1");
  const seen = new Map();
  return host => {
    host = bare(host);
    // Local patch P1 (FORK.md): analytics and ads hosts are refused, so an audit load is never counted as a visit.
    if (isAnalyticsHost(host)) return Promise.resolve(null);
    if (!seen.has(host))
      seen.set(
        host,
        resolve(host).then(
          list => (list.length && list.every(a => own.has(a) || !privateIp(a)) ? list : null),
          () => null,
        ),
      );
    return seen.get(host);
  };
}

/** A local proxy for every request a guarded Chrome makes. It connects only to the address it checked, so a name can't
 * pass the check and then resolve elsewhere. Returns null when HTTPS_PROXY or HTTP_PROXY is set, since the guard
 * doesn't chain to another proxy; add that if the guard is needed behind a company proxy. */
export async function startGuard(siteUrl, { dns = lookup, env = process.env } = {}) {
  if (chromeProxyArgs(env).length) return null;
  const check = await addressCheck(siteUrl, { dns }),
    blocked = [],
    sockets = new Set();
  const refuse = what => {
    if (blocked.length < 100) blocked.push(what);
  };
  let closed = false; // a request still being checked when Chrome hangs up or the guard closes opens nothing
  // Node connects to the checked addresses only, trying each in turn (localhost may be ::1 or 127.0.0.1).
  const pinned = list => (name, opts, cb) =>
    opts?.all
      ? cb(
          null,
          list.map(address => ({ address, family: isIP(address) })),
        )
      : cb(null, list[0], isIP(list[0]));
  const server = createServer(async (req, res) => {
    let u, ips;
    try {
      u = new URL(req.url);
      ips = /^http:$/.test(u.protocol) && (await check(u.hostname));
    } catch {}
    if (closed || res.destroyed) return res.destroy();
    if (!ips) {
      if (u) refuse(u.href);
      res
        .writeHead(403, { "content-type": "text/plain" })
        .end("seo-supervisor: not a public address, so the browser may not load it");
      return;
    }
    const headers = { ...req.headers };
    delete headers["proxy-connection"];
    delete headers["proxy-authorization"];
    const up = httpRequest(
      {
        host: u.hostname.replace(/^\[|\]$/g, ""),
        port: u.port || 80,
        lookup: pinned(ips),
        method: req.method,
        path: u.pathname + u.search,
        headers,
        setHost: false,
      },
      r => {
        res.writeHead(r.statusCode, r.headers);
        r.pipe(res);
      },
    );
    up.on("error", () => res.destroy());
    res.on("close", () => up.destroy());
    req.pipe(up);
  });
  server.on("connect", async (req, sock, head) => {
    let target, ips, up;
    sockets.add(sock);
    sock
      .on("close", () => {
        sockets.delete(sock);
        up?.destroy();
      })
      .on("error", () => {});
    try {
      target = new URL(`http://${req.url}`);
      ips = await check(target.hostname);
    } catch {}
    if (closed || sock.destroyed) return sock.destroy();
    if (!ips) {
      refuse(req.url);
      sock.end("HTTP/1.1 403 Forbidden\r\n\r\n");
      return;
    }
    up = connect(
      { host: target.hostname.replace(/^\[|\]$/g, ""), port: Number(target.port) || 443, lookup: pinned(ips) },
      () => {
        sock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
        up.write(head);
        up.pipe(sock).on("error", () => {});
        sock.pipe(up);
      },
    );
    up.on("close", () => sock.destroy()).on("error", () => sock.destroy());
  });
  await /** @type {Promise<void>} */ (new Promise(ok => server.listen(0, "127.0.0.1", ok)));
  server.unref(); // a guard left open never keeps the process alive
  const port = /** @type {import("node:net").AddressInfo} */ (server.address()).port;
  return {
    port,
    blocked,
    // <-loopback> sends loopback and link-local (169.254.x.x) through the proxy too, and WebRTC may use UDP only
    // through it. The site goes direct so its errors stay Chrome's; update.googleapis.com goes direct to CHROME_FLAGS'
    // rule that makes it unresolvable. https://chromium.googlesource.com/chromium/src/+/HEAD/net/docs/proxy.md
    args: [
      `--proxy-server=http://127.0.0.1:${port}`,
      `--proxy-bypass-list=<-loopback>;${new URL(siteUrl).host};update.googleapis.com`,
      "--force-webrtc-ip-handling-policy=disable_non_proxied_udp",
    ],
    close: () => {
      closed = true;
      for (const s of sockets) s.destroy();
      server.closeAllConnections();
      return new Promise(ok => server.close(() => ok()));
    },
  };
}

// Service workers are off: their requests aren't the tab's, and one would serve the next load from its cache.
// WebSockets stay for Chrome's back/forward cache test. Cross-site frames and WebSockets, which the tab doesn't see,
// go through the guard's proxy instead.
const NO_SW = "delete Navigator.prototype.serviceWorker";
// What the site's own Content-Security-Policy blocks while the page loads: the directive and the blocked address, up to
// 50. https://developer.mozilla.org/en-US/docs/Web/API/SecurityPolicyViolationEvent
const CSP_WATCH =
  'window.__seoCsp = []; document.addEventListener("securitypolicyviolation", e => { if (window.__seoCsp.length < 50) window.__seoCsp.push([e.effectiveDirective, e.blockedURI]); });';
// siteOrigin: the audited site's origin, whose first-party analytics proxy paths are refused too (local patch P1).
// An analytics refusal fails as BlockedByClient, which render-sample.mjs leaves out of the page's own errors.
export async function guardTab(page, checkAddress, siteOrigin) {
  page.on("Fetch.requestPaused", ({ requestId, request, resourceType }) => {
    const u = new URL(request.url);
    const analytics = isAnalyticsRequest(request.url, siteOrigin, resourceType);
    (analytics ? Promise.resolve(null) : /^https?:$/.test(u.protocol) ? checkAddress(u.hostname) : Promise.resolve(true))
      .then(ok =>
        page.send(
          ok ? "Fetch.continueRequest" : "Fetch.failRequest",
          ok ? { requestId } : { requestId, errorReason: analytics ? "BlockedByClient" : "AddressUnreachable" },
        ),
      )
      .catch(() => {});
  });
  await page.send("Fetch.enable", { patterns: [{ urlPattern: "*" }] });
  await page.send("Page.addScriptToEvaluateOnNewDocument", { source: NO_SW });
  await page.send("Page.addScriptToEvaluateOnNewDocument", { source: CSP_WATCH });
}

/** One guarded Chrome for a site's whole outside check: the renders and visual.mjs's phone and desktop loads.
 * close() closes the browser and the guard.
 * @param {string} browser
 * @param {string} siteUrl
 * @param {{ dns?: typeof lookup }} [options] */
export async function openSession(browser, siteUrl, { dns } = {}) {
  const checkAddress = await addressCheck(siteUrl, { dns }),
    guard = await startGuard(siteUrl, { dns });
  const chrome = await launchChrome(browser, { args: guard?.args || [] }).catch(async e => {
    await guard?.close();
    throw e;
  }); // a browser that won't start leaves no guard open
  return {
    ...chrome,
    checkAddress,
    close: async () => {
      await chrome.close();
      await guard?.close();
    },
  };
}

// A browser context per render, so cookies, storage and cache never carry over, and the same 5 s of virtual time the
// one-shot render gets from --virtual-time-budget. timeoutMs is real time. navigated gets the main frame's documents.
// Ids and classes consent managers give their injected blocks (OneTrust, Cookiebot, Didomi and others).
const CMP_ROOT =
  /onetrust|cookiebot|cybot|didomi|usercentrics|qc-cmp|truste-|teconsent|cmplz|cky-|osano|termly|iubenda/i;

async function renderIn(session, url, timeoutMs, dns, navigated = [], blocked = []) {
  const checkAddress = session.checkAddress || (await addressCheck(url, { dns }));
  const page = await session.newPage({ isolated: true });
  let timer;
  try {
    const budget = new Promise(ok => page.on("Emulation.virtualTimeBudgetExpired", ok));
    await guardTab(page, checkAddress, new URL(url).origin);
    page.on("Page.frameNavigated", p => {
      if (!p.frame.parentId) navigated.push(p.frame.url);
    });
    await page.send("Page.enable");
    // Many firewalls block HeadlessChrome on sight.
    const { userAgent } = await session.send("Browser.getVersion");
    await page.send("Emulation.setUserAgentOverride", { userAgent: userAgent.replace("HeadlessChrome/", "Chrome/") });
    const nav = await page.send("Page.navigate", { url });
    if (nav.errorText) throw new Error(redact(`Chrome couldn't load ${url}: ${nav.errorText}`));
    // Set after navigating: on the blank tab the budget runs out before the page arrives.
    await page.send("Emulation.setVirtualTimePolicy", { policy: "pauseIfNetworkFetchesPending", budget: 5000 });
    await Promise.race([
      budget,
      new Promise((_, no) => {
        timer = setTimeout(
          no,
          timeoutMs,
          new Error(redact(`Chrome didn't finish rendering ${url} in ${timeoutMs / 1000} s`)),
        );
      }),
    ]);
    // Consent banners aren't page content, and Googlebot (crawling from the US) often never gets them.
    await page.send("Runtime.evaluate", {
      expression: `for (const e of [...document.body?.children || []]) if (${CMP_ROOT}.test(e.id + " " + (typeof e.className === "string" ? e.className : ""))) e.remove();`,
    });
    const dom = String(
      (await page.send("Runtime.evaluate", { expression: "document.documentElement.outerHTML", returnByValue: true }))
        .result?.value ?? "",
    );
    const csp = (await page.send("Runtime.evaluate", { expression: "window.__seoCsp || []", returnByValue: true }))
      .result?.value;
    if (Array.isArray(csp)) blocked.push(...csp);
    const why = chromeError(dom),
      gate = why ? null : gateOf(dom);
    if (why) throw new Error(redact(`Chrome couldn't load ${url}: ${why}`));
    if (gate) throw new Error(redact(`Chrome showed ${gate} at ${url}, so it wasn't compared with the raw HTML`));
    return dom;
  } finally {
    clearTimeout(timer);
    await page.close().catch(() => {});
  }
}

// The DOM after scripts ran, in a tab of session's browser or else a one-shot Chrome with a throwaway profile. No
// switch turns service workers off there, so the guard checks their requests and each profile is deleted after use.
// Errors are redacted because Chrome's command line names the temporary profile, under the home folder.
/**
 * @param {string} browser
 * @param {string} url
 * @param {{ timeoutMs?: number, dns?: typeof lookup, navigated?: string[], blocked?: [string, string][] }} [options]
 *   navigated and blocked (what the page's CSP stopped): filled in a session only
 * @param {Awaited<ReturnType<typeof launchChrome>> & { checkAddress?: (host: string) => Promise<string[] | null> } | null} [session] */
export async function renderPage(browser, url, { timeoutMs = 20000, dns, navigated, blocked } = {}, session = null) {
  if (session) return renderIn(session, url, timeoutMs, dns, navigated, blocked);
  const profile = quietProfile(mkdtempSync(join(tmpdir(), "seo-supervisor-render-")));
  const guard = await startGuard(url, { dns });
  const args = renderArgs(profile, url, {}, guard?.args);
  try {
    return await new Promise((ok, fail) =>
      execFile(browser, args, { timeout: timeoutMs, maxBuffer: 32 * 1024 * 1024 }, (err, stdout, stderr) => {
        const why = err ? null : chromeError(stdout, stderr),
          gate = err || why ? null : gateOf(stdout);
        if (err) {
          err.message = redact(err.message);
          err.stderr = stderr;
          fail(err);
        } else if (why) fail(Object.assign(new Error(redact(`Chrome couldn't load ${url}: ${why}`)), { stderr }));
        else if (gate)
          fail(new Error(redact(`Chrome showed ${gate} at ${url}, so it wasn't compared with the raw HTML`)));
        else ok(stdout);
      }),
    );
  } finally {
    removeProfile(profile);
    await guard?.close();
  }
}

// A page takes a browser start and up to 5 s of virtual time, about 5 s on a typical site. The cap keeps a
// --render all run near a quarter of an hour.
export const RENDER_SECONDS_PER_PAGE = 5,
  RENDER_ALL_CAP = 200;

/** The pages for --render all, home first. note says how many the cap left out, or is null.
 * @param {string[]} urls
 * @param {{ max?: number, log?: (message: string) => void }} [options] */
export function renderAll(urls, { max = RENDER_ALL_CAP, log = () => {} } = {}) {
  const home = u => new URL(u).pathname === "/";
  const list = [...urls].sort((a, b) => +home(b) - +home(a)).slice(0, max);
  const minutes = Math.max(1, Math.round((list.length * RENDER_SECONDS_PER_PAGE) / 60));
  log(
    `Rendering ${list.length} page${list.length === 1 ? "" : "s"} in the browser, about ${minutes} minute${minutes === 1 ? "" : "s"} (roughly ${RENDER_SECONDS_PER_PAGE} seconds a page), one at a time.`,
  );
  return {
    urls: list,
    note:
      urls.length > max
        ? `Rendering stopped at ${max} pages, the cap for --render all; ${urls.length - max} more page(s) weren't rendered.`
        : null,
  };
}

// Chrome's DOM dump writes characters out literally, so both sides are fully decoded before comparing.
const decode = s =>
  htmlDecode(s)
    .replace(/[\s\u00a0]+/g, " ")
    .trim();
const sameUrl = (a, b) => {
  try {
    return new URL(a, "https://x.invalid/").href === new URL(b, "https://x.invalid/").href;
  } catch {
    return a === b;
  }
};
const attrsOf = tag =>
  Object.fromEntries(
    [...tag.matchAll(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g)].map(m => [
      m[1].toLowerCase(),
      m[2] ?? m[3] ?? m[4],
    ]),
  );
function read(html) {
  const tags = name => [...html.matchAll(new RegExp(`<${name}\\b[^>]*>`, "gi"))].map(m => attrsOf(m[0]));
  const title = html.match(/<title\b[^>]*>([\s\S]*?)<\/title>/i);
  const h1 = html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i);
  const words = norm(decode(stripNonContent(html.match(/<body\b[\s\S]*/i)?.[0] || "").replace(/<[^>]+>/g, " ")))
    .split(" ")
    .filter(Boolean);
  return {
    title: title ? decode(title[1]) : null,
    canonical: (c => (c == null ? null : decode(c)))(
      tags("link").find(l => (l.rel || "").toLowerCase().split(/\s+/).includes("canonical"))?.href,
    ),
    robots:
      tags("meta")
        .find(m => (m.name || "").toLowerCase() === "robots")
        ?.content?.toLowerCase()
        .replace(/\s+/g, "") ?? null,
    description: (c => (c == null ? null : decode(c)))(
      tags("meta").find(m => (m.name || "").toLowerCase() === "description")?.content,
    ),
    h1: h1 ? decode(h1[1].replace(/<[^>]+>/g, " ")) : null,
    jsonld: (html.match(/<script\b[^>]*application\/ld\+json/gi) || []).length,
    types: [...new Set(jsonLdNodes(html).nodes.flatMap(typesOf).map(String))],
    words: new Set(words),
    count: words.length,
    links: (html.match(/<a\b[^>]*\bhref\s*=/gi) || []).length,
  };
}

// New @types and words are compared, not just counts, so swapped text or schema is caught. The local lines of 100 new
// words and a third of the page keep a consent banner in a fresh profile (a few dozen words) from counting.
export function compareRendered(rawHtml, renderedHtml) {
  const a = read(rawHtml),
    b = read(renderedHtml),
    out = [];
  for (const field of ["title", "canonical", "robots", "description", "h1"]) {
    const same =
      field === "canonical" && a.canonical && b.canonical
        ? sameUrl(a.canonical, b.canonical)
        : (a[field] ?? "") === (b[field] ?? "");
    if (!same) out.push({ field, raw: a[field], rendered: b[field] });
  }
  const types = b.types.filter(t => !a.types.includes(t)),
    added = [...b.words].filter(w => !a.words.has(w));
  if (types.length) out.push({ field: "jsonld-types", raw: a.types.join(", ") || null, rendered: types.join(", ") });
  else if (b.jsonld > a.jsonld) out.push({ field: "jsonld-count", raw: a.jsonld, rendered: b.jsonld });
  if (added.length >= 100 && added.length * 3 >= b.words.size)
    out.push({
      field: "words",
      raw: `${a.words.size} words`,
      rendered: `${added.length} words only after JavaScript, e.g. ${added.slice(0, 8).join(", ")}`,
    });
  // At least 10 more, since a consent banner in a fresh profile adds a few.
  if (b.links > a.links * 1.5 && b.links - a.links >= 10)
    out.push({ field: "link-count", raw: a.links, rendered: b.links });
  // Local lines, as for added words: under half the server's words, and 100 or more fewer.
  if (b.count * 2 < a.count && a.count - b.count >= 100)
    out.push({ field: "words-removed", raw: a.count, rendered: b.count });
  return out;
}
// An H1 only JavaScript adds is render-adds-content's, with the JSON-LD, words and link count.
export const changesHead = x => ["canonical", "robots"].includes(x.field);
export const changesText = x => x.field === "title" || x.field === "description" || (x.field === "h1" && !!x.raw);
// A page the crawler already reported as client-rendered gets no render-adds-content, so it has one REND-01 finding.
// render-adds-text skips those pages too, as checkMore gets no raw word count for them.
export function renderFindings(url, rawHtml, renderedHtml, { add, clientRendered = false }) {
  const d = compareRendered(rawHtml, renderedHtml),
    say = x => `${x.field}: “${x.raw ?? "none"}” → “${x.rendered ?? "none"}”`;
  const head = d.filter(changesHead),
    text = d.filter(changesText),
    gone = d.find(x => x.field === "words-removed"),
    body = d.filter(x => !head.includes(x) && !text.includes(x) && x !== gone);
  if (head.length) add("render-changes-head", url, head.map(say).join("; "));
  if (text.length) add("render-changes-text", url, text.map(say).join("; "));
  if (gone) add("render-removes-text", url, `${gone.raw} words in the HTML, ${gone.rendered} after JavaScript runs`);
  // The crawler flags what the server HTML shows, on pages it doesn't call client-rendered.
  const routed = hashRoutes(renderedHtml);
  if (routed && (clientRendered || !hashRoutes(rawHtml))) add("hash-routing", url, `after JavaScript runs: ${routed}`);
  // Google: JavaScript-made Product markup "can make Shopping crawls less frequent and less reliable".
  // https://developers.google.com/search/docs/appearance/structured-data/generate-structured-data-with-javascript
  const lateProduct = body.some(x => x.field === "jsonld-types" && /\bProduct(?:Group)?\b/.test(String(x.rendered)));
  if (body.length && !clientRendered)
    add(
      "render-adds-content",
      url,
      body.map(say).join("; ") +
        (lateProduct
          ? ". Product markup added by JavaScript can make Google's Shopping crawls less frequent and less reliable"
          : ""),
    );
}

// A login screen or paywall where the page should be, or null; never filled in or clicked through. A login needs the
// title or H1 to say so, so a login box in the header doesn't count. tp-modal and tp-backdrop are Piano's paywall.
// https://developers.google.com/search/docs/appearance/structured-data/paywalled-content
// A firewall's challenge page is a gate too: against the HTML it would look like the site rewriting its tags.
export function gateOf(html) {
  const bot = challengeOf({ headers: new Headers(), body: html, finalUrl: "" });
  if (bot) return `${bot}'s bot check`;
  const markup = html.replace(/<(script|style|template|noscript)\b[\s\S]*?<\/\1>|<!--[\s\S]*?-->/gi, " ");
  // Near-empty only, so an article about the error isn't one.
  if (
    /\bError\s*1020\b/i.test(markup) &&
    /cloudflare/i.test(markup) &&
    /access denied/i.test(markup) &&
    wordsOf(textOf(stripNonContent(markup))).length < 80
  )
    return "Cloudflare's block page (Error 1020)";
  const text = re => (markup.match(re)?.[1] || "").replace(/<[^>]+>/g, " ");
  if (
    /<input\b[^>]*\btype\s*=\s*["']?password\b/i.test(markup) &&
    /\b(log ?in|sign ?in)\b/i.test(
      `${text(/<title\b[^>]*>([\s\S]*?)<\/title>/i)} ${text(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)}`,
    )
  )
    return "a login screen";
  if (/"isAccessibleForFree"\s*:\s*(false|"false")/i.test(html))
    return "a paywall (its structured data says isAccessibleForFree: false)";
  if (/<[a-z][^>]*\s(?:id|class)\s*=\s*["'][^"']*\b(?:paywall|regwall|tp-modal|tp-backdrop)\b/i.test(markup))
    return "a paywall";
  return null;
}

/** The CSP findings' words: each directive with the hosts it blocked. @param {[string, string][]} blocked */
export function cspDetail(blocked) {
  const by = new Map();
  for (const [dir, uri] of blocked) {
    let what = String(uri || "");
    try {
      what = /^https?:/.test(what) ? new URL(what).origin : what || "inline";
    } catch {}
    (by.get(dir) || by.set(dir, new Set()).get(dir)).add(what);
  }
  return [...by]
    .map(([dir, s]) => `${dir} blocked ${[...s].slice(0, 3).join(", ")}${s.size > 3 ? ` and ${s.size - 3} more` : ""}`)
    .join("; ");
}
