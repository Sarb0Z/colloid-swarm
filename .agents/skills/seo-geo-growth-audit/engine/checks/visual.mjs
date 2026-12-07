// @ts-check
// Loads sample pages at desktop and phone size in an installed Chrome or Edge for the phone, render and lab speed
// checks, with screenshots. The pages' own scripts, analytics included, run.
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { urlOr } from "../crawl/fetch.mjs";
import { containerArgs } from "../lib/cdp.mjs";
import { quote } from "../lib/findings.mjs";
import { jsonLdNodes, typesOf } from "../lib/html.mjs";
import { redact } from "../lib/redact.mjs";
import { addressCheck, compareRendered, gateOf, openSession } from "./render.mjs";
import {
  hiddenHow,
  hiddenTextOf,
  addsText,
  adShare,
  menuVerdict,
  parseSteps,
  pageMore,
  menuFind,
  menuReached,
  landed,
  scrollAll,
  hideJunk,
  clickOn,
  SIZES,
  shoot,
  fullPage,
  cleanShot,
  watch,
} from "./render-sample.mjs";
import { evaluate, visit, sleep, LOADED, LAB_READ } from "./chrome-load.mjs";

export {
  MORE_CHECKS,
  hiddenHow,
  hiddenTextOf,
  addsText,
  adShare,
  menuVerdict,
  parseSteps,
  errorOf,
} from "./render-sample.mjs";

export const CHECKS = {
  "mobile-content-missing": [
    "REND-07",
    "high",
    n => `${n} page(s) show less content on a phone than on desktop`,
    "Google indexes the mobile version of every page and asks for the same content and headings there. Text or a heading only desktop visitors see may count for less, or not at all.",
    "Serve the same main text and H1 at every screen size. Restyle it for small screens (stack it, or collapse it into sections that stay in the HTML) instead of leaving it out of the phone version.",
  ],
  "mobile-index-tags-differ": [
    "REND-07",
    "high",
    n => `${n} page(s) give phones a different robots tag or canonical than desktop`,
    "Google indexes the mobile version of every page. Its mobile-first indexing guide asks for the same robots meta tags on mobile and desktop: with a different one on mobile, especially noindex or nofollow, Google may fail to crawl and index the page. A canonical that changes on phones points Google at another URL. Chrome loaded these pages at phone and at desktop size, and the two disagree.",
    "Send every device the same robots meta tag and canonical, written from the page's data in the server template, not from a device check or a script that runs only on phones. With separate mobile URLs (m.example.com), the mobile page's canonical still names the desktop URL.",
  ],
  "mobile-details-differ": [
    "REND-07",
    "medium",
    n =>
      `${n} page(s) change or leave out their title, description, structured data, links or image alt text on a phone`,
    "Google indexes the mobile version, so only what phones get counts. Its mobile-first indexing guide asks for an equivalent title and meta description, the same structured data and the same image alt text on both versions. Chrome loaded these pages at phone and at desktop size, and the phone version says one of these differently or leaves it out. The guide doesn't name links, but asks for the same content, and links phones don't get may not be followed from this page. Links and alt texts count only from 3 missing and a tenth of desktop's (our own cut-off).",
    "Serve the same title, description, structured data, links and image alt text at every screen size. Restyle the page for small screens instead of leaving parts out: keep menus and related links in the HTML (a collapsed menu is fine), and output the structured data from the shared layout, not from a desktop-only component.",
  ],
  "mobile-overflow": [
    "REND-09",
    "medium",
    n => `${n} page(s) scroll sideways on a phone`,
    "Content wider than the screen makes visitors scroll sideways or zoom out, and reads as a page that isn't built for phones.",
    "Find the wide element (a fixed-width table, image, iframe or long unbroken text) and let it shrink: `max-width: 100%`, `overflow-x: auto` on a wrapper for tables, `overflow-wrap: anywhere` for long words.",
  ],
  "mobile-small-text": [
    "REND-09",
    "low",
    n => `${n} page(s) use body text under 12 px on a phone`,
    "Text this small is hard to read on a phone, so visitors zoom in or leave.",
    "Set body text to at least 16 px on small screens (1rem from the browser's default).",
  ],
  "mobile-interstitial": [
    "PERF-07",
    "high",
    n => `${n} page(s) cover most of the phone screen with a popup on arrival`,
    "Visitors from search see the popup instead of the page they came for. Google's page-experience guidance calls this an intrusive interstitial, and many visitors leave instead of closing it.",
    "Use a small banner instead, or show the popup later (after the visitor interacts). Legally required notices, such as cookie consent and age checks, are exempt and aren't reported here.",
  ],
  "input-zoom": [
    "REND-09",
    "low",
    n => `${n} page(s) have form fields with text under 16 px, which iPhones zoom into`,
    "When a visitor taps a field whose text is smaller than 16 px, Safari on iPhone zooms the page in to make it readable (WebKit's rule: 16 px divided by the field's text size), so part of the form moves off the screen while they type.",
    "Set inputs, selects and text areas to `font-size: 16px` (or `1rem`), at least on small screens. Don't stop the zoom with `maximum-scale=1` or `user-scalable=no` in the viewport tag: on Android that also stops visitors zooming in to read.",
  ],
  "tap-targets-small": [
    "REND-09",
    "low",
    n => `${n} page(s) have links or buttons too small and too close together to tap on a phone`,
    "A finger covers more than a small link, so visitors tap the wrong one and have to go back. The accessibility standard (WCAG 2.2, success criterion 2.5.8) asks for at least 24×24 px, or enough space around smaller ones.",
    "Give links and buttons padding so each is at least 24×24 px, or space small ones out: icons in a row need 24 px from the centre of one to the next. Links inside a sentence are fine as they are.",
  ],
  "bfcache-blocked": [
    "PERF-10",
    "medium",
    n => `${n} page(s) load again instead of showing instantly when a visitor goes Back (Chrome's own test)`,
    "Chrome opened the page, went on to another page of the site and pressed Back, and had to load the page again instead of restoring it from memory (the back/forward cache). One in five page views on phones comes from Back or Forward, and a restored page counts as an instant load in Core Web Vitals.",
    "Remove what Chrome names for each page. The usual causes are an `unload` handler (use `pagehide`), `Cache-Control: no-store` on an ordinary page (use `no-cache`), and connections left open (close WebSockets on `pagehide`). Chrome DevTools > Application > Back/forward cache runs the same test.",
  ],
};

const DESKTOP = { width: 1366, height: 768, deviceScaleFactor: 1, mobile: false };
const PHONE = { width: 390, height: 844, deviceScaleFactor: 3, mobile: true };
// Two animation frames: the page has laid itself out and drawn at a new size; 250 ms at most (a page with no frames).
const DRAWN = `new Promise(ok => { requestAnimationFrame(() => requestAnimationFrame(() => ok())); setTimeout(ok, 250); })`;
// Local cap: each back/forward cache test costs a page load and up to 10 s, so only the first few pages get one.
const BF_PAGES = 3;
// Words come from the DOM, so a collapsed accordion or closed <details> still counts, as it does for Google. The popup
// is the biggest fixed layer on top covering half the screen; consent tools are kept apart.
const MEASURE = `(() => {
  const shown = e => e.checkVisibility({ opacityProperty: true, visibilityProperty: true }), css = e => getComputedStyle(e);
  const main = document.querySelector("main") || document.body, h1 = document.querySelector("h1");
  const vw = innerWidth, vh = innerHeight;
  const name = e => e.tagName.toLowerCase() + (e.id ? "#" + e.id : "") + (typeof e.className === "string" && e.className.trim() ? "." + e.className.trim().split(/\\s+/).join(".") : "");
  const cmp = e => /onetrust|cookiebot|cybot|didomi|usercentrics|quantcast|qc-cmp|\\bcmp\\b|consent|cookie|age[-_]?(?:gate|verif|check)/i.test(e.id + " " + (typeof e.className === "string" ? e.className : ""));
  const ageCheck = e => /\\b(?:are you (?:over |at least )?(?:18|19|21)|verify your age|date of birth|of legal (?:drinking )?age)\\b/i.test(e.innerText || "");
  const popup = { cover: 0, by: "" }, consent = { cover: 0, by: "" };
  for (const e of document.body.querySelectorAll("*")) {
    const s = css(e);
    if (s.position !== "fixed" || parseInt(s.zIndex) < 0 || !shown(e)) continue;
    if ((main !== document.body && e.contains(main)) || (h1 && e.contains(h1))) continue; // a layer holding the page is an app shell
    const r = e.getBoundingClientRect(), x0 = Math.max(r.left, 0), x1 = Math.min(r.right, vw), y0 = Math.max(r.top, 0), y1 = Math.min(r.bottom, vh);
    const share = Math.max(0, x1 - x0) * Math.max(0, y1 - y0) / (vw * vh);
    if (share < 0.5 || !e.contains(document.elementFromPoint((x0 + x1) / 2, (y0 + y1) / 2))) continue; // a layer behind the content isn't a popup
    let isCmp = [...e.querySelectorAll("[id], [class]")].some(cmp);
    for (let a = e; a && a !== document.body && !isCmp; a = a.parentElement) isCmp = cmp(a);
    if (!isCmp) isCmp = ageCheck(e); // an age check is a legally required notice too
    const slot = isCmp ? consent : popup;
    if (share > slot.cover) { slot.cover = share; slot.by = name(e); }
  }
  let text = "";
  for (const w = document.createTreeWalker(main, NodeFilter.SHOW_TEXT); w.nextNode();) if (!w.currentNode.parentElement.closest("script, style, noscript, template")) text += " " + w.currentNode.data;
  const sizes = {};
  for (const e of main.querySelectorAll("p, li, td")) { const n = e.textContent.trim().length; if (n && shown(e)) sizes[css(e).fontSize] = (sizes[css(e).fontSize] || 0) + n; }
  return {
    words: text.split(/\\s+/).filter(Boolean).length,
    h1: [...document.querySelectorAll("h1")].filter(shown).map(h => h.innerText.replace(/\\s+/g, " ").trim().toLowerCase()).filter(Boolean),
    viewport: /width\\s*=\\s*device-width/i.test(document.querySelector('meta[name="viewport" i]')?.content || ""),
    scrollWidth: document.documentElement.scrollWidth,
    clipped: [document.documentElement, document.body].some(e => /^(hidden|clip)$/.test(css(e).overflowX)),
    fontSize: parseFloat(Object.entries(sizes).sort((a, b) => b[1] - a[1])[0]?.[0] || css(main).fontSize),
    popup, consent,
    seo: {
      title: document.title,
      description: document.querySelector('meta[name="description" i]')?.content ?? null,
      robots: [...document.querySelectorAll('meta[name="robots" i], meta[name="googlebot" i]')].map(m => m.content).join(","),
      canonical: document.querySelector('link[rel~="canonical" i]')?.href ?? null,
      ld: [...document.querySelectorAll('script[type="application/ld+json" i]')].map(s => s.outerHTML).join(""),
      links: [...new Set([...document.querySelectorAll("a[href]")].filter(a => a.origin === location.origin).map(a => a.pathname + a.search))],
      alts: [...new Set([...document.images].map(i => i.alt.replace(/\\s+/g, " ").trim()).filter(Boolean))],
    },
  };
})()`;
// A target under 24×24 CSS px fails unless a 24 px circle on its centre touches no other target and no other small
// one's circle. Links in a sentence, visually hidden ones (skip links) and ones off screen sideways (closed drawers)
// are exempt. Whole-box geometry: a clipped or covered target still counts. Lighthouse 12 uses the same rule.
// https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum
const TAPS = `(() => {
  const SEL = 'a[href], button, [role="button"], input[type="button" i], input[type="submit" i], input[type="reset" i], input[type="image" i]';
  const css = e => getComputedStyle(e), letters = s => (s.match(/[\\p{L}\\p{N}]/gu) || []).length;
  const inSentence = e => {
    if (css(e).display !== "inline") return false;
    let b = e.parentElement;
    while (b && css(b).display.startsWith("inline")) b = b.parentElement;
    return !!b && letters(b.textContent) > letters(e.textContent);
  };
  const all = [...document.querySelectorAll(SEL)].filter(e => !e.parentElement?.closest(SEL) && e.checkVisibility({ opacityProperty: true, visibilityProperty: true }))
    .map(e => ({ e, r: e.getBoundingClientRect() })).filter(({ r }) => r.width >= 2 && r.height >= 2 && r.right > 0 && r.left < innerWidth);
  const small = all.filter(x => (x.r.width < 24 || x.r.height < 24) && !inSentence(x.e));
  for (const x of small) x.c = [(x.r.left + x.r.right) / 2, (x.r.top + x.r.bottom) / 2];
  const toBox = ([px, py], r) => Math.hypot(Math.max(r.left - px, 0, px - r.right), Math.max(r.top - py, 0, py - r.bottom));
  const bad = small.filter(x => all.some(y => y !== x && toBox(x.c, y.r) < 12) || small.some(y => y !== x && Math.hypot(x.c[0] - y.c[0], x.c[1] - y.c[1]) < 24));
  const name = e => (e.getAttribute("aria-label") || e.innerText || e.title || e.querySelector("img")?.alt || e.tagName.toLowerCase()).replace(/\\s+/g, " ").trim().slice(0, 40);
  return { count: bad.length, examples: bad.slice(0, 3).map(x => \`“\${name(x.e)}” \${Math.round(x.r.width)}×\${Math.round(x.r.height)} px\`) };
})()`;
// iOS Safari zooms a focused field to 16 ÷ its text size, capped at maximum-scale, skips a change under 10%, and
// doesn't zoom under user-scalable=no. Fields off screen sideways, out of the tab order or inside aria-hidden are
// skipped: a sign-up form's spam trap is all three (Mailchimp's is).
// https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/ios/WKWebViewIOS.mm
const FIELDS = `(() => {
  const vp = (document.querySelector('meta[name="viewport" i]')?.content || "").toLowerCase();
  const max = /user-scalable\\s*=\\s*(no|0)\\b/.test(vp) ? 1 : parseFloat(vp.match(/maximum-scale\\s*=\\s*([\\d.]+)/)?.[1]) || Infinity;
  const NO_KEYS = /^(hidden|checkbox|radio|button|submit|reset|image|file|range|color)$/i;
  const small = [...document.querySelectorAll("input, select, textarea")]
    .filter(e => !(e.tagName === "INPUT" && NO_KEYS.test(e.type)) && !e.disabled && !e.readOnly && e.tabIndex >= 0 && !e.closest('[aria-hidden="true"]') && e.checkVisibility({ opacityProperty: true, visibilityProperty: true }))
    .map(e => ({ e, r: e.getBoundingClientRect(), size: parseFloat(getComputedStyle(e).fontSize) }))
    .filter(({ r, size }) => r.width >= 2 && r.height >= 2 && r.right > 0 && r.left < innerWidth && size > 0 && Math.min(16 / size, max) >= 1.1);
  const name = e => (e.labels?.[0]?.innerText || e.getAttribute("aria-label") || e.placeholder || e.name || e.type).replace(/\\s+/g, " ").trim().slice(0, 40);
  return { count: small.length, examples: small.slice(0, 3).map(x => \`“\${name(x.e)}” \${Math.round(x.size * 10) / 10} px\`) };
})()`;
/** The shifts of the largest session window: shifts under 1 s apart, 5 s at most.
 * https://web.dev/articles/cls
 * @param {[number, number, string[]?][]} shifts [time in ms, score, the elements that moved], in time order */
function worstWindow(shifts) {
  let best = [],
    top = 0,
    win = [],
    sum = 0,
    first = 0,
    last = -Infinity;
  for (const s of shifts) {
    const [t, v] = s;
    if (t - last < 1000 && t - first < 5000) {
      win.push(s);
      sum += v;
    } else {
      win = [s];
      sum = v;
      first = t;
    }
    last = t;
    if (sum > top) {
      top = sum;
      best = win;
    }
  }
  return best;
}
/** Lab CLS: the largest session window's score, not the sum of every shift.
 * @param {[number, number, string[]?][]} shifts */
export const clsOf = shifts => worstWindow(shifts).reduce((n, [, v]) => n + v, 0);
/** The elements that moved in the largest session window, 3 at most, each scored by the shifts it moved in.
 * @param {[number, number, string[]?][]} shifts */
export function shiftersOf(shifts) {
  const score = new Map();
  for (const [, v, names = []] of worstWindow(shifts))
    for (const n of new Set(names)) score.set(n, (score.get(n) || 0) + v);
  return [...score]
    .sort((a, b) => b[1] - a[1])
    .slice(0, 3)
    .map(([n]) => n);
}

/** OBSERVE's LCP element in labLcpElement's shape. Discoverable means the page's server HTML names the file itself
 * (page.htmlImages), not only CSS or a script.
 * https://web.dev/articles/optimize-lcp
 * @param {any} n
 * @param {{ base?: string, htmlImages?: string[] } | null | undefined} page */
export function chromeLcpElement(n, page) {
  if (!n || typeof n !== "object") return null;
  const element = String(n.label || n.tag || "an element no longer on the page").slice(0, 200),
    file = typeof n.url === "string" && !/^data:/i.test(n.url) ? urlOr(n.url.split("#")[0]) : null;
  if (!file) return { element };
  const img = n.tag === "img",
    is = (k, v) => String(n[k] ?? "").toLowerCase() === v,
    base = urlOr(page?.base);
  return {
    element,
    src: (base?.origin === file.origin ? file.pathname + file.search : file.href).slice(0, 300),
    ...(img ? { fetchpriorityHigh: is("fetchpriority", "high") || n.preloadHigh === true } : {}),
    eager: !(img && is("loading", "lazy")),
    ...(page ? { discoverable: (page.htmlImages || []).some(s => urlOr(s, base)?.href === file.href) } : {}),
  };
}

// Google's mobile-first guide asks for the same robots tags, structured data and alt text, and an equivalent title and
// description. It doesn't name links. Local cut-offs: missing links or alt texts count from 3 and a tenth of desktop's.
// https://developers.google.com/search/docs/crawling-indexing/mobile/mobile-sites-mobile-first-indexing
/** What the phone render (m) changes or leaves out of the desktop render (d), from MEASURE's seo: the robots tags and
 *  canonical (index), and the title, description, schema types, internal links and alt text (details). */
export function parityGaps(d, m) {
  const flat = s => (typeof s === "string" ? s.replace(/\s+/g, " ").trim() : "");
  const said = s => (s ? `“${s.length > 80 ? s.slice(0, 79) + "…" : s}”` : "none");
  const robots = s => {
    const set = new Set(
      flat(s)
        .toLowerCase()
        .split(/\s*,\s*/),
    );
    return [...set]
      .filter(t => t && !/^(index|follow|all)$/.test(t))
      .sort()
      .join(", ");
  };
  const types = ld => new Set(jsonLdNodes(String(ld ?? "")).nodes.flatMap(typesOf));
  const index = [],
    details = [];
  if (robots(d.robots) !== robots(m.robots))
    index.push(`robots: ${said(robots(m.robots))} on a phone, ${said(robots(d.robots))} on desktop`);
  if ((d.canonical || "") !== (m.canonical || ""))
    index.push(`canonical: ${m.canonical || "none"} on a phone, ${d.canonical || "none"} on desktop`);
  for (const [k, label] of [
    ["title", "title"],
    ["description", "meta description"],
  ])
    if (flat(d[k]).toLowerCase() !== flat(m[k]).toLowerCase())
      details.push(`${label}: ${said(flat(m[k]))} on a phone, ${said(flat(d[k]))} on desktop`);
  const phone = types(m.ld),
    lost = [...types(d.ld)].filter(t => !phone.has(t));
  if (lost.length) details.push(`structured data missing on a phone: ${lost.join(", ")}`);
  /** @type {[string, string, (x: string) => string][]} */
  const lists = [
    ["links", "internal links", x => x],
    ["alts", "image alt text", said],
  ];
  for (const [k, label, show] of lists) {
    const have = new Set(m[k] || []),
      want = d[k] || [],
      gone = want.filter(x => !have.has(x));
    if (gone.length >= 3 && gone.length >= want.length / 10)
      details.push(`${label} missing on a phone: ${gone.length} of desktop's ${want.length}, e.g. ${show(gone[0])}`);
  }
  return { index, details };
}

// A phone H1 with at least half the desktop H1's words is the same heading (a desktop-only word or two is fine).
const seg = new Intl.Segmenter(undefined, { granularity: "word" });
const wordsOf = s => [...seg.segment(s)].filter(w => w.isWordLike).map(w => w.segment);
const sameHeading = (desktop, phone) => {
  const have = new Set(wordsOf(phone)),
    want = wordsOf(desktop);
  return want.filter(w => have.has(w)).length >= want.length / 2;
};

// Chrome's own back/forward cache test, as DevTools runs it: from the loaded page go on to `next`, then press Back.
// Resolves to Chrome's reasons for not restoring the page ([] when it did), or null when Chrome didn't say in time.
async function goBack(page, next) {
  const told = new Promise(ok => {
    page.on("Page.backForwardCacheNotUsed", p => ok(p.notRestoredExplanations || []));
    page.on("Page.frameNavigated", p => {
      if (p.type === "BackForwardCacheRestore" && !p.frame.parentId) ok([]);
    });
    setTimeout(ok, 10000, null).unref();
  });
  const nav = await page.send("Page.navigate", { url: next });
  if (nav.errorText) throw new Error(nav.errorText);
  await evaluate(page, LOADED).catch(() => sleep(1000));
  const { currentIndex, entries } = await page.send("Page.getNavigationHistory");
  await page.send("Page.navigateToHistoryEntry", { entryId: entries[currentIndex - 1].id });
  return told;
}
// Plain words for the common reasons, Chrome's names for the rest; "Circumstantial" ones aren't the page's fault.
/** @type {[RegExp, string][]} */
const REASONS = [
  [/^UnloadHandler.*SubFrame/, "an unload handler in an embedded frame"],
  [/^UnloadHandler/, "an unload handler"],
  [/NoStore.*Cookie/i, "Cache-Control: no-store on a page whose cookies changed"],
  [/NoStore/i, "Cache-Control: no-store"],
  [/^WebSocket/, "an open WebSocket connection"],
];
const blockersOf = explanations => [
  ...new Set(
    explanations
      .filter(e => e.type !== "Circumstantial")
      .map(e => REASONS.find(([re]) => re.test(e.reason))?.[1] ?? e.reason),
  ),
];

const slugOf = (url, used) => {
  const base =
    new URL(url).pathname
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 60) || "home";
  let slug = base;
  for (let i = 2; used.has(slug); i++) slug = `${base}-${i}`;
  used.add(slug);
  return slug;
};

/** @typedef {(id: string, url: string, evidence: string) => void} AddFinding */
/** The phone and desktop checks alone. pageBudgetMs covers all of a page's loads, so a page that hangs (a busy loop,
 * a dialog) can't stall the run. bfTested counts the pages Chrome's back/forward test actually ran on.
 * @param {string} browser
 * @param {string[]} urls
 * @param {{ add?: AddFinding, screenshotDir?: string, pageBudgetMs?: number, session?: Session | null }} [options]
 * @returns {Promise<{ checked: number, lab: any[], notes: string[], bfTested: number }>} */
export async function checkVisual(browser, urls, { pageBudgetMs = 50000, ...options } = {}) {
  return (await checkPages(browser, urls, { ...options, pageBudgetMs, more: false })).visual;
}

async function userAgents(chrome) {
  const { userAgent: ua } = await chrome.send("Browser.getVersion");
  return {
    desktop: ua.replace("HeadlessChrome/", "Chrome/"),
    phone: `Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${ua.match(/Chrome\/(\d+)/)?.[1] || "130"}.0.0.0 Mobile Safari/537.36`,
  };
}

/** The render checks alone. rawWords is the crawler's word count per URL; clean adds screenshots without cookie bars
 * and chat widgets; chosen is rendered at phone size after its steps.
 * @param {string} browser
 * @param {string[]} urls
 * @param {{ add?: AddFinding, screenshotDir?: string, rawWords?: Map<string, number>, clean?: boolean, chosen?: Chosen | null, pageBudgetMs?: number, session?: Session | null }} [options]
 * @returns {Promise<{ checked: number, pages: any[], chosen: any, notes: string[] }>} */
export async function checkMore(browser, urls, { pageBudgetMs = 60000, ...options } = {}) {
  return (await checkPages(browser, urls, { ...options, pageBudgetMs, visual: false })).more;
}

/** @typedef {{ url: string, steps?: string, raw?: string | null }} Chosen */
/** @typedef {Awaited<ReturnType<typeof openSession>>} Session */
/** checkVisual and checkMore in one browser, sharing each page's desktop and phone loads, up to 10 pages one at a
 * time. The default pageBudgetMs is their two budgets added. visual or more set to false skips that side.
 * @param {string} browser
 * @param {string[]} urls
 * @param {{ add?: AddFinding, screenshotDir?: string, rawWords?: Map<string, number>, clean?: boolean, chosen?: Chosen | null, pageBudgetMs?: number, session?: Session | null, visual?: boolean, more?: boolean }} [options] */
export async function checkPages(
  browser,
  urls,
  {
    add = () => {},
    screenshotDir,
    rawWords = new Map(),
    clean = false,
    chosen = null,
    pageBudgetMs = 110000,
    session = null,
    visual = true,
    more = true,
  } = {},
) {
  const V = { checked: 0, lab: [], notes: [], bfTested: 0 },
    M = { checked: 0, pages: [], chosen: null, notes: [] };
  const list = urls.slice(0, 10),
    used = new Set(),
    smallText = [],
    gates = [],
    noButton = [],
    why = e => redact(String(e.message).split("\n")[0]).slice(0, 120);
  let steps = [];
  if (!more) chosen = null;
  if (chosen)
    try {
      steps = parseSteps(chosen.steps);
    } catch (e) {
      M.notes.push(`--render-steps: ${e.message}. The page you chose wasn't rendered.`);
      chosen = null;
    }
  if (!list.length && !chosen) return { visual: V, more: M };
  if (screenshotDir) mkdirSync(screenshotDir, { recursive: true });
  // The guard: every request is checked against the site's own addresses, and the browser's proxy covers
  // other-site frames and WebSockets.
  const chrome = session || (await openSession(browser, list[0] ?? chosen.url));
  const checkAddress = chrome.checkAddress || (await addressCheck(list[0] ?? chosen.url));
  try {
    const ua = await userAgents(chrome);
    for (const [i, url] of list.entries()) {
      const slug = slugOf(url, used),
        deadline = Date.now() + pageBudgetMs,
        errors = new Set(),
        tab = more ? watch(chrome, errors) : chrome,
        at = { deadline, checkAddress };
      const png = (p, name) => screenshotDir && shoot(p, join(screenshotDir, `${slug}-${name}.png`));
      const shots = async (page, kind) => {
        if (!screenshotDir) return;
        const to = name => join(screenshotDir, `${slug}-${kind}-${name}`);
        await fullPage(page, to("full.jpg"), kind === "desktop" ? DESKTOP : PHONE);
        if (clean) await cleanShot(page, to("clean.png"));
        if (kind === "desktop")
          for (const [name, size] of SIZES) {
            await page.send("Emulation.setDeviceMetricsOverride", size);
            await evaluate(page, DRAWN);
            await png(page, name);
          }
      };
      // One load at a time, so the lab load has the CPU to itself. Popups get a second after load to appear. The plain
      // screenshot and the phone checks' reads come first, before the render checks scroll, hide layers or tap.
      let d, m;
      try {
        d = await visit(
          tab,
          url,
          { device: DESKTOP, userAgent: ua.desktop, settleMs: more ? 500 : 200, ...at },
          async p => {
            const x = {};
            if (visual) {
              await png(p, "desktop");
              x.v = await evaluate(p, MEASURE);
            }
            if (more) {
              x.m = await evaluate(p, `(${pageMore})(true, null, ${hiddenHow})`);
              x.m.gate = gateOf(x.m.html);
              delete x.m.html;
              if (!x.m.gate) await shots(p, "desktop");
            }
            return x;
          },
        );
      } catch (e) {
        if (visual) V.notes.push(`Couldn't load ${url} for the phone checks (${why(e)}).`);
        if (more) M.notes.push(`Couldn't load ${url} for the render checks (${why(e)}).`);
        continue;
      }
      const gate = more && d.m.gate; // a login screen or paywall isn't measured for the render checks
      if (gate) {
        gates.push(`${new URL(url).pathname} (${gate})`);
        M.pages.push({ url, gate, errors: [...errors].slice(0, 10) });
        if (!visual) continue;
      }
      try {
        m = await visit(tab, url, { device: PHONE, userAgent: ua.phone, settleMs: 1000, ...at }, async p => {
          const x = {};
          if (visual) {
            await png(p, "mobile");
            x.v = { ...(await evaluate(p, MEASURE)), taps: await evaluate(p, TAPS), fields: await evaluate(p, FIELDS) };
          }
          if (more && !gate) {
            x.m = await evaluate(p, `(${pageMore})(false)`);
            await shots(p, "mobile");
            await evaluate(p, `(${hideJunk})(true)`); // a cookie bar or chat bubble mustn't take the tap
            x.m.menu = await evaluate(p, `(${menuFind})(${JSON.stringify(d.m.nav)})`);
            if (x.m.menu.toggle && !x.m.menu.covered) {
              for (const type of ["mousePressed", "mouseReleased"])
                await p.send("Input.dispatchMouseEvent", {
                  type,
                  x: x.m.menu.x,
                  y: x.m.menu.y,
                  button: "left",
                  clickCount: 1,
                });
              x.m.menu.revealed = await evaluate(p, `(${menuReached})(${JSON.stringify(x.m.menu.hrefs)}, 700)`);
            }
          }
          return x;
        });
      } catch (e) {
        if (visual) V.notes.push(`Couldn't load ${url} for the phone checks (${why(e)}).`);
        if (more && !gate) M.notes.push(`Couldn't load ${url} for the render checks (${why(e)}).`);
        continue;
      }
      if (visual) {
        const dv = d.v,
          mv = m.v;
        V.checked++;
        // Word counts below 30 are too small to compare. A real diff of the text would also catch swapped content.
        const fewer = dv.words >= 30 && mv.words < 0.7 * dv.words,
          lostH1 = dv.h1[0] && !mv.h1.some(h => sameHeading(dv.h1[0], h));
        if (fewer || lostH1)
          add(
            "mobile-content-missing",
            url,
            [
              fewer && `${mv.words} words on a phone vs ${dv.words} on desktop`,
              lostH1 && `the H1 “${dv.h1[0]}” isn't shown on a phone`,
            ]
              .filter(Boolean)
              .join("; "),
          );
        const gaps = parityGaps(dv.seo, mv.seo);
        if (gaps.index.length) add("mobile-index-tags-differ", url, gaps.index.join("; "));
        if (gaps.details.length) add("mobile-details-differ", url, gaps.details.join("; "));
        // Without a mobile viewport the page is laid out 980 px wide and zoomed out; the crawler's doc-basics reports that.
        // Overflow that html or body clips can't be scrolled to.
        if (mv.viewport && !mv.clipped && mv.scrollWidth > PHONE.width + 2)
          add("mobile-overflow", url, `${mv.scrollWidth} px wide on a ${PHONE.width} px screen`);
        if (mv.viewport && mv.fontSize < 12) add("mobile-small-text", url, `main text ${mv.fontSize} px`);
        else if (mv.viewport && mv.fontSize < 16)
          smallText.push(`${new URL(url).pathname} (${Math.round(mv.fontSize * 10) / 10} px)`);
        if (mv.viewport && mv.taps.count)
          add(
            "tap-targets-small",
            url,
            `${mv.taps.count} ${mv.taps.count === 1 ? "link or button" : "links or buttons"} under 24×24 px with too little space around them, for example ${mv.taps.examples.join(", ")}`,
          );
        if (mv.viewport && mv.fields.count)
          add(
            "input-zoom",
            url,
            `${mv.fields.count} form field${mv.fields.count === 1 ? "" : "s"} with text under 16 px, for example ${mv.fields.examples.join(", ")}`,
          );
        if (mv.popup.cover)
          add(
            "mobile-interstitial",
            url,
            `${mv.popup.by} covers ${Math.round(mv.popup.cover * 100)}% of the screen on arrival`,
          );
        // Consent and other legally required notices are exempt from Google's intrusive-interstitial guidance.
        // https://developers.google.com/search/docs/appearance/avoid-intrusive-interstitials
        if (mv.consent.cover)
          V.notes.push(
            `On a phone, ${url} opens with a consent or age-check popup (${mv.consent.by}) over ${Math.round(mv.consent.cover * 100)}% of the screen. Legally required notices are exempt from Google's intrusive-interstitial guidance, so it isn't a finding; a bottom banner keeps the page readable.`,
          );
      }
      if (more && !gate) {
        const dm = d.m,
          mm = m.m;
        M.checked++;
        const rec = {
          url,
          h1: { desktop: dm.h1, phone: mm.h1 },
          cta: { desktop: dm.cta, phone: mm.cta },
          words: { html: rawWords.get(url) ?? null, rendered: dm.words },
          menu: menuVerdict(mm.menu),
          ads: adShare(mm.ads, mm.region),
        };
        if (dm.hidden.words) rec.hidden = dm.hidden;
        if (dm.broken.length || dm.target) rec.jumpLinks = { broken: dm.broken, deepLink: null, target: dm.target };
        if (dm.target)
          try {
            rec.jumpLinks.deepLink = await visit(
              tab,
              `${url.split("#")[0]}#${encodeURIComponent(dm.target)}`,
              { device: DESKTOP, userAgent: ua.desktop, settleMs: 1500, ...at },
              p => evaluate(p, `(${landed})(${JSON.stringify(dm.target)})`),
            );
          } catch (e) {
            M.notes.push(`Couldn't test a jump to ${quote(`#${dm.target}`)} on ${url} (${why(e)}).`);
          } // the jump link is page text
        rec.errors = [...errors].slice(0, 10);
        M.pages.push(rec);
        if (addsText(rec.words.html, rec.words.rendered))
          add(
            "render-adds-text",
            url,
            `${rec.words.html} words in the HTML, ${rec.words.rendered} after JavaScript runs`,
          );
        if (rec.menu === "closed")
          add(
            "mobile-menu-closed",
            url,
            `the menu button “${mm.menu.toggle}” showed ${mm.menu.revealed} of the ${mm.menu.hidden} menu links desktop shows`,
          );
        if (rec.menu === "no-button") noButton.push(new URL(url).pathname);
        const tricked = hiddenTextOf(dm.tricks);
        if (tricked) add("hidden-text", url, tricked);
        if (rec.ads > 0.3)
          add(
            "mobile-ad-density",
            url,
            `ads take ${Math.round(rec.ads * 100)}% of the page's height on a phone, between the header and the footer`,
          );
      }
      if (!visual) continue;
      try {
        const v = await visit(chrome, url, { device: PHONE, userAgent: ua.phone, lab: true, settleMs: 500, ...at }, p =>
          evaluate(p, LAB_READ),
        );
        const shifted = shiftersOf(v.shifts);
        V.lab.push({
          url,
          lcp: v.lcp ? Math.round(v.lcp) : null,
          cls: Math.round(clsOf(v.shifts) * 1000) / 1000,
          tbt: Math.round(v.tbt),
          ...(shifted.length ? { shifted } : {}),
          ...(v.lcpNode ? { lcpNode: v.lcpNode } : {}),
        });
      } catch (e) {
        V.notes.push(`Couldn't measure lab speed for ${url} (${why(e)}).`);
      }
      if (list.length > 1 && i < BF_PAGES)
        try {
          // Back needs a page to come back from: the next one in the sample
          const reasons = await visit(
            chrome,
            url,
            { device: DESKTOP, userAgent: ua.desktop, settleMs: 200, ...at },
            p => goBack(p, list[(i + 1) % list.length]),
          );
          if (reasons) {
            V.bfTested++;
            const blockers = blockersOf(reasons);
            if (blockers.length) add("bfcache-blocked", url, `Chrome names: ${blockers.join("; ")}`);
          } else V.notes.push(`Chrome didn't report the back/forward cache test on ${url} within 10 s.`);
        } catch (e) {
          V.notes.push(`Couldn't run the back/forward cache test on ${url} (${why(e)}).`);
        }
    }
    const { notes } = M;
    if (chosen) {
      const errors = new Set();
      try {
        const x = await visit(
          watch(chrome, errors),
          chosen.url,
          { device: PHONE, userAgent: ua.phone, settleMs: 1000, deadline: Date.now() + 120000, checkAddress },
          async p => {
            for (const s of steps) {
              if (s.do === "scroll") await evaluate(p, `(${scrollAll})()`);
              else if (s.do === "wait") await sleep(s.ms);
              else if (await evaluate(p, `(${clickOn})(${JSON.stringify(s.selector)})`)) await sleep(500);
              else
                notes.push(
                  `--render-steps: nothing on the page you chose matched “${s.selector}”, so that click was skipped.`,
                );
            }
            const r = await evaluate(p, `(${pageMore})(true, ${JSON.stringify(chosen.raw ?? null)})`);
            if (screenshotDir) {
              await shoot(p, join(screenshotDir, "chosen-mobile.png"));
              await fullPage(p, join(screenshotDir, "chosen-mobile-full.jpg"), PHONE);
            }
            return r;
          },
        );
        M.chosen = {
          url: chosen.url,
          steps: steps.length ? chosen.steps.trim() : null,
          words: { html: x.rawWords ?? null, rendered: x.words },
          changes: chosen.raw ? compareRendered(chosen.raw, x.html) : [],
          gate: gateOf(x.html),
          errors: [...errors].slice(0, 10),
        };
        notes.push(
          `Rendered the page you chose, ${chosen.url}, at phone size${steps.length ? " after your steps" : ""}${screenshotDir ? ", with screenshots (chosen-mobile.png and chosen-mobile-full.jpg)" : ""}. Information only.`,
        );
      } catch (e) {
        notes.push(`Couldn't render the page you chose, ${chosen.url} (${why(e)}).`);
      }
    }
  } finally {
    if (!session) await chrome.close();
  }
  const { checked, bfTested } = V;
  if (checked)
    V.notes.push(
      `Loaded ${checked} sample page(s) at desktop (1366×768) and phone (390×844) size${screenshotDir ? ", with screenshots" : ""}${bfTested ? `, and ran Chrome's back/forward cache test on ${bfTested} of them` : ""}. Lab speed comes from one phone load with 4× CPU slowdown on slow 4G: indicative only, it won't match Lighthouse.`,
    );
  if (smallText.length)
    V.notes.push(
      `On a phone, the main text is under 16 px on ${smallText.length} page${smallText.length === 1 ? "" : "s"}: ${smallText.join(", ")}. Information only: 16 px is the browsers' default text size, and main text under 12 px is a finding (mobile-small-text).`,
    );
  if (checked && containerArgs().length)
    V.notes.push(
      "Chrome ran without its security sandbox (--no-sandbox), because this runs as root on Linux or inside a container, where the sandbox can't start. The sample pages' scripts ran with fewer protections than in a normal browser; to keep the sandbox, run the audit as an ordinary user outside a container.",
    );
  if (M.checked)
    M.notes.push(
      `${visual ? "Read the same" : "Loaded"} ${M.checked} sample page(s) ${visual ? "" : "again "}at desktop and phone size for browser errors, the first screen, the phone menu, ads, hidden text and jump links${screenshotDir ? `, with whole-page, 1920×1080 and 768×1024 (tablet) screenshots${clean ? " and copies without cookie bars and chat widgets" : ""}` : ""}.`,
    );
  if (M.checked && screenshotDir)
    M.notes.push(
      `The screenshots are in ${screenshotDir}. Look through them for text that overlaps or is cut off, images that are stretched, squashed or blurry, and layouts that break at one of the sizes, and report what you find with the file name.`,
    );
  if (gates.length)
    M.notes.push(
      `Chrome got a login screen or a paywall instead of the page on ${gates.join(", ")}. Reported only: nothing was typed in, and these weren't measured as the page.`,
    );
  if (noButton.length)
    M.notes.push(
      `On a phone, ${noButton.join(", ")} ${noButton.length === 1 ? "hides" : "hide"} the menu links desktop shows, and no menu button was found to open them. Check the menu by hand on a phone.`,
    );
  return { visual: V, more: M };
}
