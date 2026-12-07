# Tools across channels

Which tools can supply evidence for a channel, how each one's numbers are made,
and the terms that limit collecting them. The website's tools are listed in the
`seo-geo-growth-audit` skill's `references/tools.md` and the stores' in
`app-store-audit`'s; this file covers the rest and the rules common to all
three, and does not repeat their rows.

A cell marked *reported* came through a summarising fetch or an archive copy on
2026-12-02 and was not confirmed as page text: confirm it on the vendor's page
before relying on it. Prices, quotas and plans change.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| TL-01 | Every figure in the report carries its tool, its date and its class: first-party measured, a platform's own index, or a third-party estimate. Google's guidance on outside tools applies to all of them: "Third-party tools don't have access to our internal ranking data … Any predictions are their own" | Read the report for a number with no source |
| TL-02 | Each channel audited has its first-party source in hand, or the channel is marked "not measured" and the missing source is named as the first step | The inputs line of the report |
| TL-03 | A tool is connected through the vendor's own endpoint with the owner's account, read-only where the vendor offers it; a paid call is made only after the owner agrees to an estimated cost. Working rule | The repository's MCP registry or the export folder; ask before any metered call |
| TL-04 | Collection respects each platform's terms: no automated queries to Google Search; no store search pages; no commercial use of Reddit's or Product Hunt's API without permission; no scraping of review sites; a brand's own account data only, on social platforms | The table below; when in doubt, read by hand or ask for an export |
| TL-05 | A tool's claim about a platform (what "ranks", what an assistant "prefers") is checked against the platform's own statement before it enters the report, and is dropped or labelled as the tool's opinion when the platform says nothing | Each such claim has a platform source or the word "opinion" |
| TL-06 | An AI-answer sample names the assistant, the date, the fixed question list and, per question, whether the brand was named and which pages were cited. It is a sample of that day's answers, never a share of voice; a keyed API call is made only after the owner has the estimated cost. Working rule | The sample table in the report |

## Bundled, no account

| Tool | Answers |
|------|---------|
| `scripts/surfaces.py BASE_URL [--url …]` | The surfaces the site declares and whether its links to them agree and can be measured (XL-01 to XL-10) |
| `scripts/segments.py --gsc DIR [--brand …] [--csv …]` | How existing traffic splits, from the owner's exports (SG-01 to SG-04) |

## First-party sources by channel

| Channel | Source | What it gives | Limits stated by the provider |
|------|--------|---------------|-------------------------------|
| Any site channel | Google Analytics Data API, or an export | Sessions and conversions by channel, source, landing page, device, country | Demographic dimensions are withheld under thresholds; an official MCP server exists (`github.com/googleanalytics/google-analytics-mcp`, read-only scope by default) |
| Any site channel | PostHog, Plausible, Matomo, Mixpanel, Amplitude | The same from the product's own analytics; PostHog has a built-in "AI" channel (*reported*) | Hosted MCP servers for PostHog (`https://mcp.posthog.com/mcp`) and Plausible (`https://plausible.io/mcp`, "read-only access to your analytics"); Mixpanel and Amplitude document MCP servers too (*reported*) |
| Local | Business Profile performance | Views on Maps and Search, calls, direction requests, website clicks | API access needs Google's approval; no query or country split |
| Video | YouTube Analytics | Traffic sources of the owner's channel | The public Data API allows about 100 searches a day by default |
| Communities | Analytics referrals by host; GitHub's repository traffic | Visits each community sends; for a repository, views, clones and "top 10 referrers over the last 14 days" | Reddit: developer tools not for commercial use "without first getting our permission"; Product Hunt's API "must not be used for commercial purposes" by default; Hacker News's public API has "no rate limit" and Y Combinator's terms forbid scraping the site (*reported*) |
| Social profiles | Each platform's own insights | Reach and clicks for the brand's own account | LinkedIn: page statistics only for an administrator; Instagram: own-account insights through its API; X: reads are paid per request (*reported*) |
| Review sites | The vendor dashboard on G2, Capterra, Trustpilot | Profile traffic and reviews | G2: no automated access "without our express written permission"; incentives capped and never tied to a positive review |
| Email | The sending tool; Google Postmaster Tools | Delivery, clicks, complaints | Google's and Yahoo's bulk-sender requirements (*reported*) |
| AI answers | Search Console's generative AI report; Bing's AI Performance report; Microsoft Clarity's AI visibility tools (*reported*) | Clicks and impressions from Google's AI features; citation counts in Copilot | Bing's figures are "a sample of overall citation activity"; neither gives queries |

## Ways to obtain each source

A source the audit lacks is obtained before the channel is called "not measured". Each row lists the ways in order, cheapest first; the first that works is used, and an item still missing names every way tried (`not obtained: <source> — tried <command or tool> — needs <thing>`). A way that needs the owner's login or key, money or a vantage the machine lacks is asked for once, early (MS-09), and never run before the owner agrees.

| Source | Ways, in order |
|--------|----------------|
| Analytics sessions and conversions by channel | The export the owner gives; the site's own analytics API with a key the owner puts in the product's `seo-audit/.env`; the owner's login, read by the owner in the browser while the session watches |
| Search Console performance | The export (`segments.py --gsc`); the Search Console API with a service account the owner names in `.env`; the owner's login |
| Store acquisition | The store consoles' exports (`app-store-audit` AM-01); the stores' reporting APIs with the owner's key; the owner's login |
| Social, video and community figures | The platform's own insights export from the account's administrator; referrals by host in the analytics export; a public profile page read by hand for follower counts and links (one page at a time, no collection loop) |
| Email list and campaign figures | The sending tool's campaign report export; Google Postmaster Tools for sending reputation, with the owner's login |
| Business Profile performance | The profile's performance export; the owner's login. No public source exists |
| AI-answer sampling | A public assistant in the browser, asked the fixed question list (one account, no automation that the assistant's terms forbid); a keyed API at the owner's cost, quoted before the first call; Search Console's generative AI report and Bing's AI Performance report for the site's own sample |
| A competitor's footprint | The competitor's public pages read by hand; a third-party tool's free tier, its figures labelled an estimate; a paid tool only after the owner agrees to the cost |
| Another site's links and mentions | A search-engine results page read in the browser; the owner's link export; a paid index only after the owner agrees to the cost |

## Third-party, modelled

| Tool | How its numbers are made, in its words | Use here |
|------|----------------------------------------|----------|
| Similarweb | "We extrapolate the tens of billions of digital signals gathered each day", from website and app owners, a contributors network, public data and partnerships (*reported*: an archive copy of 2026-11-29) | Another company's traffic mix by channel, as context for a channel's fit |
| SparkToro | Its API documentation calls its figures "model estimates, not exact counts" | Where an audience spends time, as a lead to check, never as a segment size |
| Semrush, Ahrefs | Traffic and keyword figures are estimates (see the site skill's registry) | Competitors' search footprint |
| AI-answer trackers (Peec AI, Profound, Otterly.AI) | A sample of prompts each vendor runs; Peec says answers "naturally vary day to day" | Whether the brand is mentioned at all for a set of prompts, with the date and the tool named |
| Sensor Tower, AppTweak and other store tools | Modelled downloads and keyword volumes (see `app-store-audit`'s registry) | Competitors' store footprint |

## Sources

- Google on third-party tools (updated 2026-06-05, read by the lead 2026-12-03): https://developers.google.com/search/docs/fundamentals/third-party-seo
- Google on automated queries (read 2026-12-02): https://developers.google.com/search/docs/essentials/spam-policies
- Google Analytics thresholds and the official MCP server (read 2026-12-02): https://support.google.com/analytics/answer/2799357 and https://github.com/googleanalytics/google-analytics-mcp
- Business Profile API access (read 2026-12-02): https://developers.google.com/my-business/content/prereqs
- YouTube Data API quota (updated 2026-11-12, read 2026-12-02): https://developers.google.com/youtube/data/determine_quota_cost
- Reddit developer terms (archive copy of 2026-10-31): https://support.reddithelp.com/hc/en-us/articles/14945211791892-Developer-Platform-Accessing-Reddit-Data
- G2 community guidelines (read 2026-12-02): https://legal.g2.com/community-guidelines
- LinkedIn page statistics (read 2026-12-02): https://learn.microsoft.com/en-us/linkedin/marketing/community-management/organizations/page-statistics
- Bing's AI Performance report (read 2026-12-02): https://blogs.bing.com/webmaster/2026/2/Introducing-AI-Performance-in-Bing-Webmaster-Tools-Public-Preview/
- MCP server pages, each endpoint string found on the page by the lead on 2026-12-03 and the surrounding text read by a researcher on 2026-12-02: https://posthog.com/docs/model-context-protocol, https://plausible.io/docs/mcp
- Read by a researcher as page text on 2026-12-02: https://sparktoro.com/api/docs, https://docs.peec.ai/intro-to-peec-ai
- Reported (a summarising fetch on 2026-12-02, or the archive copy named): https://api.producthunt.com/v2/docs, https://github.com/HackerNews/API, https://www.ycombinator.com/legal/, https://docs.github.com/en/rest/metrics/traffic, https://docs.x.com/x-api/getting-started/pricing, https://developers.facebook.com/docs/instagram-platform/insights, https://posthog.com/docs/web-analytics/dashboard, https://docs.mixpanel.com/docs/mcp, https://amplitude.com/docs/amplitude-ai/amplitude-mcp, https://learn.microsoft.com/en-us/clarity/third-party-integrations/clarity-mcp-server (its AI visibility tools), https://www.similarweb.com/corp/ourdata/ (archive copy of 2026-11-29), https://support.google.com/a/answer/81126, https://senders.yahooinc.com/best-practices/
