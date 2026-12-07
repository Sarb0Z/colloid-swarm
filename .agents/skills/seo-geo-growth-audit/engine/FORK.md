# Vendored site engine (fork of seo-supervisor 3.0.0)

This folder is our own fork of seo-supervisor's crawler and checks. It is not
synced with upstream; a change here is a local patch, listed below.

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
| `lib/` | `args`, `business`, `cdp`, `cli`, `csv`, `findings`, `html`, `http`, `image-size`, `is-main`, `net`, `proxy`, `redact`, `robots`, `settings-dir`, `suggest` (`.mjs`); upstream's `recheck`, `score` and `topics` are outside the closure and not carried |
| `google/` | `search-console.mjs`, `session.mjs` |
| `data/` | every file, read or not: `ai-bots.json`, `business-types.json`, `google-rich-results.json` and `schema-vocab.json` are read by the closure; `ai-referrers.json`, `platform-steps.json`, `rules-checked.json` and `build-schema-vocab.mjs` are carried unread; `NOTICE` is the repository's notice file |

`lib/score.mjs` is not carried, so the crawl JSON is not filtered by the
`checks.off` and `checks.severity` overrides in `seo-audit/settings.json`;
whoever reads the crawl applies them.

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

The security review read the same closure: 78 `.mjs` files (11 at the top
level, 38 in `checks/`, 11 in `crawl/`, 2 in `google/`, 16 in `lib/`) and the
`data/*.json` read at run time. The walk above and the review's list agree
file for file.

## Local patches

Each is its own commit, after the unmodified drop.

| Patch | Files | What changed | Why |
|---|---|---|---|
| Test layout | `test/*.test.mjs`, `test/helpers.mjs` | Imports of `../skills/seo-supervisor/scripts/<file>` read `../<file>`, and `SCRIPTS` in `helpers.mjs` is the engine folder | The engine sits one level up from `test/` here; no test's assertions changed |
| P1 (review finding 1) | `data/analytics-block.json`, `lib/analytics-block.mjs`, `checks/render.mjs`, `checks/chrome-load.mjs`, `checks/lighthouse.mjs`, `test/analytics-block.test.mjs` | Analytics and ads hosts, and the site's own analytics proxy paths (`/ingest/`, `/e/`, subresources only), are refused in a render or Chrome load (`addressCheck` and `guardTab`, which the one-shot render's guard proxy and the phone and desktop loads also go through) and passed to Lighthouse as `--blocked-url-patterns` | A headless render swaps its user agent to a visitor's, so without the block each audit load is counted as a visit in the site's analytics |
| P2 (review finding 2) | `seo-crawl.mjs` | `--polite` skips the Googlebot comparison and notes that it did | `--polite` crawls a site that is not the owner's, where sending a Googlebot user agent is impersonation |
