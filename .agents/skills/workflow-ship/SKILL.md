---
name: workflow-ship
description: "Ship workflow: commit, push, sync, merge to a branch, deploy, release. Load before its first step."
---

# Ship

## When

- **Covers.** Commit, push, sync, merge to a branch, deploy, release.

## Steps by stakes

| Step | Standard | Critical |
|---|---|---|
| A rollback plan before the action | — | Yes |
| Dry-run where the tool offers one | Yes | Yes |
| One approval per outward action | Yes | Yes |
| Verify the result where it runs | Yes | Yes |
| Before a push, run the full suite once on the tree about to be pushed, with `.agents/suite.sh`, and report its result, or say the repository declares none | Yes | Yes |
| Commits follow `.agents/playbooks/commits.md` | Yes | Yes |

**First launches and major releases only:** offer a one-line opt-in to run `/release-hardening` before releasing, and run it only if the user explicitly says yes; omit this offer on routine commits, pushes, PRs, and incremental deploys.

## Done when

- Every row its stakes mark has run: each outward action ran on its own approval and its result is verified where it runs, and a push's report states the suite's result on the tree it pushed, or that the repository declares none.
