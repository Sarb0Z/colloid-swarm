# Tools for the site audit

What each tool can tell this audit, how to reach it, and what the audit does
without it. Google's own position on outside tools (updated 2026-06-05):
"Third-party tools don't have access to our internal ranking data. They can't
guarantee performance. Any predictions are their own", and "we strongly
encourage using our first-party tool, Google Search Console". So first-party
sources carry findings; a third-party figure is quoted as that tool's estimate
with its name and date, and never decides a finding's tier (operating
principle 4).

Vendor quotes and endpoints were read as page text on 2026-12-02 and 2026-12-03,
by the lead or a researcher as the Sources say. A cell marked *reported* came
through a summarising fetch or an archive copy and was not confirmed as page
text: confirm it on the vendor's page before relying on it. Prices, quotas and
plan names change; quote one only from the page, on the day.

## Contents

- Bundled, no account
- First-party, measured
- Ways to obtain each source
- Third-party, modelled
- Sources

## Bundled, no account

| Tool | Answers |
|------|---------|
| `scripts/quick-audit.sh` | Robots, sitemaps, indexing state, per-page checks on a bounded sample (Step 1) |
| `scripts/compare-audits.sh OLD NEW` | Which checks worsened, improved or stopped being verified since a saved run |
| `scripts/gsc-intent.py` | Competing pages, click rate, near-page-one queries from Search Console exports (SI-*) |
| `scripts/search-status.py --from DATE --to DATE` | Google's ranking updates and incidents overlapping a traffic change, from the Search Status Dashboard feed |

## First-party, measured

| Source | Answers | Connect | Without it |
|--------|---------|---------|------------|
| Google Search Console | Clicks, impressions, position by query, page, country, device; index status per URL; the generative AI performance report (GE-16); Core Web Vitals; links (OL-*) | UI exports (what `gsc-intent.py` reads); Search Analytics API, at most 25,000 rows a request and about 50,000 rows a day per search type, data two to three days behind; URL Inspection API, 2,000 a day per site. No MCP server from Google was found for it on `github.com/googleapis` or the Search Console API pages (2026-12-03; not an exhaustive search) | SI-* and OL-01, OL-03 are obtained from the operator's Performance and Links exports, a `GSC_SERVICE_ACCOUNT_JSON` key in `seo-audit/.env`, or the operator's login read in the browser; nothing estimates them |
| Bing Webmaster Tools | Bing queries and pages, crawl issues, the AI Performance report (citations in Copilot and Bing answers, a sample, no clicks) | UI exports; IndexNow for pushing changed URLs (Google does not take part) | GE-16's Bing half is obtained from the operator's export of the AI Performance report and inbound-links export, dropped in `seo-audit/exports/` (no key is read for Bing) |
| Chrome UX Report | Field Core Web Vitals, 28-day, by origin or URL and device | API key, free, 150 queries a minute (`performance.md`) | Search Console's Core Web Vitals report, or the site's own RUM (PF-17) |
| PageSpeed Insights, Lighthouse | A lab run | API with a key; `npx lighthouse`; Unlighthouse or Lighthouse CI for many pages (open source) | Lab data is optional; field data decides (PF-19) |
| Rich Results Test, validator.schema.org | Whether markup parses and which rich results it can earn | Browser only; no API found | Parse the JSON-LD locally (the sample does) and read Search Console's enhancement reports |
| Server and CDN logs | Which crawlers fetched what, and whether a blocked one still did (GE-05) | The owner's host; match against each operator's published address list (`geo.md`) | Crawler compliance is reported as `not obtained:` with the ways tried, never assumed |
| Analytics (Google Analytics, PostHog, Plausible, Matomo) | Landing pages and conversions by channel (AA-*) | Google Analytics Data API and its official MCP server (`github.com/googleanalytics/google-analytics-mcp`: read-only scope, write tools only with `--allow-write`); hosted MCP servers from PostHog (`https://mcp.posthog.com/mcp`) and Plausible (`https://plausible.io/mcp`, "read-only access", on all plans); Microsoft Clarity's MCP server (`@microsoft/clarity-mcp-server`, OAuth); any CSV export | The analytics layer is audited from code and the network trace only |

## Ways to obtain each source

A source the run folder lacks is obtained before a check is reported as unchecked. Each row lists the ways in order, cheapest first: a tool on the machine, a public page through the browser, a short script, a package (`npx`, `uvx`, the project's manager, Homebrew), a key the operator put in `seo-audit/.env`, the operator's login, then a paid service. Use the first way that works. A way that needs the operator's key or login, money, or a vantage the machine lacks is asked for once, early, in one message, and the work that does not depend on it starts first. Money is spent only after the operator agrees to a named cost.

An item still missing after its ways is written into the run's coverage as `not-obtained` with each way in `tried` (a command or tool in a code span and its result) and one `needs`, and in the report as `not obtained: <what> — tried \`<command or tool>\` → <its result> — needs <thing>`.

| Source | Ways, in order |
|--------|----------------|
| Rendered page, phone and desktop screenshots, text after scripts run | The engine's render sample (`seo-crawl.mjs`, up to 200 pages); headless Chrome on the machine (`chrome --headless --dump-dom`); a Playwright browser already installed (`npx playwright` with its cached Chromium); `npx -y playwright install chromium` |
| Lab speed (LCP, CLS, TBT, INP traces) | `lighthouse` on PATH; `npx -y lighthouse@12 <url> --output=json` (needs Chrome); the PageSpeed Insights web page in the browser; the PageSpeed Insights API with `PSI_API_KEY` in `.env` (the keyless endpoint answers 429 past a small quota) |
| Field speed (real-user Core Web Vitals) | The PageSpeed Insights web page in the browser (shows field data when Google has it for the URL or origin); the CrUX Vis page in the browser; the CrUX API with `CRUX_API_KEY` in `.env`; the public CrUX dataset in BigQuery with the operator's Google login; the site's own RUM (PF-17). No field data for a low-traffic site is a finding of its own, not a failure to obtain |
| Whether a host or page is in a search index | Google Search Console's URL Inspection (the operator's service account named in `.env`, or the operator's login); Bing Webmaster Tools the same way; the index probe (`index_status.mjs`) reads Google, then Bing, then DuckDuckGo, one `site:` query per engine per host and up to 10 hosts; each engine's answer is results, none, unreadable or blocked, and TS-54 counts as ran only for a host with a readable answer; a host whose engines were all blocked or unreadable is its own not-obtained item naming the engines and the queries. A search-engine API is a paid way |
| Search Console and Bing Webmaster data | The operator's exports (what `gsc-intent.py` reads); `GSC_SERVICE_ACCOUNT_JSON` (a path) in `.env`; Bing Webmaster Tools' AI Performance and inbound-links exports dropped in `seo-audit/exports/` (no key is read for Bing); the operator's login |
| Structured data validity | `schema-check.mjs` (engine, local); validator.schema.org in the browser; the Rich Results Test in the browser (no API; paste the rendered HTML) |
| DNS, SPF, DKIM, DMARC, MX, CAA | `dig` on the machine; `nslookup`; DNS over HTTPS with `curl 'https://dns.google/resolve?name=<name>&type=TXT'`. A DKIM selector not guessable from the sending services is the operator's to name |
| Every host of the domain | `curl 'https://crt.sh/?q=%25.<domain>&output=json'` (certificate transparency); DNS for the names it returns; the profile's list of known hosts; the operator's DNS zone export |
| Certificates | `openssl s_client -connect <host>:443 -servername <host>`; `curl -vI https://<host>` |
| Outside hosts a page loads | The browser's network log through the CDP driver (`third_parties.mjs`); a Playwright run listening to `request` events; headless Chrome with `--remote-debugging-port` |
| Links from other sites | Search Console's Links export (the operator); Bing Webmaster Tools links; the Common Crawl index (keyless); a paid link index only after the operator agrees to a named cost |
| Which crawlers fetched what | The operator's server or CDN logs and bot analytics (the operator's login or export); the AI-bot probe of the engine's crawl, which tests what the site serves each crawler, not what each crawler fetched |
| Analytics and conversions | The operator's export; the analytics API with the keys named in `.env` (`POSTHOG_PERSONAL_API_KEY`, `POSTHOG_PROJECT_ID`, `POSTHOG_HOST`); the operator's login |
| AI-answer visibility | Search Console's generative AI report and Bing's AI Performance report (the operator); a fixed question list asked of public assistants in the browser, dated and quoted as a sample (`acquisition-audit` TL-06); a keyed API at the operator's cost |
| Google's ranking updates | `scripts/search-status.py` (the Search Status Dashboard feed) |
| A page as another country sees it | A hosted lab with a location choice, opened in the browser (WebPageTest lets a run pick one); a machine or colleague in that country, asked through the operator; a proxy or VPN service at the operator's cost. The default is `not obtained: … needs vantage: <country>` once the first two are tried |
| Pages behind a login | The operator's test account, given to the run; never another person's account |

## Third-party, modelled

Each vendor's words on its own numbers, so the report can label them.

| Tool | What it estimates, in its words | Connect |
|------|----------------------------------|---------|
| Ahrefs | Keyword Difficulty "represents an estimation of how hard it would be to rank", from the referring domains of the top 10 pages; Domain Rating "is a relative metric by definition" | Hosted MCP server `https://api.ahrefs.com/mcp/mcp` for "a Lite plan or higher", by OAuth or an MCP key; Ahrefs says using it "via custom scripts, bridges, or standalone HTTP/JSON-RPC clients is unsupported and not permitted". API v3 on paid plans and free Ahrefs Webmaster Tools for a verified site (*reported*) |
| Semrush | Traffic "comes from our panel of over 200 million real, anonymized internet users", processed into an "estimation"; a link's Toxicity Score comes from "45+ different Toxic Markers", "0 being good and 100 being very toxic" | MCP server `https://mcp.semrush.com/v2/mcp`, by OAuth or an API key in the `Authorization` header, on four named plans that "include 50,000 API units"; the API is billed in units |
| Moz | "Domain Authority is not a Google ranking factor and has no effect on the SERPs."; Spam Score is "the percentage of sites with similar features" (*reported*) | API; Moz documents MCP servers at `moz.com/api/docs/guides/mcp-servers`, a page that renders only with scripts, so no endpoint was confirmed |
| Majestic | "Citation Flow does not care whether a link is of good-quality, or poor quality."; its scores are "for use in like for like comparisons" | API key |
| SE Ranking | Method not stated on the pages read | MCP server `https://api.seranking.com/mcp`, by OAuth 2.1 or an API key in `X-Api-Key`; "Restricted or read-only API keys aren't available yet" |
| DataForSEO | Keyword data "from Google Ads and Bing Ads APIs"; search results fetched by emulating a location (*reported*) | Pay as you go (*reported*); MCP server `https://mcp.dataforseo.com/v3/mcp` (OAuth, or HTTP Basic with the API login), or the npm package `dataforseo-mcp-server` run locally with `DATAFORSEO_LOGIN` and `DATAFORSEO_PASSWORD` |
| Similarweb | "We extrapolate the tens of billions of digital signals gathered each day", from four sources it names: website and app owners, a contributors network, public data and partnerships (*reported*: an archive copy of 2026-11-29) | API; its documentation lists MCP integrations for several assistants, but the setup page's text did not render, so no endpoint was confirmed |
| Keywords Everywhere | "Google Keyword Planner data only, or a blend of Keyword Planner and clickstream data" (*reported*) | API by credits (*reported*) |
| Google Ads Keyword Planner | Google's own figures: "Your search volume statistics are rounded", and by default "averaged over a 12-month period" | Google Ads API; official MCP server `github.com/googleads/google-ads-mcp`, which can create assets and change labels unless a `tools_config.yaml` limits it to read-only tools |
| AI-answer trackers (Peec AI, Profound, Otterly.AI, Ahrefs Brand Radar, Semrush's toolkit) | A sample of prompts each vendor runs. Peec "runs your prompts across AI platforms like ChatGPT, Gemini, and Copilot daily" with "UI scraping technology", and says "AI responses naturally vary day to day"; Semrush says "no platform can provide exact numbers on visibility"; the others publish no method on the pages read | Peec's MCP server `https://api.peec.ai/mcp`, by OAuth or a personal access token; Profound runs a hosted MCP server whose connection page was not read; the others' APIs (*reported*) |
| Crawlers (Sitebulb, Screaming Frog, Firecrawl) | A full crawl, which `quick-audit.sh`'s bounded sample is not. Firecrawl: "robots.txt is respected unless `ignoreRobotsTxt` is enabled (Enterprise only)". Screaming Frog's free version "is restricted to crawling up to 500 URLs in a single crawl" (*reported*: an archive copy of 2026-12-01) | Sitebulb's MCP server, "Read-only access" by OAuth: `https://mcp.sitebulb.com/cloud` or `https://mcp.sitebulb.com/desktop`. Firecrawl's MCP server, keyless for search and scrape. Screaming Frog lists a CLI and an MCP server; which licence includes them was not confirmed (*reported*) |
| Common Crawl, Wayback | Whether and when a URL was crawled or archived; a host-level link graph | Keyless: `index.commoncrawl.org`, `web.archive.org/cdx/search/cdx?url=…` |

Rules for using them:

- No keyword volume, difficulty, authority, toxicity or traffic figure enters
  the report without the tool's name, the date, and the word "estimate".
- A link "toxicity" score is not a reason to disavow: Google's disavow help
  limits that to "a considerable number of spammy, artificial, or low-quality
  links" that caused, or will likely cause, a manual action (OL-04).
- No rank checks from search results pages: Google's spam policies name
  "scraping results for rank-checking purposes or other types of automated
  access to Google Search conducted without express permission". Rank data
  comes from Search Console. The one results-page read,
  a `site:` query per engine per host (Google, Bing, DuckDuckGo; the index
  row above), sets Google's policy aside for that one query per host under the
  output style's rule on public pages, and the report names it in one line.
- Connecting a vendor's MCP server is the owner's choice and needs their
  account: add it to the repository's MCP registry, or ask for an export.

## Sources

- Google on third-party tools (updated 2026-06-05, read 2026-12-03): https://developers.google.com/search/docs/fundamentals/third-party-seo
- Search Console API limits (read 2026-12-02): https://developers.google.com/webmaster-tools/v1/how-tos/all-your-data and https://developers.google.com/webmaster-tools/limits
- Google's spam policies, machine-generated traffic (read 2026-12-07): https://developers.google.com/search/docs/essentials/spam-policies
- Disavow (reported 2026-12-02): https://support.google.com/webmasters/answer/2648487
- Bing's AI Performance report (read 2026-12-02): https://blogs.bing.com/webmaster/2026/2/Introducing-AI-Performance-in-Bing-Webmaster-Tools-Public-Preview/
- IndexNow (read 2026-12-02): https://www.indexnow.org/faq
- Chrome UX Report API (read 2026-12-03): https://developer.chrome.com/docs/crux/api
- Google's status feed (read 2026-12-03): https://status.search.google.com/incidents.json
- Ahrefs (read 2026-12-02): https://help.ahrefs.com/en/articles/72265-what-does-kd-stand-for-in-keywords-explorer, https://help.ahrefs.com/en/articles/1409408-what-is-domain-rating-dr, https://docs.ahrefs.com/en/mcp/docs/introduction
- Majestic (read 2026-12-02): https://majestic.com/flow-metric-scores
- MCP server pages, each endpoint string found on the page by the lead on 2026-12-03 and the surrounding text read by a researcher on 2026-12-02: https://developer.semrush.com/api/v4/introduction/semrush-mcp/, https://seranking.com/api/integrations/mcp/, https://dataforseo.com/model-context-protocol and https://github.com/dataforseo/mcp-server-typescript, https://posthog.com/docs/model-context-protocol, https://plausible.io/docs/mcp, https://docs.peec.ai/mcp/introduction, https://support.sitebulb.com/en/articles/15984107-connect-any-mcp-client-to-sitebulb, https://learn.microsoft.com/en-us/clarity/third-party-integrations/clarity-mcp-server, https://github.com/googleanalytics/google-analytics-mcp, https://github.com/googleads/google-ads-mcp
- Read by a researcher as page text on 2026-12-02: https://www.semrush.com/kb/997-semrush-data, https://www.semrush.com/kb/580-auditing-your-backlinks, https://www.semrush.com/kb/1607-semrush-ai-visibility-data, https://moz.com/learn/seo/domain-authority, https://docs.peec.ai/intro-to-peec-ai, https://docs.firecrawl.dev/features/crawl, https://docs.firecrawl.dev/mcp-server, https://docs.tryprofound.com/mcp/overview, https://support.google.com/google-ads/answer/3022575 and https://support.google.com/google-ads/answer/7337243
- Not confirmed as page text: https://moz.com/api/docs/guides/mcp-servers (renders only with scripts), https://docs.similarweb.com/api-v5/similarweb-mcp/mcp-setup (body did not render)
- Reported (a summarising fetch on 2026-12-02, or the archive copy named): https://moz.com/help/link-explorer/link-building/spam-score, https://dataforseo.com/apis, https://www.similarweb.com/corp/ourdata/ (archive copy of 2026-11-29), https://keywordseverywhere.com/api-documentation.html, https://www.screamingfrog.co.uk/seo-spider/ (archive copy of 2026-12-01; the live site refused the request)
