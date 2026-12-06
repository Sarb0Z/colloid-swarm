# Hostile review: testing rules spec

Artifact: `docs/notes/2026-12-06-testing-rules-spec.md` (local, ignored).
Contract: `.agents/playbooks/hostile-review.md`. Reviewer: `reviewer` persona
on opus, read-only.

## Round 1 (2026-12-06), revision 1

Conformance: no. One blocking, twelve serious, four minor findings, and two
ambiguities. The findings below are condensed by the lead; the dispositions
are the lead's.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | blocking | The agent can approve its own protected change: the refusal printed `protected_tests.py approve`, and the ledger was agent-writable | Fixed: the approval record is removed; the push dialog the operator already answers is the approval (section 3) |
| 2 | serious | Any historical approval matched, so a revert to an old approved version passed; no path key, no deletion state | Fixed by the same redesign; Acceptance 3 covers a revert and a deletion |
| 3 | serious | Findings row 18 was false: export drops `policy.json` and `.githooks/pre-push` | Fixed: findings row 10; the push line lives in `guard-publish`, which needs no pre-push hook; section 9 gives the satellite step |
| 4 | serious | "The remote is the last approved state" fails for PR merges, other clones, new branches, force pushes | Fixed: section 3 defines the range for a new branch and a force push; changes made off this scaffold are open decision 2's accepted gap |
| 5 | serious | The mod gives no dialog over 600 characters, so most edits are denied in auto mode | Taken to the operator as open decision 1, with edit-time as a brake and the push as the approval recommended |
| 6 | serious | An ask approved in a prompting mode wrote no record, so a second approval was needed | Fixed: no record exists |
| 7 | serious | Deletion and rename through the shell went unguarded, against "asks before any edit, deletion or rename" | Fixed: section 4 adds the Bash clause; Acceptance 1 covers it |
| 8 | serious | The runner (`owed.suite`, `check-all.sh`, `run-checks.py`) was unprotected | Fixed: `depends_on` lists them; `owed.suite` is a protected key |
| 9 | serious | Dropped clauses: the end-to-end check, candidates at the feedback checkpoint, a property as candidate, a failing disposable test not a veto | Fixed: section 1 is a table of every clause and where it lands |
| 10 | serious | The fingerprint's comparison could not reach the lead, missed deaths and generic QA cells, had no path scope or bound | Fixed: section 7 (snapshot by `agent_id`, StopFailure, orphan report at the lead's next prompt, QA dispatch marker, absolute paths, bounds) |
| 11 | serious | The reddening check misclassified tests by glob, deleted added modules, ran changed tests | Fixed: `tests.files`, only added tests, added files stay, "inconclusive" |
| 12 | serious | Lane worktree paths did not match the globs | Fixed: section 2 reads the file's own tree; Acceptance 1 has a lane case |
| 13 | serious | No fail-closed rule for an unparseable `policy.json` | Fixed: section 2; Acceptance 2 |
| 14 | minor | Findings row on SubagentStart fields understated | Fixed: findings row 11 |
| 15 | minor | Quarantine expiry day, stale suite pass, path-to-line match | Fixed: section 6 |
| 16 | minor | Churn fixture had no 14-day value or detectors | Fixed: Acceptance 8, section 8 |
| 17 | minor | `OBSTACLES MET:` styling and no Acceptance row | Fixed: section 7, Acceptance 7 |

Ambiguities: the `tests.sanctioned` example read as shipping a sanctioned
test (it now ships empty); approval matching by blob or path (removed with the
record).

## Round 2 (2026-12-06), revision 2

Conformance: no. One blocking, nine serious, seven minor. Condensed by the
lead; the redesign's foundations went to the operator before revision 3.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | blocking | The push line follows HEAD, not the refs pushed: `git push origin lane-x` from main, `feature:main`, `--all`, `git -C`, aliases, scripts and `gh api` writes carry protected changes unnamed | To the operator: the approval model |
| 2 | serious | Approval-by-push amends `sanctioned-tests-hook-guarded` (nothing refuses) without saying so; `!` pushes, other machines and GitHub merges show no line | To the operator: the approval model |
| 3 | serious | Option B was rejected on an adversarial standard A also fails (the publish token is forgeable; `hooks.guard_publish.enabled` in the agent-writable `config.json` turns the line off) | To the operator: one threat model stated for both |
| 4 | serious | That Claude Code's native prompt shows an ask's reason is unprobed | Probe before build |
| 5 | serious | At push, the protected set must be the union of both sides' `policy.json` | Revision 3 |
| 6 | serious | A global `depends_on` guards `check-all.sh` with nothing sanctioned (31 commits in 60 days); the ruling attaches dependencies to each entry | Revision 3: per entry |
| 7 | serious | Fail-closed on an unparseable `policy.json` locks the session in auto mode and has no fallback globs | Revision 3 |
| 8 | serious | Decision 1's option B rested on a false premise: the mod never sees Edit or Write at all | To the operator, corrected |
| 9 | serious | The don't-write list in `testing.md` is not loaded when the decision is made | Revision 3: a compressed list at the root |
| 10 | serious | The QA marker collides with `READ-ONLY`/`NOTES-ONLY` openers and no contract line tells the lead to add it | Revision 3 |
| 11–17 (minor) | minor | `tests.files` misses `test-*.py` and has no exclude; `{name}` placeholder; quarantine field in `suite-pass`; mutation output contract; missing Acceptance rows; the mod's cwd; fingerprint over-limit reporting | Revision 3 |

## Round 3 (2026-12-06), revision 3

Conformance: no. One blocking, nine serious, seven minor. Condensed by the
lead. The blocking finding is the third round in which the push line computes
other commits than git sends, so its shape went to the operator.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | blocking | The guard judges the push before anything on the command line runs, so `git commit … && git push`, `merge && push`, `xargs git push` and env-prefixed pushes name nothing | To the operator: a push carrying commits made on the same command line |
| 2 | serious | Only the first segment's reason is returned, so a second push on one line is never computed | Revision 4: every push segment's line is collected |
| 3 | serious | A dry run contacts the remote inside a hook with no timeout, twice in auto mode | Revision 4: computed locally, no dry run (local refs and remote-tracking refs) |
| 4 | serious | `git_verb` resolves no alias; `alias.p=push` gets no ask at all | Revision 4: push recognition resolves `alias.<verb>` |
| 5 | serious | Porcelain output was confused with pre-push stdin; flags not passed | Moot with local computation; refspec forms listed |
| 6 | serious | An absent `policy.json` was treated as a failed read; two statements of the unparseable case | Revision 4: absent means no entries; one statement |
| 7 | serious | SubagentStart carries no dispatch prompt, so a generic QA cell's marker is unreadable there | Revision 4: marker read at the Agent call |
| 8 | serious | A running background QA cell would be reported "uncompared" on every lead action; final stop indistinguishable | Revision 4: open, compared, closed, orphaned |
| 9 | serious | 390 of 441 test-file commits in 60 days modified an existing file, so checking only added files misses most regression tests | Revision 4: changed files run too, reported for the lead to judge |
| 10 | serious | A changed helper the new test needs is reverted, so a vacuous test "reddens" | Revision 4: `tests.support` globs stay; inconclusive defined per runner |
| 11–17 (minor), round 3 | minor | The mod's cwd; probe fallbacks; `--receive-pack`; `-n --no-dry-run`; missing Acceptance rows; one schema for `tests`; findings citations | Revision 4 |

## Round 4 (2026-12-06), revision 4

Conformance: no. No blocking finding; eleven serious (nine in part one, two
in part two), nine minor. Condensed by the lead. With no blocking finding the
serious and minor fixes fold into revision 5 without a new round.

| # | Severity | Part | Finding | Disposition |
|---|---|---|---|---|
| 1 | serious | one | `tests.files` missed 34 test files (`*.test.ts`, `test_*.py`, two runners) | Folded: globs, exclude, `no run template` line |
| 2 | serious | one | The reddening check never ran a test unreverted, so a broken test read as reddened | Folded: `fails before revert`; dependency folders linked |
| 3 | serious | one | The QA snapshot's binding at SubagentStart cannot work (no metadata yet) | Folded: keyed by the Agent call's `tool_use_id`, resolved at stop events |
| 4 | serious | one | Absent `tests.files` gave silent negatives | Folded: scripts exit 2 with "not configured" |
| 5 | serious | one | Empty `qa.state_paths` fingerprinted nothing silently | Folded: reported as a coverage gap at each dispatch |
| 6 | serious | one | The root carried the lists without the order of preference, a form the ruling declined | Folded: one sentence at the root |
| 7 | serious | one | Mutation score scoped to files, not changed lines | Folded: `{ranges}` |
| 8 | serious | one | An agent could quarantine any failing check to green | Folded: honoured only for sanctioned tests; every `tests` key change warns |
| 9 | serious | one | Part one's text described the push approval part two builds | Folded: part one says the agent names the change; the push sentence lands with part two |
| 10 | serious | two | The push-on-its-own deny list missed non-git programs that commit | Folded: an allow-list (read-only git verbs and pushes) |
| 11 | serious | two | Two pushes on one line contradicted the rule | Folded: a push may precede a push |
| 12–20 | minor | both | Snapshot state edges; hashing cost; churn window and baseline; vacuous acceptance rows; shell forms; quarantine granularity; file-level reddening gap; commit-message rule placement; `fetch` before push and the prompt probe's fallback | Folded; the prompt probe's failure goes to the operator |
