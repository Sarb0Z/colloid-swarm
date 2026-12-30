---
name: workflow-spec
description: "Spec workflow: specifications, plans, prior-art and market research, meeting intake. Load before its first step."
---

# Spec

## When

- **Covers.** Specifications, plans, research, and meeting intake.
- **Primary-ask drift.** Before opening a new sub-spec or secondary feature unit while the user's original ask has not yet run end-to-end, pause and ask the user whether to deliver the primary ask first or expand scope.
- **Where it ends.** The deliverable may be the spec itself; Spec ends there unless the operator asks for the build.

## Steps by stakes

| Step | Disposable | Standard | Critical |
|---|---|---|---|
| Grill and model the domain (`grill-me`) | — | — | Yes |
| Ground every external claim: `search-and-cite` for a lookup, `market-researcher` for competitors, demand, and gaps. For a goal with no settled method here, first research how the best practitioners do it, then adapt that to agents that do not tire and can run side by side | Yes | Yes | Yes |
| Ground every claim about the existing code and systems in a findings table (`.agents/playbooks/plan-research.md`), and state as fact only rows marked `observed` | — | Yes, by the lead | Yes, by a fresh read-only cell |
| **Delegate** independent research questions to researcher cells in parallel; keep the synthesis | — | When there are two or more questions | Yes |
| Write the spec: scope, the decisions with their alternatives, the open questions, an `Acceptance:` block of numbered observable behaviours with expected values that QA reproduces when it is built; at Standard and Critical, a `Lenses:` block gives one line to each of the root's Plan lenses that the spec can exhibit and `n/a` to the rest, and a `Build vs. adopt:` table or its `none` line follows the root's Normal first rule, both before the decisions settle | Yes | Yes | Yes |
| AI hostile review of the spec (`.agents/playbooks/hostile-review.md`; capped at 2 rounds, escalating to the operator if blocking findings remain) | — | Yes | Yes |
| Walk the spec's open decisions with the operator (root `AGENTS.md`, Verify with user): write each ruling under its decision as it arrives, dated, with any condition attached; carry it through the spec's scope, size, high-stakes classification, and status; then report each ruling with what it changed | — | Yes | Yes |
| Stop and report: the operator reviews the spec before its build starts | — | — | Yes |
| Record in `decisions.md` each settled decision that passes `domain-modeling`'s test (hard to reverse, surprising without its context, the result of a real trade-off); the spec keeps the rest. Unresolved work goes in `breadcrumbs.md` | — | Yes | Yes |

## Done when

- Every row its stakes mark has run, and the spec holds its scope, its decisions with their alternatives, its open questions and its `Acceptance:` block.
