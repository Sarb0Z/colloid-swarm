# Vendored site engine (fork of seo-supervisor 3.0.0)

This folder is our own fork of seo-supervisor's crawler and checks. It is not
synced with upstream; a change here is a local patch, listed below.

## Contents

- Source
- Closure
- Tests
- Local patches
- How `collect.py` runs the engine

## Source

- Repository: https://github.com/m-zaman-khan/seo-supervisor
- Commit: `960379b` (v3.0.0), path `skills/seo-supervisor/scripts/`
- Licence: MIT (`.agents/licenses/seo-supervisor-MIT.md`); `data/schema-vocab.json`
  is CC BY-SA 3.0, derived from Schema.org 30.1, as `data/NOTICE` says.
- Runtime: Node 22 or later, no package dependencies.

## Closure

The six entry scripts are `seo-crawl.mjs`, `seo-diff.mjs`, `schema-check.mjs`,
`deploy-check.mjs`, `content-scan.mjs` and `compare.mjs`. A read-only static
walk over their `import`/`export … from` specifiers, literal `import()` calls
and `new URL("…", import.meta.url)` file reads found no non-literal dynamic
import and this closure:

| Folder | Files |
|---|---|
| top level | the six entry scripts, `gsc-import.mjs`, `images.mjs`, `keyword-ideas.mjs`, `links-import.mjs`, `update-check.mjs` |
| `checks/` | every file (38) |
| `crawl/` | every file (11) |
| `lib/` | `analytics-block`, `args`, `business`, `cdp`, `cli`, `csv`, `findings`, `html`, `http`, `image-size`, `is-main`, `net`, `proxy`, `redact`, `robots`, `settings-dir`, `suggest` (`.mjs`); `analytics-block` is patch P1's; upstream's `recheck`, `score` and `topics` are outside the closure and not carried |
| `google/` | `search-console.mjs`, `session.mjs` |
| `data/` | every file, read or not: `ai-bots.json`, `analytics-block.json` (patch P1's), `business-types.json`, `google-rich-results.json` and `schema-vocab.json` are read by the closure; `ai-referrers.json`, `platform-steps.json`, `rules-checked.json` and `build-schema-vocab.mjs` are carried unread; `NOTICE` is the repository's notice file |

`lib/score.mjs` is not carried, so the crawl JSON is never filtered by check
overrides; `collect.py` writes none into the run's `settings.json`, and the
profile's `rulings` settle checks in `coverage.json` instead.

## Tests

`test/` carries upstream's `offline.mjs` (refuses any outside connection, DNS
lookup or browser start in a test process), `helpers.mjs`, `serve.mjs`,
`fixtures/psi-pass.json`, the `fixture-site` and `fixture-zero` sites, and the
34 offline test files whose every script reference is inside the closure:

`business-type-tree`, `canonicals`, `content-scan`, `content-wording`,
`crawl-correctness`, `crawl-folder`, `crawl-network`, `crawl-notes`,
`crawl-samples`, `csv-write`, `deploy-check`, `deploy-hourly`, `fetch-limits`,
`header-file`, `hreflang`, `html-parsing`, `keyword-ideas`, `offline-guard`,
`page-checks`, `page-tech`, `platform`, `profile-settings`, `public-origin`,
`render-diff`, `review-crawler`, `robots-match`, `robots`, `server-headers`,
`serving`, `share-images`, `site-move`, `sitemap-cross`, `technical`, `tls`
(each `<name>.test.mjs`). `analytics-block.test.mjs` is this fork's own, for
patch P1.

Left out, because each also reads a file this fork does not carry: `crawl`,
`llms-txt` and `schema-rules` (upstream's `rules/*.md` text), `business-type`
and `schema-check` (`examples/`), `install` (the installer), `update-check`
(`package.json` and the plugin manifest), `check-coverage` (upstream's whole
test folder), and `golden` (the report renderer). Every other upstream test
exercises a script outside the closure.

Run from this folder:

```sh
node --import ./test/offline.mjs --test --test-timeout=120000 --test-force-exit test/*.test.mjs
```

The closure is 79 `.mjs` files (11 at the top level, 38 in `checks/`, 11 in
`crawl/`, 2 in `google/`, 17 in `lib/`) and the `data/*.json` read at run
time. The security review read the 78 upstream files among them, file for file
with the walk above; `lib/analytics-block.mjs` and `data/analytics-block.json`
are this fork's own (patch P1). `scripts/test-engine.sh` fails when a file in
`lib/` or `data/` is missing from the table above.

## Local patches

Each is its own commit, after the unmodified drop.

| Patch | Files | What changed | Why |
|---|---|---|---|
| Test layout | `test/*.test.mjs`, `test/helpers.mjs` | Imports of `../skills/seo-supervisor/scripts/<file>` read `../<file>`, and `SCRIPTS` in `helpers.mjs` is the engine folder | The engine sits one level up from `test/` here; no test's assertions changed |
| P1 (review finding 1) | `data/analytics-block.json`, `lib/analytics-block.mjs`, `checks/render.mjs`, `checks/chrome-load.mjs`, `checks/lighthouse.mjs`, `test/analytics-block.test.mjs` | Analytics and ads hosts, and the site's own analytics proxy paths (`/ingest/`, `/e/`, subresources only), are refused in a render or Chrome load (`addressCheck` and `guardTab`, which the one-shot render's guard proxy and the phone and desktop loads also go through) and passed to Lighthouse as `--blocked-url-patterns` | A headless render swaps its user agent to a visitor's, so without the block each audit load is counted as a visit in the site's analytics |
| P2 (review finding 2) | `seo-crawl.mjs` | `--polite` skips the Googlebot comparison and notes that it did | `--polite` crawls a site that is not the owner's, where sending a Googlebot user agent is impersonation |
| P13 (analytics refusals) | `checks/render.mjs`, `test/analytics-block.test.mjs` | `guardTab` fails a request patch P1 refuses with `BlockedByClient`, and a refused private address still with `AddressUnreachable` | `render-sample.mjs` leaves `ERR_BLOCKED_BY_CLIENT` out of a page's `errors`, so the render sample's errors stay the site's own; `collect.py` records the refused patterns, and whether Lighthouse ran with them, in `coverage.json`'s `steps` |
| P14 (cross-site frames) | `lib/cdp.mjs` | A tab from `newPage` gains `child(sessionId)`: the `send` and `on` of a target attached under it (`Target.setAutoAttach` with `flatten: true`), its listeners removed with the tab's | `scripts/third_parties.mjs` records the requests of a cross-site iframe, which Chrome runs in its own process where the tab's `Fetch` does not see them |
| P15 (reads recorded) | `checks/links.mjs`, `checks/bots.mjs`, `test/technical.test.mjs`, `test/crawl-network.test.mjs` | The crawl JSON gains `outboundLinks.asked` (the links to other sites requested), `sameAsAsked` (the schema profiles requested) and `aiBotProbe.asked` (the pages asked again as AI crawlers) | Upstream records only the broken and unreachable ones, so `collect.py` could not write every address the engine read into `addresses.txt` for the page budget |
| P12 (review finding 12) | `lib/cdp.mjs` | `CHROME_FLAGS` gains `--use-mock-keychain` and `--password-store=basic`; every launch (CDP sessions, the one-shot `--dump-dom` render, Lighthouse's Chrome) spreads `CHROME_FLAGS` | A throwaway Chrome profile must not read or prompt for the user's keychain |

No patch to `update-check.mjs`: none of the entry scripts calls
`checkForUpdate` (review finding 17), and `collect.py` sets
`SEO_SUPERVISOR_NO_UPDATE_CHECK=1` for every engine process.

## How `collect.py` runs the engine

These are the review's conditions; `scripts/collect.py` holds them, not the
engine:

- The environment of every engine process drops `HTTP_PROXY`, `HTTPS_PROXY`,
  `http_proxy`, `https_proxy`, `NO_PROXY`, `no_proxy`, `NODE_USE_ENV_PROXY`,
  `NODE_OPTIONS`, every `SEO_GOOGLE_*_URL` and `SEO_SUPERVISOR_REGISTRY`, and
  sets `SEO_SUPERVISOR_NO_UPDATE_CHECK=1`. With no proxy set, the render guard
  of P1 always runs.
- `--out` always names a file in the run folder.
- `LIGHTHOUSE_PATH` is the absolute path of the Lighthouse found on `PATH` or
  installed with `npm i -g lighthouse@12`, never a project's `node_modules`.
- A site that is not the product's own is crawled only with `--polite` (at most
  200 pages) and never with `--outside`, `--check-live` or `--outbound-links`.
  The product's own site is crawled with `--max` 1,000 less `PROBE_RESERVE`, the
  pages kept for `quick-audit.sh` and the probes.
- `--psi-endpoint`, `--crux-endpoint` and `--allow-remote` are never passed.
