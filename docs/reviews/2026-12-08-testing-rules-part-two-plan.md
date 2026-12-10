# Hostile review: testing rules part two, build plan

Artifact: `docs/notes/2026-12-08-testing-rules-part-two-plan.md` (local,
ignored). Contract: `.agents/playbooks/hostile-review.md`.

## Round 1 (2026-12-08), revision 1

Reviewer: an Antigravity `reviewer` cell on Gemini 4 Neon (High), read-only,
static. Conformance: no. Three blocking, four serious, four minor. The
session that dispatched it reached its model quota before any disposition;
the dispositions below are the Claude lead's, made on 2026-12-10 with
revision 2. The findings are condensed by the lead.

Disprove pass: not run. No blocking or serious finding is declined; each is
adopted or removed by the redesign, so none is set aside on the reviewer's
word. The lead re-read the code behind findings 1 and 3
(`guard-publish.py:1231`, `:779`, `:795`, `:871`) and both hold.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | blocking | A hosted-script ask replaces the whole judgment in `decide()` (`guard-publish.py:1231`), so a push on the same line is never judged: no push-alone refusal and no protected line | Adopted: revision 2 section 3, `decide()` step 2 runs the push pass whatever the hosted check returns; Acceptance 3 has `./deploy.sh && git push` |
| 2 | blocking | The hand-written push parser: `-o n` and `-on` read as dry runs, `-u` and other ordinary flags refused, `HEAD` resolved to the remote's `HEAD`, `remote.<r>.push`, `mirror`, `push.followTags` and `--repo` precedence ignored, `--config-env` with inline variables unhandled | Removed by redesign: git's own dry run against a shadow of the remote-tracking refs computes the refs (findings row F15, 13 forms checked); the agent's own dry-run flag becomes last-wins with `-o` taking a value (section 3); `--config-env` is shown as uncomputable and goes to the operator (open question 1); Acceptance 1 and 2 |
| 3 | blocking | Nested pushes (npm scripts, `npx -c`, `eval`, `xargs`, `ssh`) bypass the push-alone rule, `ssh` pushes would read local state, and the `str` contract of `verdict()` and the inner paths was left undefined | Adopted: `judge` walks every segment and records each push with `nested` through one context (section 3); a nested push is denied where tests are sanctioned; `ssh` pushes get no computation; `evaluate()` returns the pushes and `verdict()` keeps its `str` contract; Acceptance 2 and 3 |
| 4 | serious | `has_sanctioned` missed entries still on the remote side and read the wrong repository; `env -C`, `env -u`, `sudo -D` and `dotenv` were not refused | Adopted: `sanctioned_anywhere` reads the push's own directory across working tree, `HEAD`, `@{u}`, `@{push}` and every remote `HEAD`, failing closed; any wrapper fails the plain-line test; Acceptance 3 |
| 5 | serious | A cap of 8 files still overflows the prompt's ten lines at 80 columns; the protected line's position against "git push publishes…" and duplicate paths across refs were unstated | Adopted: a 480-character item budget with the `policy.json` items and the closing sentence never cut, the line placed right after "git push publishes commits to the remote.", one listing per path; Acceptance 5 and 6 |
| 6 | serious | No loop bound for `--tags`, `--all` or `--mirror`: per-pair subprocesses, and every tag diffed against the empty tree | Adopted with the redesign: one dry run lists every ref; tags already merged into the remote's `HEAD` sit in the shadow, so they are not new; equal trees are skipped; past 50 changed pairs the push is uncomputable; cost row in Acceptance 5 |
| 7 | serious | Token and directory edges: a non-git folder, an empty `cwd` from the normalizer, `Computed in` naming the wrong folder, re-parsing prose for the token check, failing open on a `git show` error or an unreadable token | Adopted: no protected line outside a repository (`test-guard-publish.py:296-319` unchanged), `Computed in` names the push's resolved directory and also fires on an empty `cwd`, `main()` gets the lines as data, an unreadable token is refused, a missing `policy.json` is told apart from a git error; Acceptance 4 |
| 8 | minor | The push-alone sentence's casing differed between plan sections | Adopted: one wording, "Run git push as its own command so its prompt can name protected test changes." |
| 9 | minor | `demo/embed-src.py` embeds both guards, so `demo/check-inventory.py` fails until re-embedded | Adopted: section 5 and commit 3 |
| 10 | minor | The prompt probe was recorded only in an ignored plan | Adopted: `.agents/knowledge/research/2026-12-10-native-prompt-shows-hook-reason.md`, from the lead's own probe |
| 11 | minor | `guard-publish.py`'s functions are already past the size limits | Adopted: one context replaces four parameters of `judge` and `rule_script`; new work goes in helpers; the files' existing sizes stay out of scope |

Handoff `qa-verifier` (no executable evidence for a plan): answered at the
build, by Acceptance 1–8.

## Round 2 (2026-12-10), revision 2

Reviewer: `reviewer` persona on opus, read-only, with a spike of its own in
temporary folders (fixtures by `git clone`, every push a dry run). Artifact
sha256 `162b9d53…3173`. Conformance: no. One blocking, four serious, ten
minor, two ambiguities. Condensed by the lead; the dispositions are the
lead's. Of round 1's dispositions, it found 1, 6, 8, 9 and 10 closed, 4
closed with a narrower residual (finding 12 below), and 3, 5, 7 and 11 not
fully closed (findings 3, 4, 6, 13 and 14 below).

Disprove pass: not run, for the same reason as round 1: every finding is
adopted. Findings 1, 2 and 5 were reproduced by the reviewer; the lead
re-read the code behind finding 3 (`guard-publish.py:607-610`, `:652-655`,
`:664-667`, `:866-873`) and it holds.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | blocking | `git push -q`: git's dry run prints only `Done` with no ref line, so the prompt names no protected change (reproduced) | Adopted: revision 3 appends `--no-quiet` with the dry-run options, and exit 0 with no ref line and no `[up to date]` line is uncomputable; Acceptance 2 has `-q`, `--quiet`, `-uq` |
| 2 | serious | A stale branch under `--all` makes the dry run exit 1 after listing the accepted pairs; the plan called the whole push uncomputable, and the error names the random shadow path, so the mod's and the hook's lines differ and no token could match (reproduced) | Adopted: exit 0 or 1 with a `Done` line is parsed, a partly rejected push names its accepted refs, and every uncomputable reason is a fixed text with no shadow path; Acceptance 1 |
| 3 | serious | The nested loops (`npx -c`, `eval`, `xargs`, npm script name, pre and post) still stop at their first reason, so a later push is never recorded | Adopted: every one of those loops keeps walking (findings row F16); a refactor commit lands it first with no behaviour change; Acceptance 3 has a form of each with an earlier asking segment |
| 4 | serious | 480 characters of items wrap to 12 lines at 80 columns, past the prompt's 10-line cut, so the policy items and the closing sentence are cut first | Adopted: the budget is lines, not characters (the push sentence and the protected text within 9 lines at 68 columns), policy items first; Acceptance 6 runs the full-budget case live |
| 5 | serious | `git --exec-path=<dir> push` makes the guard's own dry run execute `<dir>/git-receive-pack` (reproduced) | Adopted: only `-C`, `--git-dir`, `--work-tree` and the ref-choosing `-c` keys apply; any other global is uncomputable; Acceptance 2 has `--exec-path` with a marker file |
| 6 | minor | `main()` and `emit()` had no stated channel for the protected lines | Adopted: one `judgment()` returns `(kind, reason, lines)`, which `decide()` wraps |
| 7 | minor | `refs/remotes/origin/HEAD` became a shadow branch, which `--mirror` reported deleted | Adopted: `<r>/HEAD` is skipped; Acceptance 1 |
| 8 | minor | `pushInsteadOf`, sha256 repositories and the scope of the fetch-refspec rule | Adopted: both URL rewrites map to the shadow, the shadow takes the repository's object format, and a remote with no shadow fails on `protocol.allow`, which scopes the rule to the remote git selects |
| 9 | minor | Options after `--` became refspecs; porcelain hashes are abbreviated | Adopted: the guard's options go before `--`; `-c core.abbrev=no` |
| 10 | minor | Three callers per push each pay the push pass; runs per day unstated | Adopted: `workflow_guard.py` calls a new `outward()` without the push pass; findings row F17 (25 pushes in 13 days, at most 4 a day); a 50-ref ceiling row |
| 11 | minor | Three readings of a `!` alias | Adopted the reviewer's reading: a shell alias whose body names `push` is asked as uncomputable; listed for the operator as stricter than the spec |
| 12 | minor | A sanctioned entry only on the pushed branch escaped `sanctioned_anywhere` | Adopted: each pair's old and new commits are read too; Acceptance 3 |
| 13 | minor | `judge` would still take 6 parameters | Adopted: `judge(text, ctx, here)`, with depth, remote host and earlier segments in the context |
| 14 | minor | Two citations off by one line; the missing-versus-error rule absent from section 2; "about 200" `verdict()` sites unconfirmed | Adopted: `.agents/breadcrumbs.md:225` and `:59`, the rule stated in `line()`, F13 says 78 literal calls |
| 15 | minor | A partial clone could fetch a blob from `git show` or `git diff` | Adopted: every guard git call in the new modules runs with `--no-lazy-fetch` |

Ambiguities: a `!` alias (finding 11); whether a dry-run push counts for the
push-alone rule (it does not: a dry run publishes nothing, and Acceptance 3
has `git commit -am x && git push --dry-run` not denied).
