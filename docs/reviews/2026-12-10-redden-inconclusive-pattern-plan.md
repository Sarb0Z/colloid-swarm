# Hostile review: a satellite's own `inconclusive` pattern, build plan

Artifact: `docs/notes/2026-12-10-redden-inconclusive-pattern-plan.md` (local,
ignored). Contract: `.agents/playbooks/hostile-review.md`.

## Round 1 (2026-12-10), revision 1

Reviewer: a Claude `reviewer` cell on opus, read-only, with throwaway probes
under `$TMPDIR`. Plan sha256 `812e3732…cdce` at HEAD `bbcab0c`. Conformance:
no. No blocking, one serious, twelve minor. The findings are condensed by the
lead.

Disprove pass: not needed. The one serious finding is `evidence:reproduced`
(a Python `re` probe), and no finding is declined on the reviewer's word.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The pattern's matching rule was unspecified: `re.search(r"^No tests found", "jest v29\nNo tests found")` finds nothing, so an anchored pattern on a later line would never fire after the revert and the run would print a false `reddened`; a match spanning lines would leave `first_error_line` with no line to print | Adopted: revision 2 Design 3-4, one `matching_line` helper searching each line, used by `inconclusive()` and `first_error_line`; the README states it; Acceptance 2 has an anchored pattern on the second line |
| 2 | minor | An empty or unbalanced `command` crashes `redden.py` with a traceback (`subprocess.run([])`, `shlex.split` ValueError), and every other importer catches `Unreadable` only; the string form has the same gap today | Adopted: Design 1 checks `shlex.split` on both forms at load; Acceptance 7 rows |
| 3 | minor | A pattern that matches the empty string (`""`, `x*`) turns every failing run inconclusive and switches the check off for its glob | Adopted: refused at load (Design 1, Acceptance 7, Lenses) |
| 4 | minor | The README does not say the first glob in file order wins, so an object entry listed after a broader string glob silently never applies | Adopted: Design 2 and 5 |
| 5 | minor | Docstrings the change makes wrong: `redden.py:155-157`, `tests_policy.py:38`, `test-tests-policy.py`'s | Adopted: Design 5 names each |
| 6 | minor | `**/test-env*.sh` matches the existing `tests/test-env.sh`, and adding files to the main fixture breaks its `len(out) == 15` row | Adopted: Acceptance 1, a fixture of its own with globs matching no existing file |
| 7 | minor | `redden.py` reports per file, so it cannot show that rows 2, 3 and 7 go red | Adopted: Acceptance 10 asks for the rows' `FAIL` lines against base copies of the two modules |
| 8 | minor | Only exit 127 tested the built-in rule under an object entry | Adopted: Acceptance 6 adds a timeout and a Python `ModuleNotFoundError` under an object entry with an unrelated pattern |
| 9 | minor | `tests_policy.py` (286 lines, about 15 public names) may cross 300 lines and `Policy.__init__` grow | Accepted: the validation goes in a `_read_run` static method (Design 1); the line count is reported (Acceptance 10) |
| 10 | minor | A per-entry list of exit codes is the runner's own signal (pytest 2-5) and needs no message text | Declined and recorded: Design 6; the spec names a pattern, and pytest's summary line carries text a pattern matches |
| 11 | minor | A regex with catastrophic backtracking could hang `redden.py` outside its per-test timeout | Accepted: per-line search bounds each search; recorded under Lenses |
| 12 | minor | Findings F3 and F5 cited drifted lines, F8 missed `owed.py` and `session-start.sh` and the indirect path from `guard-publish.py`, F10 said 21 files for 17 | Adopted: the rows are corrected |
| 13 | minor | `first_error_line(text, code, pattern=None)` lets a call site drop the pattern silently | Adopted: the pattern is a required argument (Design 4) |

The ambiguity the reviewer raised (whole-text or per-line search) is settled
by finding 1: per-line.
