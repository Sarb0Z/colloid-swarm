# Review: the parallel suite runner (speed plan step 2)

Plan: `docs/notes/2026-11-25-test-suite-speed-spec.md` (local), Design step 2,
approved by the operator after six rounds
(`docs/reviews/2026-11-25-test-suite-speed-spec.md`). Lane
`suite-runner/runner`.

Covers: a981a7d..38f986d

The writer's runs: `bash .agents/check-all.sh`, all 72 checks passing, 705 s
at load about 7 with 8 jobs; `-j 1`, 1,821 s, no overlapping rows.

## Round 1

By an Opus `reviewer` cell with the reviewer contract, with probes in scratch
folders. Verdict: `CONFORMANCE: no`, 2 `P1` and 6 `P2`. Result: reopen.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | A closed stdout (`check-all.sh \| head`, or Ctrl-C with `\| cat`) raises `BrokenPipeError` before `stop_all`, so checks run on and the caller sees exit 1 or 120 (reproduced) | adopted: all output through one helper; on a broken pipe, fd 1 goes to /dev/null, the event counts as an interrupt, checks stop, the table is written, and SIGPIPE is re-raised; a row with `\| head -1` |
| 2 | P1 | Row 5's pipeline case passes with the leader guard removed: it never asserts the check's child stopped or the runner died of SIGINT | adopted: the row asserts both, and the leader-guard mutant is rerun |
| 3 | P2 | In a job-control shell the runner leads a `\| less` pipeline's group, so the interrupt's group KILL reaches `less` | adopted, the spec's intent (b): the runner never kills a process it did not start; it spares group members present at its start and its pipeline siblings (same parent) |
| 4 | P2 | A signal ignored at exec (`nohup`, `&` from a script) is overridden by the runner's handler | adopted: a handler only where the signal was not ignored |
| 5 | P2 | An interrupt deletes the logs of checks that already failed and prints no `FAILED:` line; outcomes misrecorded around the stop | adopted: logs kept and `FAILED:` lines printed before the re-raise; reap before marking checks stopped |
| 6 | P2 | The list is not heaviest first; `export-scaffold.py` strips any number of `# colloid-only` blocks, so the stated constraint is false and `test-workloop.sh` starts late | adopted: the colloid-only block splits by weight; the comment corrected; showcase regenerated |
| 7 | P2 | Each check clones the 1.1 GB Playwright folder and re-runs `check-env.sh print`, about 0.6 s of main-loop time per check, against "only the Playwright and tool caches stay shared" | adopted: one `check-env.sh print` and one Playwright clone per run; each check gets a fresh small HOME with the clone linked; the scrapling tests are rerun to show the link works |
| 8 | P2 | One edit was written by script, so the post-edit hooks skipped it | accepted; the writer names the file and re-touches it through the edit tool |

Departures accepted: no "check-env applied" marker exists, so only the five
`COLLOID_CHECK_*` variables are stripped; the serial list of 12 sums to the
plan's 308 s (AMBIGUITY settled as the plan's arithmetic set); an absent
`check-env.sh` in a satellite runs checks in the caller's environment.
The editor's type checker also reports optional fields typed as `None` and one
possibly unbound variable in `run-checks.py`; the writer fixes the types.

## QA, round 1

By a `qa-verifier` cell on `38f986d`, running the real `suite.sh`. Passed: INT
to `suite.sh` mid-run exits 130 within 2 s with no process and no scratch
folder left and a 72-row table kept; SIGKILL to its group leaves no check
running (the scratch folder stays, as `suite.sh` says); `check-all.sh -j 1`
from `.agents/` finds its list, and an INT leaves nothing running and the
runner dead of SIGINT; the checkout stays clean. Not passed: the full
`suite.sh` run (695 s measured, 63 minutes of wall clock, so the Mac slept)
failed `test-keychain-notice.sh` (a hung notifier measured at 905 s, across the
sleep) and `test-workloop-inbox.sh` (a lane reported where none should be,
around its 5 s git deadline). Both pass alone at lower load; both hold rows the
timing-row sweep gives a product seam in stage 1. No runner defect.

## Round 2

On `77af6ea` and `c21925c`, by an Opus `reviewer` cell with the reviewer
contract, with probes in scratch folders. Verdict: `CONFORMANCE: no`, 2 `P1`
and 6 `P2`. Result: reopen. Round 1: findings 2, 6 and 7 closed; 1 closed for
pipes only; 3, 4 and 5 partly. The POLLHUP check on fd 1 gives no false
positive for a file, `/dev/null`, a live pipe, socket or terminal.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | A closed terminal makes the write fail with EIO, which `say()` re-raises: the runner crashes, checks run on, no table (reproduced 6 of 6) | adopted: any OSError writing stdout counts as output closed; `watch_output` runs before `poll` in the loop; a row with a pty closed and its group sent HUP |
| 2 | P1 | The pipe row holds the pipe 2 s, so POLLHUP always catches it and `say()`'s EPIPE branch is never run; it passes with the branch deleted | adopted: a second row, a plain `\| head -n 1`, with the mutant rerun |
| 3 | P2 | Ctrl-C or `stop_checks`' TERM to the group reaps every check as failed, so the interrupt prints phantom `FAILED:` lines | adopted: a check reaped after the stop request that died of a signal records `stopped`; a row |
| 4 | P2 | The runner forces QUIT back to default even when it was ignored | adopted: the line goes |
| 5 | P2 | The spare rule kills a pipeline sibling's later children and spares all orphans when the parent is pid 1, against its docstring | adopted: spare a member whose ancestry at stop time reaches the parent without passing through the runner, no same-parent spare when the parent is pid 1, docstrings name the residual |
| 6 | P2 | `__doc__.splitlines()` fails under `PYTHONOPTIMIZE=2` | adopted: a module constant |
| 7 | P2 | The limit check inside `stop_all` can add a second 2.4 s pass, past `stop_checks`' 5 s | adopted: `stop_all` only reaps before the group stop |
| 8 | P2 | Loop work not stated | accepted: about 20 iterations a second over a run, microseconds each; the suite runs a few times a day (each push, and each land whose verify names it) |

QA of round 1 is stale (`38f986d`); it reruns on the next tip, with a closing
terminal added.
