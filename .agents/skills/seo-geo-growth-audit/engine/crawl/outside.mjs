// @ts-check
import { RULES } from "./catalog.mjs";
import { isPublic, urlOr } from "./fetch.mjs";
import { checkSpeed, sampleUrls, PSI_ENDPOINT, speedTrend, CRUX_HISTORY_ENDPOINT } from "../checks/speed.mjs";
import { cspDetail, openSession, renderPage, renderFindings, renderAll, scriptRedirect } from "../checks/render.mjs";
import { dirname, resolve } from "node:path";
import { checkPages as browserChecks } from "../checks/visual.mjs";
import { checkLighthouse, findLighthouse, ALL_CAP } from "../checks/lighthouse.mjs";

/** @typedef {{ trend?: any, lcpBreakdown?: any, note?: string }} TrendResult */

// Real-user speed from PageSpeed Insights and the CrUX history, phone and with --desktop desktop. Outside checks only.
export async function realUserSpeed({
  add,
  args,
  OUTSIDE,
  EXPECT_ORIGIN,
  DESKTOP,
  htmlPages,
  indexable,
  evalRules,
  notes,
  notChecked,
}) {
  /** @type {{ strategy: string, samples: any[], trend?: any, lcpBreakdown?: any, desktop?: any, tablet?: any, pageTrend?: any }} */
  let speed;
  let speedReason = OUTSIDE
    ? "Speed data needs the public, live site; pass --site-origin."
    : "Outside checks are off. With the owner's go-ahead, --outside fetches real-user speed data from Google PageSpeed Insights.";
  const SPEED_ON = OUTSIDE && isPublic(EXPECT_ORIGIN),
    PSI_AT = typeof args["psi-endpoint"] === "string" ? args["psi-endpoint"] : PSI_ENDPOINT,
    CRUX_AT = typeof args["crux-endpoint"] === "string" ? args["crux-endpoint"] : CRUX_HISTORY_ENDPOINT;
  const speedUrls = SPEED_ON
    ? sampleUrls(
        htmlPages
          .filter(p => indexable(p) && !p.clientOnly)
          .map(p => {
            const x = new URL(p.finalUrl);
            return EXPECT_ORIGIN + x.pathname + x.search;
          }),
      )
    : [];
  let speedLimited = false;
  if (SPEED_ON) {
    const r = await checkSpeed(speedUrls, { add, endpoint: PSI_AT, key: process.env.PSI_API_KEY });
    if (r.samples.length) speed = { strategy: "mobile", samples: r.samples };
    notes.push(...r.notes);
    speedLimited = r.limited;
    // PERF-01 counts as checked only when real-user data came back for at least one page.
    if (r.samples.some(s => s.field)) {
      evalRules("PERF-01");
      speedReason = null;
    } else
      speedReason = r.limited
        ? "PageSpeed refused the requests. Set PSI_API_KEY (a free Google Cloud API key for the PageSpeed Insights API) and re-run."
        : "No real-user data came back for the sampled pages (too few Chrome visits, or PageSpeed failed); see the notes.";
  }
  if (speedReason) notChecked.push({ rule: "PERF-01", area: `PERF-01 ${RULES["PERF-01"][0]}`, reason: speedReason });
  // The 25-week trend for the whole origin, only with a key (CRUX_API_KEY, or a PSI_API_KEY with the CrUX API enabled).
  const CRUX_KEY = process.env.CRUX_API_KEY || process.env.PSI_API_KEY;
  if (SPEED_ON && CRUX_KEY) {
    const t = /** @type {TrendResult} */ (
      await speedTrend(EXPECT_ORIGIN, { key: CRUX_KEY, endpoint: CRUX_AT }).catch(e => ({
        note: `CrUX history failed (${e.message}).`,
      }))
    );
    if (t.trend)
      speed = {
        ...(speed || { strategy: "mobile", samples: [] }),
        trend: t.trend,
        ...(t.lcpBreakdown ? { lcpBreakdown: t.lcpBreakdown } : {}),
      };
    if (t.note) notes.push(t.note);
  }
  // Desktop never makes a finding or counts in the score: PERF-01 is about phones, the version Google indexes.
  if (DESKTOP && !OUTSIDE)
    notes.push(
      "--desktop runs only with outside checks on (--outside): it sends the sample URLs to Google PageSpeed Insights again, for desktop. It didn't run.",
    );
  else if (DESKTOP && !SPEED_ON)
    notes.push("--desktop didn't run: speed data needs the public, live site; pass --site-origin.");
  else if (DESKTOP && speedLimited)
    notes.push(
      "--desktop didn't run: PageSpeed refused the phone requests, so the desktop ones weren't sent. Set PSI_API_KEY (a free Google Cloud API key for the PageSpeed Insights API) and re-run.",
    );
  else if (DESKTOP) {
    const d = await checkSpeed(speedUrls, {
      add: () => {},
      endpoint: PSI_AT,
      key: process.env.PSI_API_KEY,
      strategy: "desktop",
    });
    const t = CRUX_KEY
      ? await speedTrend(EXPECT_ORIGIN, { key: CRUX_KEY, endpoint: CRUX_AT, formFactor: "DESKTOP" }).catch(e => ({
          note: `CrUX history (desktop) failed (${e.message}).`,
        }))
      : {};
    notes.push(...d.notes, ...(t.note ? [t.note] : []));
    if (d.samples.length || t.trend)
      speed = {
        ...(speed || { strategy: "mobile", samples: [] }),
        desktop: {
          strategy: "desktop",
          samples: d.samples,
          ...(t.trend ? { trend: t.trend } : {}),
          ...(t.lcpBreakdown ? { lcpBreakdown: t.lcpBreakdown } : {}),
        },
      };
  }
  return { speed, SPEED_ON, CRUX_KEY, CRUX_AT };
}

// What JavaScript changes: each sample page rendered in one guarded Chrome session and compared with its raw HTML.
export async function renderChecks({
  browser,
  RENDER_ALL,
  RENDER_PAGE,
  OUTSIDE,
  START,
  get,
  add,
  byPage,
  htmlPages,
  indexable,
  evalRules,
  notes,
  notChecked,
}) {
  const renderSample = sampleUrls(htmlPages.filter(p => indexable(p) && !p.refreshTo).map(p => p.finalUrl)); // a meta refresh would render its target
  // --render all: every page meant to rank (as Lighthouse's all mode takes them), capped, after the time estimate.
  const renderEvery =
    browser && RENDER_ALL
      ? renderAll([...new Set(htmlPages.filter(p => indexable(p) && !p.refreshTo).map(p => p.finalUrl))], {
          log: console.log,
        })
      : null;
  const renderList = renderEvery?.urls || renderSample;
  // One Chrome behind the site's guard serves the renders (each in an isolated tab), then the phone and desktop loads.
  // Lighthouse starts its own.
  let sessionError = /** @type {Error | null} */ (null);
  const session =
    browser && (renderList.length || RENDER_PAGE)
      ? await openSession(browser, renderList[0] ?? START.href).catch(e => {
          sessionError = e;
          return null;
        })
      : null;
  let renderFailure = null;
  if (browser) {
    let rendered = 0;
    if (sessionError) renderFailure = String(sessionError.message).split("\n")[0].slice(0, 120);
    else
      for (const u of renderList) {
        try {
          const navigated = [],
            blocked = [],
            [rawRes, dom] = await Promise.all([
              get(u, { manual: false }),
              renderPage(browser, u, { navigated, blocked }, session),
            ]);
          if (rawRes.status !== 200 || !rawRes.body) {
            renderFailure ||= `the raw HTML of ${u} couldn't be fetched again`;
            continue;
          }
          rendered++;
          // The DOM is the target's, so it isn't compared with this page's HTML.
          const moved = scriptRedirect(u, navigated);
          if (moved) add("js-redirect", u, `a script sends it to ${moved}`);
          else renderFindings(u, rawRes.body, dom, { add, clientRendered: !!byPage.get(u)?.clientOnly });
          if (blocked.length) add("csp-blocks", u, cspDetail(blocked));
        } catch (e) {
          renderFailure ||= String(e.message).split("\n")[0].slice(0, 120);
        }
      }
    if (rendered) {
      evalRules("REND-06");
      notes.push(
        `Rendered ${rendered} of ${renderList.length} ${renderEvery ? "" : "sample "}page(s) in headless ${/edge/i.test(browser) ? "Edge" : "Chrome"} and compared them with the raw HTML.${renderFailure ? ` Some failed: ${renderFailure}` : ""}`,
      );
    } else
      notChecked.push({
        rule: "REND-06",
        area: `REND-06 ${RULES["REND-06"][0]}`,
        reason: `The browser at ${browser} couldn't render the sample pages (${renderFailure || "no pages to render"}).`,
      });
  } else
    notChecked.push({
      rule: "REND-06",
      area: `REND-06 ${RULES["REND-06"][0]}`,
      reason: OUTSIDE
        ? "Chrome or Edge isn't installed (or set CHROME_PATH), so rendered pages couldn't be compared with the raw HTML."
        : "Outside checks are off. With the owner's go-ahead, --outside renders sample pages in headless Chrome (running the site's own scripts) and compares them with the raw HTML.",
    });
  return { renderSample, renderEvery, session, sessionError };
}

// Phone and desktop loads, screenshots, lab speed, the back/forward cache test and the render checks, in the render session.
export async function browserLoads({
  browser,
  RENDER_PAGE,
  RENDER_STEPS,
  START,
  OUT,
  CLEAN_SHOTS,
  OUTSIDE,
  get,
  add,
  findings,
  checkedPages,
  htmlPages,
  renderSample,
  session,
  sessionError,
  evalRules,
  notes,
  notChecked,
}) {
  let labSpeed,
    visualReason = OUTSIDE
      ? "Chrome or Edge isn't installed (or set CHROME_PATH), so pages couldn't be loaded at phone size."
      : "Outside checks are off. With the owner's go-ahead, --outside loads sample pages in headless Chrome at desktop and phone size (running the site's own scripts) and saves screenshots.";
  let bfTested = 0,
    bfReason = OUTSIDE
      ? "Chrome or Edge isn't installed (or set CHROME_PATH)"
      : "outside checks are off (with the owner's go-ahead, --outside runs it in headless Chrome)";
  /** @type {{ checked: number, pages: any[], chosen: any, notes: string[] } | null} */
  let more = null; // the render checks (REND-11), read from the same loads; their notes and data go in further down
  if (browser) {
    // --render-page's raw HTML is read first for the comparison.
    let chosen = null;
    if (RENDER_PAGE) {
      const u = urlOr(RENDER_PAGE, START.href);
      if (u && /^https?:$/.test(u.protocol)) {
        const res = await get(u.href, { manual: false }).catch(() => null);
        chosen = { url: u.href, steps: RENDER_STEPS, raw: res?.status === 200 && res.body ? res.body : null };
      } else notes.push(`--render-page needs an http or https address; “${RENDER_PAGE}” isn't one, so it didn't run.`);
    }
    const failed = e => {
      const why = String(e.message).split("\n")[0].slice(0, 160);
      return {
        visual: { checked: 0, lab: [], notes: [`the browser didn't start: ${why}`], bfTested: 0 },
        more: {
          checked: 0,
          pages: [],
          chosen: null,
          notes: [`the browser didn't start for the render checks: ${why}`],
        },
      };
    };
    const both = sessionError
      ? failed(sessionError)
      : await browserChecks(browser, renderSample, {
          add,
          screenshotDir: resolve(dirname(OUT), "screenshots"),
          rawWords: new Map(htmlPages.filter(p => !p.clientOnly).map(p => [p.finalUrl, p.words])),
          clean: CLEAN_SHOTS,
          chosen,
          session,
        }).catch(failed);
    await session?.close();
    const v = both.visual;
    more = both.more;
    if (v.lab.length) labSpeed = v.lab;
    if (v.checked) {
      evalRules("REND-07", "PERF-07");
      visualReason = null;
      notes.push(...v.notes);
    } else
      visualReason = `The browser at ${browser} couldn't load the sample pages (${v.notes[0] || "no pages to load"}).`;
    bfTested = v.bfTested || 0;
    bfReason = !renderSample.length
      ? "no page meant to rank could be tested"
      : renderSample.length < 2
        ? "only one page could be tested, and Back needs a second page to come back from"
        : !v.checked
          ? "the browser couldn't load the sample pages"
          : "it timed out on every page (see the notes)";
  }
  if (visualReason)
    for (const rule of ["REND-07", "PERF-07"])
      notChecked.push({ rule, area: `${rule} ${RULES[rule][0]}`, reason: visualReason });
  // PERF-10 passes only when Chrome's own test ran; without it the HTML hints can still raise a finding, but not pass it.
  if (bfTested) evalRules("PERF-10");
  else if (!findings.has("bfcache-no-store") && !findings.has("bfcache-unload"))
    notChecked.push({
      rule: "PERF-10",
      area: `PERF-10 ${RULES["PERF-10"][0]}`,
      reason: `Chrome's back/forward cache test didn't run: ${bfReason}.${checkedPages ? " The HTML hints (Cache-Control: no-store, inline unload handlers) found nothing." : ""}`,
    });
  return { labSpeed, more };
}

// Lighthouse, an optional add-on: scores only, no findings.
export async function lighthouseRun({
  args,
  LIGHTHOUSE,
  LIGHTHOUSE_ALL,
  OUTSIDE,
  browser,
  htmlPages,
  indexable,
  renderSample,
  notes,
}) {
  let lighthouse;
  const lighthouseBin = LIGHTHOUSE && OUTSIDE ? findLighthouse() : null;
  if (LIGHTHOUSE && !OUTSIDE)
    notes.push(
      "--lighthouse runs only with outside checks on (--outside): Lighthouse loads each page and runs its scripts, analytics included. It didn't run.",
    );
  else if (LIGHTHOUSE && !lighthouseBin)
    notes.push(
      "Lighthouse isn't installed, so it didn't run. Add it with `npx seo-supervisor --with-lighthouse` (about 170 MB, outside the project), or `npm i -g lighthouse`.",
    );
  else if (lighthouseBin) {
    // all: every page meant to rank, without the sample's one-per-folder pick; the estimate prints before the runs.
    const every = [...new Set(htmlPages.filter(p => indexable(p) && !p.refreshTo).map(p => p.finalUrl))];
    // --lighthouse 20: that many pages meant to rank, the sample first and then the rest, up to all mode's cap.
    const asked = /^\d+$/.test(args.lighthouse) ? Math.min(Number(args.lighthouse), ALL_CAP) : 0;
    const r = await checkLighthouse(
      lighthouseBin,
      LIGHTHOUSE_ALL ? every : asked ? [...new Set([...renderSample, ...every])] : renderSample,
      { chromePath: browser, all: LIGHTHOUSE_ALL || asked > 0, ...(asked ? { max: asked } : {}), log: console.log },
    );
    if (r.results.length) lighthouse = r.results;
    notes.push(...r.notes);
  }
  return { lighthouse, lighthouseBin };
}
