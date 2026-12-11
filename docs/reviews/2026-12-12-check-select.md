# Hostile review: a run executes only the checks its change can affect

One round over the diff of lane `check-select-1212/select`, base `f133c7d`.

Covers: f133c7d..0839140

Reviewer: `reviewer` on opus. CONFORMANCE: no (findings 1–3). EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | Three traced lists missed files their tests read: `test-session-end.sh` reads `.agents/codex/adapter.sh`, `.agents/codex/hooks.json` and `.kimi/**`; the session start and wrap tests run `.codex/hooks/adapter.sh`, a link to `.agents/codex/adapter.sh`. A change to those skipped them | Fix (folded into `0839140`): `host-adapters` is `.agents/codex/**`, `.codex/**`, `.kimi/**`, and `test-session-end.sh` carries it. Gate added: `lint-suite.py` fails a traced entry that misses a `$repo/<path>` its test names (scripts that set `repo` to the checkout once). Before the map fix it failed with exactly the seven session-end paths; a `test-owed.sh` row pins it. After: a change to `.agents/codex/adapter.sh` or `hooks.json` selects all three session tests |
| 2 | serious | A checkout's own pass file could name a tree the shared list no longer held (a run on it failed elsewhere, or the list dropped it), and a selection of zero checks recorded a pass | Fix (`0839140`): `pass_base` returns a tree only while `recorded_pass` holds it; a selection that picks no check runs every check. Rows: the shared list removed gives no base; an all-mapped list with no change runs every check |
| 3 | serious | Selection runs on `owed.py` and `config.py`, which a change could break while selecting nothing | Fix (`0839140`): both are in `RUNS_EVERY_CHECK`. The plan's acceptance example "a change to only owed.py runs only the checks mapped to it" now runs all 99 (it selected 91 before); the selection line still prints. Reported to the operator |
| 4 | minor | A base has no age limit | Deferred: breadcrumb "A selection base has no age limit" |
| 5 | minor | Selection rebuilt a regex per glob and path: 5000 paths took 17.9 s | Fix (`0839140`): one compiled alternation per check; 5000 paths take 0.03 s |
| 6 | minor | A selection error ended the run in a traceback | Fix (`0839140`): `selection()` prints `selection: failed (…); every check runs` and runs them all |
| 7 | minor | A `# noqa: E402` suppression comment | Fix (`0839140`): removed |
| 8 | minor | Size thresholds; the pass-file read copied three times | Deferred: breadcrumb "The pass-file reading is copied three times in `owed.py`" |
| 9 | minor | A fresh worktree's first run selects nothing | Deferred: breadcrumb "A fresh worktree's first `suite.sh` runs every check" |

QA:

- `test-suite-runner.sh` and `test-owed.sh` pass at `0839140` (the fold's `-x` ran both and `lint-suite.py` on the real tree).
- `redden.py f133c7d` at `8af5072`: reddened `test-owed.sh` and `test-suite-runner.sh`.
- On the real map: each of the ten `RUNS_EVERY_CHECK` files alone selects 99 of 99 (acceptance 4); `src/app.ts` alone selects 2, the two lints that read gitignored files (acceptance 2's carrier half; a satellite's own checks have no entry and always run, row 10b).

not obtained: the traced lists checked against what each check really reads — tried `lint-suite.py`'s `$repo/` rule → covers literal paths in shell checks only — needs each check run under file-access tracing.
