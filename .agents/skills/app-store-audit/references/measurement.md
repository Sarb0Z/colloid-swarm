# Measuring store acquisition

What each store tells the owner about where installs come from, and the checks
that make a listing change measurable. Everything here is first-party data the
owner exports or reads; ask for it once in Step 0, try the ways in `tools.md` ("Ways to obtain each
source"), and report a check as `not obtained:` with each way tried when its
input is still missing.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| AM-01 | The acquisition funnel is read per store, per source and per territory. App Store Connect reports unique impressions, product page views and downloads, with a conversion rate "Calculated by dividing total downloads and pre-orders by unique device impressions", split by source type (App Store search, App Store browse, app referrer, web referrer) and territory. Google Play reports store listing visitors and clicks, with a click-through rate that "replaces the legacy 'Conversion Rate' metric" (since mid-2026), split by traffic source (Google Play search, Google Play explore, ads and referrals), country, language and search term | The owner's exports for the same 28 or 90 days in each store; the report names the period |
| AM-02 | Conversion is compared with the store's own benchmark, not a blog's: App Store Connect's peer group benchmarks give the 25th, 50th and 75th percentile for apps of the same category, business model and size, as "directional insight, not an exact ranking"; Play Console compares the listing's rate with its peers' median, 25th and 75th percentile | Read the benchmark beside the app's figure; below the 25th percentile is a finding, with the store named as the source |
| AM-03 | Every link to the store that the owner controls (website, emails, social profiles, ads, QR codes) carries the store's campaign parameters. App Store: a campaign link, `https://apps.apple.com/app/apple-store/id<id>?pt=<provider token>&ct=<campaign>&mt=8`; the campaign token is up to 30 characters, and a campaign shows once it has first-time downloads "from at least five individual users". Google Play: `utm_source` and `utm_campaign` on the listing URL, which Play Console reports as "The value of the utm_source URL parameter in deep links to your store listing", under ads and referrals | List the owner's store links; `acquisition-audit`'s `surfaces.py` (XL-02) finds the ones on the website. A link without them still works: the cost is that its installs cannot be told apart |
| AM-04 | Referrers are read: which websites and apps send product page views (App Store's web referrer is "the last URL in the chain" of redirects), and which Play referrals convert | The source-type and referrer tables in each console |
| AM-05 | The rating is tracked per territory and version, and review themes are read from the owner's own review export, not inferred | App Store Connect and Play Console ratings breakdowns; a tool that mines reviews is optional (`tools.md`) |
| AM-06 | A creative or text change is attributed only through a store-run test (product page optimization on the App Store, a store listing experiment on Google Play) or, failing that, equal periods before and after with the known disturbances named (a release, a feature, an ad campaign, a season). A before-and-after without those names is weak evidence (working rule) | The test's result page; the report's verification log |
| AM-07 | On Android, crash and ANR rates are watched against Google's thresholds, because they affect discovery (GP-13) | Play Console's Android vitals, or the Play Developer Reporting API, which holds three years of the same metrics |
| AM-08 | The limits of the data are stated in the report, not papered over: Apple provides no organic keyword data; its "App Store search" source mixes search ads with organic search when ads run; Apple's exports omit rows "from fewer than five users"; Google Play groups low-volume search terms and sources as "Other" | The report's scope note |
| AM-09 | Where the owner wants this automated, the first-party routes are named: Apple's Analytics Reports API (bulk, daily, complete two days after the date) and campaign reports; Google's Play Developer Reporting API (vitals) and Play Console's downloadable reports. Neither store offers an API for another app's data | `tools.md` |

## Sources

Read by a researcher on 2026-12-02 and quoted from its report, except the
campaign-link format and Play's UTM and search-term definitions, which the lead
read as raw text on 2026-12-03.

- App Store Connect acquisition and conversion: https://developer.apple.com/help/app-store-connect-analytics/acquisition/acquisition/ and https://developer.apple.com/help/app-store-connect-analytics/overview/analytics-dashboard/
- Peer group benchmarks: https://developer.apple.com/help/app-store-connect-analytics/benchmarks/peer-group-benchmarks/
- Campaign links: https://developer.apple.com/help/app-store-connect-analytics/acquisition/campaign-links/
- Analytics Reports API: https://developer.apple.com/help/app-store-connect-analytics/overview/analytics-reports-api
- Google Play store listing performance (clicks, sources, UTM, search terms, benchmarks): https://support.google.com/googleplay/android-developer/answer/9859173
- Android vitals: https://support.google.com/googleplay/android-developer/answer/9844486
- Play Developer Reporting API: https://developers.google.com/play/developer/reporting
