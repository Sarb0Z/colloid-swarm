# App Store listing

What Apple states about being found on the App Store, and the listing checks
that follow. Apple's search page: "Search results are based on a number of
factors, including text relevance (matches for your app's title, subtitle,
keywords, and primary category), as well as user behavior (downloads, ratings
and reviews, and more)." Apple gives no weights and no order among them.

What Apple does not state, on the pages read: that the long description is
matched by App Store search (its help page says only that the description "will
be used for web engine search results", and its product page guidance says
"Don't add unnecessary keywords to your description in an attempt to improve
search results"); that text inside screenshots is read; that one field counts
more than another. Tools and blogs assert all three. Report them as unverified.

## Checks

`store-listing.py` emits AS-01 to AS-10 (`apple` reads the public record,
`apple-lint` checks values the owner supplies). The rest are read from App
Store Connect with the owner.

| ID | Check | Verify by |
|----|-------|-----------|
| AS-01 | The app name is 2 to 30 characters ("at least two characters and no more than 30 characters") and says what the app is | `apple`, `apple-lint` |
| AS-02 | The subtitle is used and is at most 30 characters ("can't be longer than 30 characters"); it is matched by search, so it carries terms the name does not | `apple-lint` (not public) |
| AS-03 | The keyword field fits: Apple's search page says "100 characters total", its App Store Connect help says "up to 100 bytes"; bytes bind for non-Latin scripts. Apple says how "To maximize the number of words that fit in this character limit" and sets no minimum; treating unused space as a loss is this skill's working rule | `apple-lint` reports bytes used of 100 as detail, with no verdict on the space left |
| AS-04 | The keyword field follows Apple's stated rules: "terms separated by commas and no spaces"; "Don't repeat any words … included in your app name, subtitle, or category"; plurals "are considered duplicates"; each keyword "greater than two characters"; no "Generic terms … such as "app" or "game"", no "Filler words like "the" and "to"", no "Special characters" outside the brand; the app name and company name are already searchable, "so you shouldn't duplicate these values" | `apple-lint`, one WARN per kind with the terms |
| AS-05 | The description is at most 4,000 characters and written to convert a reader, not to hold keywords; promotional text (170 characters) carries what is current, and "doesn't affect your app's search ranking so it should not be used to display keywords" | `apple` (length), `apple-lint` |
| AS-06 | There are enough screenshots to fill the search result. Apple: "up to three screenshots or app previews may display in search results depending on the platform and image orientation", and "the first one to three images will appear in search results when no app preview is available". So the first images carry the message; at most 10 per device size | `apple` warns under three iPhone screenshots; whether three show depends on their orientation and on a preview, so read the listing as a searcher would before calling it a finding |
| AS-07 | Ratings are known per storefront: the summary rating "is specific to each territory" | `apple` prints the average and count for each storefront asked |
| AS-08 | The listing is current: version, days since the last release, release notes present; Apple's guideline 2.3.12 asks that "What's New" text describe the changes | `apple` |
| AS-09 | The record is the intended app (name, seller, bundle ID), with the intended languages and primary category | `apple` prints all five, so the report shows which app it read |
| AS-10 | The fields that are not public (subtitle, keyword field, promotional text) were supplied by the owner and linted | `apple` prints one SKIP naming them |
| AS-11 | The primary category fits what the app does. Apple: "Your primary category and optional secondary category are indexed by our search algorithm", and guideline 2.3.5 lets Apple change a category that is "way off base" | Compare with the closest competitors' categories; the choice is the owner's |
| AS-12 | No keyword or name breaks the review guidelines: "Improper use of keywords is a common reason for App Store rejections", naming trademarked terms, irrelevant terms and "Competing app names"; guideline 2.3.7 forbids packing metadata "with trademarked terms, popular app names, pricing information, or other irrelevant phrases" and prices in names and subtitles; 2.3.10 forbids naming other mobile platforms | Read every localization's name, subtitle and keywords against the list |
| AS-13 | Screenshots show the app in use (guideline 2.3.3: "not merely the title art, login page, or splash screen"), previews are screen captures of the app, 15 to 30 seconds, at most three per device size | Look at them on a phone |
| AS-14 | Ratings are asked for through Apple's prompt only ("You can prompt for ratings up to three times in a 365-day period"), at a moment the user has just succeeded at something (this skill's working rule), never behind a gate or for a reward; reviews are answered | Grep the app for the review-request call and what triggers it; guidelines 5.6.1 and 3.2.2 forbid custom prompts that replace it and forcing a rating |
| AS-15 | A rating reset is used rarely: Apple recommends "using this feature sparingly", since few ratings discourage downloads | Ask before any reset; an owner decision |
| AS-16 | Each storefront that matters has its own localization of name, subtitle and keywords. Apple: "Users can search for your app using localized keywords in all countries or regions where the App Store supports" that language, and a storefront falls back to the primary language where none matches | Compare the localizations with the install split by territory (AM-01); AK-06 covers localization as keyword space |
| AS-17 | Custom product pages exist for audiences that differ: Apple allows up to 70, each with its own screenshots, previews, promotional text and assigned keywords, and a page with keywords "can appear in search results for those selected keywords instead of your default product page" | List the pages in App Store Connect and what each targets; none at all is Worth doing |
| AS-18 | Creative changes are tested with product page optimization: up to three treatments against the original, one test at a time, up to 90 days | Ask for the test history |
| AS-19 | In-app events, where the app has real events, are published with accurate text (guideline 2.3.13); Apple shows the event card in search to people who already have the app | List current events; at most 10 published at once |
| AS-20 | In-app purchases that are promoted carry clear names (35 characters) and descriptions (55): Apple says search uses "app and in-app purchase metadata" | Read the promoted purchases |

## Sources

Apple pages. Rows AS-01 to AS-07, AS-12 (keywords), AS-14 (the prompt limit)
were read as raw text by the lead on 2026-12-03; the rest were read by a
researcher on 2026-12-02 and are quoted from its report. A statement older than
six months is re-opened before it decides a blocking or serious finding (working rule).

- Search: https://developer.apple.com/app-store/search/
- Product page: https://developer.apple.com/app-store/product-page/
- Name and subtitle: https://developer.apple.com/help/app-store-connect/reference/app-information/app-and-compliance-information
- Keywords, description, promotional text: https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information
- Screenshots: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications
- Ratings and reviews: https://developer.apple.com/app-store/ratings-and-reviews/
- Discovery, in-app purchase metadata: https://developer.apple.com/app-store/discoverability/
- Localization: https://developer.apple.com/help/app-store-connect/manage-app-information/localize-app-information and https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations
- Custom product pages (2025-10-29): https://developer.apple.com/news/?id=gf6mgrs6 and https://developer.apple.com/app-store/custom-product-pages/
- Product page optimization: https://developer.apple.com/app-store/product-page-optimization/
- In-app events: https://developer.apple.com/app-store/in-app-events/
- App Review Guidelines (last updated 2026-10-16): https://developer.apple.com/app-store/review/guidelines/
