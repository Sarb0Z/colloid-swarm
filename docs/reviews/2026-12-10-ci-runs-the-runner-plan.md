# Hostile review: CI runs the suite runner, build plan

Artifact: `docs/notes/2026-12-10-ci-runs-the-runner-plan.md` (local,
ignored). Contract: `.agents/playbooks/hostile-review.md`.

## Round 1 (2026-12-10), revision 1

Reviewer: a Claude `reviewer` cell on opus, read-only, with `gh run` reads, a
throwaway runner fixture and an `ubuntu:24.04` container under `$TMPDIR`. Plan
sha256 `d0d91ec2…9188` at HEAD `38e9136`. Conformance: no. No blocking, four
serious, eight minor. The findings are condensed by the lead.

Disprove pass: not run. No blocking or serious finding is declined; each is
adopted, and finding 4's claim was checked by a researcher cell (below), which
narrowed it: problem matchers cover errors and warnings but not notices,
titles or the caps.

Researcher cell (build vs. adopt, 2026-12-10): problem matchers, workflow
commands and their escaping, the annotation caps, `$GITHUB_STEP_SUMMARY`,
`actions/upload-artifact` v7.0.2 at `cf430e030ddbb5b0abf93d22962f4752f3646cd9`,
runner sizes and `ubuntu-latest` → 26.04, with primary sources; recommended
flag-gated workflow commands plus a job summary. Its sources are in the plan's
Build vs. adopt table.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | Annotations read from the ambient `GITHUB_ACTIONS` would reach the nested fixture runs of `test-suite-runner.sh` and `test-quarantine.sh`, whose exact-last-line rows would then fail on CI only | Adopted: revision 2 Design 2, an explicit `--annotations` flag only the CI step passes; Acceptance 4 runs both tests with `GITHUB_ACTIONS=true` |
| 2 | serious | `ubuntu-latest` is 26.04 (run log), so the plan silently moved 92 checks to 24.04, proven first on `main` with no rollback | Adopted: F1 records the image; Design 1 names the move and its fallback ruling; Acceptance 7 adds an approved branch run before landing, Acceptance 8 the revert rollback |
| 3 | serious | `act` cannot prove the job: root breaks two unreadable-file rows, and a lane worktree's `.git` gitlink breaks git-based checks | Adopted: `act` dropped (F17, Build vs. adopt); the branch run replaces it |
| 4 | serious | Problem matchers may cover the annotations natively, and the Build vs. adopt table at Critical lacked a researcher lookup | Adopted: researcher cell run; matchers declined with their sources (warning and error only, no title, no control over the caps); the table now carries URLs |
| 5 | minor | The lint and the workflow depend on each other, so separate commits break one of them | Adopted: one commit (C1) |
| 6 | minor | The checks' full logs are lost with the runner VM; the run page shows only a 30-line tail | Adopted: `TMPDIR: ${{ runner.temp }}` and `actions/upload-artifact` with `if: failure() \|\| cancelled()` (Design 1) |
| 7 | minor | The outcome map missed `missing` and `quarantine is not applied`; the forward pattern missed `::notice::msg`; `lint-contract.py` is a fifth producer; property escaping and the 10-per-step cap were unstated | Adopted: Design 2 states each mapping, the pattern `^::(notice\|warning)( \|::)`, both escapings, and a cap of 9 plus a count line, with an uncapped job summary; Acceptance 3 rows |
| 8 | minor | `run-checks.py` ships to satellites, so the change is not colloid-only | Adopted: F12 corrected; a `satellite-sync.md` line at landing (Design 5) |
| 9 | minor | The showcase card's `lint-suite.py` sentence goes false, and the `push` lane owns that file | Adopted: Design 5 and the lane's paths, after the `push` lane lands |
| 10 | minor | The lint needs job-aware parsing without a YAML parser; `CI_ONLY`'s fate, rows for a runner job without `check-env.sh` and for the clean-tree step, and `CHECK` accepting a flag were unstated | Adopted: Design 4 and Acceptance 2 (e), (f); `CI_ONLY` stays |
| 11 | minor | The timeout is set from a run that exists only after a push, needing a second push to `main` | Adopted: the branch run measures it before landing (Acceptance 7) |
| 12 | minor | `run-checks.py` is 719 lines, `main()` about 65, `Run.__init__` 11 parameters | Adopted: the annotation code goes in a small module of its own (Design 2) |

The two ambiguities are settled: annotations print at the end of the run,
beside the `FAILED:` lines; `CI_ONLY` stays.
