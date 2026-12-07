# Layer 4 — Performance and Core Web Vitals

Performance is a ranking signal and a conversion multiplier. Audit the build config, the rendering strategy, and — critically — whether the measurement layer actually runs.

## Contents

- Targets
- Build and delivery checks (PF-01 to PF-09)
- Rendering strategy checks (PF-10 to PF-16)
- Measurement checks (PF-17 to PF-20)
- Third-party and asset weight checks (PF-21 to PF-22)
- Interaction, navigation and mobile checks (PF-23 to PF-27)
- Deep-dive commands
- Anti-patterns

## Targets

| Metric | Target |
|--------|--------|
| LCP | < 2.5s |
| INP | < 200ms |
| CLS | < 0.1 |
| TTFB | < 800ms (web.dev's "good"; a diagnostic, not a Core Web Vital) |
| Initial JS | < 200KB (a working budget, not a web.dev threshold) |

## Build and delivery checks

| ID | Check | Verify by |
|----|-------|-----------|
| PF-01 | Build optimization at framework defaults or better: minification on, production console stripping (preserve `error`/`warn`), package-import optimization / per-icon imports for icon and motion libraries | Read the framework config (option names are version-specific — check what the installed version supports rather than expecting exact flags) |
| PF-02 | Critical CSS inlined (critters or framework equivalent) | Config flag + view-source of a production page |
| PF-03 | Bundle analyzer wired and invocable on demand (e.g. `ANALYZE=true` build script) | package.json scripts |
| PF-04 | Images are sized for their display box: the framework image component where one exists; on a plain single-page app, raw `<img>` sources encoded at about twice their largest rendered width, in WebP or AVIF, with explicit dimensions | Ratio of image-component imports to raw `<img>`; on a plain app, compare each image's intrinsic size with its rendered size (real failure mode: a 1.7 MB 1860x2520 PNG hero rendered about 384 px wide) |
| PF-05 | Modern formats explicitly enabled — AVIF is typically NOT a default; absence of a formats config means WebP-only | Read the images config (real failure mode: assuming AVIF while the config never enables it) |
| PF-06 | LCP image gets `priority`/`fetchPriority="high"`, plus `<link rel="preload">` for hero assets | Root layout + hero components |
| PF-07 | `sizes` on every responsive image | Grep image components missing `sizes` |
| PF-08 | dns-prefetch + preconnect only for third-party origins that load after first paint (tag manager, scheduling widgets). A render-blocking dependency on an origin the site does not control is removed, not warmed up — see PF-21 | Root layout head |
| PF-09 | Long-lived caching: 1-year immutable for hashed static assets/images/fonts; stale-while-revalidate for cacheable HTML, with framework data requests excluded from those rules (see technical-seo TS-30); after correcting a header on a long-cached asset, change its URL, because browsers keep the cached copy | Headers config + `curl -sI` on an asset and a page |

## Rendering strategy checks

| ID | Check | Verify by |
|----|-------|-----------|
| PF-10 | Font strategy: self-hosted or framework fonts, with the `font-display` cost chosen on purpose. web.dev: `auto`, `block`, `swap` and `fallback` "all have the potential to cause layout shifts when the font is swapped", which counts toward CLS; `optional` delays text at most 100 ms and never swaps, at the price that a late font is not used. So `swap` needs a size-matched fallback (`size-adjust`, or the framework's adjusted fallback font) to be free of shift, and `optional` suits body text. Preload only the critical family; no stylesheet `@import` of a font host, which blocks rendering on that host, and no synchronous font-loader script in the head (a `webfont.js`-style loader without `async` or `defer` blocks parsing on a third-party host) | Font config module; grep CSS for `@import url(`; list head scripts without `async`/`defer` (real failure mode: a self-hosting font package installed while the stylesheet still imports the font host) |
| PF-11 | Below-the-fold code split via dynamic imports on the heaviest pages — check the homepage first; it is often the one page nobody split | Grep `dynamic(`/lazy imports per page |
| PF-12 | Streaming SSR: Suspense boundaries with skeleton fallbacks around slow data sections | Grep `Suspense` on data-heavy templates |
| PF-13 | `content-visibility: auto` utility applied to long below-fold sections | CSS + usage grep |
| PF-14 | Conversion-focused pages skip heavy chrome (conditional layout that drops header/footer on tools, checkout, thank-you) | Layout wrapper logic |
| PF-15 | ISR/revalidation on content pages; static generation for high-traffic parameterized routes | `revalidate` + `generateStaticParams` coverage |
| PF-16 | PWA for tool/utility pages (manifest + service worker) where return visits matter | public/ manifest + registration component |

## Measurement checks

| ID | Check | Verify by |
|----|-------|-----------|
| PF-17 | Real-user CWV measurement actually ships: a web-vitals (or equivalent) client reporting LCP/INP/CLS/TTFB to an endpoint | Dependency present AND the reporter is mounted — commented-out loggers and dead endpoints count as ABSENT (real failure mode: full RUM layer built, then 100% commented out, still described as implemented). A CDN can inject a beacon with no code in the repository, so also check the live HTML and network trace before calling RUM absent; slice its slowest-element report by country and device to choose targets |
| PF-18 | RUM endpoint filters bots before recording | Read the endpoint's user-agent handling |
| PF-19 | Field data cross-checked: the Chrome UX Report through its API (28-day rolling, by origin or URL, phone and desktop apart) or Search Console's Core Web Vitals report. A site below CrUX's undisclosed traffic threshold has no field data there: say so and rely on its own RUM (PF-17) | The CrUX command below, with the owner's API key; without one, ask for the Search Console report |
| PF-20 | Regression visibility: periodic report or alert on CWV movement (cron, dashboard, or Search Console review cadence) | Ask for the process; absence is a finding |

## Third-party and asset weight checks

| ID | Check | Verify by |
|----|-------|-----------|
| PF-21 | Entry routes load no render-blocking stylesheet or script from an origin the site does not control — including fonts, and libraries pulled at run time by dynamic `import()` or module workers. A host that hangs, rather than refuses, leaves the page blank behind a valid padlock, and a browser cache can mask it for a day at a time | List every external origin the entry routes request; simulate a hang, not just a refusal. When the repository carries the `page-load-audit` skill, run its hang-versus-refuse experiment |
| PF-22 | The published directory ships nothing unused or oversized: no unreferenced files, no raster heavier than its display box needs, no template leftovers | `find public -type f -size +200k`, then grep the source for each file's name; an unreferenced multi-megabyte image is pure cost on every deploy and every crawl |

## Interaction, navigation and mobile checks

| ID | Check | Verify by |
|----|-------|-----------|
| PF-23 | Interactions stay fast, and the fixes for a slow Interaction to Next Paint (INP) are in place. web.dev rates INP good at 200 ms or less at the 75th percentile of field visits. The fixes it lists: break up long tasks so the main thread yields between them, do less work in event handlers and defer what the user does not need at once, keep the rendered page small (a large DOM makes every update slower), and move heavy work off the main thread. A field INP over 200 ms is Worth doing, over 500 ms (web.dev's "poor") is Serious | Field INP from the Chrome UX Report (PF-19) or the site's RUM (PF-17); a lab trace (Lighthouse timespan, or `performance` panel) only to find which handler is slow. Lab runs without interaction report no INP |
| PF-24 | Speculation rules are used only where they pay and never for pages with side effects: `<script type="speculationrules">` can prerender or prefetch the page a visitor is likely to open next. Chrome's documentation asks to avoid pages whose load changes state (logout, cart add, one-time links) and to use the `moderate` or `conservative` eagerness for lists. Absence is Marginal; a rule that prerenders a state-changing URL is Serious | The page source and `Speculation-Rules` header; Chrome DevTools' Application panel shows each rule's status |
| PF-25 | Pages are eligible for the back/forward cache. web.dev lists what blocks it: an `unload` handler, `Cache-Control: no-store` on the main document, an open connection a page holds (WebSocket, unfinished fetch), and `window.opener` references. A restore from the cache is instant, so a blocker costs every back navigation. Worth doing for a page people navigate between (listings, products) | Chrome DevTools, Application, Back/forward cache, "Test back/forward cache"; in Lighthouse the "Page prevented back/forward cache restoration" audit lists the reasons |
| PF-26 | Tap targets and the phone menu work. WCAG 2.2 success criterion 2.5.8 asks for a target of at least 24 by 24 CSS pixels (or enough spacing around a smaller one); web.dev recommends about 48 by 48 for touch. The menu opens by touch and closes again, does not cover the page after a choice, and no ad or banner crowds out the content on a phone (TS-48) | The render sample's phone screenshots; Lighthouse's target-size result where it is reported; open the menu in a phone-size window |
| PF-27 | Each route loads only its own code. A product page does not download the dashboard's bundle, and a marketing page does not download the editor. web.dev's code-splitting guidance splits by route first and by interaction second. Worth doing when a route's JavaScript is more than half code it never runs | Chrome DevTools Coverage on two routes, or Lighthouse's "Reduce unused JavaScript"; the bundle analyzer's per-route output (PF-03) |

## Deep-dive commands

Lighthouse (needs npx + Chrome; run outside the quick-audit script):

```bash
npx lighthouse "$BASE_URL" --preset=desktop --output=json --quiet \
  | jq '{seo: .categories.seo.score, perf: .categories.performance.score, lcp: .audits["largest-contentful-paint"].displayValue}'
```

Chrome UX Report API (field data; needs a Google Cloud API key enabled for the
Chrome UX Report API, free, 150 queries a minute per project):

```bash
curl -s -X POST "https://chromeuxreport.googleapis.com/v1/records:queryRecord?key=$CRUX_API_KEY" \
  -H 'Content-Type: application/json' \
  -d "{\"origin\": \"$BASE_URL\", \"formFactor\": \"PHONE\"}" \
  | jq '.record.metrics | {lcp: .largest_contentful_paint.percentiles.p75, inp: .interaction_to_next_paint.percentiles.p75, cls: .cumulative_layout_shift.percentiles.p75}'
```

An answer with no `record` means CrUX holds no data for that origin or URL
(its traffic threshold is undisclosed), not that the page is fast.

PageSpeed Insights API (a Lighthouse lab run, no local Chrome). Google says it
"can be used with or without an API key, although a key is recommended"; the
keyless quota is shared and answered 429 when tried on 2026-12-02, so pass a
key. Google also plans to stop returning field data here, so take field data
from the CrUX call above:

```bash
curl -s "https://www.googleapis.com/pagespeedonline/v5/runPagespeed?url=$BASE_URL&strategy=mobile&key=$PSI_API_KEY" \
  | jq '.lighthouseResult.categories.performance.score, .lighthouseResult.audits["largest-contentful-paint"].displayValue'
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| Dormant instrumentation counted as implemented | Decisions get made on metrics nobody collects | PF-17: verify the code path executes in production, not that files exist |
| Missing `sizes` on responsive images | Mobile devices download desktop-size bytes | Always set responsive breakpoints |
| Version-pinned config cargo-culting | Copying flags from another major version silently no-ops | Check the installed framework version's docs before adding flags |
| Preconnecting to a font host the page cannot render without | Speeds up the dependency instead of removing it; a hang still blanks the page | Self-host the fonts (PF-10, PF-21) |
| Chasing lab scores while field data is red | Lab (Lighthouse) and field (CrUX) can disagree; rankings use field | Prioritize CrUX/RUM numbers (PF-19) |

## Sources

Read 2026-12-03 unless noted. A statement older than six months is re-opened
before it decides a blocking or serious finding (this skill's working rule).

- Font loading and `font-display`: https://web.dev/articles/font-best-practices
- Rows PF-23 to PF-27 (named from the primary pages, not re-read when added on 2026-12-07; re-open one before it decides a Blocking or Serious finding): INP https://web.dev/articles/inp and https://web.dev/articles/optimize-inp; speculation rules https://developer.chrome.com/docs/web-platform/prerender-pages; back/forward cache https://web.dev/articles/bfcache; target size https://www.w3.org/TR/WCAG22/#target-size-minimum and https://web.dev/articles/accessible-tap-targets; code splitting https://web.dev/articles/reduce-javascript-payloads-with-code-splitting
- Chrome UX Report API (key, quota, percentiles): https://developer.chrome.com/docs/crux/api and https://developer.chrome.com/docs/crux/methodology (eligibility, read by a researcher 2026-12-02)
- PageSpeed Insights API (key, field data to be discontinued): https://developers.google.com/speed/docs/insights/v5/get-started
- Core Web Vitals in ranking, other page-experience aspects (read 2026-12-02): https://developers.google.com/search/docs/appearance/page-experience
