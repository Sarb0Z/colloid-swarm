# Hostile review: `test-suite-runner.sh` silent stop and missing rows, plan

Artifact: `docs/notes/2026-12-10-suite-runner-silent-stop-plan.md` (local,
ignored). Contract: `.agents/playbooks/hostile-review.md`.

## Round 1 (2026-12-10), revision 1

Reviewer: a Claude `reviewer` cell on sonnet, read-only, with throwaway bash
and Python probes under `$TMPDIR`. Plan sha256 `34e7f226…bbe7` at HEAD
`bbcab0c`. Conformance: no. No blocking, three serious, five minor. Standard
stakes: no disprove pass. The findings are condensed by the lead.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The plan missed the likeliest mechanism: about fourteen failure paths run `kill … 2>/dev/null; fail …` inside `\|\| { }` or `if`, and a gone target makes `kill` end the script under `set -e` before `fail` prints (reproduced on bash 5.3.20 and 3.2.57); the standalone unguarded kills are thirteen, not eleven (584 and 1058 were missed) | Adopted: revision 2 F3-F4, Design 1 (`\|\| true` on every failure-path kill, a named ending on each standalone one, a mechanical check for the class), Acceptance 1 and 4 |
| 2 | serious | A Python parent that inherits SIGINT or SIGHUP ignored passes them on ignored (Popen restores only SIGPIPE), bash cannot trap a signal ignored at entry, and `suite.sh` then exits 0: the new signal rows would fail for a reason unrelated to the mutants | Adopted: Design 4, the helper sets the three signals to `SIG_DFL` before starting `suite.sh`; Acceptance 8 starts its runs with them at their defaults |
| 3 | serious | Closing the breadcrumb on an instrument alone: three passing runs prove nothing about the defect | Adopted: Acceptance 1 reproduces the mechanism deterministically, silent before the change and named after; a closure rule under Acceptance |
| 4 | minor | Line 519 is not the likeliest site: `runner-pid` is written before the files line 517 waits for | Adopted: the ranking is dropped (F5) |
| 5 | minor | `BASH_COMMAND` in the EXIT trap names the inner command for a failure inside a function or pipeline, `$LINENO` there is the trap's own line, and the plan's ERR-trap fallback does not fire inside functions without `set -E` | Adopted: Design 2 captures `rc` and `BASH_COMMAND` on the trap's first statement and locates the stop by the last `ok` row; the fallback is dropped |
| 6 | minor | `--worktree --unset-all` removes nothing once the extension is off, and `--worktree` with the extension off writes the local scope, deleting the fixture's own `core.ignorecase` | Adopted: Design 3 orders the cleanup (worktree key, then extension, each `\|\| true`), keeps `--worktree` out of `cleanup_settings`, and places the row after the existing extension row |
| 7 | minor | Deleting `suite.sh:135` is a syntax error that turns every row red; the script has no row selector, and how a mutant gets into the copied tree was unstated | Adopted: Design 5, mutants replace the line with `:` in a `git archive` copy under `$TMPDIR`, four full runs side by side |
| 8 | minor | Bash runs a trapped TERM only after the foreground command ends, and `run-checks.py` may send SIGKILL first | Accepted: Acceptance 3 sends TERM during a short wait; the seam names the delay |

The ambiguity the reviewer raised (closing the breadcrumb on the instrument,
or on the stop reproduced) is settled by finding 3: reproduced.
