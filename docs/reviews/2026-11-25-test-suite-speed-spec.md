# Review: the test-suite speed plan

Artifact: `docs/notes/2026-11-25-test-suite-speed-spec.md`, a plan; no code,
so no `Covers:` range. Stakes: critical.

## Round 1

Reviewer: hostile-review cell (fan-out `fanout-7782b7a5-…`, cell
`toolu_01cbcsq8hvo7ev1lghcc32yf`), static plus probes in a scratch clone.
Conformance: no. 6 P1, 11 P2.

| # | Sev | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | A bash runner's `&` starts checks with SIGINT/SIGQUIT ignored; `test-suite-runner.sh` fails "an interrupt must end suite.sh" | Adopt: lead reproduced it (serial rc 130; `&` prints `child-not-interrupted`). Runner in Python, signals reset per check; acceptance 3, 4 |
| 2 | P1 | A 900 s verify default applies to every repository running the controller | Adopt: default stays 1,800 s; old acceptance 12 dropped |
| 3 | P1 | Ceilings beside list lines break `lint-suite.py`'s `CHECK` pattern; CI runs per-check steps, not `check-all.sh` | Adopt: lead confirmed `lint-suite.py:57,80`. List format unchanged; exceptions in `check-budget.json`; CI out of this unit (breadcrumb); acceptance 12 |
| 4 | P1 | Per-check CPU ceiling does not gate the bar: waits cost no CPU, splits reset it, no hung-check limit | Adopt: per-check wall-clock limit, total budget, timed-out state; acceptance 7, 8 |
| 5 | P1 | Wall-clock rows go flaky under `-j 8`; "assert the process stopped" weakens rows whose bound is the behaviour | Adopt: env-set bounds still asserted plus one production-default row (M4, acceptance 11); five runs in a row (acceptance 1) |
| 6 | P1 | At load 70, 1,482 CPU-s takes ~30 min whatever `-j`; acceptance at "load under 8" cannot be observed | Escalate: Decision 1; arithmetic in "What ten minutes takes" |
| 7 | P2 | Findings 6, 7, 10 labelled observed are inferences | Adopt: relabelled (rows 8, 9); scrapling cause open (M2) |
| 8 | P2 | Lazy-import saving measured on `--help`; launch count unsupported | Adopt: row 6 corrected (59 ms, not 585); M1 profiles CPU by process kind; acceptance on `--help` dropped |
| 9 | P2 | `ok` count is 160, not 159 | Adopt: lead confirmed 160 on log 11; acceptance 10 counts from the base commit |
| 10 | P2 | Sections of `test-workloop.sh` share state; the split is not along seams | Adopt: map shared state before any split (change 3) |
| 11 | P2 | A timing table at the end pushes `FAILED:` out of `run_verify`'s 40-line tail | Adopt: table to a file; `FAILED:` last and matching `FAILURE_LINE`; acceptance 5 |
| 12 | P2 | CPU per check: orphan escape, measurement tool, E-cores, sys inflation | Adopt: `os.wait4` per check; M3 measures load sensitivity before Decision 2 |
| 13 | P2 | A closed port-0 probe races under parallel checks | Adopt: hold the port bound without listening (change 3) |
| 14 | P2 | A 61 CPU-s fixture burns a minute per runner test | Adopt: 0.5 CPU-s fixture ceiling (acceptance 6) |
| 15 | P2 | Ceilings measured here ship to satellites | Adopt: no `check-budget.json`, no budget (acceptance 13) |
| 16 | P2 | Per-check logs inside the tree trip `suite.sh` or dirty a lane | Adopt: logs in `mktemp -d` outside the tree (acceptance 9) |
| 17 | P2 | A 60 CPU-s ceiling is not derived from the bar | Adopt: values derived after M1-M3 and measured runs |

HANDOFF (qa-verifier, measurements): taken as change 0, M1-M4.
AMBIGUITY (load for the bar): Decision 1.

Round 2 is due on the revised plan once the operator rules on Decisions 1-3.

## Round 2

Reviewer: an Opus `reviewer` cell with the reviewer contract, read-only, on the
plan after the operator's rulings and the budget rule (2026-11-28).
Conformance: no. 9 P1, 7 P2. Dispositions are pending the re-measurement at
HEAD and the plan's revision; the lead confirmed finding 1 with a probe: a
child in its own process group survived `killpg` of its parent's group on this
Mac.

| # | Sev | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | Checks in their own process groups survive the controller's `killpg`, `suite.sh`'s watchdog and `stop_checks` | Confirmed by probe; pending revision |
| 2 | P1 | A 600 s per-check limit fails seven checks at usual load before stage 2's cuts | Pending revision |
| 3 | P1 | Budgets defined in CPU measured alone, enforced in CPU measured under load (1.17-1.42x) | Pending revision |
| 4 | P1 | The total and the per-check cap do not imply the bar: zero margin, no serial or tail term, acceptance band to L=100 | Pending revision |
| 5 | P1 | The total is fixed at switch-on, against the ruling's "tightens as each cut lands"; 260 and 185 both stated | Pending revision |
| 6 | P1 | The first cut is lazy imports in the controller, against "the cut is in the tests, not the product" | Pending revision |
| 7 | P1 | `check-budget.json` ships to satellites: `export-scaffold.py` does not drop it | Pending revision |
| 8 | P1 | `test-owed.sh` copies only `check-all.sh`, so acceptance 12 cannot pass; missing-script states absent from the runner | Pending revision |
| 9 | P1 | No findings row shows the checks are independent; `test-codex.sh` rewrites host config others read | Survey of shared writes dispatched |
| 10 | P2 | The Problem predates decision `full-suite-before-push-only`; runs per day not given | Pending revision |
| 11 | P2 | `2e4fc06` does not resolve, `times.tsv` is gone, the list is 72 checks, `test-workloop.sh` has 161 `ok` rows | Re-measurement at HEAD dispatched |
| 12 | P2 | No policy key sets `WORKLOOP_VERIFY_TIMEOUT` | Pending revision |
| 13 | P2 | Acceptance 11 fits product bounds only, not lower bounds or a test's own poll | Pending revision |
| 14 | P2 | The ruled job-count rule has no acceptance row, and may re-read the load mid-run | Pending revision |
| 15 | P2 | A check in its own group stops on a tty read (SIGTTIN) | Pending revision |
| 16 | P2 | TERM exits 130, not 143; "undo" claim does not hold | Pending revision |

AMBIGUITY (wall-clock limit without `check-budget.json`): open.
AMBIGUITY ("the cut is in the tests" against bounds read from environment
variables in hooks): goes to the operator with the revised plan.

Round 2 dispositions, after the re-measurement at `7a1c9c1` (all 72 checks
pass; 1,235 CPU-s; 28 minutes one at a time at load 2.5-35) and a survey of
every check's shared writes: the plan was revised for all 16 findings; round 3
graded the revision. Operator rulings of 2026-11-28 from the revised plan:
Decision 1, the ten minutes hold up to load 35; Decision 2, test seams in
product code are allowed, one environment variable per bound.

## Round 3

Reviewer: an Opus `reviewer` cell with the reviewer contract, read-only, on the
revised plan. Conformance: no. 7 P1, 19 P2. Round 2 closed: 5, 6, 7, 8, 10, 12,
14 and both ambiguities; partly: 1, 2, 4, 9, 11, 13, 15, 16; open: 3.

The CPU budget's unit (defined alone, enforced under load, including the
runner's own load) has recurred in rounds 1, 2 and 3; by the stop condition it
goes to the operator rather than another revision. The P1s:

| # | Sev | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | The runner's own 8 jobs make the load that inflates CPU, so a quiet start does not keep budget and load apart | To the operator with 2 |
| 2 | P1 | The CPU budget does not enforce on most pushes, and a budget failure passes on a rerun under load | To the operator: the budget's form |
| 3 | P1 | `suite.sh` deletes its copy once the runner exits while check groups still run | Pending revision: the runner stops and waits for every group before it exits |
| 4 | P1 | Only `test-workloop.sh`'s `ok` count guards coverage; five reworked suites have no preservation row | Pending revision: named assertions recorded at `7a1c9c1` per reworked file |
| 5 | P1 | Limits are set before `test-guard-publish.py`'s tenfold swing is explained | Pending revision: three quiet runs and the swing settled first |
| 6 | P1 | The cost of each load option rests on an inferred fair-share model the table contradicts | Pending a probe at loads 4 and 8 jobs beside a reproducible load |
| 7 | P1 | Stage 2's acceptance at a load cannot be produced on demand | Pending revision: a load harness and a band on the sampled mean |

The 19 P2s (new-session children escaping the watchdog, leftover processes,
SIGTTIN, list order instead of a last table, arithmetic with elapsed and serial
terms, table start and end times, acceptance rows that depend on load, an
acceptance that passes today, markers without evidence, timing rows under
`-j 8`, the total unprotected by `critical_paths`, a hung check unnamed,
evidence sources, the operator's ruling text edited, decision form, undo, CI,
the push-only decision, citations) are pending the revision after the
operator's ruling on the budget.

Operator ruling of 2026-11-28 on the budget: no CPU budget for now; the bar is
judged by elapsed time and the table reports each check's CPU. The plan was
revised for round 3's findings under that ruling.

## Round 4

Reviewer: an Opus `reviewer` cell with the reviewer contract, with probes in
scratch folders. Conformance: no. 5 P1, 16 P2. Round 3: P1 4 and 5 closed, 1,
2 and 6 moot under the rulings, 3 and 7 open.

| # | Sev | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | A watchdog in the check's group dies of the TERM it sends, so a TERM-ignoring child survives the runner's death (reproduced) | The process-lifetime class recurred in rounds 2, 3 and 4: the lead drops per-check sessions and the watchdog; every check stays in the runner's process group, which the controller's and `suite.sh`'s group kills already reach, and a timed-out check's tree is stopped by its descendants |
| 2 | P1 | `suite.sh` can remove its copy while groups drain, and acceptance 4 polls after it exits | Adopted through 1: one group, which `stop_checks` already waits on; acceptance 4 requires no check alive at the moment `suite.sh` exits |
| 3 | P1 | Stage 1's acceptance is 10 minutes, the ruling about 5 | To the operator |
| 4 | P1 | The load band includes the suite's own jobs, so a quiet Mac never lands in stage 1's band | To the operator: which load the ruling means |
| 5 | P1 | The table is deleted with the log directory on every passing run | Adopted: one table per run kept outside the log directory, its path printed |

The 16 P2s (zombie groups, new-session survivors, arithmetic with the serial
checks and the job rule, the 900 s backstop under load, the timing-row sweep,
acceptance rows depending on load, seams for the limit and the load, a false
citation, commit order and undo, the land environment's shared HOME, the 161
count against named removals, bounded `FAILED:` output, evidence marked
observed without kept output, SIGINT re-raise, review load of
`critical_paths`, the schedule file's absent and malformed cases) are adopted
in the next revision. Open as a ruling: whether the 2026-11-25 job-count rule
stands without the budget it was derived from.

Operator rulings of 2026-11-28 on round 4: stage 1 keeps about five minutes on
a quiet Mac, so the heaviest cuts and the seams move into stage 1; load is
ambient, read before the run; the job rule stands.

## Round 5

Reviewer: an Opus `reviewer` cell with the reviewer contract, with a probe of
`suite.sh` and a fake runner in a scratch folder. Conformance: no. 2 P1, 13
P2. The one-group design holds against the existing kill paths: under
`suite.sh` the runner is the session leader, and `stop_checks`, the watchdog
and the controller's `killpg` reach every process in its group. Round 4: P1 1
moot, 2, 3 and 5 closed, 4 closed by the ruling; most P2s closed.

| # | Sev | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | Acceptance 4 cannot pass: `suite.sh` turns INT into its own exit and sends the runner TERM, and removes its copy before it exits (reproduced) | Adopted: the row expects exit 130, a runner dead of SIGTERM, no check alive when `suite.sh` exits, and a fixture child recording that the copy existed; a new row tests INT to `check-all.sh` as its own job |
| 2 | P1 | The five-minute arithmetic counts four serial checks; the design runs eleven, and seven have no exit from `serial`, so stage 1's bar is out of reach | Adopted: every kind of timing row has a stated exit (seam, run in parallel, or lengthened), landed in stage 1; only `test-mods.sh` stays serial; the bound is recomputed with the design's set |
| 3-15 | P2 | Control variables leaking into nested runs; the table's location, hand-off and interrupted runs; the tree stop missing orphans and late children; the stop's failure modes and HUP; `revert-check.sh`'s job groups; acceptance rows without observables or that depend on load; a silent schedule typo; unvalidated variables; wording left from the old design; how the list reaches the runner and `all checks passed`; seam slack under load; an unsupported figure; fixture lifetimes | Adopted in the revision |

## Round 6

Reviewer: an Opus `reviewer` cell with the reviewer contract, with probes in
scratch folders. Conformance: yes. No `P0` or `P1`; 13 `P2`. Round 5's two P1s
closed, as were most P2s. The stop condition is met; the plan goes to the
operator for the OK before code.

| # | Sev | Finding | Disposition |
|---|---|---|---|
| 1 | P2 | The `exec` line passes no arguments, so `-j` is lost, and `$0` breaks from a subfolder | Adopted: absolute paths after the `cd`, `"$@"` passed on; acceptance 2 checks one check at a time and a run from a subfolder |
| 2 | P2 | The interrupt's group KILL reaches processes the runner does not own when it does not lead its group | Adopted: the group KILL only when the runner leads its group; a row with a sibling that survives |
| 3 | P2 | Nested runners lose the check-env marker and the fixture lacks `check-env.sh`; the temporary HOME has no owner | Adopted: `check-env.sh` beside the runner, failing in the carrier when absent; the folders live in the log folder; the fixture copies it |
| 4 | P2 | A seamed inbox row no longer tells a per-call deadline from a shared one | Adopted: fake delays scale below the seam; each seamed row names the mutant it kills |
| 5 | P2 | `test-provision.sh:193` is no product bound; `:178` is already seamed | Adopted: `:193` is a test's own window, lengthened; `:178` gains only the production-default row |
| 6 | P2 | 71 checks share one temporary HOME on an inferred isolation claim | Adopted: each check gets its own HOME and config folders |
| 7 | P2 | The table hand-off's place in the EXIT trap, naming, atomic write and pruning are unstated | Adopted: `stop_checks; keep_table; rm -rf`; stamped names; temporary file and rename; pruned to 50 |
| 8 | P2 | The runner's death under `suite.sh` cannot be observed; one fixture child has no bound | Adopted: a recorder `owed.suite` writes the wait status; the child ends after 20 s |
| 9 | P2 | The lower-bound row measures after its own setup, so load can shorten it; the seam slack is unproven | Adopted: the stamp moves before setup; the slack is marked inferred until stage 2 |
| 10 | P2 | 431 s is the wrong figure | Adopted: about 506 s, with the uncounted terms named |
| 11 | P2 | `suite.sh`'s watchdog polls its own pid, not the suite command's | Adopted: finding 9 corrected |
| 12 | P2 | Variable validation too broad and too loose; no rows at the job rule's edge | Adopted: integer counts, positive loads and limits, the table path excluded; loads 8 and 9 tested; `-j` wins |
| 13 | P2 | Every commit that changes `check-all.sh` leaves the showcase stale | Adopted: each such commit regenerates it |

AMBIGUITY (a timed-out check's stop): settled as KILL to every pid of the
first snapshot still alive plus descendants in the second. AMBIGUITY
(acceptance 12, "not its caller's"): settled as not the HOME of whoever started
the run.
