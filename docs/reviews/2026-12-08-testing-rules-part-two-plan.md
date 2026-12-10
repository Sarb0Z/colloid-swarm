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
