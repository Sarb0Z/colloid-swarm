# Tools for the site audit

What each tool can tell this audit, how to reach it, and what the audit does
without it. Google's own position on outside tools (updated 2026-06-05):
"Third-party tools don't have access to our internal ranking data. They can't
guarantee performance. Any predictions are their own", and "we strongly
encourage using our first-party tool, Google Search Console". So first-party
sources carry findings; a third-party figure is quoted as that tool's estimate
with its name and date, and never decides a finding's tier (operating
principle 4).

Rows marked *reported* were read through a summarising fetch on 2026-12-02 and
not re-read as raw text: confirm the endpoint or plan on the vendor's page
before relying on it. Prices, quotas and plan names change; quote one only from
the page, on the day.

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
| Google Search Console | Clicks, impressions, position by query, page, country, device; index status per URL; the generative AI performance report (GE-16); Core Web Vitals; links (OL-*) | UI exports (what `gsc-intent.py` reads); Search Analytics API, at most 25,000 rows a request and about 50,000 rows a day per search type, data two to three days behind; URL Inspection API, 2,000 a day per site. No MCP server from Google was found for it (2026-12-02) | SI-* and OL-01, OL-03 are listed as not run; nothing estimates them |
| Bing Webmaster Tools | Bing queries and pages, crawl issues, the AI Performance report (citations in Copilot and Bing answers, a sample, no clicks) | UI; API with a key or OAuth; IndexNow for pushing changed URLs (Google does not take part) | GE-16's Bing half is not run |
| Chrome UX Report | Field Core Web Vitals, 28-day, by origin or URL and device | API key, free, 150 queries a minute (`performance.md`) | Search Console's Core Web Vitals report, or the site's own RUM (PF-17) |
| PageSpeed Insights, Lighthouse | A lab run | API with a key; `npx lighthouse`; Unlighthouse or Lighthouse CI for many pages (open source) | Lab data is optional; field data decides (PF-19) |
| Rich Results Test, validator.schema.org | Whether markup parses and which rich results it can earn | Browser only; no API found | Parse the JSON-LD locally (the sample does) and read Search Console's enhancement reports |
| Server and CDN logs | Which crawlers fetched what, and whether a blocked one still did (GE-05) | The owner's host; match against each operator's published address list (`geo.md`) | Crawler compliance is reported as unverified, never assumed |
| Analytics (Google Analytics, PostHog, Plausible, Matomo) | Landing pages and conversions by channel (AA-*) | Google Analytics Data API and its official MCP server (`github.com/googleanalytics/google-analytics-mcp`); PostHog and Plausible hosted MCP servers (*reported*); any CSV export | The analytics layer is audited from code and the network trace only |

## Third-party, modelled

Each vendor's words on its own numbers, so the report can label them.

| Tool | What it estimates, in its words (*reported*, except Ahrefs and Majestic, read as raw text) | Connect (*reported*) |
|------|----------------------------------|----------------------|
| Ahrefs | Keyword Difficulty "represents an estimation of how hard it would be to rank", from the referring domains of the top 10 pages; Domain Rating "is a relative metric by definition" | API v3 on paid plans; hosted MCP server `https://api.ahrefs.com/mcp/mcp` (OAuth); Ahrefs Webmaster Tools is free for a verified site |
| Semrush | Traffic "comes from our panel of over 200 million real, anonymized internet users", processed into an "estimation"; Toxicity Score from its own "Toxic Markers" | API by units; MCP server `https://mcp.semrush.com/v2/mcp` |
| Moz | "Domain Authority is not a Google ranking factor and has no effect on the SERPs."; Spam Score is "the percentage of sites with similar features" | API; MCP server in beta |
| Majestic | "Citation Flow does not care whether a link is of good-quality, or poor quality."; its scores are "for use in like for like comparisons" | API key |
| SE Ranking | Method not stated on the pages read | API; MCP server `https://api.seranking.com/mcp` |
| DataForSEO | Keyword data "from Google Ads and Bing Ads APIs"; search results fetched by emulating a location | Pay as you go; MCP server `dataforseo-mcp-server` (npm) or `https://mcp.dataforseo.com/v3/mcp` |
| Similarweb | Extrapolates from sites' own analytics and device panels "using AI algorithms" | API; MCP server `https://mcp.similarweb.com` |
| Keywords Everywhere | "Google Keyword Planner data only, or a blend of Keyword Planner and clickstream data" | API by credits |
| Google Ads Keyword Planner | Google's own averages, "rounded", for exact matches only | Google Ads API; official MCP server `github.com/googleads/google-ads-mcp` |
| AI-answer trackers (Peec AI, Profound, Otterly.AI, Ahrefs Brand Radar, Semrush's toolkit) | A sample of prompts each vendor runs. Peec says it scrapes the logged-out interface daily and that "AI responses naturally vary day to day"; Semrush says "no platform can provide exact numbers on visibility"; the others publish no method on the pages read | Each has an API or MCP server on paid plans |
| Crawlers (Sitebulb, Screaming Frog, Firecrawl) | A full crawl, which `quick-audit.sh`'s bounded sample is not. Firecrawl: "robots.txt is respected unless `ignoreRobotsTxt` is enabled (Enterprise only)". Nothing about Screaming Frog was confirmed from its own pages | Vendor apps and APIs |
| Common Crawl, Wayback | Whether and when a URL was crawled or archived; a host-level link graph | Keyless: `index.commoncrawl.org`, `web.archive.org/cdx/search/cdx?url=…` |

Rules for using them:

- No keyword volume, difficulty, authority, toxicity or traffic figure enters
  the report without the tool's name, the date, and the word "estimate".
- A link "toxicity" score is not a reason to disavow: Google's disavow help
  limits that to "a considerable number of spammy, artificial, or low-quality
  links" that caused, or will likely cause, a manual action (OL-04).
- No automated queries to Google Search: its spam policies name "scraping
  results for rank-checking purposes" as a violation. Rank data comes from
  Search Console.
- Connecting a vendor's MCP server is the owner's choice and needs their
  account: add it to the repository's MCP registry, or ask for an export.

## Sources

- Google on third-party tools (updated 2026-06-05, read 2026-12-03): https://developers.google.com/search/docs/fundamentals/third-party-seo
- Search Console API limits (read 2026-12-02): https://developers.google.com/webmaster-tools/v1/how-tos/all-your-data and https://developers.google.com/webmaster-tools/limits
- Google's spam policies, machine-generated traffic (read 2026-12-02): https://developers.google.com/search/docs/essentials/spam-policies
- Disavow (reported 2026-12-02): https://support.google.com/webmasters/answer/2648487
- Bing's AI Performance report (read 2026-12-02): https://blogs.bing.com/webmaster/2026/2/Introducing-AI-Performance-in-Bing-Webmaster-Tools-Public-Preview/
- IndexNow (read 2026-12-02): https://www.indexnow.org/faq
- Chrome UX Report API (read 2026-12-03): https://developer.chrome.com/docs/crux/api
- Google's status feed (read 2026-12-03): https://status.search.google.com/incidents.json
- Ahrefs (read 2026-12-02): https://help.ahrefs.com/en/articles/72265-what-does-kd-stand-for-in-keywords-explorer, https://help.ahrefs.com/en/articles/1409408-what-is-domain-rating-dr, https://docs.ahrefs.com/en/mcp/docs/introduction
- Majestic (read 2026-12-02): https://majestic.com/flow-metric-scores
- Reported 2026-12-02, not re-read: https://www.semrush.com/kb/997-semrush-data, https://www.semrush.com/kb/580-auditing-your-backlinks, https://www.semrush.com/kb/1607-semrush-ai-visibility-data, https://developer.semrush.com/api/v4/introduction/semrush-mcp/, https://moz.com/learn/seo/domain-authority, https://moz.com/help/link-explorer/link-building/spam-score, https://seranking.com/api/integrations/mcp/, https://dataforseo.com/apis, https://dataforseo.com/model-context-protocol, https://www.similarweb.com/corp/ourdata/, https://docs.similarweb.com/api-v5/similarweb-mcp/mcp-setup, https://keywordseverywhere.com/api-documentation.html, https://support.google.com/google-ads/answer/3022575, https://docs.peec.ai, https://docs.firecrawl.dev/features/crawl, https://github.com/googleanalytics/google-analytics-mcp
