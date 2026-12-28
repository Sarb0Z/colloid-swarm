---
name: workflow-write
description: "Write workflow: documents, reports, assets. Load before its first step."
---

# Write

## When

- **Covers.** Documents, reports, end-of-day summaries, and assets.
- **Form first.** Corrections cluster here more than in any other workflow, almost all of them on form, so the form is settled before the prose.

## Steps by stakes

| Step | Disposable | Standard | Critical |
|---|---|---|---|
| Show a format sample, or name the stored style it follows, and wait for the operator's word on it | — | Yes | Yes |
| Gather the facts from observed state; every count from a command | Yes | Yes | Yes |
| Copy that speaks for the user is theirs to approve: a placeholder holds its place, and one question shows a draft of each. On any ticket, board, or document a client can read (assume yes when unsure; internal-only ones, repository ledgers, handoffs and code excluded), omit questions, blockers, asks to anyone (including teammates), and items needing a reply or attention, with no placeholder in their place; flag each to the operator as `for the meeting: <item>` in your reply | Yes | Yes | Yes |
| Draft | Yes | Yes | Yes |
| Verify every claim against its source, and every link and path by opening it | — | Yes | Yes |
| Independent read by a reviewer cell, one axis: does the text say what the evidence supports | — | — | Yes |

## Deliverables

- **Standing alone.** A deliverable that leaves the repository stands alone: no repository paths, code tags, process vocabulary, or history, and no preamble about its own purpose. Its shape follows the reader's genre.
- **The work log.** The work log (`.agents/playbooks/worklog.md`) is an operator-facing record and exempt.
- **Product documentation.** Product documentation (`README.md`, `docs/`) follows `.agents/rules/documentation.md`. The scaffold and its contracts are not documentation.

## Handoff

- **Shape.** A handoff, when the user requests one, is one self-contained repository-local document under `docs/handoff/`: objective, current state, evidence, decisions, limitations, remaining gates, and the exact next action with any authorization it needs.

## Done when

- Every row its stakes mark has run: the draft is written, its facts come from observed state and its counts from commands, copy that speaks for the user is held by placeholders, with a draft of each in one question, and every question, blocker, ask, or item needing a reply or attention on a ticket, board, or document a client can read is omitted and flagged to the operator as `for the meeting: <item>`.
