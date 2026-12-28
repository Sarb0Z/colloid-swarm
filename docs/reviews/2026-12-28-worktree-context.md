# Hostile review: nested worktrees stop filling the context

One round over three commits: the added-line advisories read a nested worktree's file against its own HEAD, a workloop lane defaults to `.claude/worktrees/<run>--<lane>`, and `review-snapshot` follows it.

Covers: 7f405c84..417332c1

Reviewer: `reviewer` on opus (verbatim `.agents/playbooks/hostile-review.md` contract), on `7f405c84..5a3922f3`. CONFORMANCE: no (findings 1, 2 and 5). EFFECTS: none. Zero blocking, 1 serious, 8 minor. Fixes are folded into the commits they correct.

| # | Severity | Finding | Disprove | Disposition |
|---|---|---|---|---|
| 1 | serious | Run `a--b` lane `c` and run `a` lane `b--c` name one folder; `add-lane` adopts it, and `integrate` could erase the other run's work | confirmed by QA, both orders | Fix: a run, lane or cell name holding `--` is refused; row in `test-workloop.sh` |
| 2 | minor | A lane on a detached HEAD in `.claude/worktrees/` was healed as an ordinary worktree | — | Fix: `lane_folder` counts a detached `*--*` folder as a lane; row in `test-session-start.sh`. A lane whose branch was renamed is judged as an ordinary worktree, which goes only when nothing would be lost |
| 3 | minor | The one installed `review-snapshot` serves every repository, and three local checkouts ignore only `.agents/worktrees/` | — | Fix: it uses that folder where only that one is ignored; row in `test-review-snapshot.sh` |
| 4 | minor | "only step 5 removes the snapshot" is untrue in the new folder | — | Fix: "only" dropped |
| 5 | minor | `demo/demo.sh` names the old lane folder | — | Fix |
| 6 | minor | Two finished breadcrumbs still listed | — | Fix: deleted |
| 7 | minor | A run named `agent-…` puts lanes under the prefix that marks an isolated cell's worktree | — | Accept: theoretical; it needs a session launched at such a lane's root that starts a subagent, and Claude Code's own `agent-a<hex>` pattern matches no `<run>--<lane>` name |
| 8 | minor | Two unclear docstrings | — | Fix |
| 9 | minor | Touched files over 300 lines missing from debt entry `scaffold-files-over-size-limits` | — | Fix: added to the entry |

QA: `qa-verifier` ran 5 acceptance items on `5a3922f3` with real `workloop.py` runs and two live `claude -p` sessions. Four passed; the name clash failed (finding 1). A subagent that read a lane's file loaded no second root `CLAUDE.md` or unscoped rule, loaded the lane's own `apps/web/CLAUDE.md`, and loaded each scoped rule once; a session started in the lane loaded its root instructions. `.agents/redden.py 7f405c84` reddened all five changed test files.

Rerun on `417332c1`: 4 of 4 passed. Both clash orders are refused with the first lane and the state file intact, single-hyphen names still work, a detached lane is named and kept, and `review-snapshot` picks the ignored folder.
