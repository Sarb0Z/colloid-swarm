---
name: workflow-build
description: "Build workflow: feature work. Load before its first step."
metadata:
  requires: "implement-and-test"
---

# Build

## When

- **Covers.** Feature work.
- **Also.** Fix runs this table from its Implement and test row onward, and Scaffold runs it whole.

## Steps by stakes

| Step | Disposable | Standard | Critical |
|---|---|---|---|
| Grill and model the domain (`grill-me`) | — | — | Yes |
| Research: a findings table (`.agents/playbooks/plan-research.md`) of each claim the plan will act on, with its `path:line` or command output and whether it was `observed` or `inferred` | — | Yes, by the lead | Yes, by a fresh read-only cell |
| Plan from the findings, stating as fact only claims marked `observed` and turning the rest into a probe or a question: affected modules, constraints, the one or two options worth weighing, an `Acceptance:` block of numbered observable behaviours, each with its expected value, in the lane brief or the first message when no plan file is written, and a `Lenses:` block giving one line to each Plan lens below the plan can exhibit and `n/a` to the rest | — | Yes | Yes |
| Hostile review of the plan; settle every blocking and serious finding before code | — | Yes | Yes |
| Stop and report: no code in the unit before the operator's OK on its plan | — | — | Yes |
| **Delegate** implementation and tests to medium cells, one writer per tree; research to researcher cells | — | When the unit is large | Yes |
| Implement and test (the `implement-and-test` skill) | Run it once, for real | Yes | Yes |
| QA beside the code review, from the `Acceptance:` block; where none was written, as in a Fix, the lead writes numbered acceptance from the reproduced defect into the QA brief; rerun it when a lane tip it ran on moves (`qa:stale`) or a review fix lands after it | — | When behavior is observable | Yes |
| Code review of each delivered scope, over all its chunks, with `.agents/redden.py` run on its new and changed tests; a chunk gets no reviewer of its own | — | One reviewer | One reviewer reading the scope whole and its seams with the rest of the system, then the disprove pass (`.agents/playbooks/hostile-review.md`), as one round; several reviewers, one axis each, only for work designed from first principles |
| Apply the safe changes; walk the operator through each one that needs them | — | Safe changes | Both |
| Commit along seams as each chunk lands | — | Yes | Yes; walk-through fixes fold in before push |

## Plan lenses

- What higher-level abstraction would make this entire problem disappear?
- Reduce this problem to its irreducible constraints and rebuild it from zero.
- Carve the problem at the joints.
- What would a principal architect immediately rewrite before even starting this?
- Find every implicit state machine.
- Concession drift: you will get money pumped.
- Gall's Law and YAGNI decide what an answer adds now, and an answer that grows scope beyond the ask goes to the operator.

`.agents/lenses.md` says what each lens catches.

## Feedback checkpoint

- **What the operator gets.** In user-visible work, once one vertical unit runs end to end on the real backend with its authentication, tenant, money, and destructive-operation safeguards, give the operator the command that runs it, numbered test steps, expected values, known gaps, what the agent did not check itself, and the tests it proposes for sanctioning: spec-pinned behaviour and its own property tests.
- **What waits.** Breadth waits for that review — exhaustive edge-case QA, a second browser, release evidence; quality does not.
- **Meanwhile.** Keep building independent units meanwhile; at critical stakes the checkpoint is a human gate.

## Done when

- Every row its stakes mark has run: the code review and, where behavior is observable, QA have passed on the delivered scope, the safe changes are applied, and each chunk is committed along its seams.
