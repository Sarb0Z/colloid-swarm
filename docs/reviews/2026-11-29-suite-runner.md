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
