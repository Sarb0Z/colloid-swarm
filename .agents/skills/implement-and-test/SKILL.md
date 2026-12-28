---
name: implement-and-test
description: "How a writer implements and tests a change: evidence, seams, the test budget. Load before the first code edit."
---

# Implement and test

## When

- **Who.** Whoever writes the change: the lead, or a writing cell.
- **Moment.** Before the first code edit of a Build or a Fix.

## Steps by stakes

At Disposable stakes, run the change once, for real. At Standard and Critical, every step below.

- **Stale findings.** First re-open each findings row whose file changed since the table was read (`git diff --stat <commit> -- <paths>`).
- **Documented procedure.** Before writing your own method for a step, open the project's README, Makefile and scripts and the framework's docs for the documented way, and use it; skip or replace one of its steps only after it fails or a constraint observed here rules it out, and say so.
- **Seams.** Name the seams under test, each with one line on what it catches and what it misses, in the plan or the lane brief before writing tests, or as a line of the Fix report, and build in vertical slices: one test and its implementation at a time.
- **Lines the user will write.** When the user says they will write a part, or you will offer them one (the root's Contributions rule), write a working default there first and run it, never a stub that raises; then give them its 5–10 lines to replace.
- **The test budget.** Tests are a budget, not a goal. Write a test only where a silent regression would be expensive or the behaviour is subtle enough that a plausible edit could break it without anyone noticing (dedup keys, ordering, cancellation, share/penalty maths, anything the spec pins with a number); do not test what a type or the compiler already guarantees, and do not test glue. Aim for a small suite where every test failing means something real is broken. A tool agents can easily break by accident gets one end-to-end check they run.
- **What to test, in order.** Make a bad state impossible in the type before testing it; then test pure logic with plain values, then the boundary against the real dependency, mocking only outgoing effects; give a one-line getter or wrapper no test of its own, since its callers' tests cover it, and skip a test that checks which internal calls ran, that a constant implementation passes, or whose requirement you cannot name.

The root `AGENTS.md` holds the rest of how a change is tested, for every workflow: its Tests, Evidence for a fix, Regressions, Verification and Orchestration rules.

## Done when

- The change has run for real; at Standard and Critical, each named seam also has its test, or none by the budget above, and each slice's test passes beside its implementation.
