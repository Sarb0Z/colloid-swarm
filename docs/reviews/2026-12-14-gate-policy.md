# Hostile review: the slow-check gate under an unreadable policy.json

One round over lane `gate-policy-1214/fix`, base `2f0083f`, landed at `5e999d9`.

Covers: 2f0083f..30a5700

The defect: the full suite on `2f0083f` failed `test-run-annotations.py`. A `policy.json` that is not valid JSON made the CPU-time gate refuse the whole run (exit 2, no checks run). Quarantine warns and runs every check in the same case.

The operator ruled (decision `check-time-gate-unreadable-policy`): the gate keeps its built-in limits with no rebaseline entry, warns, and the run goes on. A malformed `check_time` key still refuses the run.

Reviewer: `reviewer` on opus. CONFORMANCE: yes. EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | Nothing tested that a broken policy.json keeps the built-in limits; a loosened gate behind the same warning stayed green | Fix: `test-run-annotations.py` calls `read_time_gate` on `not json` and `[]` and asserts the exact built-in limits, no rebaseline and the notice. A `floor_cpu_s = inf` mutation turns both rows red |
| 2 | minor | A policy.json that parses to a non-object kept the built-in limits silently | Fix: the same warning branch |
| 3 | minor | The runner, `lib/annotations.py` and `ci.yml` described the old annotation set | Fix: they name policy settings not applied |
| 4 | minor | A SLOW line under an unreadable policy.json asks for a rebaseline entry already committed | Deferred: breadcrumb "A SLOW line under an unreadable policy.json names the wrong remedy" |
| 5 | minor | The ruling was in no ledger | Fix: decision `check-time-gate-unreadable-policy` |
| 6 | minor | Size: `run-checks.py` 1092 lines, `read_time_gate` 50 lines, `main()` about 93 | Deferred: breadcrumb "Size thresholds grew in the test-cost lanes" |

QA:
- `test-run-annotations.py` is red at `2f0083f` and green at `30a5700`.
- `redden.py 2f0083f` reddened it.
- The land's composed test passed at `5e999d9`.
