# Code review: the provisioning checkout lock

Scope: `9743c94`, `.agents/provision.sh` and `.agents/test-provision.sh`. A Fix at Standard stakes: GitHub CI's Provisioning step failed 8 of its last 24 runs at `test-provision.sh` case 9, "concurrent runs produced more than one install". Contract: `.agents/playbooks/hostile-review.md`. Reviewer: `reviewer` persona on opus, one reader over the uncommitted diff, read-only.

Covers: 41dc10f..9743c94

## Cause

The mkdir lock took over a dead holder check-then-act (`holder_alive || rm -rf "$lockdir"`), so one run could delete a lock the other had just created, and both installed. Reproduced in a Linux container (node 24 on Debian bookworm, the repository mounted from a `git archive` export) with a stale lock planted before two concurrent runs: 3 of 20 rounds installed twice; 0 of 10 on macOS. An earlier fix, a 10 s grace for a holder slow to write its PID, did not close the window.

## Round 1 (2026-12-07)

Conformance: yes. One serious finding, seven minor. The dispositions are the lead's.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| <a id="finding-1"></a>1 | serious | A lock file that cannot be opened, or a failing `python3`, read as another install's lock: the run waited 540 s and blamed an install that did not exist (reproduced on the mechanism) | Fixed in `9743c94`: `exec 9>>` failing exits at once by name; `try_lock` exits 75 only on `BlockingIOError`, and any other failure stops the run; case 10d covers the unopenable file and fails with the check removed |
| <a id="finding-2"></a>2 | minor | Case 10b's killed-holder half could not fail, the kernel releasing an outside holder's lock | Fixed in `9743c94`: the half kills `provision.sh` itself mid-install and checks the lock frees within 3 s while the 30 s install runs on |
| <a id="finding-3"></a>3 | minor | The header named Bash 3.2 as the only runtime need; the lock needs `python3` | Fixed in `9743c94` |
| <a id="finding-4"></a>4 | minor | An install outlives a killed `provision.sh` and writes unlocked; the deadline kills only its PID (the old lock had the same gap) | Deferred to `breadcrumbs.md` |
| <a id="finding-5"></a>5 | minor | The wait polls once a second, one `python3` start per attempt | Accepted |
| <a id="finding-6"></a>6 | minor | `teardown-gate.sh:592-602` reaps its lock check-then-act, the same class | Deferred to `breadcrumbs.md` |
| <a id="finding-7"></a>7 | minor | `--unshare` deletes `node_modules` without the lock | Deferred to `breadcrumbs.md` |
| <a id="finding-8"></a>8 | minor | Both files are over 300 lines, before this change too | Accepted |

## Evidence

- `bash .agents/test-provision.sh` on macOS: all provision tests pass. With the lock made to always succeed, case 9 fails; with the install inheriting fd 9, case 10 fails; with the open-failure handling removed, case 10d fails.
- Linux container on the final code: the stale-lock repro installed twice in 0 of 20 rounds, and four concurrent full runs of `test-provision.sh` passed.
- The full suite was not run on `9743c94`, on the operator's instruction; GitHub CI on the push is the check in the environment where the defect showed.
