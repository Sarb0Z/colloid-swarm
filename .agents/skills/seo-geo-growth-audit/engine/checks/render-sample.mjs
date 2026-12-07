// @ts-check
// More from the render sample: menus, ads, hidden text, step runs, errors and screenshots, read in the same Chrome session.
import { writeFileSync } from "node:fs";
import { evaluate } from "./chrome-load.mjs";

// ---------- more from the render sample ----------
// The render checks share the phone checks' loads, and every load goes through visit() and its guard. --render-page
// renders one chosen page after its steps, which only scroll, click and wait: nothing is ever typed into a page.

export const MORE_CHECKS = {
  "render-adds-text": [
    "REND-01",
    "medium",
    n => `${n} page(s) get most of their text only after JavaScript runs`,
    "The HTML the server sends holds less than half of the words the page shows; JavaScript adds the rest. Crawlers that don't run JavaScript (most AI crawlers, and Google's first pass) see only the part in the HTML.",
    "Render the text on the server (server rendering or static generation) and keep client JavaScript for interactivity. If a widget adds it (reviews, related items), pick one that can output HTML on the server.",
  ],
  "mobile-menu-closed": [
    "REND-11",
    "low",
    n => `${n} page(s) have a phone menu button that doesn't open the menu`,
    "On a phone these pages hide their menu links behind a button, and when Chrome tapped the button the links still didn't show. Visitors on phones can't reach the rest of the site from the menu.",
    "Tap the button on a real phone. It needs a click handler that shows the menu (or use a `<details>` element), the menu must not open behind another layer, and `aria-expanded` should follow the menu's state.",
  ],
  "mobile-ad-density": [
    "REND-11",
    "medium",
    n => `${n} page(s) are more than 30% ads on a phone`,
    "Ads take more than 30% of the page's height on a phone, measured between the header and the footer. The Coalition for Better Ads lists mobile ad density over 30% among the ad experiences people find most annoying (betterads.org/mobile-ad-density-higher-than-30), and Google's page-experience questions ask whether a page avoids “an excessive amount of ads that distract from or interfere with the main content”.",
    "Show fewer ad slots on phones: drop some in-content units and sticky stacks, and keep ads under 30% of the height between the header and the footer.",
  ],
  "hidden-text": [
    "CONTENT-11",
    "low",
    n => `${n} page(s) may hide text from visitors in ways Google's spam policies name`,
    "Chrome loaded these pages at desktop size and found text visitors can't see because of how it's styled: the same colour as the background (a contrast under 1.1:1, our own line), a font size or opacity of 0, or placed off the screen with CSS. Google's spam policies name each of these as hidden text when it's there to manipulate search engines. This is only a possible issue: it counts from 20 words (our own line), and accordions, tabs, sliders, menus, tooltips and text for screen readers aren't counted, as Google allows them, nor is text that fades in as the page scrolls or that sits over an image.",
    "Find the text the evidence names in the page or its template. If it's there for search engines, remove it or show it to visitors. If it's a design slip (a colour that matches the background only in this layout, a label meant for screen readers), restyle it so visitors can read it, or use a screen-reader-only class (`sr-only`, `visually-hidden`).",
  ],
};

// Google's spam policies name same-colour text, a font size or opacity of 0, and text moved off-screen with CSS. The
// contrast ratio is WCAG's; under 1.1:1 is a local line. Runs in the page as source text, so it's self-contained.
// https://developers.google.com/search/docs/essentials/spam-policies#hidden-text-and-links
// https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio
/** @param {{ fontSize: number, opacity: number, animated: boolean, right: number, bottom: number, color: number[] | null, background: number[] | null, behind: boolean }} f */
export function hiddenHow(f) {
  if (f.fontSize < 1) return "font size 0";
  if (f.opacity === 0 && !f.animated) return "opacity 0";
  if (f.right <= 0 || f.bottom <= 0) return "off-screen";
  const lum = c =>
    c
      .slice(0, 3)
      .map(v => (v / 255 <= 0.04045 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4))
      .reduce((n, v, i) => n + v * [0.2126, 0.7152, 0.0722][i], 0);
  if (f.color?.[3] === 1 && f.background?.[3] === 1) {
    const [a, b] = [lum(f.color), lum(f.background)].sort((x, y) => y - x);
    if ((a + 0.05) / (b + 0.05) < 1.1 && !f.behind) return "same colour as the background";
  }
  return null;
}
// Local line: 20 words, so a stray label or two isn't a finding.
export function hiddenTextOf(t) {
  if (!t || !(t.words >= 20)) return null;
  const e = t.examples?.[0];
  return `${t.words} words: ${Object.entries(t.by || {})
    .map(([how, n]) => `${how} ${n}`)
    .join(", ")}${e ? `; e.g. “${e.text}” (${e.how})` : ""}`;
}

// Local lines: twice the HTML's words and at least 200 more, since a consent banner or small widget adds less.
export const addsText = (html, rendered) => html != null && rendered >= 2 * html && rendered - html >= 200;

// Mobile ad density as the Better Ads Standard measures it: ad heights, overlaps counted once, over the height between
// header and footer. https://www.betterads.org/mobile-ad-density-higher-than-30/
export function adShare(ads, [top, bottom]) {
  if (!ads.length || bottom - top < 1) return null;
  let sum = 0,
    end = -Infinity;
  for (const [a, b] of ads
    .map(([a, b]) => [Math.max(a, top), Math.min(b, bottom)])
    .filter(([a, b]) => b > a)
    .sort((x, y) => x[0] - y[0]))
    if (b > end) {
      sum += b - Math.max(a, end);
      end = b;
    }
  return Math.round((sum / (bottom - top)) * 100) / 100;
}

// Local lines: under 3 hidden links needs no button, and a menu opens when it shows at least half of them.
export function menuVerdict({ hidden = 0, toggle, covered, revealed = 0 }) {
  return hidden < 3
    ? "none-needed"
    : !toggle
      ? "no-button"
      : covered
        ? "covered"
        : revealed >= hidden / 2
          ? "opens"
          : "closed";
}

// --render-steps: "scroll; click <CSS selector>; wait <ms>", by semicolons or lines, 20 steps and 10 s a wait at most.
export function parseSteps(text = "") {
  return String(text)
    .split(/[;\n]/)
    .map(s => s.trim())
    .filter(Boolean)
    .slice(0, 20)
    .map(s => {
      const [, verb, rest] = s.match(/^(\w+)\s*(.*)$/) || [];
      if (verb === "scroll" && !rest) return { do: "scroll" };
      if (verb === "click" && rest) return { do: "click", selector: rest };
      if (verb === "wait" && /^\d+$/.test(rest)) return { do: "wait", ms: Math.min(Number(rest), 10000) };
      throw new Error(`can't read the step “${s}”: use scroll, click <CSS selector> or wait <milliseconds>`);
    });
}

// A request the guard blocked (ERR_BLOCKED_BY_CLIENT) isn't the page's error, nor is the /favicon.ico the browser asks
// for on its own (META-10 covers favicons).
export function errorOf(method, p) {
  const line = s =>
    String(s ?? "")
      .split("\n")[0]
      .trim()
      .slice(0, 200);
  const at = (url, n) =>
    url ? ` (${url.split(/[?#]/)[0].split("/").pop() || url}${n != null ? `:${n + 1}` : ""})` : "";
  if (method === "Runtime.exceptionThrown") {
    const d = p.exceptionDetails || {},
      x = d.exception || {};
    return line(x.description || (x.value !== undefined ? `${d.text} ${x.value}` : d.text)) + at(d.url, d.lineNumber);
  }
  if (method === "Runtime.consoleAPICalled")
    return p.type === "error"
      ? line(`console.error: ${(p.args || []).map(a => a.value ?? a.description ?? "").join(" ")}`)
      : null;
  if (method === "Log.entryAdded") {
    const e = p.entry || {};
    return e.level === "error" && !/ERR_BLOCKED_BY_CLIENT/.test(e.text) && !/\/favicon\.ico$/.test(e.url || "")
      ? line(e.text) + at(e.url)
      : null;
  }
  return null;
}

// For the type checker only, which has Node's types and no DOM. The functions below run in the page as source text,
// as `(${fn})(args)`, so each is self-contained and uses the page's own globals.
const {
  document,
  getComputedStyle,
  NodeFilter,
  DOMParser,
  location,
  innerWidth,
  innerHeight,
  scrollX,
  scrollY,
  scrollBy,
  scrollTo,
} = /** @type {any} */ ({});
// Words are counted as the crawler counts them, without consent and chat widgets. Hidden text leaves out accordions,
// tabs, menus, dialogs and text for screen readers, which Google's spam policies don't count as hidden. raw is HTML to
// count the same way; judge is hiddenHow, for the text styled out of sight (tricks).
// https://developers.google.com/search/docs/essentials/spam-policies#hidden-text-and-links
export function pageMore(withHtml, raw, judge) {
  const css = e => getComputedStyle(e),
    shown = e => e.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  const cls = e => `${e.id} ${e.getAttribute("class") || ""}`;
  const memo = f => {
    const m = new Map(),
      g = e => {
        if (!m.has(e)) m.set(e, f(e, g));
        return m.get(e);
      };
    return g;
  };
  const JUNK =
    /onetrust|cookiebot|cybot|didomi|usercentrics|quantcast|qc-cmp|\bcmp\b|consent|cookie|intercom|drift|crisp|zendesk|hubspot-messages|tawk|livechat|tidio|freshchat|olark|chat/i;
  const junk = memo((e, self) => !!e && e.tagName !== "BODY" && (JUNK.test(cls(e)) || self(e.parentElement)));
  const SEG = new Intl.Segmenter(undefined, { granularity: "word" }),
    NOSPACE = /[\p{scx=Han}\p{scx=Hira}\p{scx=Kana}\p{scx=Thai}\p{scx=Laoo}\p{scx=Khmr}\p{scx=Mymr}]/u;
  const count = t =>
    NOSPACE.test(t)
      ? [...SEG.segment(t)].filter(s => s.isWordLike).length
      : t.split(/\s+/).filter(w => /[\p{L}\p{N}]/u.test(w)).length;
  const textsOf = d => {
    const out = [];
    if (d.body)
      for (const w = d.createTreeWalker(d.body, NodeFilter.SHOW_TEXT); w.nextNode();) {
        const p = w.currentNode.parentElement;
        if (p && w.currentNode.data.trim() && !p.closest("script, style, noscript, template, svg, title"))
          out.push([w.currentNode.data, p, w.currentNode]);
      }
    return out;
  };
  const wordsIn = d =>
    count(
      textsOf(d)
        .filter(([, p]) => !junk(p))
        .map(([t]) => t)
        .join(" "),
    );
  const vw = innerWidth,
    vh = innerHeight,
    texts = textsOf(document);
  const box = e => e.getBoundingClientRect(),
    across = e => {
      const r = box(e);
      return shown(e) && r.width > 0 && r.height > 0 && r.right > 0 && r.left < vw;
    };
  const first = e => across(e) && box(e).top < vh && box(e).bottom > 0;
  const label = e => (e.innerText || e.value || e.getAttribute("aria-label") || "").replace(/\s+/g, " ").trim();
  const h1 = [...document.querySelectorAll("h1")].find(shown);
  const cta = [
    ...document.querySelectorAll('button, [role="button"], input[type="submit" i], input[type="button" i], a[href]'),
  ].find(e => {
    if (
      e.closest('nav, [role="navigation"], footer, form[role="search"]') ||
      e.matches("[aria-expanded], [aria-controls], [aria-haspopup]") ||
      junk(e) ||
      !first(e)
    )
      return false;
    const t = label(e);
    if (t.length < 2 || t.length > 40 || !/\p{L}/u.test(t)) return false;
    return (
      !e.matches("a") ||
      /\b(btn|button|cta)\b/i.test(cls(e)) ||
      !/^(rgba\(0, 0, 0, 0\)|transparent)$/.test(css(e).backgroundColor)
    );
  });
  const here = location.href.split("#")[0],
    frag = a => {
      try {
        return decodeURIComponent(a.hash.slice(1));
      } catch {
        return a.hash.slice(1);
      }
    };
  const broken = [
    ...new Set(
      [...document.querySelectorAll('a[href*="#"]')]
        .filter(
          a =>
            a.href.split("#")[0] === here &&
            a.hash.length > 1 &&
            !/^#([!\/:]|top$)/i.test(a.hash) &&
            !a.matches('[role="button"], [role="tab"], [aria-controls], [data-toggle], [data-bs-toggle]'),
        )
        .map(frag)
        .filter(id => !document.getElementById(id) && !document.getElementsByName(id).length),
    ),
  ].slice(0, 10);
  const target =
    [...document.querySelectorAll("h2[id], h3[id], section[id]")].find(
      e => shown(e) && box(e).top + scrollY >= 1.5 * vh,
    )?.id || null;
  const AD =
    'ins.adsbygoogle, [id^="div-gpt-ad"], [id^="google_ads_iframe"], iframe[src*="doubleclick.net"], iframe[src*="googlesyndication.com"], iframe[src*="amazon-adsystem.com"], iframe[src*="adnxs.com"], [data-ad-slot], [data-ad-unit-path], amp-ad, .advertisement, .ad-slot, .ad-unit, .ad-container';
  const ads = [...document.querySelectorAll(AD)]
    .filter(shown)
    .map(box)
    .filter(r => r.height >= 20 && r.width >= 50)
    .map(r => [r.top + scrollY, r.bottom + scrollY]);
  const outside = e => !e.closest("main, article") && shown(e);
  const hdr = [...document.querySelectorAll('header, [role="banner"]')].find(outside),
    ftr = [...document.querySelectorAll('footer, [role="contentinfo"]')].filter(outside).pop();
  const controlled = new Set(
    [...document.querySelectorAll("[aria-controls]")]
      .flatMap(e => e.getAttribute("aria-controls").split(/\s+/))
      .filter(Boolean),
  );
  const SKIP =
    'details, dialog, nav, [role="navigation"], [role="menu"], [role="menubar"], [role="tabpanel"], [role="dialog"], [role="tooltip"], [aria-modal="true"], [hidden="until-found"], select, datalist, button, [role="button"], label';
  const TOGGLED =
    /accordion|collaps|tab-?pane|tabpanel|tab-content|dropdown|sub-?menu|mega-?menu|modal|popup|popover|tooltip|offcanvas|drawer|slide|carousel|swiper|faq|menu/i;
  const SR =
    /\b(sr-only|visually-?hidden|screen-reader-text|screen-reader-only|a11y-hidden|assistive-text|element-invisible|u-hidden-visually|off-?screen)\b/i;
  const hideOf = memo((e, self) => {
    if (!e || e.tagName === "BODY") return null;
    const up = self(e.parentElement);
    if (up === "skip" || e.matches(SKIP) || TOGGLED.test(cls(e)) || controlled.has(e.id) || junk(e)) return "skip";
    if (up) return up;
    const s = css(e);
    if (
      SR.test(cls(e)) ||
      (s.position === "absolute" &&
        e.offsetWidth <= 1 &&
        e.offsetHeight <= 1 &&
        (s.overflow === "hidden" || s.clip !== "auto"))
    )
      return "skip";
    const how = e.hidden
      ? "hidden attribute"
      : s.display === "none"
        ? "display:none"
        : e.getAttribute("aria-hidden") === "true"
          ? "aria-hidden"
          : null;
    return how ? { how, block: e } : null;
  });
  // What judge (hiddenHow) reads for text shown the ordinary way. behind is read only when asked: whether a picture, a
  // background or another painted box overlaps the text, so what's behind it can't be told.
  const rgb = s => {
    const m = /^rgba?\(([\d.]+),\s*([\d.]+),\s*([\d.]+)(?:,\s*([\d.]+))?\)$/.exec(s);
    return m ? [+m[1], +m[2], +m[3], m[4] == null ? 1 : +m[4]] : null;
  };
  const fadeOf = memo((e, self) => {
    if (!e) return { opacity: 1, animated: false };
    const up = self(e.parentElement),
      s = css(e);
    if (up.opacity === 0 || +s.opacity !== 0) return up;
    const animated =
      s.transitionDuration.split(",").some(d => parseFloat(d) > 0) ||
      s.animationName !== "none" ||
      e.hasAttribute("data-aos") ||
      /\b(aos|wow|animate|animated|fade|reveal)/i.test(cls(e));
    return { opacity: 0, animated };
  });
  const bgOf = memo((e, self) => {
    if (!e) return [255, 255, 255, 1]; // the canvas
    const s = css(e);
    if (s.backgroundImage !== "none") return null;
    const c = rgb(s.backgroundColor);
    return c && c[3] > 0 ? c : self(e.parentElement);
  });
  let painted = null;
  const behindOf = (p, r) =>
    (painted ||= [...document.body.querySelectorAll("*")]
      .filter(e => {
        if (/^(img|video|canvas|picture|iframe|object|embed|svg)$/i.test(e.tagName)) return true;
        const s = css(e);
        return s.backgroundImage !== "none" || (rgb(s.backgroundColor)?.[3] || 0) > 0;
      })
      .map(e => [e, box(e)])).some(
      ([e, b]) => !e.contains(p) && b.left < r.right && b.right > r.left && b.top < r.bottom && b.bottom > r.top,
    );
  const range = document.createRange();
  const factsOf = (p, node) => {
    range.selectNodeContents(node);
    const r = range.getBoundingClientRect(),
      s = css(p),
      f = fadeOf(p),
      none = !r.width && !r.height;
    return {
      fontSize: parseFloat(s.fontSize),
      opacity: f.opacity,
      animated: f.animated,
      right: none ? Infinity : r.right + scrollX,
      bottom: none ? Infinity : r.bottom + scrollY,
      color: rgb(s.color),
      background: bgOf(p),
      get behind() {
        return behindOf(p, r);
      },
    };
  };
  const tally = () => ({ words: 0, by: {}, blocks: new Map() });
  const put = (t, how, block, text) => {
    const n = count(text);
    if (!n) return;
    t.words += n;
    t.by[how] = (t.by[how] || 0) + n;
    const b = t.blocks.get(block) || t.blocks.set(block, { how, words: 0, text: "" }).get(block);
    b.words += n;
    if (b.text.length < 80) b.text += " " + text.trim();
  };
  const report = t => ({
    words: t.words,
    by: t.by,
    examples: [...t.blocks.values()]
      .sort((a, b) => b.words - a.words)
      .slice(0, 3)
      .map(b => ({ how: b.how, words: b.words, text: b.text.replace(/\s+/g, " ").trim().slice(0, 80) })),
  });
  const hidden = tally(),
    tricks = tally();
  for (const [t, p, node] of texts) {
    const h = hideOf(p),
      k = !h && judge ? judge(factsOf(p, node)) : null;
    if (h && h !== "skip") put(hidden, h.how, h.block, t);
    else if (k) put(tricks, k, p, t);
  }
  return {
    words: wordsIn(document),
    ...(raw != null ? { rawWords: wordsIn(new DOMParser().parseFromString(raw, "text/html")) } : {}),
    h1: h1 ? first(h1) : null,
    cta: cta ? label(cta) : null,
    nav: [
      ...new Set(
        [...document.querySelectorAll('nav a[href], [role="navigation"] a[href]')].filter(across).map(a => a.href),
      ),
    ].slice(0, 60),
    broken,
    target,
    ads,
    region: [hdr ? box(hdr).bottom + scrollY : 0, ftr ? box(ftr).top + scrollY : document.documentElement.scrollHeight],
    hidden: report(hidden),
    tricks: report(tricks),
    ...(withHtml ? { html: document.documentElement.outerHTML } : {}),
  };
}
// The desktop nav links (`nav`) a phone hides everywhere on the page, and the button that should show them, by its name.
export function menuFind(nav) {
  const shown = e => e.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  const reach = e => {
    const r = e.getBoundingClientRect();
    return shown(e) && r.width > 0 && r.height > 0 && r.right > 0 && r.left < innerWidth;
  };
  const links = [...document.querySelectorAll("a[href]")],
    hrefs = nav.filter(h => !links.some(a => a.href === h && reach(a)));
  if (hrefs.length < 3) return { hidden: hrefs.length };
  const here = location.href.split("#")[0];
  const name = e =>
    `${e.getAttribute("aria-label") || ""} ${e.innerText || ""} ${e.title || ""} ${e.id} ${e.getAttribute("class") || ""} ${e.getAttribute("aria-controls") || ""}`;
  const toggle = [
    ...document.querySelectorAll(
      'button, [role="button"], a[href], label[for], summary, [aria-controls], [aria-expanded]',
    ),
  ].find(
    e =>
      reach(e) &&
      e.getBoundingClientRect().top < innerHeight &&
      !(e.matches("a[href]") && e.href.split("#")[0] !== here) &&
      /menu|navigation|\bnav\b|hamburger|burger|navbar-toggle|nav-toggle|toggle-nav/i.test(name(e)),
  );
  if (!toggle) return { hidden: hrefs.length, toggle: null };
  const r = toggle.getBoundingClientRect(),
    x = r.left + r.width / 2,
    y = r.top + r.height / 2,
    top = document.elementFromPoint(x, y);
  return {
    hidden: hrefs.length,
    hrefs,
    x,
    y,
    covered: !(top && (top === toggle || toggle.contains(top) || top.contains(toggle))),
    toggle:
      (toggle.getAttribute("aria-label") || toggle.innerText || toggle.title || "")
        .replace(/\s+/g, " ")
        .trim()
        .slice(0, 40) || "the menu button",
  };
}
// After the tap, the menu links shown: as soon as half of them show (menuVerdict's line for a menu that opens), else
// what shows after `ms` (menus slide in).
export function menuReached(hrefs, ms) {
  const reach = e => {
    const r = e.getBoundingClientRect();
    return (
      e.checkVisibility({ opacityProperty: true, visibilityProperty: true }) &&
      r.width > 0 &&
      r.height > 0 &&
      r.right > 0 &&
      r.left < innerWidth
    );
  };
  const count = () => {
    const links = [...document.querySelectorAll("a[href]")];
    return hrefs.filter(h => links.some(a => a.href === h && reach(a))).length;
  };
  const end = Date.now() + ms;
  return new Promise(ok => {
    const tick = () => {
      const n = count();
      if (n >= hrefs.length / 2 || Date.now() >= end) ok(n);
      else setTimeout(tick, 50);
    };
    tick();
  });
}
// After a load at #id: still at the target, and the #id still in the address? (Google's "Read more" deep links.)
export function landed(id) {
  const t = document.getElementById(id);
  if (!t) return null;
  const r = t.getBoundingClientRect(),
    inView = r.bottom > 0 && r.top < innerHeight,
    kept = location.hash.slice(1) === id || location.hash.slice(1) === encodeURIComponent(id);
  return inView && kept ? "ok" : inView ? "hash-removed" : kept ? "scrolled-away" : "both";
}
// Down the page a screen at a time so lazy images and infinite lists load (40 screens at most), then back to the top.
export async function scrollAll() {
  const wait = ms => new Promise(ok => setTimeout(ok, ms)),
    root = document.scrollingElement || document.documentElement;
  for (let i = 0; i < 40 && scrollY + innerHeight < root.scrollHeight - 1; i++) {
    const y = scrollY;
    scrollBy(0, Math.max(200, innerHeight * 0.8));
    await wait(150);
    if (scrollY === y) break;
  }
  await wait(300);
  scrollTo(0, 0);
  await Promise.race([Promise.all([...document.images].map(i => i.decode().catch(() => {}))), wait(3000)]);
}
// Hides cookie bars and chat widgets (fixed or sticky layers named so, or inside one) for a clean screenshot; false
// shows them again.
export function hideJunk(on) {
  const JUNK =
    /onetrust|cookiebot|cybot|didomi|usercentrics|quantcast|qc-cmp|\bcmp\b|consent|cookie|intercom|drift|crisp|zendesk|hubspot-messages|tawk|livechat|tidio|freshchat|olark|chat/i;
  document.getElementById("seo-supervisor-hide")?.remove();
  if (!on) return 0;
  let n = 0;
  for (const e of document.querySelectorAll("body *")) {
    if (!/^(fixed|sticky)$/.test(getComputedStyle(e).position)) continue;
    let hit = false;
    for (let a = e; a && a !== document.body && !hit; a = a.parentElement)
      hit = JUNK.test(
        `${a.id} ${a.getAttribute("class") || ""} ${a.tagName === "IFRAME" ? `${a.src} ${a.title}` : ""}`,
      );
    if (hit) {
      e.setAttribute("data-seo-supervisor-hide", "");
      n++;
    }
  }
  const style = document.createElement("style");
  style.id = "seo-supervisor-hide";
  style.textContent = "[data-seo-supervisor-hide]{display:none!important}";
  document.head.append(style);
  return n;
}
export function clickOn(selector) {
  const e = document.querySelector(selector);
  if (!e) return false;
  e.scrollIntoView({ block: "center" });
  e.click();
  return true;
}

// Local cap, in CSS px: Chrome can't draw much past 16,384 px.
export const FULL_MAX = 12000;
// Resized in the desktop load, not loaded again, so a page that lays itself out only on load keeps its 1366 px layout.
export const SIZES = [
  ["desktop-1920", { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false }],
  ["tablet", { width: 768, height: 1024, deviceScaleFactor: 1, mobile: false }],
];
export const shoot = async (page, file, opts = { format: "png" }) =>
  writeFileSync(file, Buffer.from((await page.send("Page.captureScreenshot", opts)).data, "base64"));
// The whole page after scrolling through it, at CSS-pixel size, as JPEG to keep the files small.
export async function fullPage(page, file, device) {
  await evaluate(page, `(${scrollAll})()`);
  const { cssContentSize: c } = await page.send("Page.getLayoutMetrics");
  await shoot(page, file, {
    format: "jpeg",
    quality: 70,
    captureBeyondViewport: true,
    clip: {
      x: 0,
      y: 0,
      width: Math.ceil(c.width),
      height: Math.min(Math.ceil(c.height), FULL_MAX),
      scale: 1 / device.deviceScaleFactor,
    },
  });
}
export async function cleanShot(page, file) {
  if (await evaluate(page, `(${hideJunk})(true)`)) await shoot(page, file);
  await evaluate(page, `(${hideJunk})(false)`);
}
// The tab's browser errors go into `errors` from before the page loads: visit() opens its tab with chrome.newPage().
export const watch = (chrome, errors) => ({
  ...chrome,
  async newPage() {
    const page = await chrome.newPage();
    for (const m of ["Runtime.exceptionThrown", "Runtime.consoleAPICalled", "Log.entryAdded"])
      page.on(m, p => {
        const e = errorOf(m, p);
        if (e) errors.add(e);
      });
    await page.send("Runtime.enable");
    await page.send("Log.enable");
    return page;
  },
});
