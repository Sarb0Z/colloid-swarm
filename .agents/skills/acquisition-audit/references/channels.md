# Channels: where visitors can come from, and which fit

A channel is one way a person first reaches the product. Each row below is the
same record: who the channel reaches, when it fits and when it does not, the
first-party evidence that it is working, what must be in place, the platform's
own rules, and where the deep audit lives.

Earlier audits called these rows lanes and numbered them LN-; the IDs are now
CH- with the same numbers (LN-10 is CH-10), so a saved report's LN- line reads
across. Analytics tools use "channel" for their own groupings: the text says
"default channel group" for those and "channel" alone for a row here.

## Contents

- The fit test (CH-01 to CH-03)
- Channel catalogue (CH-10 to CH-24)
- Verdicts
- Sources

## The fit test

| ID | Check | Verify by |
|----|-------|-----------|
| CH-01 | Every channel in the catalogue gets a verdict for this product, per segment that matters (`segments.md`): **working**, **fits, untested**, **does not fit**, or **not measured**. None is left blank | The channel matrix in the report |
| CH-02 | A channel **fits** only when three things hold, each with its evidence: the segment uses the channel for this kind of need (first-party data, the platform's own figures, or the owner's knowledge marked as stated); the product has something to put there that it can keep up (a listing, a profile, content, a budget); and visits from it can be counted (`measurement.md`). Missing the third makes it "not measured", not "working". This test is the skill's working rule | Each "fits" row names its three pieces of evidence |
| CH-03 | Effort follows fit, not habit: a channel that fits and is untested outranks polishing a channel that already works; a channel that does not fit is dropped in writing, with the reason, so it is not re-argued | The plan's order and the "does not fit" list |

## Channel catalogue

| ID | Channel | Fits when | Evidence it works (first-party) | Must be in place | Rules that bind | Deep audit |
|----|------|-----------|----------------------------------|------------------|-----------------|------------|
| CH-10 | Search engines | People search for the problem, the category or the brand | Search Console clicks on non-brand queries (SG-02); Bing Webmaster Tools | Indexable pages that answer the queries | Google's and Bing's spam policies | `seo-geo-growth-audit` |
| CH-11 | AI answers (Google's AI features, ChatGPT, Copilot, Perplexity) | The pages are indexed and snippet-eligible, the site's Search Console setting includes it in generative AI features, and the crawler decisions allow the other assistants; the segment asks assistants this kind of question | Search Console's generative AI report; Bing's AI Performance report; sessions whose referrer is an assistant's host | A crawler policy made on purpose; consistent entity facts | Each operator's crawler controls. Google: a page must be "indexed and eligible to be shown in Google Search with a snippet", and "a site must be included in Search generative AI features in Search Console to be eligible for display in generative AI features on Google Search"; it needs no special file or markup | `seo-geo-growth-audit`, GE-* |
| CH-12 | App stores | The product is, or has, a mobile app | The store's own funnel: impressions, page views, installs from store search and browse | A listing in each storefront that matters | Apple's review guidelines; Google Play's metadata and ratings policies | `app-store-audit` |
| CH-13 | Local and maps | A place customers visit, or an area served | Business Profile performance: views on Maps and Search, calls, direction requests, website clicks | A Business Profile that matches the site | Google's guidelines for representing a business; its review policy | `seo-geo-growth-audit`, LO-* |
| CH-14 | Shopping results and marketplaces | Physical or digital products with a price; or an extension, plugin or integration another platform lists | Merchant Center and each marketplace's own analytics | Product data that matches the page; a complete listing per marketplace | Each marketplace's listing policy; Merchant Center's product data rules | `seo-geo-growth-audit`, EC-*; the marketplace's own documentation |
| CH-15 | Video (YouTube and others) | The product can be shown, or the segment searches for how to do the task | YouTube Analytics traffic sources and the clicks its descriptions send to the site | A YouTube channel linked from the site and in `sameAs`; descriptions that link back with campaign parameters; a watch page on the site for videos that should be found there (MD-05) | The platform's own policies | XL-18; `seo-geo-growth-audit`, MD-* |
| CH-16 | Communities and forums (Reddit, Hacker News, Stack Exchange, Discord, sector forums) | The segment gathers there and asks questions the product answers; someone can take part as a person, over time | Referrals by host in analytics; threads found by searching inside the platform, by hand | An account with history; a page worth linking | Each community's self-promotion rules; Reddit's developer terms bar commercial use of its tools "without first getting our permission"; no automated posting or collection | XL-18 |
| CH-17 | Social profiles (LinkedIn, X, Instagram, TikTok, Threads, Bluesky, Mastodon) | The segment follows people or companies there for this subject | The platform's own insights for the owner's account; referrals by host | A profile under the brand's name, linked from the site and in `sameAs`, linking back with campaign parameters | Each platform's terms; organic page analytics are open only to the account's administrators | XL-05, XL-06, XL-18 |
| CH-18 | Review sites and directories (G2, Capterra, Trustpilot, Product Hunt, sector directories) | Buyers compare options before choosing, as in business software and services | Referrals by host; the vendor dashboard each site gives | A claimed, accurate profile; a review request sent to every customer alike | G2 and Capterra cap incentives at "$100 USD" and forbid "conditioning incentives on reviews being positive"; Trustpilot allows no incentives; the US FTC's rule on reviews covers incentives tied to a sentiment (reported 2026-12-02) | XL-18; LO-05 for the same rule on Google |
| CH-19 | Email and newsletter (the owned list) | Always, for people who already raised a hand: launches, returns, referrals | The sending tool's delivery, click and unsubscribe figures; sessions tagged with the campaign | Permission, a working unsubscribe, authentication | Google and Yahoo require bulk senders to authenticate (SPF, DKIM, DMARC), offer one-click unsubscribe and keep reported spam under 0.3% (reported 2026-12-02) | `seo-geo-growth-audit`, LC-* (mailing hygiene) |
| CH-20 | Partners, integrations and affiliates | The product plugs into another product, or others resell or recommend it | Referrals and signups by partner, through a parameter each partner's links carry | A page per integration; partner links that are tagged | Google: a link required by contract must leave the publisher free to qualify it; paid and affiliate links carry `rel="sponsored"` | XL-14 |
| CH-21 | Press and links from other sites | The product has news, data or expertise others cite | Search Console's links report; referrals | Something worth citing; a page that stays at its URL | Google's link spam policy | `seo-geo-growth-audit`, OL-* |
| CH-22 | Product-led loops (things users make that others see: shared pages, invites, embeds, badges) | Using the product produces something public or sendable | Signups whose first touch is a shared page or an invite; the invite funnel | Shared pages that are indexable only when they have value; an invite flow that is tracked | Google's policy on links in distributed widgets and footers; user-generated links carry `rel="ugc"`; generated page sets meet the programmatic-page rules | XL-13, XL-14; `seo-geo-growth-audit`, PS-* |
| CH-23 | Paid placement (search ads, social ads, store ads) | The value of a customer is known and exceeds what a click costs; conversion is tracked end to end | The ad platform's and the analytics' counts agreeing | Conversion tracking; landing pages that match the ad | Each ad platform's policies | Fit and measurement only: `measurement.md`; campaigns themselves are out of scope |
| CH-24 | Direct and brand | People who already know the name | Brand-query clicks (SG-02); direct sessions | The name is findable and unambiguous; entity facts agree everywhere | — | GE-09 in `seo-geo-growth-audit` |

## Verdicts

- **Working**: first-party evidence, in a named period, of visits and of the
  conversion that matters.
- **Fits, untested**: CH-02's first two conditions hold and nothing has been
  tried, or what was tried could not be measured.
- **Does not fit**: a condition fails; the report says which.
- **Not measured**: activity exists and cannot be counted; the first fix is the
  measurement.

No channel gets a score. A third-party estimate of a competitor's traffic by
channel is context, labelled as that tool's estimate, never a verdict.

## Sources

Read 2026-12-02 by researchers who quoted the pages, and not re-read by the
lead; the two rows that say "reported" (CH-18's FTC rule, CH-19) came through
a summarising fetch. The lead read the Search Console inclusion sentence on
Google's guide as quoted by the code reviewer on 2026-12-03. A statement older
than six months is re-opened before it decides a blocking or serious finding (working
rule).

- Google's link spam policy, widgets, `rel` values: https://developers.google.com/search/docs/essentials/spam-policies and https://developers.google.com/search/docs/crawling-indexing/qualify-outbound-links
- Google's AI features and eligibility: https://developers.google.com/search/docs/fundamentals/ai-optimization-guide
- Business Profile performance metrics: https://developers.google.com/my-business/reference/performance/rest/v1/DailyMetric
- YouTube Analytics traffic-source dimensions: https://developers.google.com/youtube/analytics/dimensions
- Reddit developer terms (archive copy of 2026-10-31): https://support.reddithelp.com/hc/en-us/articles/14945211791892-Developer-Platform-Accessing-Reddit-Data
- LinkedIn page statistics access: https://learn.microsoft.com/en-us/linkedin/marketing/community-management/organizations/page-statistics
- G2 and Capterra community guidelines: https://legal.g2.com/community-guidelines
- Trustpilot guidelines for businesses (May 2025 version): https://corporate.trustpilot.com/legal/for-businesses/guidelines-for-businesses/may-2025
- US FTC, reviews and testimonials rule (reported): https://www.ftc.gov/business-guidance/resources/consumer-reviews-testimonials-rule-questions-answers
- Google's bulk sender requirements (reported): https://support.google.com/a/answer/81126; Yahoo's (reported): https://senders.yahooinc.com/best-practices/
