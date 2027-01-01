---
name: workflow-build
description: "Build workflow: feature work. Load before its first step."
metadata:
  requires: "implement-and-test"
---

# Build

## When

- **Covers.** Feature work. A bounded defect fix or narrow follow-up tweak on a Critical path (a single defect or small behavioral fix introducing no new workflow, data schema, or external integration) runs `workflow-fix` instead — preserving Critical Fix containment, the operator's pre-fix OK, red command, caller grep, code review, QA, and deploy approval while skipping `grill-me` and multi-round spec review.
- **Primary ask first.** The user's original ask runs end-to-end before any new sub-spec or secondary feature unit opens; file that one as a line in `breadcrumbs.md` and go on.
- **Trivial reversible Standard edits.** A small, easily reversed Standard edit (`<= 2` files and `<= 30` changed lines, aligned with `session_wrap`'s trivial tier, touching no money, auth, customer data, external contract, or guard/gate hook) skips the formal research table, plan/`Lenses:`/`Build vs. adopt:` block, plan review, `pruner`, `reviewer`, and `qa-verifier`: read the target file, make the edit, verify it directly, and commit.
- **Also.** Fix runs this table from its Implement and test row onward, and Scaffold runs it whole.

## Steps by stakes

| Step | Disposable | Standard | Critical |
|---|---|---|---|
| Grill and model the domain (`grill-me`) | — | — | Yes |
| Research: a findings table (`.agents/playbooks/plan-research.md`) of each claim the plan will act on, with its `path:line` or command output and whether it was `observed` or `inferred` | — | Yes, by the lead | Yes, by a fresh read-only cell |
| Plan from the findings, stating as fact only claims marked `observed` and turning the rest into a probe or a question: affected modules, constraints, the one or two options to weigh, an `Acceptance:` block of numbered observable behaviours, each with its expected value, in the lane brief or the first message when no plan file is written, a `Lenses:` block giving one line to each of the root's Plan lenses the plan can exhibit and `n/a` to the rest, and a `Build vs. adopt:` table or its `none` line by the root's Normal first rule | — | Yes | Yes |
| Hostile review of the plan (capped at 2 rounds: round 1 full review, round 2 focused fix verification; escalate to the operator if blocking findings remain); settle every blocking and serious finding before code | — | Yes | Yes |
| Stop and report: no code in the unit before the operator's OK on its plan | — | — | Yes |
| **Delegate** implementation and tests to medium cells, one writer per tree; research to researcher cells | — | When the unit is large | Yes |
| Implement and test (the `implement-and-test` skill) | Run it once, for real | Yes | Yes |
| Prune: start `pruner` on what the unit added, before the code review. It deletes the tests, guards and code not worth keeping and adds nothing. Put a cut back only when it guarded real and quiet damage | — | Yes | Yes |
| Copy that speaks for the user or the product (headlines, landing and onboarding text, customer messages) is theirs to approve: a placeholder such as `[Hero headline: offer, one line]` holds its place in the code, and one question shows a draft of each | — | Yes | Yes |
| QA beside the code review, from the `Acceptance:` block; where none was written, as in a Fix, the lead writes numbered acceptance from the reproduced defect into the QA brief; rerun it when a lane tip it ran on moves (`qa:stale`) or a review fix lands after it | — | When behavior is observable | Yes |
| Code review of each delivered scope, over all its chunks, with `.agents/redden.py` run on its new and changed tests; a chunk gets no reviewer of its own | — | One reviewer | One reviewer reading the scope whole and its boundaries with the rest of the system, then the disprove pass (`.agents/playbooks/hostile-review.md`), as one round; several reviewers, one axis each, only for work designed from first principles |
| Apply the safe changes; walk the operator through each one that needs them | — | Safe changes | Both |
| Commit by logical change as each chunk lands | — | Yes | Yes; walk-through fixes fold in before push |

## Feedback checkpoint

- **What the operator gets.** In user-visible work, once one vertical unit runs end to end on the real backend with its authentication, tenant, money, and destructive-operation safeguards, give the operator the command that runs it, numbered test steps, expected values, known gaps, what the agent did not check itself, and the tests it proposes for sanctioning: spec-pinned behaviour and its own property tests.
- **What waits.** Breadth (exhaustive edge-case QA, a second browser, release evidence) waits for that review; quality does not.
- **Meanwhile.** Keep building independent units meanwhile; at critical stakes the checkpoint is a human gate.

## Done when

- Every row its stakes mark has run, and the change has run for real at least once.
