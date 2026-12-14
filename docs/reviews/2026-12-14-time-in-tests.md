# Hostile review: `time-in-tests.py`, the measure of agent time in tests

One round over the one lane of run `test-time-1214`, base `2f0083f`. The round's fixes are folded into one commit, landed through run `time-in-tests-1214` as `bb370c9` on `5e999d9`.

Covers: 5e999d9..bb370c9

Reviewer: `reviewer` on opus. CONFORMANCE: no (findings 1–6). EFFECTS: none.

Over one window, the drafts and the first build agreed on colloid-swarm: 39% of wall time with a test running, 19% only waiting. The plan's 38% came from a different week. The operator ruled the script a trend report with no numeric target (decision `test-time-trend-only`), and its rename out of the `test-*` convention.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The plan's "only waiting under 20%, from 38%" was already met in the measured week; `--days` could not re-run a dated window | Operator ruling: no numeric target. Fix: `--since/--until` |
| 2 | serious | A background test stopped by `TaskStop` counted as running up to an hour (colloid-swarm: 6.41 h counted, 0.43 h real) | Fix: a background call ends at its notification or its `TaskStop`. A call with neither stays out of the shares, and its hours print as `unknown_end_test_hours` |
| 3 | serious | "Only waiting" did not count the agent's own reads, edits and model turns during a background test, so it could not show the benefit of backgrounding | Fix: the agent's capped gaps outside its own foreground test calls count as other work. A fixture with a Read and an Edit inside a background suite pins 62% only waiting against 83% test running |
| 4 | serious | A test cell's whole lifetime, idle included, counted. Any cell whose description held "test" (also "latest") counted as a test cell | Fix: alive time from capped gaps. Test cells are qa-verifier cells or descriptions starting with "QA" |
| 5 | serious | Every non-colloid folder counted as a satellite, and a satellite's whole `suite.sh` counted as one scaffold check | Fix: satellites are the repositories named in `docs/notes/satellite-sync.md`, read at run time (gitignored), with `--satellite-doc`. A result carrying `selection: N of M checks` adds the checks that actually ran |
| 6 | serious | The `RUN` pattern matched any path ending in `.sh`: `wc -l .agents/test-a.sh`, `git add …`, `bash -n .agents/suite.sh` counted as tests | Fix: the interpreter word must not end a path, and `bash -n` is not a run. Each case is a fixture. The docstring states how the definition differs from cell-time.py's |
| 7 | minor | The `test-*` file name made the script count as a test | Operator ruling: renamed to `time-in-tests.py` |
| 8 | minor | Poll loops counted as runs; `check --recorded` and fan-out checks counted as lane verifies; a manually backgrounded call ended at its launch | Fix |
| 9 | minor | The docstring promised a per-kind breakdown | Fix |
| 10 | minor | A malformed `.meta.json` aborted the report | Fix: listed as unreadable |
| 11 | minor | Size: 583 lines; `read_transcript` over 40 lines | Deferred: breadcrumb "Size thresholds grew in the test-cost lanes" |

QA:
- The lane test passes, with 7 tests of literal fixture values. Each of 19 mutations turned it red.
- The lint suite passes.
- Real runs:

| Window | Scope | Test running | Only waiting |
|---|---|---|---|
| Last 7 days | overall | 26% | 10% |
| Last 7 days | colloid-swarm | 37% | 11% |
| 2026-12-01..08 | overall | 16% | 6% |

not obtained: where 28 colloid-swarm background test calls with no known end (19.6 h) actually ended — tried `python3` over `read_transcript` and over `TaskStop`/`KillShell`/`TaskOutput` calls in the last 7 days → 242 `TaskStop` calls, all handled — needs a session-by-session trace of those cells' notifications.
not obtained: a real `selection: N of M checks` line in a satellite transcript — tried `rg -l 'selection: [0-9]+ of' ~/.claude/projects` → hits only in test output and script source — needs a satellite session running `suite.sh` after the selection change ships there.
