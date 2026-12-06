# Plan research

Gather every codebase and system fact a plan depends on into one findings table
before writing the plan, stating as fact only rows marked `observed`.
<!-- colloid-only -->
False assumptions about existing code, files, or systems were the top defect
class in mined plan reviews
(`knowledge/research/2026-11-11-fleet-session-logs-mined-for-harness-ideas.md`).
<!-- /colloid-only -->

## Author

At Standard stakes, the lead writes the table. At Critical stakes, a fresh
read-only cell writes it (medium shell cell, or `explorer` for a few files;
`researcher` for external facts). The lead re-opens cited lines on the riskiest
rows and lists them below the table as `Re-opened by the lead: F2, F5`.

## Table format

Above the table, record `git rev-parse --short HEAD` and `git status --short -- <paths>`
for cited files, since rows read from a dirty tree hold only for that working tree.

| # | Claim | Evidence | Status |
|---|---|---|---|
| F1 | Falsifiable fact the plan acts on | Opened `path:line`, command + output excerpt, or URL + read date | `observed` |

- `observed`: line opened or command run in the stated tree.
- `inferred`: reasoned from observed rows without direct inspection.
- `not read`: needed and unchecked.

Below the table, list **Constraints** (citing row numbers) and **Open
questions** (for probes or the operator). Cap at one page by omitting unused
rows.

## Usage

- Place the table above the plan so reviewers open the same lines.
- Cite rows by number; turn `inferred` and `not read` rows into spikes, probes,
  or operator questions.
- Before implementation, run `git diff --stat <commit> -- <paths>` (working tree
  included); changed rows revert to `not read` until re-opened.
