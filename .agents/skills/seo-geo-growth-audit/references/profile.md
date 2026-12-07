# Project profile: what this site has already decided

A profile holds the decisions and facts an audit would otherwise rediscover or contradict. Every run reads it first. A finding that a profile line answers is not a finding: it is a pass, an accepted exception or a ruled-out check, named with the line that says so.

The profile lives in the product repository at `docs/discoverability-profile.md` once the owner approves it. Until then the first run drafts it at `seo-audit/profile.draft.md` (inside the folder that stays out of git) and the run reads the draft, marking each line from it "draft" in the report. Moving the draft to `docs/` is the owner's commit and happens only on the owner's OK.

## How to draft one

1. Search the repository for what already states these things: `rg -il "seo|robots|noindex|canonical|llms|schema|privacy|analytics" --glob '*.md' .`, the README, any plan or decision folder, the CMS or route config, `robots` and sitemap files. Read what the search finds.
2. For every line, write the source: a `file:line`, the owner's words with the date, or a URL. A line with no source is marked "assumed" and is asked about once, in the run's single early question to the owner.
3. Write nothing the sources do not say. An empty section says "none found" and lists what was searched.
4. Mark each project rule with the check it becomes (a check ID from the reference files, or "new check" with the rule written as a test a helper can run).

## Template

````markdown
# Discoverability profile — <site>
Drafted <date> from <the files and people read>. Status: draft | approved by <owner> on <date>.

## Site
- Base URL, other hosts known (app, staging, previews, docs), stack and serving platform: <values, each with its source>
- Purpose: public site that wants to be found | private app | pre-launch (noindex until <date>) | mixed — <source>
- Revenue motions per template: <M-id per template, with the owner's split>

## Rulings
Decisions the owner or the repository records, each one with where it is written.
| Ruling | Source (file:line or the owner's words and date) | Check it settles |
|--------|---------|-------|
| e.g. no llms.txt | plans/aeo-plan.md:3 | GE-01 ruled out |

## Project rules
Rules the repository states for its own pages (a README or style doc). Each becomes a check a helper runs.
| Rule | File:line | The check it becomes | Applies to |
|------|-----------|----------------------|------------|

## Target phrases
| Page | Phrase | Source (owner, Search Console export and period, tool and date, doc path) | Status (proposed or picked) |
|------|--------|-----------------------------|-----------|

## Pages kept out of search on purpose
| Page or pattern | Why | Source |
|-----------------|-----|--------|
| e.g. /search, /account/* | internal results and private pages | robots.txt:4 |

## Accepted exceptions
A finding the owner has seen and accepted. It is reported once as an exception and not again as a finding, until its condition changes.
| Check | What is accepted | Condition that reopens it | Source and date |
|-------|------------------|---------------------------|-----------------|

## Competitors
| Name | Domain | Why they compete | Source |
|------|--------|------------------|--------|

## Connections present
What the run can read, by what, and what is missing. A missing connection is a not-obtained item the run asks about once.
| Connection | Present? | How it is read (an export, a key name in seo-audit/.env, a login) |
|------------|----------|----------------------|
| Search Console | | `GSC_SERVICE_ACCOUNT_JSON` or an export |
| Bing Webmaster Tools | | an export in `seo-audit/exports/` (no key is read for Bing) |
| PageSpeed Insights and CrUX | | `PSI_API_KEY`, `CRUX_API_KEY` |
| Product analytics | | `POSTHOG_PERSONAL_API_KEY`, `POSTHOG_PROJECT_ID`, `POSTHOG_HOST`, or an export |
| CRM or lead store | | read by the owner, or a test lead |
| Server or CDN logs | | an export |

## Run settings
The one block `collect.py` reads. Every key is optional; a ruling here is the same ruling as in the table above.
```json site-audit
{
  "banned": ["guaranteed approval"],
  "verify": ["24/7"],
  "brand": "<the name the site uses for itself>",
  "trailingSlash": "always | never",
  "rulings": { "GE-01": "no llms.txt (plans/aeo-plan.md:3)" },
  "searchConsoleProperty": "sc-domain:claims-org.example",
  "market": "US",
  "leadPages": ["/contact", "/quote"]
}
```
````

## How the run uses it

- `collect.py` reads the "Run settings" block. The engine reads `banned` (phrases a page must not use), `verify` (claims a person checks before they ship), `brand` and `trailingSlash` from the run's `settings.json`. A check or engine rule under `rulings` comes out ruled out in `coverage.json`, with the profile line as its ruling, and `gsc.py` reads `searchConsoleProperty`. A helper returns each check a ruling settles under `ruledOut`, with the profile line as the ruling, so the coverage counts it as ruled out and not as missing.
- Project rules are quoted verbatim from their file and line, never paraphrased. `market` is the ISO country whose searchers the site serves; when one geo-IP read puts the machine elsewhere, `collect.py` adds a vantage item (source `probe:vantage`). `leadPages` lists the URLs or paths the third-party probe samples first.
- The helpers read the profile before the run folder. A helper that finds a page the profile keeps out of search in the index returns a finding; one that finds a page the profile wants found blocked returns a finding with the profile line as evidence.
- A pass that a project rule contradicts goes back to the lead for a re-check (SKILL.md, "Merge").
- The report's "Target phrases" table starts from the profile's table.
- When the run learns a new ruling or exception, the lead adds it to the draft or, once approved, proposes the line to the owner. A ruling in the draft never rules a check out: `collect.py` turns each into a pending item for the owner (source `profile:draft`), and only rulings in the approved `docs/discoverability-profile.md` become ruled-out. The agent never edits the approved file.
