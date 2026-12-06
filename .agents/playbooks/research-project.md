# Research project

Run Research sessions from the harness checkout (which loads the router, hooks,
and review contracts) while targeting a separate research git repository beside
it. Checking tools read only their given paths; `save-reply` writes only its
target file.

| Path | Holds |
|---|---|
| `RESEARCH.md` | Project charter (template below) |
| `analysis-plan.md` | Estimand, model, sensitivity list, multiplicity rule, and decision rule, committed before computing outcomes |
| `deviations.md` | Dated entries for post-commit plan changes, with reasons |
| `looks.csv` | `at,commit,hypothesis,test,looks_so_far,result,reported_as`: one row per data look with its code commit |
| `claims.csv` | `key,source,values,quote`: one row per external statement or number (`|`-separated numerals verified in `quote`) |
| `data/curated/papers_needed.csv` | `key,doi,reference,needed_for,save_as`: subscription papers for the operator or `scripts/paper-fetch/papers.py` (`key` matches `^[a-z0-9][a-z0-9-]*$`; `save_as` = `data/raw/papers/<key>.pdf`, or `.md`/`.txt` copied to `fulltext.md`) |
| `cells/` | Verbatim research-cell replies saved via `save-reply --to cells/<cell>.txt` |
| `data/raw/` | Untouched operator-supplied inputs |
| `data/extracted/`, `data/curated/`, `data/analysis/` | Verbatim extracted source copies, cell readings with source quotes, and analysis tables |
| `data/external/<source>/` | One text file per external source (`fulltext.md`, `fulltext.xml`, `article.xml`, `page.html`, `record.json`, or `study.json`) |
| `results/` | CSVs backing every reported table |
| `report/` | Report source, bibliography, and rendered outputs |
| `Makefile` | `make reproduce` rebuilds all outputs from `data/raw/` in a clean environment |

Default stack: maintained R or Python packages (`renv.lock` or `uv.lock`), input
schema checks (`pandera`, `pointblank`), and R Markdown or Quarto, overridden
when dated uptake metrics support another field standard. Isolate untrusted
downloaded sources per folder and parse them with `python3 -I`. Where the
research repo carries the scaffold, add `results/**`, `report/**`, `claims.csv`,
and `analysis-plan.md` to `owed.critical_paths` in `.agents/policy.json`.

## Charter

`RESEARCH.md` front matter (omitted keys use shown defaults; `<...>` keys are
required; the router sets stakes, and nothing in the file lowers them):

```
---
question: <one sentence>
mode: exploratory            # or confirmatory
inputs: [<the only data of record>]
excluded: []                 # paths, sessions or files whose work is not used
documents:                   # how the operator supplies documents behind a subscription, in the operator's words
sources: public pages and open APIs; no login, subscription or other person's account
tools: maintained community tools first; hand-written code needs a one-line reason
reviews: [extraction, analysis, claims, final]
format: <the deliverable's form, such as a PDF with its LaTeX source>
---
```

Follow front matter with two paragraphs. *Goals*: unstated data-backed insights
without unsupported claims (conflicts resolve to evidence, marking unsupported
angles exploratory). *Preferences* (unless overridden): broad initial sweep
followed by verification, maintained tools over custom code, hostile review of
intermediate and final outputs, and listing subscription-gated papers for the
operator instead of stalling.
