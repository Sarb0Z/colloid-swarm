---
name: workflow-scaffold
description: "Scaffold workflow: scaffold edits and transplants. Load before its first step."
metadata:
  requires: "workflow-build"
---

# Scaffold

## When

- **Covers.** Edits to the scaffold and transplants of it into satellites. Read `.agents/AGENTS.md` first.
- **Stakes.** Guard and gate hooks and the contract files (the root `AGENTS.md`, `.agents/AGENTS.md`, `.agents/rules/conduct.md`, `.agents/rules/communication.md`, the workflow skills, `implement-and-test`, the playbooks, `.agents/lenses.md`, the hostile-review contract) are critical; every other scaffold change is standard.

## Steps by stakes

| Step | Standard | Critical |
|---|---|---|
| Load `workflow-build` and run it at the stakes above | Yes | Yes |
| **Delegate** independent surfaces to `workloop` lanes; a single writer edits the main tree | When two or more writers run at once | When two or more writers run at once |
| Run the full scaffold Verification list (`.agents/AGENTS.md`) on the landed tree | Yes | Yes |
| A guard or gate change ships with a firing test that fails without it | Yes | Yes |
| A guard or gate fix does not wait for a sync: read each satellite's registration and copy of that hook, and end the final message with a `Port:` line naming every satellite still without the fix and the file to change there. Port it to those the operator says yes to, one small commit each | — | Yes |
| Propagate the rest to satellites last, by `.agents/export/README.md`: sync first, adaptation after, on the branch each satellite is on | When asked | When asked |

## Done when

- Build's rows have run at the stakes above, the Verification list passes on the landed tree, and each guard or gate change has its firing test.
