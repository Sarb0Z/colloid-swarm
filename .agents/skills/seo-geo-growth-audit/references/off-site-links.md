# Layer 7e — Links from other sites

What the site's links from other sites look like, and what the site itself does that Google lists as link spam. Read from the owner's own Search Console exports and the repository; no link is scored, bought, requested, or disavowed by the agent. Internal linking is CS-13 and TS-40, not this layer.

## Contents

- Inputs
- Checks (OL-01 to OL-04)
- Anti-patterns

## Inputs

Search Console → Links → External links: export the Top linked pages, Top linking sites, and Top linking text tables (each table's download), and the "Latest links" slice from the report's own Export button. State their limits beside any number taken from them. Google's Links report help (support.google.com/webmasters/answer/9049606, read 2026-12-02) says the report "isn't a comprehensive list of every link on your site"; tables are "limited to 1,000 rows"; data is grouped by root domain; the report "doesn't specify if a link is marked as nofollow"; and "These links may have since been removed". Every count from these exports is a sample, never a total.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| OL-01 | The link profile is read as Google's sample, with its limits stated: which pages other sites link to, which sites link most, and the mix of link text (the brand, the address, generic words, descriptive words). The mix is information only: Google publishes no target shares, and none are set here | The three table exports; with none, skip OL-01 and OL-03 and list them as not run |
| OL-02 | The site does nothing Google lists as link spam that the repository or the owner controls. Paid, sponsored, and affiliate links on the site carry `rel="sponsored"` (or `nofollow`); links in comments, reviews, forum posts, and profiles carry `rel="ugc"` (or `nofollow`), which Google recommends for user-generated links (developers.google.com/search/docs/crawling-indexing/qualify-outbound-links, read 2026-12-02); no terms, contract, widget, or embed requires a followed link back; no partner page exists only to cross-link. Google's spam policies name each of these, and say paid links are not a violation "as long as they are qualified with a rel=\"nofollow\" or rel=\"sponsored\" attribute" (spam policies, read 2026-12-02) | Always run, with or without exports: grep templates and content for affiliate parameters and sponsored blocks, embed or widget snippets the site hands out, and the components that render user-written links, and read the `rel` each one sets. Ask the owner how links are earned: paid placements, guest posts with keyword-rich links, link swaps |
| OL-03 | Pages other sites link to still answer: `200`, or one permanent redirect (301 or 308, which Google treats alike) to the closest live page. A `404` or `410` takes the page out of Google's index (Google's HTTP status code documentation, developers.google.com/crawling/docs/troubleshooting/http-status-codes, read 2026-12-02); a redirect to the home page sends people who followed a specific link to a page that does not answer it (a working judgement, not a Google statement). Fix through TS-24 | The first 50 rows of the Top linked pages export, one request at a time, without following redirects; stop at the first `429`, and report how many rows were checked and skipped (loop below) |
| OL-04 | No link is scored, and no disavow file is made by default. A third-party "toxic" or "spam" score is another company's estimate with no access to how Google weighs a link: report none and act on none. A disavow file is prepared only under the conditions Google states for its tool — "a considerable number of spammy, artificial, or low-quality links" that "have caused a manual action, or likely will cause a manual action" (support.google.com/webmasters/answer/2648487, read 2026-12-02) — evidenced by a manual action for unnatural links in Search Console's Manual actions report, or by the owner's own knowledge of paid links or link schemes. The owner picks every line and uploads the file | Ask the owner for the Manual actions report. With neither condition met, the answer to "should we disavow" is no, with this reason. File rules from the same page: UTF-8 or 7-bit ASCII `.txt`; one URL or `domain:example.com` per line; `#` comments; at most 100,000 lines and 2 MB; URLs up to 2,048 characters; a new upload replaces the property's list, so keep its old lines; Domain properties are not supported |

Loop for OL-03, from the export's first column (the audited site's own pages):

```bash
tail -n +2 top-linked-pages.csv | head -50 | cut -d, -f1 | tr -d '"' | while read -r u; do
  r=$(curl -s -o /dev/null -I --max-time 15 -w '%{http_code} %{redirect_url}' "$u")
  case "$r" in 405*|501*) r=$(curl -s -o /dev/null --max-time 15 -w '%{http_code} %{redirect_url}' "$u");; esac
  printf '%s %s\n' "$u" "$r"
  case "$r" in 429*) echo "STOP: 429 - the remaining rows were not checked"; break;; esac
done
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| Acting on a "toxic links" score | A third-party guess drives a disavow that can hurt the site; Google's disavow help warns that misuse "can potentially harm your site's performance" | OL-04: no scores, disavow only on Google's stated conditions |
| Asking other sites for keyword-rich link text | Google's spam policies list "links with optimized anchor text in articles, guest posts, or press releases distributed on other sites" as link spam | Let others choose the text; describe the page well (OL-01) |
| Paid or affiliate links with no `rel` qualifier | Google lists paid links that pass ranking credit as link spam | `rel="sponsored"` (OL-02) |
| Link exchanges and cross-link partner pages | Google lists "Excessive link exchanges ... or partner pages exclusively for the sake of cross-linking" as link spam | Partner links that serve readers, qualified where paid |
| Deleting a linked page without a redirect | The page leaves the index and visitors following the link hit a dead end | One 301/308 to the closest live page (OL-03, TS-24) |
