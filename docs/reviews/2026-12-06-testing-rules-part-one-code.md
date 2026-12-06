# Code review: testing rules, part one

Scope: the shared settings reader (`9f943b0`) and three workloop lanes of run
`testing-rules` — the edit-time warning and quarantine (`warn-quarantine`,
`9f943b0..5be3f81`), the reddening check, churn report and cleanup playbook
(`redden-churn`, `9f943b0..6d6d555`), and the QA state fingerprint
(`qa-fingerprint`, `9f943b0..12d6a1a`). Design: part one of
`docs/notes/2026-12-06-testing-rules-spec.md`. Contract:
`.agents/playbooks/hostile-review.md`. Reviewer: `reviewer` persona on opus,
one reader over the whole wave, read-only.

## Round 1 (2026-12-06)

Conformance: no. No blocking finding; eleven serious, eight minor. The
findings are condensed by the lead; the dispositions are the lead's.

| # | Severity | Lane | Finding | Disposition |
|---|---|---|---|---|
| <a id="finding-1"></a>1 | serious | warn-quarantine, qa-fingerprint | Fallback exit codes swapped in `settings.json`: the fingerprint's PreToolUse falls back with 1, the warning's PostToolUse with 2; `test-hook-lookup.sh` and `test-export.sh` fail | Reopen both lanes |
| <a id="finding-2"></a>2 | serious | redden-churn | `lint-suite.py` reads `.agents/playbooks/test-cleanup.md` as an unlisted test | Lead: limit the predicate to script test files |
| <a id="finding-3"></a>3 | serious | warn-quarantine, qa-fingerprint | The demo page has no card for the two new hooks and claims 33 policies | Lead, after integration |
| <a id="finding-4"></a>4 | serious | qa-fingerprint | A PostToolUseFailure, or a dispatch with no closing hook, deletes the snapshot without comparing | Reopen: compare and close |
| <a id="finding-5"></a>5 | serious | qa-fingerprint | A snapshot whose cell's metadata lacks `toolUseId`, or whose cell dies silently, stays open until the 3-day prune | Reopen: keep `agentId` from the launch response; sweep ended cells as orphaned |
| <a id="finding-6"></a>6 | serious | shared reader | Malformed `sanctioned` shapes read as "no entries" or crash (`"tests": "t/a.sh"`, `depends_on: null`, an object); `./` globs never match | Lead: validate shapes, raise `Unreadable`, strip `./` |
| <a id="finding-7"></a>7 | serious | warn-quarantine | `rm -rf t`, `git rm -r t`, `mv t t2`, `rm t/*.sh`, `git checkout HEAD~1 -- t` warn nothing | Reopen: expand folder, pathspec and wildcard operands |
| <a id="finding-8"></a>8 | serious | warn-quarantine | `git reset --hard <ref>` reverting a sanctioned test warns nothing | Reopen: judge `ORIG_HEAD..HEAD` |
| <a id="finding-9"></a>9 | serious | redden-churn | Stale `__pycache__` from the unreverted run makes a same-size fix read `still passes` | Reopen: clean between runs, no bytecode |
| <a id="finding-10"></a>10 | minor | redden-churn | Error-text test applies to passing runs and non-Python templates | Reopen, folded |
| <a id="finding-11"></a>11 | minor | redden-churn | Tests run in the lead's environment, not `check-env.sh`'s | Reopen, folded |
| <a id="finding-12"></a>12 | minor | redden-churn | Churn parse assumes `a/` and `b/` prefixes | Reopen, folded |
| <a id="finding-13"></a>13 | minor | redden-churn | First-parent history hides rework inside merged lanes | Accept with a label on the report's first line |
| <a id="finding-14"></a>14 | minor | qa-fingerprint | The "two QA cells in one turn" test covers non-overlapping cells only | Reopen: rename, add the parallel case as the named gap |
| <a id="finding-15"></a>15 | minor | qa-fingerprint | A StopFailure closes the snapshot, but cells can recover | Reopen: report and rebaseline, keep the record |
| <a id="finding-16"></a>16 | minor | warn-quarantine | `cd t && rm a.sh`, `git -C t rm`, `checkout <ref> <path>`, `stash pop` unseen | Reopen, folded |
| <a id="finding-17"></a>17 | minor | redden-churn | The playbook plants bugs in the checkout | Reopen: plant in a scratch worktree |
| <a id="finding-18"></a>18 | minor | all | Size thresholds; a third copy of the check-list parser | Parser copy reopened (warn-quarantine); sizes deferred |
| <a id="finding-19"></a>19 | minor | qa-fingerprint | A stray `.agents/hooks/README.md` | Reopen: delete it |

Accepted deviations with no finding: unreadable `policy.json` warns on editor
tools only; a quarantined timeout counts as a quarantined fail; quarantine
loads only when `policy.json` exists; no per-satellite `inconclusive` pattern
(breadcrumb); `churn-report.py --as-of`; writes attributed to every covering
QA window (a spec-named gap); `quarantine.py` as the one owner of the check
list.

Ambiguities settled by the lead: two QA cells "in one turn" means cells whose
runs do not overlap, and the overlapping case is the named gap; "this
repository's runner honours quarantine" means `run-checks.py`, and CI, which
runs each check as its own step, does not (breadcrumb); Acceptance rows 5, 7
and 8 land in the lead's commits `b7382f9`, `f63321d`, `18dae1c`.

## Demo lane (2026-12-06)

<a id="demo"></a>A fourth lane, `demo`, adds the page cards for the two new hooks
and regenerates the source panels with `demo/embed-src.py`; it closes the
showcase-drift finding (finding-3). The two cards' prose is the lead's and
was read by the lead; everything else in the lane is generated. Accepted
without a separate reviewer: generated output, checked by
`demo/check-inventory.py` on the composed tree. Rendering was not checked:
the auto-mode classifier refused the local web server.
