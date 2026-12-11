---
applyTo: '.agents/skills/test-harness/**,.claude/skills/test-harness/**'
paths:
  - '.agents/skills/test-harness/**'
  - '.claude/skills/test-harness/**'
---

# Test-Harness Skill Rules

## Business Invariants
- The skill covers the machinery around tests. How one test is written belongs to `.agents/rules/testing.md`; a line that would govern a single test's assertions goes there, not here.
- Every practice carries the incident or source that taught it, stated by kind. Satellites receive this skill on export, so it names no client, product or repository other than this scaffold's own files.
- Section 1 (the verdict) stays first, and the audit table's fix order (verdict, isolation, time, speed) stays as written: a faster suite whose verdict lies is the failure this skill exists to prevent.

## Abnormal Cases and Rationale
<!-- colloid-only -->
- The incidents come from this scaffold's suite-speed work (`docs/reviews/2026-11-29-suite-runner.md`, `docs/reviews/2026-11-29-suite-speed-stage1.md`, `docs/notes/2026-11-28-timing-row-sweep.md`; 5.2's 302 s is `test-guard-publish.py` in the stage-1 acceptance run's table `20261129T170831Z-88616.tsv`; 6.2's CPU figures are the stage-1 session lane's measurements of `test-session-end.sh`) and from four satellites' test histories, read on 2026-11-29: shared emulators, CI-provider parity checks, a deploy smoke script that ran nothing, per-module databases replaying migrations, per-worker state overflow, calendar-anchored fixtures, a live-data test excluded with its offline neighbours, a test queue lock, silent tool skips, and exact tool-version pins.
<!-- /colloid-only -->
- 4.4's queue is this scaffold's practice too: `suite.sh` queues a second run behind `$TMPDIR/colloid-suite.lock`, then reuses the first run's pass when the tree is the same. The line still offers refusing a second run as the other exit, for a suite that cannot reuse a pass.
- The outside practices are restated, not copied: condition-based waiting and the justified-sleep rule (obra/superpowers `condition-based-waiting`, MIT), quarantine, rebuilt per-test state, loud teardowns and the injected clock (Martin Fowler, "Eradicating Non-Determinism in Tests"), the hermetic environment, the runner-owned limit and never reporting a signalled test as passed (Bazel's test encyclopedia), identical collection order under parallel workers (pytest-xdist's known limitations). No text is carried, so no licence file is kept.

## Out of Scope
- Do not restate `SKILL.md` usage instructions. This file governs edits to the skill.
- A stack's runner commands and framework syntax belong to that stack's pack.
