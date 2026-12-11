# Hostile review: a passed tree is not verified twice

One round over the diff of lane `suite-reuse-1212/reuse`, base `b827a28`.

Covers: b827a28..daa9606

Reviewer: `reviewer` on opus. CONFORMANCE: no (finding 1 and the two departures below). EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | A failing `suite.sh --again` left the tree's pass recorded, so the next plain run printed "passed (recorded)" on a tree that had just failed | Fix (folded into `daa9606`): a failed or escaped run calls `owed.py forget-pass`. Reproduced first: the new row failed with "a plain run after a failed --again reused the pass", and passes with the fix |
| 2 | minor | The lock's re-exec used a relative `BASH_SOURCE` after `cd "$repo"`, so a relative start from a subfolder failed | Fix (`daa9606`): it execs `$repo/.agents/suite.sh`; a row runs `./suite.sh` from `.agents` |
| 3 | minor | `test-harness/AGENTS.md` said `suite.sh` holds no lock | Fix (`daa9606`) |
| 4 | minor | A reuse rewrote the shared row with its own time and checkout | Fix (`daa9606`): `record-pass --reused` writes only the checkout's `suite-pass`; the shared row keeps where and when the suite ran |
| 5 | minor | The reuse path ignored a failed `record-pass` | Fix (`daa9606`): `|| exit 1` |
| 6 | minor | The comment said a nested suite.sh takes its own lock; with a shared TMPDIR it waits on the outer one | Fix (`daa9606`): the comment says a nested run needs its own TMPDIR |
| 7 | minor | The lock file opened without `O_NOFOLLOW` | Fix (`daa9606`) |
| 8 | minor | `workloop_land.py`'s docstring said land always runs the verify | Fix (folded into `50af45a`) |
| 9 | minor | Processes started before the checks' subshell inherit the lock descriptor; one that daemonizes would hold it | Deferred: breadcrumb "`suite.sh`'s lock descriptor reaches the processes it starts before the checks"; no such daemon observed |
| 10 | minor | The reuse key is the work tree alone, not HEAD, the index, the date or tool versions | Accepted: no check in `check-all.sh` reads HEAD or index-only state; suite.sh's header names the key's scope and `--again` |
| 11 | minor | owed.py past the size thresholds; two expiry rules | Fix in part (`daa9606`): one `stamp_expired` serves both; size deferred under debt `owed-shared-helpers`, its line count updated |

Departures from the plan, disclosed to the operator:

- The lock is Python `fcntl.flock`, not `/usr/bin/lockf`: CI runs `test-suite-runner.sh`, which runs `suite.sh`, on Linux, which ships no `lockf`.
- "Machine-wide" is one lock per TMPDIR, that is per macOS user (AMBIGUITY reading b).
- The scaffold and merge skill text is unchanged (AMBIGUITY reading b): their "run on the landed tree" rows cost nothing on a passed tree, since `suite.sh` returns at once.

QA beyond the test rows:

- Two real `suite.sh` runs started one second apart on one fixture tree, the suite a 6 s sleep: the second printed "waiting for the suite run that holds …: pid … in …", then "passed (recorded)"; the suite ran once. Same result on Linux (`python:3.13` under Colima, kernel 6.8).
- `redden.py b827a28` (before the fixes): reddened `test-suite-runner.sh` and `test-workloop.sh`. Removing the lock close turns the lock row red.
