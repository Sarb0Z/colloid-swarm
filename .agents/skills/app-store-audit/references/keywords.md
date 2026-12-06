# Keywords for store listings

Choosing and placing the words an app should be found by. The method is bound
by what evidence exists: neither store publishes search volumes, and Apple
gives the owner no keyword-level data at all (an Apple engineer at a WWDC 2026
lab: "We don't provide keyword level data in ASC").

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| AK-01 | The candidate list comes from evidence, each term with its source: the app's own features and the problems it solves, in users' words (support messages, reviews of the app); Google Play Console's "Search term" rows for the owner's listing ("The term that the user searched for before navigating to your Store Listing"); Apple Ads search-term reports where the owner runs ads; the store's own suggestions, typed by hand; competitors' visible names and subtitles | Ask for each source; a list with no sources is a brainstorm, and is labelled so |
| AK-02 | Every term in the report's keyword table carries its evidence class: **measured** (Play Console search-term clicks; Apple Ads impressions on the owner's campaigns), **Apple Ads popularity** (Apple's index of App Store searches: 1 to 5 in the Ads interface, 1 to 100 through the Apple Ads Platform API, only for terms with at least 500 searches), **vendor estimate** (tool and date), or **none** | The table has no blank class; no "volume" appears without a tool's name |
| AK-03 | Every term describes the app. Apple rejects "Terms that are not relevant to the app"; Google forbids "repetitive or unrelated keywords" | Read each term against what the app does |
| AK-04 | App Store placement follows what Apple matches (name, subtitle, keyword field, primary category): each term appears once across name, subtitle and keyword field ("Don't repeat any words … included in your app name, subtitle, or category"), in the singular. Apple states no weight among the fields and no minimum fill; two working rules of this skill: the term the app must be found by goes in the name, because the name is also what a searcher reads, and space left in the 100 bytes is spent on further relevant terms | `store-listing.py apple-lint` on the owner's values: AS-03 for the space left, AS-04 for repeats, plurals and filler |
| AK-05 | Google Play placement follows what Google reads (title, short description, full description, category): the main term in the 30-character title, the next in the 80-character short description, the rest in ordinary sentences in the full description, each used where it reads naturally. Google says unnecessary keywords in the short description "will not impact ranking", and repetition risks suspension | `store-listing.py play-lint`: GP-01 to GP-03 for limits, GP-06 for the most repeated words |
| AK-06 | On the App Store, localizations are separate keyword space. Each localization has its own name, subtitle and 100-byte field, and Apple says localized keywords are searchable "in all countries or regions where the App Store supports" that language. Apple's localization table lists more than one language for many storefronts (the United States storefront lists Spanish (Mexico) among others), so a second localization a storefront supports adds matched terms there. Fill each localization with terms in that language first | Compare the localizations with Apple's table for the top storefronts; an untouched second localization in a top storefront is unused space, not an error |
| AK-07 | Distinct intents get distinct listings where the store allows it: a custom product page with assigned keywords on the App Store ("make sure … each keyword combination is unique to a single product page"), a custom store listing targeted by search keywords on Google Play | Group the keyword table by intent; check which groups have a page of their own |
| AK-08 | Nothing forbidden is used: no competitor names or trademarks (Apple names "Competing app names" and "Unauthorized use of trademarked terms" among rejection causes; "Names of other apps or companies aren't allowed"), no ranking, price or promotion words in a Google Play title, no keyword lists in a description | Read every localization's fields; a term that draws traffic today but breaks a rule is still Blocking |
| AK-09 | A keyword change is judged by the store's own numbers over equal periods: on the App Store, impressions, product page views and downloads from the "App Store search" source (which includes search ads when ads run); on Google Play, visitors and clicks from "Google Play search" and the search-term rows. A position in a third-party rank tracker is that vendor's observation of one storefront at one moment | AM-01; the report states the two periods compared |
| AK-10 | The keyword fields are re-linted on every metadata change, and the table is rebuilt from fresh evidence when the app's function changes (working rule) | The saved lint output beside the last release |

## Not available, and what not to do

- There is no official keyword volume for either store. Apple Ads popularity is
  an index, not a count; tools that print "volume" model it (`tools.md`).
- Do not scrape store search: `apps.apple.com/robots.txt` disallows
  `*/search?*` and `play.google.com/robots.txt` disallows `/store/search`.
  Suggestions are read by hand in the store.
- Do not promise a rank. Both stores keep their weights private.

## Sources

Read as raw text by the lead on 2026-12-03 unless marked reported (a
researcher's reading of 2026-12-02).

- Apple, search and keyword rules: https://developer.apple.com/app-store/search/
- Apple, keyword field bytes and duplicates: https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information
- Apple, localized keywords and the storefront table (reported): https://developer.apple.com/help/app-store-connect/manage-app-information/localize-app-information and https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations
- Apple, no keyword-level data (reported; a spoken answer in a WWDC 2026 lab): https://developer.apple.com/videos/play/wwdc2026/8010/
- Apple Ads, search popularity in the interface and the API (reported): https://ads.apple.com/app-store/help/reporting/0023-reporting-options-and-definitions and https://developer.apple.com/documentation/apple-ads-platform-api/query-app-search-term-popularity-data
- Apple, custom product pages with keywords (reported): https://developer.apple.com/help/app-store-connect/create-custom-product-pages/configure-multiple-product-page-versions/
- Google Play, field limits and repetition: https://support.google.com/googleplay/android-developer/answer/9859152
- Google Play, short description guidance: https://support.google.com/googleplay/android-developer/answer/9866151
- Google Play, search-term and source dimensions: https://support.google.com/googleplay/android-developer/answer/9859173
- Google Play, custom store listings by keyword (reported): https://support.google.com/googleplay/android-developer/answer/9867158
- robots.txt of both stores (Play read by the lead 2026-12-03; Apple reported): https://play.google.com/robots.txt and https://apps.apple.com/robots.txt
