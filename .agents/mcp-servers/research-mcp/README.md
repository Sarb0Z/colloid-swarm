# research-mcp

Repository-owned MCP server for reading the public web. Two tools:

| Tool | Job |
| --- | --- |
| `fetch_readable` | Fetch a page or PDF, return the main text without navigation, advertising or boilerplate. Reads Wayback captures for dead URLs and reports each capture's time and age in days. |
| `resolve_open_access` | Resolve a DOI or paper title to legally readable open-access copies through Crossref, Unpaywall and arXiv. |

## Why it exists

A plain fetch hands an agent a full HTML document: navigation, consent banners,
advertising markup, and the article. Extraction cuts a 414 KB Wikipedia page to
36 KB of text, and a 934 KB news page to 10 KB. The agent spends its context on
the content instead of the chrome.

`resolve_open_access` covers the other half: a publisher landing page is often
paywalled while a legal open copy exists in a repository. The tool finds that
copy, and `fetch_readable` reads it — including PDFs, which most fetch tools
cannot parse at all.

## Configuration

All knobs are environment variables. Every one has a working default except the
contact address.

| Variable | Default | Meaning |
| --- | --- | --- |
| `RESEARCH_MCP_CONTACT_EMAIL` | unset | A real mailbox. Enables Unpaywall and puts Crossref calls in its polite pool. |
| `RESEARCH_MCP_REQUEST_TIMEOUT_MS` | `20000` | Per-request timeout. |
| `RESEARCH_MCP_MAX_BODY_BYTES` | `8388608` | Response size cap. |
| `RESEARCH_MCP_MAX_REDIRECTS` | `5` | Redirect hops permitted. |
| `RESEARCH_MCP_MIN_HOST_INTERVAL_MS` | `350` | Minimum gap between requests to one host. |
| `RESEARCH_MCP_RETRIES` | `2` | Extra attempts per redirect hop. Set `0` to disable retrying. |
| `RESEARCH_MCP_RETRY_BASE_DELAY_MS` | `500` | First backoff delay. Each further attempt doubles it. |
| `RESEARCH_MCP_RETRY_MAX_DELAY_MS` | `8000` | Ceiling for a backoff delay. A `Retry-After` header is honoured up to four times this value. |
| `RESEARCH_MCP_FETCH_BUDGET_MS` | `120000` | Wall-clock ceiling for one fetch, shared by every redirect hop and retry. |

Each value must be an integer in its permitted range. The server refuses to
start when one is not, and names the variable.

The budget bounds one fetch. A single `fetch_readable` call makes up to three:
the live page, the archive index, and the capture. Size the value against one
fetch, not against the whole tool call.

Unpaywall rejects placeholder addresses, so the server refuses to start with an
`example.com`-class domain rather than fail on every lookup. Without the
variable set, Unpaywall is skipped and each result says so; Crossref and arXiv
still work.

## Network policy

The server is handed URLs by pages it does not control and follows their
redirects, so the address guard runs on **every hop**, not once at entry:

- Only `http:` and `https:`. No credentials in the URL.
- Every address a hostname resolves to must be public. One private answer in a
  multi-record reply rejects the whole name.
- Loopback, RFC 1918, carrier-grade NAT, link-local (including cloud metadata at
  `169.254.169.254`), multicast and reserved ranges are refused, in IPv4, IPv6,
  and IPv4-mapped IPv6 form.
- Connections are pinned to the addresses the guard validated, and sockets are
  never pooled, so a name cannot resolve to a public address and then connect to
  a private one.
- A failed live fetch may fall back to the archive; a **policy** rejection never
  does, because the archive would otherwise be a way around the guard.
- A hop may be attempted more than once. Each retry re-acquires the per-host
  interval, so retrying cannot send requests faster than the configured pace.
- A live page that is an anti-bot challenge counts as a block, not as content.
  The server reports `failure: "blocked"` and reads the archive instead.

## robots.txt

The server does not read `robots.txt`. It fetches a page only because the
caller asked for that page.

- A read of a public page the work reaches, one page at a time, is exempt from
  `robots.txt`. The server acts for the user, like a browser does.
- The server does not support enumeration or crawling. It has no tool that
  follows links on its own, lists a site, or reads many pages from one request.
  Do not use it to do these things.
- The server limits the request rate for each host. The minimum gap is
  `RESEARCH_MCP_MIN_HOST_INTERVAL_MS`. This limit protects the host. It does not
  replace the rule above.

Requests identify themselves as `colloid-research-mcp/<version>`, with the
contact address when one is configured.

## Hidden content

A page can address the agent that reads it in text that no visitor sees.
`fetch_readable` removes that content before it returns text, on the article
path and on the no-article fallback alike, and says in `notes` what it removed.

Always removed:

- `<template>` content, `aria-hidden="true"` elements, and elements with the
  `hidden` attribute.
- Elements whose inline style sets `display: none`, or `visibility: hidden` or
  `collapse`.

On the article path, Readability removes all of these except `<template>`
itself, and the server leaves them to it: removing them first changes which part
of the page Readability picks as the article. On the no-article fallback the
server removes them, except `hidden="until-found"`, which find-in-page opens.

Removed unless together they hold more than a quarter of the page's text:

- A zero `height` or `max-height` with vertical overflow clipped, or a zero
  `width` or `max-width` with horizontal overflow clipped. A zero-size box that
  does not clip still shows its content, so it stays. So does one whose inline
  style also sets `transform`, `translate`, `scale`, `rotate`, `filter`,
  `transition`, `animation` or `will-change`: that is an accordion or a reveal
  waiting for its script.
- Text under an inline `font-size: 0` that no descendant gives a size again.

Past a quarter, the content is the page's own, such as tab panels collapsed to
zero height. The server keeps that content and adds a note that it was invisible
when the page loaded.

Every Unicode default-ignorable code point and every C0 control character except
tab and line breaks is removed, except where it carries meaning: a joiner or
non-joiner between letters of a joining script (Arabic, Persian, Urdu, Indic), a
joiner inside an emoji sequence, a variation selector after the character it
selects, and the tag characters of a subdivision flag. The note counts only the
removed characters with no such use: tag characters, runs of invisible
characters, and joiners or selectors with nothing to join.

Not removed:

- Inline `opacity: 0`. Animate-on-load pages render visible content at opacity 0
  for a script to fade in, and nothing in the markup tells that content from
  text planted for an agent.
- Content that a stylesheet class hides, such as `.sr-only` or `.hidden`.
  Reading it needs a CSS engine.
- Off-screen positioning. Pages use it for screen-reader text.
- Text in the background colour.
- Metadata that the page does not display. `excerpt`, `byline` and `siteName`
  can come from meta tags or JSON-LD. Their invisible characters are removed.

<!-- colloid-only -->
## Build

```sh
npm install
npm run build      # after any change under src/
npm run check      # typecheck, test, deterministic bundle, SBOM
```

The tests run on Node's own test runner, which reads the TypeScript sources
directly: development needs Node 22.18 or newer, while the bundle runs on 22.0.
`tsconfig.json` carries the lint: unused code, type-only imports and syntax Node
cannot strip are type errors. Add a dependency only when a tool here calls it.

`dist/server.js` is committed and self-contained: it runs from a clone with no
install step. The MCP client starts this server at session start, and no step in
that path installs dependencies or builds first, so the tracked bundle must run
with no install and no network.

`npm run check` does not build. `npm run check:bundle` proves the committed
bundle matches a clean rebuild, so a stale `dist/` fails the check instead of
being overwritten by it. Build first, then commit `dist/` with the source that
produced it.
<!-- /colloid-only -->
