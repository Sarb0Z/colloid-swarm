---
name: workflow-fix
description: "Fix workflow: debugging, incidents, a UI defect from a screenshot. Load before its first step."
metadata:
  requires: "workflow-build"
---

# Fix

## When

- **Covers.** Debugging, incidents, a UI defect from a screenshot, and bounded defect fixes or narrow follow-up tweaks on a Critical path (a single defect or small behavioral fix introducing no new workflow, data schema, or external integration).
- **Critical small-fix fast path.** Such a bounded Critical fix runs this workflow — preserving Critical containment, the operator's pre-fix OK, red command, caller grep, code review, QA, and deploy approval — and skips `grill-me` and formal multi-round spec review. If scope expands into a new workflow, schema, or external integration, restate as `Build` or `Spec`.

## Steps by stakes

- **Reproduce first.** Reproduce first: build one command that goes red on this defect (a failing test, a script, a request) and report both the root and the proximate cause before changing code.
- **No red command.** When no such command can be built, that run does not make the cause plain, or a fix has failed, work the `diagnosing-bugs` skill's loop.
- **Callers.** After the red command and before the first edit, grep every caller of the function you will change, then fix the root cause once in the code they share, since one fix there is a smaller diff than one per caller, or fix the one caller that must differ and say so.
- **Then Build.** Then run `workflow-build` from its "Implement and test" row onward at the same stakes.
- **Delegate.** **Delegate** reproduction and instrumentation to a cell when the defect spans systems, and independent review to a reviewer cell.
- **Guard fixes.** A fix to a guard or gate hook does not wait for a satellite sync: it ends with the `Port:` line of `workflow-scaffold`, naming every satellite whose registration or copy of that hook still lacks the fix and the file to change there.
- **Critical.** Critical adds containment before diagnosis, the operator's OK before the fix, and the critical Build reviews.

## Done when

- Every row its stakes mark has run: the root cause is fixed once in the code its callers share or in the one caller that must differ; the red command now passes, or, where none could be built, the `diagnosing-bugs` loop's original repro no longer reproduces; and Build's rows from Implement and test onward have run at the same stakes.
