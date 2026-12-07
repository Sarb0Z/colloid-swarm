# Tools for the store listing audit

What each tool can tell this audit, how its numbers are made in the vendor's
own words, how to reach it, and what the audit does without it. First-party
sources carry findings. A third-party figure is quoted as that tool's estimate
with its name and date, and never decides a finding's tier.

A cell marked *reported* came through a summarising fetch or an archive copy on
2026-12-02 and was not confirmed as page text: confirm it on the vendor's page
before relying on it. The other vendor lines were read as page text, by the lead
or a researcher as the Sources say. Prices and plans change; quote one only
from the page, on the day.

## Bundled, no account

| Tool | Answers |
|------|---------|
| `scripts/store-listing.py apple` | The public App Store record per storefront: name, description length, screenshots, rating, version age, languages (Apple's lookup API, about 20 calls a minute) |
| `scripts/store-listing.py play` | The public Google Play listing per locale: name, the short text the page serves, rating, category (one listing page per locale; the path is not disallowed in Google Play's robots.txt) |
| `scripts/store-listing.py apple-lint`, `play-lint` | The owner's field values against each store's published limits and rules, with no network |

## First-party, the owner's account

| Source | Answers | Reach it | When every way in the next table has failed |
|--------|---------|----------|------------|
| App Store Connect, App Analytics | Impressions, product page views, downloads, conversion, by source type and territory; peer benchmarks; campaigns | The owner's export; the Analytics Reports API | AM-* not run for iOS |
| App Store Connect, listing | Subtitle, keyword field, promotional text, localizations, custom product pages, tests | The owner copies the values; the App Store Connect API for their own app | AS-02 to AS-04 not run |
| Apple Ads | Search popularity of a term (1 to 5 in the interface; 1 to 100 by API, for terms with at least 500 searches, in about 90 countries); search-term reports for the owner's campaigns | The owner's Apple Ads account, free to open; the Apple Ads Platform API | Keyword evidence class "Apple Ads popularity" is unavailable; say so |
| Google Play Console | Listing visitors, clicks, sources, search terms, UTM source and campaign, benchmarks; Android vitals; experiments; custom store listings | The owner's export; downloadable reports; the Play Developer Reporting API for vitals; the Play Developer API (`edits.listings`) for their own listing text | GP-13 and AM-* not run for Android |

## Ways to obtain each source

A source the audit lacks is obtained before a check is reported as not run. Each row lists the ways in order, cheapest first. The owner's login and key are asked for once, in the first message of the audit, and never used before the owner agrees. An item still missing is reported as `not obtained: <source> — tried <command or tool> — needs <thing>`, naming every way tried.

| Source | Ways, in order |
|--------|----------------|
| Public listing, App Store | `scripts/store-listing.py apple` (Apple's lookup API); the listing page read in the browser, one page at a time |
| Public listing, Google Play | `scripts/store-listing.py play`; the listing page read in the browser, one page at a time |
| App Store Connect, App Analytics | The owner's export (CSV from the console); the Analytics Reports API with a key the owner puts in the product's `seo-audit/.env`; the owner's login, read by the owner in the browser |
| App Store Connect, listing fields | The owner pastes the subtitle, keyword field and promotional text; the App Store Connect API with the owner's key; the owner's login |
| Apple Ads search-term reports and popularity | The owner's Apple Ads export; the Apple Ads Platform API with the owner's credentials; a third-party estimate labelled as such (keyword volume classes) |
| Google Play Console | The owner's downloadable reports; the Play Developer Reporting API with a service account the owner names in `.env`; the owner's login |
| Android vitals | The Play Console export; the Play Developer Reporting API |
| A competitor's listing | The public listing, read as above; a third-party tool's free tier, labelled an estimate; a paid tool only after the owner agrees to the cost |

## Third-party, modelled

| Tool | How its numbers are made, in its words | Reach it |
|------|-----------------------------------------|----------|
| AppTweak | Volume is "AppTweak's own estimate of keyword search demand"; "a Search Popularity of 5 currently reflects how a keyword is classified by the App Store, not how many people are actually searching for it"; for Google Play, "a unique algorithm to estimate volume"; Difficulty is an "AppTweak-defined KPI" (*reported*) | API by credits (*reported*); MCP server `https://developers.apptweak.com/mcp`, with the API key in an `x-apptweak-key` header; "The API allows 60 requests per 10 seconds" |
| AppFollow | On iOS, "The Apple Search Ads score and our Popularity Score are the same values"; elsewhere computed from "more than 15 different parameters"; "There is no data on the particular number of search requests." (*reported*) | API (*reported*); an MCP server signed into with Google or SSO, "No API keys"; its address is not on the page read |
| MobileAction | "Apple reports a popularity of 5 for many keywords that it no longer scores. When such a keyword had real popularity before, MobileAction estimates it" | API by credits (*reported*); MCP server `https://mcp.mobileaction.co/mcp`, with a personal token appended to the URL; MobileAction: "Anyone with this link can query your MobileAction data, so treat it like a password" |
| Sensor Tower (which absorbed data.ai in 2024) | "Since no dataset represents 100% of all digital user behavior, we model our data to estimate how the global population engages online"; a "panel of more than 10 million consumers" (*reported*); no error figure published | Enterprise API (*reported*); an MCP server that "acts as an additional product for qualifying Sensor Tower users" |
| Appfigures | Download estimates with a self-reported error "between 5% (best case) and 25% (worst case)" (*reported*: an archive copy of 2024-07-18; the live page refused the request) | API (*reported*) |
| AppMagic | Estimates built from store chart rankings; "the average monthly discrepancy is about 10%", and "when it comes to low figures for revenue and downloads, it's very hard to stay accurate" (*reported*) | Web app |
| Astro (macOS) | "Popularity comes directly from Apple Ads. Difficulty is calculated by Astro" (*reported*) | Desktop app, App Store only |
| DataForSEO App Data API | Public listings, store search results and reviews, fetched for a location; no volume or download estimates (*reported*) | Pay as you go (*reported*); DataForSEO's MCP server is in `seo-geo-growth-audit`'s registry |
| Unofficial scraper libraries (`app-store-scraper`, `google-play-scraper`) | They read the stores' web pages; the maintainer of the Google Play one says he no longer actively maintains it (*reported*). Both stores' robots.txt files disallow their search paths | Not used by this skill |

Rules for using them:

- A keyword "volume", "difficulty" or "chance", and any download or revenue
  estimate, enters the report with the tool's name, the date, and the word
  "estimate". No independent accuracy study of these estimates was found; the
  only error figures are the vendors' own.
- Since 2025 the vendors themselves say Apple's popularity score bottoms out at
  5 for many low-demand terms: a tool's number for such a term is its model,
  not Apple's index.
- Connecting a vendor's MCP server is the owner's choice and needs their
  account; otherwise ask for an export.

## Sources

- Apple's lookup API and its rate limit (reported): https://performance-partners.apple.com/search-api
- Apple Ads popularity, interface and API (reported): https://ads.apple.com/app-store/help/reporting/0023-reporting-options-and-definitions and https://developer.apple.com/documentation/apple-ads-platform-api/query-app-search-term-popularity-data
- Google Play's robots.txt (read by the lead 2026-12-03): https://play.google.com/robots.txt
- Play Developer API and Reporting API (reported): https://developers.google.com/android-publisher/api-ref/rest/v3/edits.listings and https://developers.google.com/play/developer/reporting
- MCP server pages, each endpoint string found on the page by the lead on 2026-12-03 and the surrounding text read by a researcher on 2026-12-02: https://developers.apptweak.com/reference/apptweak-api-mcp-server-1, https://docs.mobileaction.co/mcp/server-setup
- Read by a researcher as page text on 2026-12-02: https://appfollow.io/mcp, https://docs.mobileaction.co/app-store/keyword-services, https://sensortower.com/responsibly-sourced-data, https://sensortower.com/blog/introducing-the-sensor-tower-mcp-server
- Reported (a summarising fetch on 2026-12-02, or the archive copy named): https://developers.apptweak.com/reference/keyword-metrics, https://help.apptweak.com/en/articles/15921268-apptweak-volume-estimate, https://support.appfollow.io/hc/en-us/articles/360020832897-Keyword-Popularity-Score, https://appfigures.com/support/kb/680/how-to-compare-your-downloads-and-revenue-with-estimates-in-competitor-intelligence (archive copy of 2024-07-18), https://appmagic.rocks/tool-descriptions/essentials-new/?hl=en, https://tryastro.app/, https://dataforseo.com/apis/app-data-api, https://github.com/facundoolano/google-play-scraper
