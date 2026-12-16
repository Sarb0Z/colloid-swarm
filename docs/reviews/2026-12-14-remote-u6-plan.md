# Review Ledger: Unit 6 Plan and Runbook (`remote-u6`)

- **Date:** 2026-12-14
- **Artifacts reviewed:** `docs/notes/2026-12-14-remote-u6-plan.md`, `docs/notes/2026-12-08-remote-workflow-runbook.md` (Unit 6 section)
- **Base commit:** `2f0083f` (pre-implementation plan review)
- **Reviewer:** independent `reviewer` cell (`08793f26-e13a-467e-9673-20cb93b5f50c`)
- **Initial verdict:** `CONFORMANCE: no` (1 blocking, 6 serious, 4 minor)
- **Disposition:** All 11 findings adopted and folded into the plan and runbook prior to operator approval.

## Dispositions

| # | Severity / Class | Summary | Disposition | Folded in |
|---|---|---|---|---|
| 1 | blocking / data-integrity | Manifest verification accepted `OR backup` unconditionally, making `--verify` tautological even if union/diverged files were missing or corrupted | **Adopted** | Plan `u6-merge` strict verification + tamper tests; Runbook Step 3 #5 |
| 2 | serious / contract | `rsync -rt --no-links` and `--relative` fail on macOS `/usr/bin/rsync` (`openrsync`) | **Adopted** (confirmed via `/usr/bin/rsync --help`) | Plan F11, Step 5 (`-rtO`, `-R`, `--ignore-existing`), `/usr/bin/rsync` test row |
| 3 | serious / data-integrity | `copy`-target TOCTOU unguarded on both `--to` and `--from`; exit code on TOCTOU abort unspecified | **Adopted** | Plan Step 5 (`--to` re-check + `--ignore-existing` batch; `--from` `os.link` exclusive placement; non-zero exit + test rows) |
| 4 | serious / state | Partial-symlink state (1–5 of 6 linked) unhandled on rerun; non-atomic `rename` → `symlink` swap | **Adopted** | Plan `u6-merge` partial-symlink refusal + `RENAME_EXCHANGE`/`RENAME_SWAP` atomic swap + test row |
| 5 | serious / security | Missing `0700` permissions on transcript backup, diverged, and state dirs | **Adopted** | Plan `u6-merge` & `u6-move` (`0700` dirs, `0600` files, test assertions); Runbook Step 3 |
| 6 | serious / security | Missing local validation of remote `project_rel`/`rel` paths on `--from`; unmerged-server guard missed mispointed symlinks and non-dir `work/projects` | **Adopted** | Plan `conv_sync.py` boundary validators, Step 3 strengthened guard, negative test rows |
| 7 | serious / contract | `dev-sessions --json` missing `--host <H>` and `DEV_SESSIONS_HOSTS`; `dev_hosts.py` missing `allow_empty` / `ssh` / `home` checks and `PYTHONSAFEPATH=1` `sys.path` guard | **Adopted** | Plan `dev_hosts.py` & Step 2 (`--host <target.name> --json`, `DEV_SESSIONS_HOSTS`, `sys.path` prepend) |
| 8 | minor / data-integrity | `normalize_stream` chunk-boundary holdback, `re.sub` backslash escape + `ensure_ascii=False`, `.git` file worktrees & symlinks in `discover_projects` | **Adopted** | Plan `conv_sync.py` |
| 9 | minor / operability | Runbook Undo expected `<backup>/<acct>/sessions` even when empty; Step 2 missed cold-master `ssh contabo-ts true` note | **Adopted** | Plan `u6-merge` (snapshot all 4 `sessions` dirs unconditionally); Runbook Steps 2 & 3 |
| 10 | minor / cost | Missing loop bounds and subprocess timeouts; unmeasured "sub-5-second" claim; Python 3.9 lacks `hashlib.file_digest` | **Adopted** | Plan `u6-merge` & `u6-move` (loop bounds, explicit timeouts, C-level `bytes.replace` fast path, chunked SHA-256 fallback) |
| 11 | minor / structure | `classify_pair` planned with 5 parameters (> 4 threshold); F7 line citation `exchange-setup:150-175` instead of `150-170` | **Adopted** | Plan F7 (`150-170`) and `ClassifyContext` (3-param `classify_pair`) |

## Round 2 (2026-12-16, fix verification and restart changes)

- **Artifacts reviewed:** the plan (sha256 `95314094…6a62`) and the runbook's Unit 6 section (sha256 `967e3da8…f54f`), both gitignored notes, after the restart re-verified F1–F11 at `83fd8e0` and added the server-write gate the operator ruled for on 2026-12-16.
- **Reviewer:** independent `reviewer` cell (Opus), digests checked before and after.
- **Verdict:** `CONFORMANCE: no` (0 blocking, 2 serious, 14 minor).
- **Round-1 folds:** 1, 2, 3, 4, 5, 6, 9, 11 closed; 7, 8, 10 partly closed. Their remainders are round-2 findings 12, 14 and 13, and the residue of fold 1 (tamper test (b) must overwrite bytes in place) and of fold 3 (the `--to` upgrade window) is folded below.
- **Disprove pass:** finding 1 was run by the lead, not a QA cell: the dispatch guard refused a second writer while another session's writer is live in this checkout. The lead ran the real `guard-publish.py` against temporary `policy.json` variants in `$TMPDIR` (no command in a payload runs) and recorded every decision:

| Typed command (permission mode `default`) | Entry `.agents/iterm/server/apply` | Entry `iterm/server/apply` |
|---|---|---|
| `.agents/iterm/server/apply --check` | ask | ask |
| `<repo>/.agents/iterm/server/apply --check` | none | ask |
| `cd .agents/iterm/server && ./apply --check` | none | ask |
| `bash <repo>/.agents/iterm/server/apply` | none | ask |
| `move-conversations --to` / auto mode | ask / deny | ask / deny |
| `~/.local/bin/move-conversations --both`, `.agents/iterm/connect/move-conversations --to`, `python3 .agents/iterm/connect/move-conversations --to` | ask | ask |
| `move-conversations --both --dry-run` | none | none |
| `put notes.txt`, `.agents/iterm/connect/put notes.txt` | ask | ask |
| `cat .agents/iterm/connect/put`, `uv run pytest -k put` | none | none |
| `bash scripts/x.sh put` | ask | ask |

| # | Severity / Class | Summary | Disposition | Folded in |
|---|---|---|---|---|
| 1 | serious / authority | `.agents/iterm/server/apply` entry misses the absolute, `cd`, and `bash <abs>` forms (`cleaned_entries` strips the leading `.`) | **Adopted**; disprove pass `confirmed` (table above) | Plan item 6: entry `iterm/server/apply`, 15 firing rows, breadcrumb for the `lstrip("./")` defect |
| 2 | serious / intent | Gating `apply --check` departs from the operator's "previews run without asking", unraised | **Escalated**; operator ruled 2026-12-16: keep `apply --check` gated | Plan header (Grilling) and item 6 |
| 3 | minor / contract | `--check` count labels undefined; "identical" ambiguous per pair vs per path | **Adopted** | Plan `--check` labels; Acceptance 3; Runbook Step 2 |
| 4 | minor / operability | Agent `move-conversations --help` check is denied in auto mode | **Adopted** | Runbook Step 1 (operator runs it); item 6 (offline runs through the test suite) |
| 5 | minor / operability | Acceptance 5 probe `put /tmp/x` would send a file if the gate were off | **Adopted** | Acceptance 5 (`put /nonexistent/u6-gate-probe`) |
| 6 | minor / contract | Firing rows miss forms the plan claims; count wrong | **Adopted** | Item 6 (15 rows); Acceptance 5 |
| 7 | minor / authority | Bare `put` gates interpreter operands named `put` | **Accepted**: observed for `bash scripts/x.sh put`, not for `uv run pytest -k put`; pinned by a firing row | Item 6 |
| 8 | minor / authority | Server-side clone can run `merge-claude-history` locally | **Adopted** | Item 6 (bare `merge-claude-history` entry) |
| 9 | minor / operability | `--check` does not exercise `cp -al` / `renameat2` on Linux | **Adopted** | Seams row 1 and Runbook Step 3 precondition (green Ubuntu CI on the pushed commit) |
| 10 | minor / intent | `discover_projects` project set unstated | **Adopted** per Spec §8 (every folder present on both sides) | Plan `discover_projects`; test row for a non-git parent folder |
| 11 | minor / intent | Findings header stale; N; size-only "identical" | **Adopted** | Plan Findings header, F1, loop bound `N = 10,481` |
| 12 | minor / contract | `dev_hosts.py` tightens three loaders while claiming exact behavior | **Adopted** | Plan `dev_hosts.py` (declared tightening, per-tool error types, one rejection row per tool) |
| 13 | minor / cost | Inventory timeout never measured | **Adopted** | Runbook Step 4 (`time …`, stop near 180 s) |
| 14 | minor / data-integrity | Holdback wording can split a straddling match | **Adopted** | Plan `normalize_stream`; chunk-straddle test row |
| 15 | minor / authority | Exempt `--dry-run` primes SSH and runs remote reads | **Accepted**: inside the operator's preview ruling | Item 6 note |
| 16 | minor / structure | Edited files already over 300 lines | **Accepted**: pre-existing; `dev_hosts.py` shrinks three of them | — |

Plan review is capped at two rounds; no blocking finding remains, so the plan goes to the operator.
