# Measuring across lanes

What must hold for a lane's visits to be counted and compared with another
lane's. The detail of each surface's own measurement lives with that surface:
the website's events, UTM handling and lead records are the site audit's AA-*
checks; the stores' funnels and campaign links are `app-store-audit`'s AM-*
checks. This file covers only what joins lanes.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| MS-01 | One written convention names every campaign link the brand publishes: what goes in `utm_source` (the platform), `utm_medium` (the kind of lane) and `utm_campaign`, in one spelling and case, and the matching `ct` values for App Store links. Google Analytics: "you should always use utm_source, utm_medium, and utm_campaign" | Ask for the convention; compare it with the links `surfaces.py` found (XL-01, XL-05) and with the source and medium values in an analytics export (SG-04) |
| MS-02 | Every lane the report calls "working" or "fits" maps to something analytics can show: a default channel, or a source and medium pair. Lanes that analytics groups poorly get a custom channel: visits from AI assistants are grouped by the referrer hosts the site's own data shows, since the assistants' operators do not document a referrer or parameter (OpenAI's help article on ChatGPT search names none, read 2026-12-03) | The channel report; for each lane in the matrix, the row that holds it |
| MS-03 | The share of sessions with no source ("direct") is stated, with what is known to hide in it: apps and messengers that send no referrer, untagged email, untagged links in documents. It is not assigned to a lane by guess | The channel export; a rising direct share after a campaign with untagged links is the usual sign |
| MS-04 | Web and store are joined where they can be, and the gap is stated where they cannot: site links to the stores carry campaign tokens (XL-02, AM-03), so the store reports installs by campaign; a tap on a Smart App Banner is not reported to the site's analytics | The store's campaign report against the site's outbound click events |
| MS-05 | Each lane has one conversion that counts (a signup, a lead, an install, a purchase), recorded with the source of the first visit, so lanes are compared on outcomes and not on visits | The site audit's AA-* checks for the site; the store consoles for installs; the report's lane matrix names the conversion per lane |
| MS-06 | First-party data is used wherever it exists: Search Console for search, the store consoles for stores, each platform's own insights for the brand's profiles, the sending tool for email. A third-party estimate of traffic by channel is used only for other companies' sites and is labelled an estimate | Each figure in the report names its source |
| MS-07 | A lane's verdict rests on a period and a number, written with it: "working: 1,240 sessions and 31 signups from newsletter links, 1 to 28 November, from the analytics export". No verdict from an impression | The lane matrix |
| MS-08 | The audit's own outputs are kept as the baseline: the `surfaces.py` and `segments.py` output and the lane matrix, saved with the report, so the next audit shows what changed | The files beside the report |

## Sources

Read 2026-12-02 by researchers; the campaign-parameter line was confirmed
against Google's page by one of them as raw text.

- Campaign parameters in Google Analytics: https://support.google.com/analytics/answer/10917952
- Google Analytics channel and source dimensions: https://developers.google.com/analytics/devguides/reporting/data/v1/api-schema
- Assistant referrers, not documented: OpenAI's help article (read by a researcher 2026-12-03) names its search crawler and no referrer or parameter, https://help.openai.com/en/articles/9237897-searching-the-web-with-chatgpt; Perplexity's crawler page (2026-12-02) says nothing on referrers, https://docs.perplexity.ai/docs/resources/perplexity-crawlers
- Smart App Banner behaviour: https://developer.apple.com/documentation/webkit/promoting-apps-with-smart-app-banners
