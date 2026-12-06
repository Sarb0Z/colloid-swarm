# Local businesses

For a business that serves customers at a place or in an area. Google states
what local results rest on: "Local results are mainly based on relevance,
distance, and popularity." The site controls relevance (complete, accurate
information) and part of prominence (links, reviews); nothing controls
distance. Numbers quoted by local-SEO vendors (review counts, category counts,
ranking-factor scores) are their surveys, not Google's statements: report one
only with its source and date.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| LO-01 | Each physical location has its own page and its own `LocalBusiness` node on that page, of "the most specific LocalBusiness sub-type possible" (`Restaurant`, `Dentist`, `AutoRepair`), with the two properties Google requires, `name` and `address` (a `PostalAddress`), and the recommended ones that apply: `telephone` with country and area code, `url` ("must be a working link"), `geo`, `openingHoursSpecification`, `priceRange`, `department` for a counter inside a store | View source per location page; the Rich Results Test. One node copied to every page, or one page for ten branches, is the finding |
| LO-02 | Name, address and phone say the same thing in three places: the visible page, the `LocalBusiness` markup, and the Google Business Profile. Google: "Businesses with complete and accurate info are more likely to show up in local search results." Requiring an exact match across the three is this skill's working rule | Extract the three from the page and markup; ask the owner for the profile's values (or its export). List every difference, the suite number and the phone format included |
| LO-03 | The Business Profile follows Google's representation guidelines: the name is the "real-world name, as used consistently on your storefront, website, stationery" ("Including unnecessary information in your business name isn't permitted, and could result in the suspension of your Business Profile"), so no keywords or city names added; "only one profile per business"; "the fewest number of categories it takes to describe your overall core business"; address lines hold only the address | Ask for the profile; compare its name with the signage and the site's footer; count categories |
| LO-04 | A service-area business is set up as one: "one profile for the central office or location with a designated service area", no "virtual" office "unless that office is staffed during business hours"; its site shows the area served and does not publish an address customers cannot visit | Ask how customers are served; compare with the profile and the markup (`areaServed`, no storefront address) |
| LO-05 | Reviews are asked for from every customer alike and never bought. Google's policy forbids businesses to "Offer incentives … in exchange for posting any review or revision or removal of a negative review" and to "Discourage or prohibit negative reviews, or selectively solicit positive reviews from customers". Google also says "More reviews and positive ratings can help your business's local ranking", which is why the request flow is worth having | Read the review-request emails, texts and any "how did we do?" page: a flow that asks for a rating first and sends only the happy answers to Google is review gating. Any discount or gift tied to a review is a finding (LC-* covers claim integrity) |
| LO-06 | The site does not mark up its own reviews for star ratings: "If the entity that's being reviewed controls the reviews about itself, their pages that use LocalBusiness or any other type of Organization structured data are ineligible for star review feature", embedded review widgets included. Reviews shown on the page are fine; the markup earns nothing and, with invented numbers, is a manual-action risk (SD-04, SD-12) | Grep for `aggregateRating` inside `LocalBusiness` or `Organization` nodes |
| LO-07 | Location and service-area pages are pages for people in that place, not doorways. Google's doorway examples include "Having multiple domain names or pages targeted at specific regions or cities that funnel users to one page". This skill's working test: swap the place name for another; if the page still reads true, it says nothing about the place. Real differences are the address, hours, staff, photos of the premises, services offered there, local prices, local reviews | Read three location pages side by side; diff them. A generated set is also judged by PS-* (programmatic pages) |
| LO-08 | Opening hours, holiday hours included, are on the location page as text, in `openingHoursSpecification`, and in the profile, and agree | Compare the three before a public holiday; a profile that says open while the page says closed is the common failure |
| LO-09 | The location page lets a phone user act: a `tel:` link, an address that opens directions, and the map embed loads lazily so it does not delay the page (PF-21) | Tap through on a phone |
| LO-10 | Calls, direction requests and website clicks from the profile are measured. Business Profile performance data counts impressions on Maps and on Search (desktop and mobile apart), direction requests, call clicks and website clicks; the profile's website link carries campaign parameters so those visits are told apart from organic search in analytics (AA-10; the tagging is this skill's working rule) | Ask for the profile's performance export; read the profile's website URL; look for the matching source in analytics |
| LO-11 | Other listings the business keeps (Apple, Bing, sector directories, review sites) show the same name, address, phone and hours as LO-02. No ranking effect is claimed here; the point is that a customer or an AI answer reading any of them gets the same facts (GE-09) | Ask for the list; spot-check five |

## Sources

Read 2026-12-03 by the lead as raw page text. A statement older than six months
is re-opened before it decides a blocking or serious finding (this skill's working rule).

- LocalBusiness markup (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/local-business
- Self-serving reviews (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/review-snippet
- Guidelines for representing a business: https://support.google.com/business/answer/3038177
- How local ranking works: https://support.google.com/business/answer/7091
- Review policy for businesses: https://support.google.com/contributionpolicy/answer/7400114
- Doorway abuse (read 2026-12-02): https://developers.google.com/search/docs/essentials/spam-policies
- Business Profile performance metrics (read 2026-12-02 by a researcher): https://developers.google.com/my-business/reference/performance/rest/v1/DailyMetric
