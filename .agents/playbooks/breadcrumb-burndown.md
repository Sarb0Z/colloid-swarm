# Breadcrumb burndown

Drain `.agents/breadcrumbs.md` as a standalone unit of work when the operator
asks or when entries accumulate across several sessions without removals. Keep
it separate from feature commits.

## Open with the count

```sh
grep -c '^- ' .agents/breadcrumbs.md
```

Record the count before and after the burndown.

## Classify every line

Read the file once and assign each entry one disposition with a one-line reason
from its text alone, opening source files only for items you are about to fix:

| Disposition | Meaning | Action |
|---|---|---|
| **Fix now** | Bounded work that still applies to the tree | Ship in its own verified commit and delete the entry |
| **Convert** | Standing tradeoff (condition, trigger, rework cost) | Move to `### <id>` in `debt-log.md` and delete the entry |
| **Delete** | Done, obsolete, or declined | Remove and list the reason in the report |
| **Escalate** | Open operator decision | Keep and ask the concrete question in the report |

Delete stale entries that carry no operator question; convert or escalate
unbounded items instead of annotating them in place.

## One fix per commit

Land each **Fix now** item in its own verified commit, removing its breadcrumb
in that same commit so fixes remain reviewable and revertible.

## Group recurring entries by root cause

When multiple breadcrumbs hit the same path or defect class, fix the shared
rule, missing test, or module design once and close all covered entries in that
commit.

## Close with the count

Report command-verified before/after counts, per-disposition tallies, and every
remaining escalation question at the end of the message.
