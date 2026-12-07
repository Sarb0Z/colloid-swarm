# Layer 3 — GEO (Generative Engine Optimization)

Visibility in AI answers. Google's AI Overviews and AI Mode draw on the ordinary Search index: a page needs to be indexed and snippet-eligible, and the site must be "included in Search generative AI features in Search Console" (GE-15); beyond that Google states that it ignores llms.txt and AI-specific markup. Other engines (ChatGPT, Claude, Perplexity, Copilot, Meta AI) run their own crawlers or a partner index. So the levers are: decide crawler access per crawler class, keep the controls that remove a site from AI features in the state you intend, publish entity facts consistently, and measure AI visibility where the engines report it.

## Contents

- Discovery checks (GE-01 to GE-05)
- Entity signal checks (GE-06 to GE-09)
- Answer-shaped content checks (GE-10 to GE-14)
- Control and measurement checks (GE-15 to GE-17)
- Original data and name checks (GE-18 to GE-19; sources: https://developers.google.com/search/docs/fundamentals/creating-helpful-content, https://developers.google.com/search/docs/appearance/structured-data/organization and https://schema.org/disambiguatingDescription, named here and not re-read on 2026-12-07)
- Crawler classes
- Template: llms.txt
- Anti-patterns

## Discovery checks

| ID | Check | Verify by |
|----|-------|-----------|
| GE-01 | `/llms.txt`, when shipped, follows the spec: an H1 naming the site (the only required part), a blockquote summary, then H2 sections of `[name](url): notes` link lists, small enough to fit in a model's context. It is optional (marginal): Google states Search ignores it, and the AI vendors' crawler pages describe robots.txt controls, not llms.txt | `curl -s $BASE_URL/llms.txt`; a 200 `text/html` answer is the catch-all, not a file |
| GE-02 | Pages that have an llms.txt or markdown copy point to them: `<link rel="describedby" href="/llms.txt">` (or an HTTP `Link:` header) and `<link rel="alternate" type="text/markdown" href="…">` | View source or `curl -sI` a page. `rel="llms"` is not in the spec |
| GE-03 | `/llms-full.txt` (extended corpus) — optional; note as an enhancement, not a gap | curl it |
| GE-04 | Crawler policy is an EXPLICIT decision per crawler class, verified live: for each training and search-index token in the crawler-class table, determine explicit-allow / explicit-block / wildcard-block (no group of its own, but `*` blocks everything) / unspecified from the live robots.txt, applying robots rules as crawlers do (a group naming the token beats `*`; stacked `User-agent` lines share one group). Record any `Content-Signal:` line (`search`, `ai-input`, `ai-train`). By the vendors' own account, blocking a training crawler does not remove a site from that vendor's search answers and blocking its search-index crawler does; record the decision and measure its effect in the answers (GE-16) rather than take the account on trust | Parse `curl -s $BASE_URL/robots.txt` per token |
| GE-05 | The edge does not silently override the policy: CDN bot management and AI-crawler controls (Cloudflare AI Crawl Control, managed robots.txt) can block or rewrite what the repository declares. A robots token is a request, not enforcement: a vendor's assurance that its bots obey it is not evidence, and some crawlers have been reported evading it, so blocking that must hold belongs at the CDN, verified by IP and reverse DNS, never by user agent alone | CDN dashboard settings; compare live fetch behavior with robots.txt. Where server or CDN logs exist, count each AI token's requests to paths robots.txt disallows for it, keeping only those from the vendor's published address ranges (and reverse DNS where the vendor supports it): any such request is observed non-compliance. The same user agent from other addresses cannot be attributed to the vendor from the logs alone, either way: report it as unattributed, never as the vendor's compliance. No hits over a short window proves nothing |

## Entity signal checks

| ID | Check | Verify by |
|----|-------|-----------|
| GE-06 | Clear entity definition: who/what the page is about stated in the H1 and first paragraph, not implied | Read key pages as an outsider |
| GE-07 | Entity-hub page: a dedicated route (e.g. `/about`) consolidating company facts with its own Organization schema, linked from llms.txt when one exists | Route + schema + the llms.txt link |
| GE-08 | Organization schema `sameAs` links to authority profiles (Wikipedia, Crunchbase, LinkedIn, GitHub) | Schema builder |
| GE-09 | Fact consistency across llms.txt, JSON-LD, visible content, and every other place the product describes itself (app-store listing, in-app pricing) — founding year, headcount, locations, plans, prices, claims (real failure modes: two different founding dates plus a headcount field actually holding marketplace pool size; a FAQ promising a free tier the app does not have) | Diff the sources field by field; where the sources disagree with each other, publish neither figure until they agree |

## Answer-shaped content checks

General content quality that helps every engine extract an answer. Google states none of it is required for its AI features, and that rewriting or splitting content for AI is unnecessary; producing page variants to match AI "fan-out" queries falls under its scaled-content-abuse policy. Microsoft's guidance for Bing and Copilot does recommend them ("Clear headings, tables, and FAQ sections help surface key information", Bing Webmaster Blog, 2026-02-10), and warns that AI systems may not render answers hidden in tabs or expandable menus (Microsoft Advertising, 2025-10-08), so these checks earn their place with readers and non-Google engines; score them as such, never as a Google ranking lever.

| ID | Check | Verify by |
|----|-------|-----------|
| GE-10 | Direct answers first: pages answer their core query in the first 1-2 sentences, then elaborate | Read above the fold |
| GE-11 | Definition boxes: "What is X?" sections with a concise, extractable definition | Content templates |
| GE-12 | Structured comparisons: "X vs Y" tables | Key commercial pages |
| GE-13 | Pros/cons lists on product/service pages | Templates |
| GE-14 | Claims cite authoritative sources; expertise signals (real authors, credentials) present | Content sample |

## Control and measurement checks

| ID | Check | Verify by |
|----|-------|-----------|
| GE-15 | Google AI features are in the intended state: the page-level controls (`nosnippet`, `data-nosnippet`, `max-snippet`, `noindex`) and the Search Console setting that includes a site in Search generative AI features (AI Overviews and AI Mode) match a recorded decision. Google describes `Google-Extended`'s scope two ways (its crawler page: Gemini training and grounding "aside from Search"; its Search Console help: it also limits training of the models behind Search's generative AI features), so report the scope as Google's statement, not a verified fact. On either account it does not remove a site from AI Overviews or AI Mode; the Search Console setting, `nosnippet`, or `noindex` is the control to check | Live HTML and headers; ask for the Search Console setting |
| GE-16 | AI visibility is measured, not assumed: Search Console's generative AI performance report (clicks and impressions from AI Overviews and AI Mode by page, country, date and device; no queries and no position; the same data also sits in the main report, so never sum them) and Bing Webmaster Tools' AI Performance report (citation counts in Copilot and Bing summaries, which Bing calls "a sample of overall citation activity", with no clicks). Bing is an upstream index for some AI answers, so it is verified and fed: IndexNow submissions on content changes. A paid tracker's "AI visibility" figure is that vendor's sample of prompts, labelled as such (`tools.md`) | Ask for both reports; grep for an IndexNow key file and submit call |
| GE-17 | Bing's and Copilot's use of the content is in the intended state, on the directives Bing reads today. Until 2027-03-01 Bing reads `noarchive` (kept out of Copilot answers and training) and `nocache` (only URL, title and snippet used). From 2027-02-01 it reads its new preferences: training in robots.txt as `User-Agent: __usage_ai-training` with `Disallow: /`, or per page `<meta name="Bingbot" content="ai-training:disallow">`; grounding per page only, `ai-grounding:disallow` ("There is no site-wide robots.txt grounding preference"). Bing: "These settings govern use of content, not crawl access", and both default to allow. Google says it will read the same robots.txt training token as a `Google-Extended` disallow during 2027 | Live HTML and headers for the meta and `X-Robots-Tag` forms; robots.txt for the training group; a site relying on `noarchive` or `nocache` for this needs the new form in place before 2027-03-01 |

## Original data and name checks

| ID | Check | Verify by |
|----|-------|-----------|
| GE-18 | The site publishes original, citable data where it has some: its own counts, survey results, benchmarks or case figures, on a page of their own with the method, the date and the numbers in a table or list that can be quoted. Google's AI features guide and its helpful-content page ask for original information, reporting, research or analysis; pages that restate other sites give an answer engine no reason to cite this one. Absence is Worth doing for a site that holds such data and Marginal otherwise | Ask the owner for data the business holds; look for a page that states it with its method and date |
| GE-19 | The brand name does not collide with another entity's: search the name alone in a search engine and in one assistant; if another company, product or person is what people see, the site disambiguates. `Organization` markup carries `legalName`, `alternateName` and `sameAs` to the profiles that are really the brand (GE-08); schema.org's `disambiguatingDescription` states in one line what the entity is; the homepage and `/about` say the full name and what it does in their first lines. Working rule for the collision test; the markup properties are Google's `Organization` documentation | The two name searches, with the date and what they showed; the markup on the homepage |

## Crawler classes

Tokens as documented by each vendor (verify the vendor page before relying on a token; they change). Whether a bot obeys robots.txt is not settled by what its vendor says: the vendor has an interest in the answer, vendors contradict each other (one says its user-triggered fetcher may bypass robots.txt, another that robots.txt controls all of its bots), and no statement is independently verified. Treat robots.txt as the site's stated policy for every class, never as proof that a bot stays out, and judge compliance only from the site's own server or CDN logs (GE-05).

| Vendor | Training | Search index | User-triggered | Published address list |
|--------|----------|--------------|----------------|------------------------|
| OpenAI | GPTBot | OAI-SearchBot | ChatGPT-User ("robots.txt rules may not apply"); OAI-AdsBot checks pages submitted as ads, with no robots statement | `openai.com/gptbot.json`, `searchbot.json`, `chatgpt-user.json`, `adsbot.json` |
| Anthropic | ClaudeBot | Claude-SearchBot | Claude-User; Claude-Agent marks a hosted browser driven by an agent, with no robots statement | `claude.com/crawling/bots.json` (one list for its crawlers) |
| Perplexity | — | PerplexityBot | Perplexity-User ("generally ignores robots.txt rules") | `perplexity.ai/perplexitybot.json`, `perplexity-user.json` |
| Google | Google-Extended (robots token only; no crawler of its own) | Googlebot (also feeds AI Overviews and AI Mode) | Google-Agent, Google-GeminiNotebook, GoogleMessages and other user-triggered fetchers ("generally ignore robots.txt rules") | `developers.google.com/static/crawling/ipranges/common-crawlers.json`, `special-crawlers.json`, `user-triggered-fetchers.json`, `user-triggered-fetchers-google.json`, `user-triggered-agents.json` |
| Apple | Applebot-Extended (robots token only) | Applebot (follows Googlebot's rules when no group names it) | — | — |
| Meta | Meta-ExternalAgent | Meta-WebIndexer | Meta-ExternalFetcher ("may bypass robots.txt rules") | — |
| Amazon | Amazonbot | Amzn-SearchBot | Amzn-User ("may not follow all robots.txt directives") | `developer.amazon.com/amazonbot/ip-addresses/` |
| Mistral | MistralAI-Training | MistralAI-Index | MistralAI-User | `mistral.ai/mistralai-index-ips.json`, `mistralai-user-ips.json` |
| DuckDuckGo | — | DuckDuckBot, DuckAssistBot (AI answers, no training) | — | `duckduckgo.com/duckassistbot.json` |
| Yandex | — | YandexAdditional, YandexAdditionalBot (AI answers) | — | — |
| Common Crawl | CCBot (dataset used for training by many labs) | — | — | — |

The quoted words are each vendor's own. The address lists are what GE-05's log
check matches requests against.

`anthropic-ai` is not on Anthropic's crawler page, so a robots group naming only that token governs none of Anthropic's documented crawlers.

A CDN can change the file the repository ships: Cloudflare's managed robots.txt
"will prepend our managed robots.txt before your existing robots.txt", with its
own `Content-Signal` line and Disallow groups for AI crawlers, so read the live
file (GE-05).

## Template: llms.txt

The spec's structure, with placeholders in brackets. Keep facts synchronized with the Organization schema (GE-09).

```
# [Site name]

> [One or two sentences: what the site or company is, for whom, and the key fact a reader must not get wrong.]

[Optional paragraphs of plain detail. No headings here.]

## Product

- [Pricing](https://[domain]/pricing): [plans and what is free]
- [Docs](https://[domain]/docs): [what the docs cover]

## Company

- [About](https://[domain]/about): [founding year, location, the entity facts]

## Optional

- [Changelog](https://[domain]/changelog): [secondary detail a reader can skip]
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| Blocking all AI bots by reflex | Drops the site from AI search answers along with training | Decide per crawler class (GE-04) |
| Blocking GPTBot (or ClaudeBot) and assuming the site is out of that vendor's AI answers | Those are training crawlers; the search-index crawler still fetches, and a robots line is only a request to either | Block the search-index token as well, or neither, deliberately; where the block must hold, enforce it at the CDN and confirm it in the logs (GE-05) |
| Treating llms.txt as a Google ranking lever | Google Search ignores it | Ship it, if at all, for non-Google consumers, as a marginal item |
| llms.txt contradicting the site's schema | Models detect conflicts and trust neither source | Single fact source feeding both (GE-09) |
| Marketing fluff in llms.txt | Models extract facts; superlatives without numbers get dropped | Verifiable, specific claims only |

## Sources

Read 2026-12-02 by researchers quoting raw page text, unless noted. Each
vendor's description of its own crawlers is that vendor's claim. A statement
older than six months is re-opened before it decides a blocking or serious finding (this
skill's working rule).

- Google's crawlers and fetchers (user-triggered page updated 2026-11-23): https://developers.google.com/crawling/docs/crawlers-fetchers/overview-google-crawlers
- Google-Extended: https://developers.google.com/crawling/docs/google-extended
- Google's AI features, eligibility, llms.txt (updated 2026-12-02): https://developers.google.com/search/docs/fundamentals/ai-optimization-guide
- `nosnippet`, `max-snippet` and AI Overviews: https://developers.google.com/search/docs/crawling-indexing/robots-meta-tag
- Search Console's generative AI control and report: https://support.google.com/webmasters/answer/16908024 and https://support.google.com/webmasters/answer/16984139
- Google's shared training control, 2026-10-30: https://developers.google.com/search/blog/2026/10/ai-training-control
- OpenAI: https://developers.openai.com/api/docs/bots
- Anthropic: https://support.claude.com/en/articles/8896518-does-anthropic-crawl-data-from-the-web-and-how-can-site-owners-block-the-crawler and https://support.claude.com/en/articles/18234133-how-do-anthropic-hosted-browsers-identify-themselves-when-they-browse-the-web-on-a-user-s-behalf
- Perplexity: https://docs.perplexity.ai/docs/resources/perplexity-crawlers
- Meta: https://developers.facebook.com/documentation/sharing/webmasters/web-crawlers
- Apple (2026-09-04): https://support.apple.com/en-us/119829
- Amazon (2026-10-26): https://developer.amazon.com/docs/amazonbot/amazonbot
- Mistral: https://docs.mistral.ai/robots
- DuckDuckGo: https://duckduckgo.com/duckduckgo-help-pages/results/duckassistbot
- Yandex: https://yandex.com/support/webmaster/en/yandex-ai
- Common Crawl: https://commoncrawl.org/ccbot
- Bing, 2023-09-22 and 2026-10-30: https://blogs.bing.com/webmaster/2023/9/Announcing-new-options-for-webmasters-to-control-usage-of-their-content-in-Bing-Chat/ and https://blogs.bing.com/search/2026/10/your-content-your-choice-clearer-preferences-for-training-and-grounding/
- Bing's AI Performance report, 2026-02-10: https://blogs.bing.com/webmaster/2026/2/Introducing-AI-Performance-in-Bing-Webmaster-Tools-Public-Preview/
- Cloudflare's managed robots.txt: https://developers.cloudflare.com/bots/additional-configurations/managed-robots-txt/
