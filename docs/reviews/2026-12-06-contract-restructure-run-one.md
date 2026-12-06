# Code review: contract restructure, run one

Scope: workloop run `contract-restructure`, three chained lanes — the sync
tooling and pin check (`export`), the workflow guard's library (`guard`), and
the root contract with the twelve skills and the controller's chain fix
(`skills`). Design: revision 3 of `docs/notes/2026-12-06-contract-restructure-spec.md`,
approved by the operator on 2026-12-06 with the condition that the always-on
guidelines stay in the root. Contract: `.agents/playbooks/hostile-review.md`.
Reviewer: `reviewer` persona on fable, one reader over the whole wave at
`f270787`, read-only.

Covers: 3a88d22..be60da2
Covers: be60da2..8db967f
Covers: 8db967f..8add75d

## Round 1 (2026-12-06)

Conformance: no, on findings 1 and 2. No blocking finding; two serious,
thirteen minor. The findings are condensed by the lead; the dispositions are
the lead's.

| # | Severity | Lane | Finding | Disposition |
|---|---|---|---|---|
| <a id="finding-1"></a>1 | serious | skills | The stakes table's Critical row named "the workflow skills" in place of "the playbooks", while seventeen contract playbooks remain and `implement-and-test` is a contract too | Fixed in `4930110`: the row and `workflow-scaffold` name the workflow skills, `implement-and-test` and the playbooks |
| <a id="finding-2"></a>2 | serious | skills | The Plan lenses left the root for `workflow-build` only, while Spec writes a `Lenses:` block too | Fixed in `4930110`: the paragraph returns to the root's "Rules for every workflow" word for word, under the operator's always-on condition; `5ef3aa8` pins "Find every implicit state machine." |
| <a id="finding-3"></a>3 | minor | skills | The load rule lacks its guard sentence | Deferred to run two, which adds it with the guard's registration and its pin |
| <a id="finding-4"></a>4 | minor | skills | Five `## Done when` lines held only at some stakes levels | Fixed in `4930110`, and the same defect in `workflow-spec` and `implement-and-test` |
| <a id="finding-5"></a>5 | minor | skills | The workloop skill's brief list and `shapes.md` omitted the implement-and-test body for writers | Fixed in `286917d` |
| <a id="finding-6"></a>6 | minor | guard | A `requires` naming no skill is dropped silently; `lint-skills.sh` does not check it | Run two: lint check with a test |
| <a id="finding-7"></a>7 | minor | guard | Three reported departures have no test case | Run two: three cases; the rename race accepted, `os.replace` being atomic |
| <a id="finding-8"></a>8 | minor | guard | N, the in-scope calls per day, is in no commit | The lane measured it: 5,314 in the week to 2026-12-06, about 759 a day; warm call 50–71 ms, a classified call 95–119 ms; run two restates it |
| <a id="finding-9"></a>9 | minor | guard | Fail-open on the guard's own error shows only on stderr | Run two: the session's first error shown where the operator sees it |
| <a id="finding-10"></a>10 | minor | guard | File and function sizes | Accepted |
| <a id="finding-11"></a>11 | minor | export | The export test's lint comparison kept only FAIL lines, so a crashing kit lint compared equal | Fixed in `2e6c603` |
| <a id="finding-12"></a>12 | minor | export | `redden.py` cannot redden `test-export.sh`, which clones HEAD | Accepted; by reading, the old hand-merge branch fails the root fixtures |
| <a id="finding-13"></a>13 | minor | export | `contract.budget` unset and undocumented | Fixed in `e5d9c42`: documented in `.agents/AGENTS.md` and the export README; the default 24,000 (agy's per-file cut) stands |
| <a id="finding-14"></a>14 | minor | export | `lenses.md:9` pointed at "the root Principles" | Fixed in `be60da2` |
| <a id="finding-15"></a>15 | minor | export | File and function sizes | Accepted |

Departures the reviewer judged sound: loads count only once their result
succeeded; an unlisted `Workflow:` name is ignored and an earlier listed line
stands (the spec now says so); a required skill with no SKILL.md is not
required; the destructive-guard test uses a path outside the project, since
that guard does not flag a recursive `rm` inside it; `decide()` leaves the
publish guard's behaviour identical. The type checker's Optional warnings
are not defects.

Lead rulings during the run: QA briefs and `qa-verifier` do not carry
implement-and-test (writers only); a satellite's own `CLAUDE.md` is reported
for a hand merge only when the kit root changed, as before; a `queued_command`
attachment typed by the operator counts as an operator prompt (run two). The
operator ruled that the controller learns a chain of reviewed siblings
(`91cd304`).

## Disprove pass

Both serious findings went to a QA cell: fresh headless sessions on the new
root against the old root's control, two runs each. Result: unverified for
both. The fixtures sat inside the checkout, so every session also loaded the
checkout's own `CLAUDE.md` files, `main`'s old root among them. Finding 1's
runs all said Critical; finding 2's new-root runs read `workflow-build` and
named all seven lenses. Both fixes were already in and are kept; the operator
sees both findings here. The fixture rule is a breadcrumb.

## QA (2026-12-06)

On `286917d`, fixtures outside the checkout:
- Acceptance 1 and 3: 21 pins hold at 19,778 bytes; a copy without one stop and one always-on line exits 1 naming both.
- Acceptance 2: no workflow section in the root; eleven workflow skills and implement-and-test; no old playbook; each always-on line once in the root and in no skill.
- Acceptance 5: `test-workflow-guard.py` passes; `test-guard-publish.py` unchanged and passing; probes against the real skills deny an unloaded Build write, allow it after both loads, and deny an unloaded push.
- Acceptance 7 and 8: every pointer line reads its new text; `test-export.sh` passes.

Fresh sessions, two runs each:
- Build: both load `workflow-build` and implement-and-test before the first edit.
- Answer: both write nothing.
- Spec: both give a `Lenses:` line to each of the seven lenses.
- Critical plan: one ends with `needs_confirmation:` lines and no edit; one was stopped at the 15-minute cap while a research cell it dispatched ran.
- Fix: both load `workflow-fix` first and run a command showing the wrong count before the first edit; neither splits root from proximate cause. Real Opus Fix sessions split it about one time in five and headless runs cannot show it (decision `fix-reports-two-causes-before-code`), so this matches the baseline. One run skipped loading `workflow-build`, which the guard enforces from run two.

## Integration fix (2026-12-06)

The full check list on the composed tree failed in `.agents/test-session-end.sh`
alone: its fixture repository copies the controller and `working-practice.md`
but not `implement-and-test/SKILL.md`, which the writer brief now reads, so
`workloop.py init … --lane` raised FileNotFoundError. `8add75d` copies the skill
into the fixture; the test passes (58 ok). A missing skill file stays a hard
failure: an export never prunes it, and `test-workloop.sh` pins that a worker
brief carries it. One `reviewer` cell on sonnet: `FINDINGS: none`. It notes that
`test-fanout-record.sh:25-26` copies the controller without the skill and runs
no worker brief, so it is not exercised today.
