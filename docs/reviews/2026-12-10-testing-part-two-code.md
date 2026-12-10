# Code review: workloop run `testing-part-two` (three lanes)

Contract: `.agents/playbooks/hostile-review.md`. Plans:
`docs/notes/2026-12-08-testing-rules-part-two-plan.md` (revision 5),
`docs/notes/2026-12-10-redden-inconclusive-pattern-plan.md` (revision 2),
`docs/notes/2026-12-10-suite-runner-silent-stop-plan.md` (revision 2), all
local and ignored.

## Round 1 (2026-12-10)

Covers: 8949812..2368886 (push)
Covers: bbcab0c..d10855f (redden)
Covers: bbcab0c..d953550 (suiterows)

Reviewer: one Claude `reviewer` cell on fable reading all three lanes and
their boundaries, with fixture probes under `$TMPDIR`. Conformance: no for
the push lane, yes for redden and suiterows. No blocking, three serious (push
lane), twenty-four minor. The findings are condensed by the lead.

Disprove pass: not needed. The three serious findings are
`evidence:reproduced`, each with its fixture state and the guard's output; none
is declined.

QA beside it (recorded on the run): the push lane's QA cell passed every
scenario it ran; the redden and suiterows QA cells passed every item they ran;
the lead's live captures of the push line are in
`.agents/knowledge/research/2026-12-10-native-prompt-shows-hook-reason.md`.

### push lane

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | `sanctioned_anywhere` reads "no push destination" as a git failure: with no sanctioned entry anywhere, `git commit -am x && git push` is denied when `remote.pushDefault` or `branch.<b>.pushRemote` names a second remote, when `push.default=nothing`, and when the upstream is a local branch (plan Acceptance 3 broken) | Adopted: resolve `HEAD`, `@{u}` and `@{push}` to commits first, a failed resolution is not there, a failed read of a resolved commit stays a failure; one row per state |
| 2 | serious | `-n --no-dry`, `--dry-run --no-dry-r`, `--push-o -n`, `--push-opt -n` read as dry runs though git's option parser takes the abbreviations, so a real push gets no prompt (plan constraint C5) | Adopted: match `--dry-run`, `--no-dry-run` and the valued options by unique prefix, as `push_arguments` does; rows for the four spellings |
| 3 | serious | `git -C <missing or new folder> lfs pull` (any non-built-in verb) now gets "could not evaluate", a deny in auto mode; the base gave no decision | Adopted: a `-C` value that is not a folder is dropped when reading aliases, as `here` is; one row |
| 4 | minor | A push the shadow rejects (`!`, e.g. a lease against a stale tracking ref) yields no protected line and no could-not-be-computed line | Adopted: a rejected line gives the could-not-be-computed line, "git would reject this push against the remote-tracking refs, which may be stale" |
| 5 | minor | A read-only git segment with a command substitution or a program-naming `-c` before the push counts as plain | Adopted: a segment holding `$`, a backtick, or a git global other than `-C` is not plain |
| 6 | minor | A push to a local-path target runs that repository's `core.alternateRefsCommand` during the dry run, so a program runs before approval | Adopted: local-path remotes are shadowed like network ones; a local path with no remote-tracking refs is could-not-be-computed |
| 7 | minor | A global `init.templateDir` with hooks runs them while the shadow is built | Adopted: `git init --template=<empty folder>` and an empty `core.hooksPath` on `update-ref` |
| 8 | minor | A `file://` remote keys `targets` differently from its `To` line, so a new branch is compared with the empty tree and named falsely | Adopted: key `targets` by the URL as written |
| 9 | minor | An old commit absent locally makes `read()` return None and `.split()` raise, giving the generic line | Adopted: `Uncomputable("the remote holds commits this repository lacks")`, also at `push_refs.py:328` |
| 10 | minor | A refused `-c` key's text is echoed into the could-not-be-computed line | Adopted: a fixed reason, "it carries a git option the guard does not run" |
| 11 | minor | The `test-workflow-guard.py` row "without running git" passes against the base | Adopted: a `git` shim on `PATH` that writes a marker, asserted absent |
| 12 | minor | `test-push-check.py`'s ssh row depends on the caller's folder | Adopted: the guard subprocess runs with `cwd=work` |
| 13 | minor | Five new real-push `verdict()` rows cost 3.5-5.1 s each through the existing review line | Adopted: those rows assert on `dry_run()` directly |
| 14 | minor | `policy_items` and `tests_policy.protected_view()` both own what a `policy.json` change must not hide | Adopted: gate on `protected_view()` differing, then split by key |
| 15 | minor | `push_refs.run()` is a tenth copy of the `GIT_*` scrub, departing from the plan's "through `owed.git`" (stdout is needed on exit 1) | Accepted as debt `git-env-scrub-copies` in `.agents/debt-log.md`; the code cites it |
| 16 | minor | `guard-publish.py`'s header no longer describes the guard (chained-push refusal, token holding the lines, `cwd_source`) | Adopted: three sentences |
| 17 | minor | Two remotes sharing a URL compute against the first one's shadow | Accepted: both names are one repository |
| 18 | minor | A statement that can never run at `test-push-check.py:498` | Adopted: deleted |
| 19 | minor | `push_refs.py` is 354 lines with 23 public names; `guard-publish.py` 1,480 lines | Adopted in part: only names other modules use stay public; the size split is deferred until the module grows |

The ambiguity on the push-alone rule's reach (the spec's "every segment
before it" or the plan's "every top-level segment") is settled by the
operator-approved plan, revision 5: every top-level segment, as the code does.

### redden lane

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 20 | minor | Nine of Acceptance 7's twelve malformed forms are asserted at `Policy` load, not through `redden.py` | Accepted: `redden.py` reads the policy only through that load, and three forms run end to end |
| 21 | minor | The built-in Python text rule matches "ImportError" in a passing row's label inside a failing run, so `redden.py` calls this lane's own test inconclusive | Deferred: the rule predates the lane and the plan kept it; breadcrumb filed. The lane's proof is the by-hand run against the base sources (QA item 10) |
| 22 | minor | `tests_policy.py` crosses 300 lines and 12 public names | Accepted, as plan-review finding 9 |

### suiterows lane

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 23 | minor | An INT ends the script with no `FAIL:` line; its comment says a stop is never silent | Adopted after landing: a follow-up fix (the controller does not reopen a lane for minor findings); breadcrumb filed |
| 24 | minor | The new TERM trap defers a stop until the foreground command ends, past the runner's 2.0 s grace, so the runner's SIGKILL leaves the scratch folder | Adopted after landing with 23: one fix for both, a done flag the exit trap reads in place of signal traps, so a signal ends the script at once and the exit trap still names the stop |
| 25 | minor | The script is 1,240 lines | Deferred: the size breadcrumb stays open |

### across lanes

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 26 | minor | With the redden lane's stricter loader, a pushed `policy.json` with a malformed `tests.run` entry is reported as "does not parse" | Adopted in the push lane: the fixed reason "a pushed policy.json is unreadable" |
| 27 | minor | The redden and suiterows reviewer briefs state the push lane's objective (the run's goal), not their own | Deferred: breadcrumb filed against the workloop controller |

Reviewer's handoff: the native prompt with a twelve-file push and the full
suite on the integrated tree. The lead captures the native prompt (the mod
switched off in the fixture, as a satellite without it sees) and the mod's
dialog again on the fixed push tip; `integrate` runs the suite.

### Fixes folded into the push lane

The push lane's tip moved from `dac3f58` to `2614d7f` with two trailing
commits: `ff5faed` (findings 11, 12 and 18) and `2614d7f` (findings 1-10,
13-16, 19 and 26). The serious fixes stay inside `push_refs.py`,
`protected_push.py` and `guard-publish.py`, which this round read, and no
finding was blocking, so the round stays open with its push `Covers:` line
advanced rather than a second round. The writer ran each new row red against
the pre-fix `hooks/lib` and green on `2614d7f`; finding 9's fix has no row,
since every shadow shares the local objects and no fixture can reach that
state. `redden.py --timeout 900 bbcab0c` reddened `test-guard-destructive.py`,
`test-guard-publish.py`, `test-push-check.py` and `test-workflow-guard.py`.

- Finding 5's disposition reads "a git global other than `-C`"; `plain()` also
  admits `-c alias.*`, since plan Acceptance 2 asks and names
  `git -c alias.p=push p` and git refuses an alias that sets configuration, so
  such a key names no program. Kept by the lead: the operator-approved
  Acceptance 2 governs the disposition's shorthand. A shell alias (`!`)
  expands to no read-only verb and stays not plain.
- The writer's residual: a `url.<local path>.pushInsteadOf` rewrite of a raw
  URL that no remote names reads that local repository. Accepted: it needs a
  repository or user config that already decides what git runs (a configured
  pager runs on the read-only verbs the guard admits on the same terms).

QA rerun on `2614d7f` (recorded on the run): ten scenario groups pass, the
four named test files pass (`test-guard-publish.py` 1,422 rows). Observation:
with nothing sanctioned anywhere, a push whose `remote.pushDefault` names a
second remote is asked with "could not be computed: git could not read this
repository", which names the wrong cause; deferred as a breadcrumb.

Lead live captures on `2614d7f`, 80 columns, a twelve-file fixture outside the
repository (`.agents/knowledge/research/2026-12-10-native-prompt-shows-hook-reason.md`):
the mod's dialog shows the whole protected line in manual mode; the native
prompt shows the `Bash(git push:*)` ask rule's text in place of the guard's
reason for `git push`, and shows the reason whole for `git -C . push`; a
601-character push in manual mode falls from the mod to the native prompt and
shows the rule's text only. The operator accepted that gap (decision
`push-line-native-prompt-gap-accepted`) and narrowed plan Acceptance 6 to the
dialog. The auto-mode dialog capture on `dac3f58` stands: the fixes leave the
mod unchanged, and the mod runs the guard with `permission_mode: 'default'`
whatever the session's mode, so the manual-mode dialog on `2614d7f` shows the
reason an auto-mode one would.

The push lane then rebased onto `8949812` to clear a conflict with `b56d335`
in the two showcase pages, which it regenerated with `demo/embed-src.py`; its
tip is `2368886`. `git range-diff bbcab0c..2614d7f 8949812..2368886` shows
seven commits identical and `6d8aa7d`→`d3489a0` differing only in
`demo/scaffold-showcase.html`, and the lane's hook, mod, test and rule files
are byte-identical between `2614d7f` and `2368886`, so the push `Covers:` line
names the rebased range. The QA cell's harness (`scratch/push-qa/qa2614.py`)
rerun on `2368886` gives the same outcome on every row as on `2614d7f`;
`demo/check-inventory.py` and `test-push-check.py` pass there.
