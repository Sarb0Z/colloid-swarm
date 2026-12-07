# m-zaman-khan/seo-supervisor

Text and rules in the files below are adapted from
https://github.com/m-zaman-khan/seo-supervisor (branch `main`, commit
`b00c304ec73b12e1caccff62ede3e9d7dc64d4cd`, v2.0.0) by Zaman Khan, under the MIT
License below. In the table's files no upstream file is carried whole and no
upstream code is copied: the script logic is re-implemented in Python. The
vendored engine, below, is the exception.

| Local file | Adapted material | Upstream path |
| --- | --- | --- |
| `skills/seo-geo-growth-audit/references/search-intent.md` | SI-01 to SI-05 (page type against results, one page per query, low click rate, near page one, gaps as owner decisions); the result types and intent table; the words-only intent fallback and its label; topic-cluster grouping and tie-breaks; the content brief's sections | `skills/seo-supervisor/rules/search-intent.md`, `skills/seo-supervisor/strategy.md`, `skills/seo-supervisor/rules/content.md` (CONTENT-03) |
| `skills/seo-geo-growth-audit/references/off-site-links.md` | The link profile read as a sample, link text mix as information only, no link scores, disavow only for real cases and its file rules | `skills/seo-supervisor/rules/internal-linking.md` (LINK-10) |
| `skills/seo-geo-growth-audit/scripts/gsc-intent.py` | The low-click-rate, near-page-one and competing-page thresholds and position bands; merging http/https and www rows by path with impression-weighted position; leaving the home page out of competing pages | `skills/seo-supervisor/scripts/gsc-import.mjs` (`addTraffic`, `gscFindings`) |
| `skills/seo-geo-growth-audit/scripts/analyze-pages.py` | The app-shell rule: under 30 words, no H1, and a script | `skills/seo-supervisor/scripts/checks/site-pages.mjs` (`client-rendered`) |

Differences from the source: every Google statement quoted in the two
reference files was re-read at its Google URL on 2026-12-02 rather than taken
from upstream; the target phrases live in a table in this skill's report, with
a source per row, instead of upstream's project profile; SI-06, OL-02's
repository check and OL-03's bounded status loop are this repository's own;
`gsc-intent.py` reads the same exports as upstream's `gsc-import.mjs` but writes
check lines instead of a JSON file and computes click rate from clicks and
impressions; upstream's keyword ideas, competitor analysis, cluster-map file,
"Worth a look" link list and link imports are not adapted.

## Vendored engine (v3.0.0)

`skills/seo-geo-growth-audit/engine/` carries upstream files whole, from
commit `960379b` (v3.0.0), path `skills/seo-supervisor/scripts/`, with offline
tests and fixtures from `test/`. `engine/FORK.md` lists every file carried and
every local patch. The MIT License below covers that code.

`engine/data/schema-vocab.json` is not MIT: it is derived from the Schema.org
vocabulary, version 30.1, and is shared under the Creative Commons
Attribution-ShareAlike 3.0 licence (CC BY-SA 3.0,
https://creativecommons.org/licenses/by-sa/3.0/), as upstream's `NOTICE` says;
that notice sits beside it as `engine/data/NOTICE`.

## License

```text
MIT License

Copyright (c) 2026 Zaman Khan

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
