# Segments: who comes, and who should

Two lists kept apart: the segments the product's own data shows (observed), and
the segments the business wants (target). The audit's value is the gap between
them. A persona with no source behind it is an assumption and is labelled one.

## Checks

`scripts/segments.py` emits SG-01 to SG-04 as `[DATA]` lines from files the
owner exports; it grades nothing.

| ID | Check | Verify by |
|----|-------|-----------|
| SG-01 | Existing search traffic is split by every dimension the owner can export: country, device, search appearance, page. Each split names its total, its top values with shares, and how many values make up 80% of clicks | `segments.py --gsc <folder of Search Console exports>` |
| SG-02 | Demand for the brand is told apart from demand for what the product does: clicks on queries that contain a brand term against the rest. A product found only by its name is reaching people who already know it | `segments.py --gsc … --brand <name,variant>`; the brand terms are the owner's |
| SG-03 | The query split states what it covers. Search Console leaves out rare queries (it calls them anonymised) and the API "may drop some data" when grouping by query, so listed queries account for fewer clicks than the property total; the missing part is mostly long-tail and is not brand by default | `segments.py` prints the listed queries' clicks against the largest total among the other exports |
| SG-04 | Traffic and conversions are split by channel from the analytics the site already has: sessions, and conversions where recorded, per default channel group or source and medium, with the landing page | `segments.py --csv <export> --dimension "<column>" --metric "<column>"`; in Google Analytics the dimensions are `sessionDefaultChannelGroup`, `sessionSource`, `sessionMedium`, `landingPage`, `newVsReturning`, `deviceCategory`, `country` |
| SG-05 | Observed segments are named from what the data separates, not from imagination: a segment is a combination the exports can show (a country, a device class, a kind of query, a channel, new against returning) with its share and, where analytics has it, its conversion rate. Each carries its source file and period | The report's segment table has a source and a number in every observed row |
| SG-06 | Queries are grouped by what the searcher wants: the problem, the kind of solution, the brand, a competitor or alternative, a comparison, a price. The grouping is the auditor's reading of the top queries and is labelled so; the share of each group shows which stage of choosing the product is found at | Classify the top queries by clicks until 80% of listed clicks are covered; count the rest as unclassified |
| SG-07 | Store audiences are read the same way where the product has an app: App Store source type by territory, Google Play traffic source by country, and Play's search terms | The exports `app-store-audit` asks for (AM-01); list as not run without them |
| SG-08 | Target segments are written down as the owner states them, each marked "stated": who they are, the job they need done, what they use today, and where they look for an answer. Where a size or a competitor comparison is needed, it comes from the `market-researcher` skill with its sources, or is marked unsized | Ask the owner; read positioning and sales documents in the repository. Never fill a stated segment with invented demographics |
| SG-09 | Each target segment is checked against the observed list: reached (it shows in the data), not reached (no observed traffic resembles it), or not measurable with the exports at hand. An observed segment no one targets is listed too | The gap table in the report; each "not reached" becomes a lane question (LN-*) or an owner decision |
| SG-10 | Each segment the business keeps has a place to land and a way to count: the page or store listing that answers it (in its language, for its device), the message it should read there, the action that counts as conversion, and the lanes where it looks (`lanes.md`) | A segment with no landing surface, or one landing on the homepage by default, is a finding |
| SG-11 | Dependence on one source is stated: the share of clicks from the top country, the top channel and the top five queries. It is a finding only against the owner's stated goals (a local business should be concentrated; a global one should not), which is this skill's working rule | SG-01 and SG-04 lines |
| SG-12 | Audience figures from tools are labelled by how they are made: Google Analytics withholds rows for demographic dimensions (age, gender, interests) under thresholds it sets; audience-research tools publish "model estimates, not exact counts" (SparkToro's wording, reported 2026-12-02) | The report names the tool and the date beside any audience figure (`tools.md`) |

## Sources

Read 2026-12-02 by researchers who quoted the providers' pages, and not
re-read by the lead; the one line that says "reported" (SG-12) came through a
summarising fetch. A statement older than six months is re-opened before it
decides a P0 or P1 finding (working rule).

- Search Console data limits and dropped rows: https://developers.google.com/webmaster-tools/v1/how-tos/all-your-data
- Search Console dimensions: https://developers.google.com/webmaster-tools/v1/searchanalytics/query
- Anonymised queries: https://support.google.com/webmasters/answer/12917991
- Google Analytics dimensions: https://developers.google.com/analytics/devguides/reporting/data/v1/api-schema
- Google Analytics thresholds: https://support.google.com/analytics/answer/2799357
- SparkToro on its figures (reported): https://sparktoro.com/api/docs
