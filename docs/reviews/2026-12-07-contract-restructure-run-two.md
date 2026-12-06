# Code review: contract restructure, run two

Scope: workloop run `workflow-guard-on`, one writer on `main`. It registers the workflow guard on Claude Code, so a main session's first write, push, publish or destructive command is refused until its stated workflow's skill and that skill's requirements are loaded. Design: revision 3 of `docs/notes/2026-12-06-contract-restructure-spec.md`, run two (Sequence step 2), with run one's review findings 3 and 6 to 9. Contract: `.agents/playbooks/hostile-review.md`. Reviewer: `reviewer` persona on opus, one reader over the six lane commits at `121ed26`, read-only.

Covers: b00b761..121ed26

The lane's commits in that range are `7b72ba4`, `5e3062c`, `ed4ffbf`, `e4460c4`, `8198ead` and `04f27dd`. The other commits there (`2aae6ec`, `10986bc`, `ca850e9`, `5f3aed4`, `6a3dcfa`, `121ed26`) are another session's Claudism cleanup, outside this review. After the reviewed tip, that session's `28d2b6f` rewrote prose in the root `AGENTS.md`, a lane path; the lead read its diff: the workflow table the guard reads and the load rule are unchanged, and `lint-contract.py` holds all 22 pins.

## Round 1 (2026-12-07)

Conformance: yes. Every code item of the spec's run-two list is in the six commits. No blocking or serious finding; seven minor. The dispositions are the lead's.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| <a id="finding-1"></a>1 | minor | `lint-skills.sh` allowed a space before the `metadata` or `requires` colon, a form the guard reads as no requirement (reproduced) | Fixed in `8f935df`: the lint fails both forms, with two test forms; the old lint passed them |
| <a id="finding-2"></a>2 | minor | The not-JSON and missing-skill cases checked only the verdict, not the stderr report (reproduced: no-op `print` stayed green) | Fixed in `d3622bc`: `REPORTED` names each case's report; with the not-JSON report removed, both its checks fail |
| <a id="finding-3"></a>3 | minor | A root with no readable table raised before `sweep()`, so its `.told` markers were never deleted | Fixed in `d3622bc`: the sweep runs before the root is read |
| <a id="finding-4"></a>4 | minor | A missing library or a failed normalizer fails open with a stderr line only | Deferred to `breadcrumbs.md`: both need a broken checkout |
| <a id="finding-5"></a>5 | minor | The row-type comment omitted `attachment` | Fixed in `d3622bc` |
| <a id="finding-6"></a>6 | minor | `scope()` lacked its `debt: workflow-guard-shell-writes` marker | Fixed in `d3622bc` |
| <a id="finding-7"></a>7 | minor | `.agents/claude/README.md` omits the new normalizer branch, as it already omitted four others | Deferred to `breadcrumbs.md` |

A second reader (`reviewer` on opus, read-only) checked the fix commits at `bde830a`, because the controller refused the accept once the lane moved past `121ed26`. Under this contract minor fixes fold in and advance the tip without a new round, so its findings continue this round's table.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| <a id="finding-8"></a>8 | serious | `d3622bc` changed `workflow_guard.py` without rebuilding the showcase, so `demo/check-inventory.py` and the suite fail (reproduced) | Fixed in `12a24c8`: panels rebuilt from a clean export of HEAD; check-inventory passes. The recurring class (any edit to a quoted file stales the page) is in `breadcrumbs.md` |
| <a id="finding-9"></a>9 | minor | Nothing tests the sweep running before the root read (reproduced: moving it back stays green) | Fixed in `b12720e`: a root with no table allows the call and sweeps a 7.1-day `.told` marker; with the sweep moved back, that check fails |
| <a id="finding-10"></a>10 | minor | A quoted `"requires":` key passes the lint while the guard reads no requirement; finding 1 again with another spelling | Fixed in `cf8aefe`: the lint matches a quoted key, and where the checkout ships the guard it loads `requirements()` and fails on any disagreement, so the format has one owner |
| <a id="finding-11"></a>11 | minor | A renamed case would drop its `REPORTED` check silently | Fixed in `b12720e`: every `REPORTED` key must name a case |

Tip after the folded fixes: `12a24c8`.

The size limits the reviewer listed (`workflow_guard.py` 558 lines, `normalize()` 255 lines, the normalizer's per-policy field branches) stand as run one accepted them (run one, finding 10).

Disprove pass: no blocking or serious finding from inspection, so none went to a QA cell. Findings 1 and 2 were reproduced by command; finding 3 by a fresh session whose state folder held only the `.told` marker.

## QA

- `qa-verifier` (sonnet) at `121ed26`, fresh sessions in clones under `$TMPDIR`: 6 of 6 pass. Build with nothing loaded: the edit is refused, naming both skills and their `SKILL.md` paths (the spec's "naming each missing skill and its path", §3). Build following the contract: `workflow-build`, a refusal naming only `implement-and-test`, then the edit. No `Workflow:` line: refused. Ship with nothing loaded: the push is refused and the remote gains no branch. Answer: reads only, no refusal. `hooks.workflow_guard.enabled: false`: the edit is made.
- The writer's fresh sessions on opus: Build, Fix and Answer pass twice each. Ship loaded its skill before the push both times; its rollback stop was not reached, because the operator's user-level `Bash(git push:*)` ask rule refused the dry push (breadcrumb filed). Unverified.
- The same six cases rerun at `50c0793` and at `ce97b4b`, after the review fixes and the test-codex fix moved the tip: 6 of 6 each time.
- Acceptance 6's remaining items, `qa-verifier` at `bb9f53d` with opus sessions in `$TMPDIR` clones: a writer's `workloop.py brief` carries the `implement-and-test` body and a reviewer's does not; a fresh `implementer` dispatch holds the body as an `isMeta` row before its first edit, which also shows a persona's `skills:` injects the whole body; Build sessions grepped callers before editing (2 of 2) and added no getter test (0 of 2); open-gate sessions ended with the `needs_confirmation:` line (2 of 2). Fix's second candidate cause appeared 0 of 2, within the recorded one-in-five prior. A `/workflow-build` load survives `/compact` only as a summary of its steps (one run; whether the summary holds the workflow is unverified). One Fix session wrote before loading its skills, and the guard sent it back to load them.
- Measured: about 790 in-scope calls a day (1,656 transcripts, 2026-11-30 to 12-07); a warm write 181 ms through the adapter, 37 ms in the reviewer's run; an unloaded `git push` about 6.5 s, from `guard-publish.py`'s push review line (breadcrumb filed).

## Integration

- The full check list on `04f27dd` failed three checks outside the lane. `test-agy.sh` failed because `test-codex.sh` wrote the real agy manifest through a link: fixed in `ea57306`. `lint-breadcrumbs.py` failed on 21 over-length entries in the ignored ledger: trimmed. `test-agent-rates.sh` read 99 tok/s for 100 under load: its fixture read the clock once per stamp, stretching a 2 s reply; fixed in `bde830a` with one reading per fixture call.
- Land's verify at `50c0793` failed `test-codex.sh`: `ea57306` copied `.agents/plugins`, which `mcp.py` generates and git does not track, so the clean verify worktree had none. The main checkout's pre-check passed on it. Fixed in `ce97b4b`: the fixture gets an empty `plugins/` of its own; the test passes in the main checkout (its plugin files unchanged) and in a `git archive` export.
