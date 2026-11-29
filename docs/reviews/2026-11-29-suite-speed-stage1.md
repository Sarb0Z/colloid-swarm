# Review: test-suite speed plan, stage 1 (three-lane wave)

Plan: `docs/notes/2026-11-25-test-suite-speed-spec.md` (local), Design 3 Stage
1, Acceptance 15 and 17; row exits from `docs/notes/2026-11-28-timing-row-sweep.md`.
Run `stage1`, base `96ec3ed`.

| Lane | Tip | Scope | Writer's result |
|---|---|---|---|
| `workloop` | `807cd74` | `test-workloop.sh` | 287 s quiet (353 s last full run) to 154 s at load 3 to 4; controller launches 1,035 to 7; repositories built 43 to 13; all 161 `ok` lines of `7a1c9c1` unchanged |
| `session` | `7233cd3` | `test-session-end.sh`, `test-session-start.sh` | 153 to 93 s and 76-89 to 63-84 s at load 6 to 48; every `7a1c9c1` assertion kept; two memory rows that passed vacuously at `7a1c9c1` now check |
| `timing` | `e108a85` | seams in `statusline.sh`, `workloop_size.py`, `keychain-notice.sh`, `access.py`; reworked and lengthened rows in about 15 tests | `serial` holds `test-mods.sh` only; each changed check passes alone and twice beside 8 CPU burners |

The workloop lane misses its about 90 s: the rest is the controller's own git
and `provision.sh` work. Whether stage 1's bar still holds is measured by
acceptance 1 after integration, not computed; a split into parallel files waits
on that measurement.

## Round 1

By an Opus `reviewer` cell with the reviewer contract, over all three lanes'
diffs and their seams, with probes and mutants in worktrees of each tip under
`$TMPDIR`. Verdict: `CONFORMANCE: no`, 1 `P1` and 7 `P2`. Every reworked file
passed at its tip; an instrumented copy of the workloop lane's in-process
server logged no traceback over about 1,000 calls; the session lane's in-process
calls pass the arguments the hooks pass; every seamed fake delay still exceeds
its seam; each production-default row runs with its seam unset; the lines
written with `sed -i` pass `bash -n` and shellcheck; no Pyright error is new in
these diffs.

| # | Lane | Severity | Finding | Disposition |
|---|---|---|---|---|
| 1 | timing | P1 | The status line's production-default rows assert only a floor (`slower "$waited" 1.4`): a default of 60 polls (6 s) passes the whole file (reproduced), against acceptance 17 | adopted: the seam-unset rows gain an upper bound with at least 2 s of slack; the mutant rerun |
| 2 | workloop | P2 | A server that dies before opening its pipes (a compile error in the embedded script) hangs the test on `exec {wl_req}>` until the 900 s limit (reproduced) | adopted: open the request pipe without blocking and check the server is alive first |
| 3 | workloop | P2 | The shared rebuild budget row (3 s and 3 s against 4 s) left the first rebuild 1 s of margin, the side load can break | adopted: unequal sleeps (1 s and 4.5 s against 5 s) |
| 4 | workloop | P2 | The `sleep` stand-in shortens every `provision.sh` poll, so its 540 s install deadline becomes about 27 s and the kill grace 0.05 s unstated; a failed match falls back silently | adopted: a row asserting the stand-in fired, and a comment naming the shortened deadline; a seam in `provision.sh` would shorten the same pass-counted deadline, so it buys nothing here |
| 5 | timing | P2 | The Python seams `float()` their variable at import, so a bad value crashes `access.py` and the digest; the bash seams evaluate it as arithmetic; no "for the tests" note | adopted: a positive-number check falling back to the default with one stderr line, as `WORKLOOP_VERIFY_TIMEOUT` does, and the note |
| 6 | workloop | P2 | Commits `27e35e3` and `321e9aa` name no mutant (acceptance 15) | adopted, recorded here: with `stray = []` in `workloop_git.rebuild_all` the copied shared-file row fails (reviewer); the `807cd74` and `2ce7089` mutants ran through in-process rows |
| 7 | timing | P2 | Under load the post-edit lock row and the inbox per-call row may no longer tell the product from their mutants (theoretical; never a false failure) | deferred: filed in `.agents/breadcrumbs.md` |
| 8 | workloop | P2 | Shellcheck SC1007 at `local ... text= entry`, the one new warning across the wave | adopted: `text=''` |

Result: the timing lane reopens for finding 1, with finding 5 in the same fix;
the workloop lane's findings 2, 3, 4 and 8 are `P2` fixes, which open no round
and are checked by the lead; the session lane is accepted.

The timing lane's fix (`94303b6`) and the workloop lane's (`44fa3db`) were
checked by the lead and accepted; a `showcase` lane regenerated the panels the
seams changed. The composed tree passed `check-all.sh` under `integrate`.

## QA, round 1

By a `qa-verifier` cell on the composed tree, acceptance 1 and 2.

| Run | Start load | Elapsed | Result |
|---|---|---|---|
| 1 | 3.81 | 312 s | all checks passed |
| 2 | 3.15 | 314 s | all checks passed |
| 3 | 3.92 | 315 s | all checks passed |
| 4 | 3.23 | 337 s (1,205 s of wall clock) | `FAILED: .agents/test-workloop.sh` at 33.8 s |
| 5 | 3.96 | 285 s | all checks passed |

Run 4 does not count: `pmset -g log` shows a clamshell sleep at 22:36:12 local,
34 s after it started, the second the check failed; `caffeinate -i` does not
hold a closed lid, and the runner's monotonic clock does not advance during
macOS sleep, so its 337 s excludes the 14 minutes asleep. The check's
`return: : numeric argument required` shows a fragile read: `read -t 1` saves
partial input on timeout and the next read overwrites it. A second
`test-workloop.sh` failure, `FAIL: --also tools/js did not clear the refusal`
after the sparse pnpm workspace row, came in a parallel run with no sleep near
it; neither failure reproduced in two runs alone. Acceptance 2 passes: `-j 1`
in 1,392 s with one check at a time, a check broken on purpose named by both
modes, the list found from a subfolder. The longest check in every run is
`test-guard-publish.py`, 275 to 327 s at about 229 CPU-seconds against about
22 s alone, so the passing runs' margin is 15 to 45 s.

Result: acceptance 1 fails (four passes, one run lost to sleep, and the
workloop file flakes under parallel load). The workloop lane reopens (`P1`):
accumulate the controller's reply across read timeouts, and find and fix the
sparse-workspace row's dependence on load or on the copied fixtures.

## Workloop fix and landing

`a533d9d`, checked by the lead: both QA failures had one cause. `wl` read the
controller's status with `read -t 1`; a timeout between the digits and the
newline kept the digits, and the next read overwrote them with the empty rest,
so `return ""` failed. The sparse-workspace row sends stderr to `/dev/null`,
which hid that error behind its own `FAIL:` line. A server copy that splits the
reply for that one call reproduces QA's exact message on the old `wl` and
passes on the new one; 78 runs of the file up to that row at load up to 216
passed without the forced split, ruling out load and the copied fixtures. `wl`
now accumulates partial reads and fails by name on a status that is not a
whole number. The file passed three rounds of two copies beside 8 CPU burners,
and the recomposed tree passed `check-all.sh` under `integrate`.

A second set of five quiet runs waited on a Mac at load 8 to 100 on battery;
the operator waived it on 2026-11-30 ("just do it"), on the first set's four
counted passes in 285 to 315 s and the fixed cause of its one failure. Landed
at `d3fffd7`, its verify passing there; `check-schedule.json`'s serial list is
`test-mods.sh` alone. Acceptance 1 stays unmet as written: five consecutive
quiet runs were not observed after the fix.
