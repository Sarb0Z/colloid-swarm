# Hostile review: suite speed — batched review-record lookups and a fail-fast pre-push run

One round over the diff of lane `suite-speed-1211/owed`, base `63f857d`.

Covers: 63f857dd22a6..0a53a7f

Reviewer: `reviewer` on opus. CONFORMANCE: yes, with exceptions. EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | minor | Row 8a can stop the slow check before it writes its child's pid, so the row fails under load | Fix (`0a53a7f`): the failing check waits for the child file |
| 2 | minor | A short hash ambiguous between a commit and a tree resolves `^{commit}` but not `^{tree}`, so the record covers nothing and is not named | Fix (`46e45ab`): ends resolve through `^{commit}^{tree}`; tip contents come from `diff-tree --raw` |
| 3 | minor | `cat-file` checks that objects exist, unlike `rev-parse --verify`: a submodule or an unfetched blob in a partial clone changes the result | Fix (`46e45ab`): `ls-tree` for HEAD, `diff-tree --raw` for tips; neither opens objects |
| 4 | minor | `commit_files` puts every commit in argv; an unbounded `@{u}..HEAD` can pass ARG_MAX | Fix (`46e45ab`): commits go on stdin |
| 5 | minor | The fail-fast line names the first failure in list order and always says "failed" | Fix (`0a53a7f`): the first failure in time, with its outcome |
| 6 | minor | Three copies of the stop-every-running-check sequence | Fix in part (`0a53a7f`): `stop_all` and fail-fast share `stop_running`; `abort` reaps first and keeps its own |
| 7 | minor | No row for a missing script, the variable reaching a check, or suite.sh setting it | Fix (`0a53a7f`): all three in row 8a |
| 8 | minor | Docs say the suite reaches every check | Fix (`0a53a7f`): README and suite.sh's header. Declined for `.agents/AGENTS.md`: its line says suite.sh "runs the full list and records the passed tree", which still holds for every run that records a pass |
| 9 | minor | owed.py, run-checks.py and two test files are over the size thresholds | Deferred: owed-shared-helpers gets the current length; run-checks.py's size stays as it was before this lane |
| 10 | minor | The first commit's subject says five git processes; a push prompt starts seven | Accepted: the row counts a review line, which starts five |
| 11 | minor | Runs per day of the review check are not stated | Accepted: it runs on every push prompt, Stop and session wrap, and no longer grows with records |

AMBIGUITY (acceptance 3, flag or variable): the plan's variable stands, since `owed.suite` may name a command other than the runner.
