# Code review: workloop run `testing-followups` (two lanes)

Contract: `.agents/playbooks/hostile-review.md`. Plans:
`docs/notes/2026-12-10-ci-runs-the-runner-plan.md` (revision 2, every job on
`ubuntu-26.04`) for lane `ci`; findings 23 and 24 of
`docs/reviews/2026-12-10-testing-part-two-code.md` for lane `doneflag`, with
the lead's amendment that the FAIL line names the command and status, not the
signal, and that an unfinished exit fails by status.

## Round 1 (2026-12-10)

Covers: 7b1d670..a5851ce (ci)
Covers: 7b1d670..be18ec2 (doneflag)

Reviewer: one Claude `reviewer` cell on fable reading both lanes and their
boundary, with probes under `$TMPDIR` and reads of `actions/runner`, the
runner-images README and GitHub's workflow-commands page. Conformance: yes for
`ci` (Acceptance 1-5 run), no for `doneflag`. No blocking, no serious, fifteen
minor. The findings are condensed by the lead.

Disprove pass: not needed; no blocking or serious finding.

QA beside it (recorded on the run, sonnet `qa-verifier`): `ci` Acceptance 1-5
pass; `doneflag` fails its signal item. In about 6 of 19 INT and TERM probes
sent to the script's pid while a nested suite wrote into the scratch folder,
the exit trap's `rm -rf` failed with "Directory not empty", ended the trap
under `set -e` before the FAIL line, and left the folder. The normal run, the
done-flag mutant (rc 1, one FAIL line) and the run through `run-checks.py`
with an 8 s limit pass. QA also noted that a `ci.yml` naming `ubuntu-latest`
passes the lint.

### doneflag lane

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | minor | The exit trap removes the scratch folder before printing FAIL, under `set -e`, while the script's children still write there: a TERM at row 7 printed no FAIL line and left the folder (reproduced, and QA's failure) | Adopted: FAIL line first, then stop the script's own descendants on the unfinished path, then an `rm` whose failure names the folder left instead of ending the trap, then `exit` |
| 2 | minor | The header says the shell dies of a signal at once even inside a foreground command; an INT to the pid alone is discarded while a foreground command that survives it runs | Adopted: the comment says TERM and HUP end the shell at once, and INT does when the foreground command dies of it too (a terminal's Ctrl-C reaches the whole group) |
| 3 | minor | The FAIL line's "(status N, 0 when a signal ended it)" shows 1, 3 or 130 for signal stops | Adopted: the clause says the status is the last command's, whatever stopped the script |
| 4 | minor | Nothing goes red if a later edit restores a TERM trap or reorders the exit trap; finding 1 shipped through this gap | Adopted: one row that runs the file's exit-trap block, cut between two marker comments, with a child that keeps writing, sends it TERM, and asserts the FAIL line, the death by TERM and the folder gone. Silent stops in this file recur (the 2026-12-09 stop, findings 23 and 24, finding 1), so the invariant is encoded |
| 5 | minor | Commit `dae37ff` says it drops "the INT, TERM and HUP traps"; the base had TERM and HUP only | Adopted: reworded before landing |
| 6 | minor | The file is 1,248 lines | Deferred: the open size breadcrumb |

### ci lane

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 7 | minor | The lint accepts a runner step that masks its status (`… \|\| true`, `\| head -1`), and `continue-on-error` or `if:` on the runner step, its job or the clean-tree step; with one step carrying every check, a masked step masks them all | Adopted: the runner step's `run:` must equal `RUNNER_STEP`, and the runner step, its job and the clean-tree step may carry neither key; one fixture row each |
| 8 | minor | A CI step running an unlisted script under `.agents/`, `demo/` or `scripts/` passes the lint, though `ci.yml`'s header and the docstring say the lists cannot drift | Adopted: a check step that is neither the runner nor a `CI_ONLY` entry fails; one row |
| 9 | minor | Three statements the lane made stale: `.agents/README.md:677`, `.agents/iterm/server/test.sh:915` (tmux 3.4 in "CI's server job"), and `check-all.sh`'s header (no `--annotations`) | Adopted: the writer rewords `check-all.sh`; the lead rewords the other two, outside the lane's paths, after landing |
| 10 | minor | `test-run-annotations.py` and `test-quarantine.sh` leave a `colloid-checks.<pid>.*` folder in the caller's `TMPDIR`; on CI that is `runner.temp`, whose files the upload takes | Adopted: both run their fixture runners with `TMPDIR` inside their own scratch folders |
| 11 | minor | No row pins the eight notice print sites | Accepted: each is one line behind an environment test, all eight were run by hand by the reviewer and QA, and a lost notice hides a skip without failing a check |
| 12 | minor | The proxy's browser-block skip prints "Scrapling proxy browser block not exercised", where plan Design 3 asks for today's text | Accepted: today's text said the named-proxy rows did not run, which was false when only the browser block skipped; the departure is disclosed in `71a27e2` |
| 13 | minor | `annotations.py`'s comment and a fixture row say an indented `::notice` was never a command; GitHub's runner trims leading whitespace (`actions/runner` `ActionCommand.cs`) | Adopted: both say only lines starting at column 0 are forwarded, as the plan's `^::` intends |
| 14 | minor | `annotations.py` has 19 public names; `ci_jobs` is 50 lines, `main()` 71, `run-checks.py` 765 lines, `test-owed.sh` 539 | Adopted in part: the module's helpers become private; the sizes stay with the open breadcrumbs |
| 15 | minor | The step summary is uncapped; GitHub fails to upload a summary over 1 MiB | Deferred: no check prints that much today; breadcrumb filed |

### across lanes

No defect at the boundary: the lanes share no file, and `doneflag`'s script
passes against `ci`'s runner with `GITHUB_ACTIONS=true` (51 ok). Departures
recorded with the plan: the scaffold job installs `fzf` beside tmux and jq, as
the removed `contabo` job did for the launchers' test; the proxy notice text
(finding 12). QA's note that the lint passes an `ubuntu-latest` job is
accepted: decision `ci-runs-the-runner` holds the release, and a lint pinning
it would need its own change at the next move.

### Fixes folded into the ci lane

Tip `48b07c0` moved to `ea81a00` with five trailing commits: `a4e9179`
(findings 7 and 8), `4ed9913` (finding 9, `check-all.sh`'s header),
`bb51ff5` (findings 10, 13 and 14), `358ba0d` (the lead's addition: the two
new files' declared types, clean under pyright's standard mode, no casts) and
`ea81a00`. Every fix is minor, so the round stays open with its `ci`
`Covers:` line advanced. The nine lint rows of `a4e9179` and the four of
`ea81a00` each pass the lint at the tip before them and fail it after.

The QA rerun at `358ba0d` passed the annotations, the leftover-folder check
and the showcase inventory, and failed the lint item: a step running
`bash demo/deploy-thing.sh` or `bash .agents/test-quarantine.sh` passed,
because the check pattern saw only a bare path or `python3 <path>` (the
residual finding 8 named). `ea81a00` reads every repository script a `run:`
names, behind any prefix or arguments. The QA rerun of the lint item at
`ea81a00`: 25 broken copies of `ci.yml` each fail with their cause, among them
`bash`, `sh`, `env X=1`, a script with arguments and a second line of a block
`run:`; the real `ci.yml` and an `env:`-only copy pass. Accepted residual: a
script path built from a variable, and paths outside `run:`, are not read.

`62ac007` sets the scaffold job's limit the plan left open: both full runs of
the one-step job on GitHub (CI runs 48632007167 and 48644458191, every check
run) took 8 min 26 s and 7 min 12 s, so `timeout-minutes` drops from the
placeholder 30 to 25, about three times a run, and its comment cites the two
runs. `lint-suite.py` passes at the tip.

The lane was then rebased onto lane `pushopt` (round 3), whose change to
`guard-publish.py` made the showcase panel this lane owns stale; the rebase
gave every commit a new hash (`62ac007` is `213bce1`), and `a5851ce`
re-embeds that panel. `demo/check-inventory.py` and `lint-suite.py` pass at
`a5851ce`.

### Fixes folded into the doneflag lane

The lane's history was rewritten for finding 5 (`dae37ff` reworded to
`2cb415f`; `949aab3` became `304524f`) and `be18ec2` adds findings 1-4: the
unfinished path prints its FAIL line, stops the script's descendants, then
removes the folder or names it, then exits non-zero; the comment and the FAIL
line's status clause are corrected; and a row runs the exit-trap block, cut
between two marker comments, under TERM with children writing into its
folder. The writer showed that row red against three mutants (rm before the
printf, a restored TERM trap, no descendant stop). The `doneflag` `Covers:`
line names the rewritten range.

QA rerun at `be18ec2` (recorded on the run): TERM to the script's pid at ten
points from row 4 to row 43, each inside a nested suite or runner call: rc
-15, one FAIL line, exit 0.10-0.39 s after the signal, no scratch folder left,
no "Directory not empty". INT to the process group at four points: rc -2, one
FAIL line, no folder left. TERM through `run-checks.py` four times: the runner
stopped the check within 0.22-0.43 s and the check's log held one FAIL line. A
normal run: rc 0, 52 rows, no FAIL line. A mutant that removes the folder
before the FAIL line turns the new row red. QA noted that the new row's own
probe folder is made under the system temporary folder rather than the
script's `TMPDIR`; a passing run removes it.

## Round 2 (2026-12-11)

Covers: 7b1d670..5fe173b (tmuxtest)

The first GitHub run of the integrated tree (CI run 48632007167, approved by
the operator as plan Acceptance 7) failed one check on `ubuntu-26.04`: three
pass-through rows of `.agents/iterm/server/test.sh`. The lead reproduced it in
an `ubuntu:26.04` container: `sleep` there is the uutils multicall binary,
which refuses to run under another name ("Security violation: Requested
utility `claude` does not match executable name"), so the test's fake panes
died with the tmux server; `tmux.conf`'s `pass_keys` line gave yes, yes, yes,
no with bash stand-ins on tmux 3.6, procps-ng 4.0.4 and GNU grep 3.12. The
operator ruled to fix it forward. Lane `tmuxtest` (`5fe173b`) makes the three
stand-ins bash linked under each name and waiting in a builtin, with the rows
and their expected values unchanged.

Reviewer: one Claude `reviewer` cell on sonnet, with container runs.
Conformance: yes. No blocking, no serious, three minor. Evidence beside it: the
full `test.sh` passes on `ubuntu:26.04`, on `ubuntu:24.04` (tmux 3.4) and on
macOS, the plain-shell row still reading `no`; the old fixture on 26.04 leaves
every pass-through row empty with the server dead.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | minor | `.agents/iterm/tests/run.sh` skips `test-pane-run-server.sh` on Linux because its `claude` stand-in is a `sleep` link, so that suite is ungated now that CI runs on 26.04; the same cause appears in `docs/reviews/2026-11-28-iterm-ci-skips.md` finding 2 | Deferred: breadcrumb "`test-pane-run-server.sh` never runs on CI", with this lane's stand-in as the fix |
| 2 | minor | `test-pane-run.sh:86` keeps the `sleep` stand-in | Accepted: `run.sh` runs it on macOS only, where `sleep` runs under another name |
| 3 | minor | `--norc` does nothing beside `-c` | Accepted: harmless, and the commit claims nothing for it |

## Round 3 (2026-12-11)

Covers: 7b1d670..ca3731f (pushopt)

The rerun of the integrated tree on GitHub (CI run 48644458191) first failed
installing packages on a runner whose Ubuntu package sources were empty
(actions/runner-images#15501, filed as a breadcrumb), then, on the rerun of
that job, one row of `.agents/test-push-check.py`: `git push -o n` got "git's
dry run failed". The lead's reading of git 2.56.1 `send-pack.c`: a dry run
that carries push options ends with a flush written after the shadow's
receive-pack may have read the first flush and exited, so git dies of
SIGPIPE. A raw-git probe reproduced it once in 480 runs under load on macOS
(exit 141, no output). The operator ruled to drop push options from the
guard's dry run. Lane `pushopt` (`653d036`) ends the agent's options with
`--no-push-option`, runs git with an empty `push.pushOption`, and stops the
shadow advertising push options, so an option that reached it would fail
every run; a row covers a configured push option. Both rows went red against
a shadow advertising none before the fix, and each half's mutant reddens
only its own row.

Reviewer: one Claude `reviewer` cell on opus, reading git 2.56.1's
`builtin/push.c`, `send-pack.c`, `transport.c`, `parse-options.c` and
`receive-pack.c`. Conformance: yes. No blocking, two serious, four minor. The
two serious findings sit in the guard's code from run `testing-part-two`; the
lead reproduced both (git's own dry run pushes to the remote named `-n`, and
`_push_arguments` returned `--repo --no-quiet`) and the operator ruled to fold
them into this lane.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | `dry_run` in `guard-publish.py` stopped reading options only at `--`; git stops at `--end-of-options` too, so `git push --end-of-options -n HEAD:main`, a real push to a remote named `-n`, read as a dry run and was not asked | Adopted (`ca3731f`): one scan, `push_refs._read_options`, finds where git stops reading options; `dry_run` moves beside it. Rows for `--end-of-options -n` and `-o x --end-of-options origin` |
| 2 | serious | `_push_arguments` cut at the first `--`, even an option's value: in `git push -q --repo -- origin main` the guard's options followed `--repo`, which took `--no-quiet`, so the quiet dry run listed no refs, the prompt dropped its protected line and a chained push touching a sanctioned test was not refused | Adopted (`ca3731f`): `_push_arguments` places the guard's options where the scan says options end; row for the form |
| 3 | minor | The new comment named the options as the late write, and "the shadow advertises none" holds only while no global or system config sets it | Adopted (`ac31499`) |
| 4 | minor | No row fails if the guard's empty `push.pushOption` moves before the agent's own `-c push.pushOption` | Adopted (`ac31499`): a row on `pairs` with `-c push.pushOption=n` in the globals; the guard prompt itself refuses that push where tests are sanctioned, since a `-c` global other than an alias is not a push alone (`protected_push.plain`) |
| 5 | minor | The lane's reviewer brief states the run's two-lane objective and no acceptance for this lane | Declined: both QA briefs carried the lane's acceptance in the dispatch; the brief's run-wide text is the open breadcrumb "A lane's reviewer and QA briefs state the run's goal, not the lane's" |
| 6 | minor | `push_refs.py` (453 lines) and `test-push-check.py` pass 300 lines | Deferred: the split review `2026-12-10-testing-part-two-code` finding 19 deferred |

`ca3731f` also makes `long_option` and `VALUED` private, so `push_refs` keeps
11 public names. Each fix has its mutant: without `--end-of-options` in the
scan, both of its rows go red; without skipping a long option's value, the
`--repo --` row does; with the guard's `-c` before the agent's, the `-c` row
does. QA at `653d036`: the seven push-option forms named the file like plain
`git push`, dry runs stayed silent, and 480 guard runs of `git push -o x`
under load all named the file. QA at `ca3731f`: the five forms with `--` or
`--end-of-options` as a value or an end of options were asked and named, as
were the three `-n` forms with a remote named `-n`; git's own dry runs read
each `-n` as a remote or a value; six dry-run forms stayed silent and five
real pushes were asked; under a load average of 160, 640 runs of `git push -o
x` and 320 of `git push -q --repo -- origin main` all named the file.
`redden.py 7b1d670` reddened both changed test files.

The merged tree then failed `demo/check-inventory.py`: the showcase's panel
for `guard-publish.py` was stale. The showcase is owned by lane `ci`, so
`submit` refused this lane's re-embed; lane `ci` was rebased onto this lane
instead, as the workloop skill allows for a reviewed sibling, and re-embeds
the panel in its own tree (`a5851ce`).

## Landing

The merged tree `f3181d6` passed the full suite locally and on GitHub (CI
run 48755316707). Its first attempt failed one row of
`.agents/test-commit-nudge.sh`, outside this run: the row read the clock
twice and the run crossed a minute between the readings. That was reproduced
locally by starting the test 0.4 s before a minute, and is fixed in
`cdf1056`. The rerun of the scaffold job passed in 6 min 17 s. The run landed
on `main` at `f3181d6`; the throwaway branch `ci-runs-the-runner` is deleted.
