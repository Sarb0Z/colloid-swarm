---
name: workflow-operate
description: "Operate workflow: infrastructure, credentials, CI, servers, machine setup. Load before its first step."
---

# Operate

## When

- **Covers.** Infrastructure, credentials, CI, servers, machine setup.

## Steps by stakes

| Step | Standard | Critical |
|---|---|---|
| Back up first | Yes | Yes |
| Production stays read-only until approved | Yes | Yes |
| A runbook for every step the operator runs, with a `Build vs. adopt:` table or its `none` line by the root's Normal first rule | Yes | Yes |
| The operator reviews the runbook | — | Yes |
| The change lands in the repository by `.agents/playbooks/infrastructure.md` | Yes | Yes |

## Done when

- The change is in the repository, applied by committed code, with its backup taken and a runbook for each step the operator ran.
