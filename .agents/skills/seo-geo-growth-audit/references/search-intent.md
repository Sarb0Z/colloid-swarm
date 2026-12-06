# Layer 7d — Search intent

Which page answers which search, measured from evidence only. Every SI finding names its source: a Search Console export with its period, or results observed through the agent's own web search tool, with the tool's name, its engine (or "engine not disclosed"), the date, and the market when one was set. Never state a search volume, difficulty, or ranking that was not observed or read from a source the owner connected, named with that source and its date. Look at results only through the agent's search tool: Google's spam policies count "scraping results for rank-checking purposes or other types of automated access to Google Search conducted without express permission" as spam (developers.google.com/search/docs/essentials/spam-policies, read 2026-12-02).

## Contents

- Inputs: the target phrases table and the Search Console exports
- Checks (SI-01 to SI-06)
- Reading results
- Topic clusters
- The content brief
- Anti-patterns

## Inputs

**Target phrases.** The report's "Target phrases" table (template in SKILL.md) holds one row per key page: the page, its phrase, and the phrase's source — the owner, a Search Console export and its period, results observed as above, or an SEO document the repository already holds (found at Step 0, cited by path). A phrase the agent suggests is marked `proposed` and counts only once the owner picks it. Without the table, or without a picked row, SI-01 and SI-06 are listed as not run, with that reason.

**Search Console exports**, read by `scripts/gsc-intent.py`, which works on local files only:

```bash
python3 scripts/gsc-intent.py --pages <dir>/Pages.csv [--page-queries <dir>/page-queries]
```

- `Pages.csv`: Performance → Pages tab → Export → Download CSV, unzipped with the `Filters.csv` beside it (it carries the period).
- `page-queries/<name>/`: for SI-02, one folder per important page, each holding the `Queries.csv` and `Filters.csv` of the report filtered to that page. Without them SI-02 is a SKIP.
- Limits to state with the evidence: Google aggregates the Pages table by page and the Queries table by property, so per-page query totals need not add up to the page's impressions; values shown as `~` or `-` export as zeros (Search Console's Performance report help, support.google.com/webmasters/answer/7576553, read 2026-12-02). That page documents no export row limit, so compare the export's summed impressions with the report's chart total and state any shortfall as a sampled export.

Paste the script's output into the report as the evidence for SI-02 to SI-04. Its thresholds are working cut-offs adapted from seo-supervisor, not Google's, and Google publishes none: low click rate compares pages with 100+ impressions inside a position band (`< 4`, `< 8`, `≤ 10`, `≤ 20`, beyond), needs 3+ such pages in the band, and flags under half the band's median; near page one is an average position of 8 to 20 inclusive with 50+ impressions; competing pages count rows with 10+ impressions per page and query, leave out the home page (it shows for brand queries by design), match queries case-insensitively, and report a query when the second page holds 20% or more of those rows' impressions. http/https and www/apex rows of one page merge first.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| SI-01 | Each key page with a picked target phrase is the kind of page that ranks for it: the type most of the observed results are, or a hybrid page (service plus education) where guides and service pages share the results. At most worth doing: the results may not be Google's, and rankings move with place, device, and time | For at most 10 phrases per audit, search each through the agent's tool and record the tool, the engine (or "engine not disclosed"), the date, the market when set, how many results came back (up to 10), and each result's type (Reading results). Never decide from the phrase's words alone |
| SI-02 | One page per query: a query split between pages that serve the same intent has one page chosen to answer it. Several pages showing for one query is not on Google's spam-policy list; doorway abuse is — "creating substantially similar pages that are closer to search results than a clearly defined, browseable hierarchy" (spam policies, read 2026-12-02) | `gsc-intent.py` SI-02 line, then read the competing pages: report only when they answer the same need. Merging, removing, or refocusing pages is the owner's decision; never noindex one to settle it (TS-15) |
| SI-03 | A page shown often but rarely clicked has a title and description that say, in the searcher's words, what the page gives them | `gsc-intent.py` SI-03 line; draft the new title and description from the page's top queries, true to the page, for the owner's approval |
| SI-04 | Pages near page one are worked on before pages with no impressions | `gsc-intent.py` SI-04 line. Internal links from related pages (CS-13) are the agent's to add; content changes are the owner's |
| SI-05 | A demand with no page is an owner decision, reported once with its evidence, never a page the agent creates | Search Console queries with impressions whose main words appear in no page's title or H1, or observed results showing a need the site does not answer, each with its source. List under "Owner decisions"; a brief follows only when the owner says yes |
| SI-06 | Each key page has at most one picked target phrase, and no two pages share one | Read the Target phrases table |

## Reading results

Type each result: guide or article; service page (one business, one service); landing page (one offer, one call to action); hybrid (a service page that also teaches); product page; category or listing; tool or calculator; local listing or map; forum or Q&A; video; a brand's own home page. Record the search features the tool shows (featured snippet with its format — paragraph, list, or table — People also ask, map pack, shopping, videos, AI answer); write "not visible in this tool" for any it cannot show, never "absent". No markup asks for a featured snippet: Google's answer to "How can I mark my page as a featured snippet?" is "You can't" (developers.google.com/search/docs/appearance/featured-snippets, read 2026-12-02), so a page aiming for one answers in the format shown.

| Intent | The searcher wants | Results look like |
|--------|--------------------|-------------------|
| Informational | To learn or understand | Guides, explainers, Q&A, videos |
| Commercial | To compare before buying | Reviews, "best" lists, comparisons |
| Transactional | To buy, book, or sign up | Product, pricing, service, booking, landing pages |
| Navigational | One brand or page | That brand's own pages |
| Local | A business nearby | Map pack, local listings, location pages |

Without a search tool, a likely intent may be read from the phrase's words for planning only, labelled "from the words, not checked against results": how/what/why/guide → informational; best/top/vs/review/alternatives/pricing → commercial; buy/order/book/hire/quote → transactional; near me/a place name/open now → local; a brand or product name alone → navigational. It never supports an SI finding.

## Topic clusters

1. Group phrases that share one intent and one answer: the same results rank for both. When they share some results but not most, keep two pages for different intents or result types; one page, with the narrower phrase as a section, for the same intent; one page first when still unsure, and let the page's Search Console queries show later whether a second is needed. These tie-breaks are seo-supervisor's working rules, not Google's.
2. Pick a hub per topic: the page that covers it broadly. The rest are its spokes.
3. Every spoke links to its hub and the hub to every spoke, with descriptive anchors, generated from data (CS-13). Each missing link is a finding the agent can fix.
4. Work the pages with demand first (SI-04).
5. A group with evidence of demand and no page is an SI-05 decision.

## The content brief

Written only when the owner asks, or for an SI-05 gap the owner approved, into the report's "Briefs" section or a file the owner names. Use only facts from the site or the owner; everything else is a visible `[owner: …]` placeholder, and the owner writes or approves every line of copy.

```markdown
### Brief: <page or topic>
Source: <Search Console export and period · tool, engine, date · owner>

#### Intent
Who searches this and what they want; the observed result types and features, or the intent from the words, labelled as such.

#### Target and related phrases
The target phrase from the table, then 3-8 related phrases, each with its source. No volumes unless from an owner-connected source, named with it.

#### Title and description
A draft for the owner: the phrase in the searcher's words, true to the page, unique on the site.

#### What's new here
What this page gives that the observed results do not: first-hand experience, original data, a real example, a tool, or an answer they skip. Google asks whether content provides "substantial value when compared to other pages in search results" (developers.google.com/search/docs/fundamentals/creating-helpful-content, read 2026-12-02). "Longer" or "more detail" is not an answer; with nothing new yet, list what the owner could supply. Without observed results, write "gaps not checked".

#### Outline
The H1, then each H2 with the phrase it serves (none used twice) and, where a featured snippet showed, the format it showed in.

#### Questions to answer
Real questions from Search Console queries, the results' People also ask, and the owner's customers, each with its source.

#### Facts needed from the owner
Every price, credential, area, example, or photo the copy needs, as `[owner: …]` items.

#### Internal links in and out
Pages that should link here and with what anchor, and this page's links to its hub, its siblings, and the reader's next step — live pages only.
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| A search volume, difficulty, or ranking stated from memory or from no named source | Invented numbers steer the owner's money | Only figures from an owner-connected source, named with its date; otherwise none |
| Rank tracking by scraping Google results | Google's spam policies forbid automated access without permission | The agent's search tool for looks; the owner's Search Console for positions |
| Two pages showing for one query treated as a penalty | Needless merges throw away pages that serve different needs | Act only on same-intent overlap (SI-02); the owner decides |
| Intent read from the phrase's words and reported as a finding | A guess presented as evidence | SI-01 needs observed results |
| Markup added to win a featured snippet | Google says no markup can request one | Answer in the format the results show |
