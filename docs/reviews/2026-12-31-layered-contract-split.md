# Hostile review — layered contract split (Fusion A)

Covers: db1b3434..244300c6

## Plan reviews (pre-implementation)

- **Round 1 (`b80bc272`):** 9 findings (1 blocking, 5 serious, 3 minor) — all 9 adopted into Revision 2 (added `conduct.md`/`communication.md` to `owed.critical_paths` and Critical stakes lists; kept `test-agy.sh` schema-only and `lint-contract.py` warning-only; added `!AGENTS.md` cross-file resurrection check and satellite `overrides.txt` migration; proved live in `agy 1.6.7` that `.agents/AGENTS.md` always loads unconditionally and included it in always-on sizing; replaced confounded QA probes; kept root footer line 163 in `AGENTS.md`; extracted shared frontmatter helper).
- **Round 2 (`a7ea37da`):** 5 findings (3 serious, 2 minor) — all 5 adopted into Revision 3 approved by the operator (unconfounded `Open rulings` / `Labels` Acceptance #3 probes; `## Sync` step for satellite `owed.critical_paths`; loud `FrontmatterError` + frontmatterless rule inclusion in `lint-contract.py`; extracted `.agents/test-rule-frontmatter.py` registered in `check-all.sh` and `check-schedule.json`; updated remaining doc pointers).

## Code review (Round 1 on `db1b3434..1cc51f14`, folded in `244300c6`)

Reviewer: independent `reviewer` subagent (`1a9a9eb7-796c-45b7-83ea-2b7c5464baf9`).
Verdict on `1cc51f14`: `CONFORMANCE: no` (0 blocking, 2 serious, 6 minor). All serious and actionable minor findings addressed in `244300c6`:

1. **Serious — Malformed closed frontmatter and no-`paths:` rules in `rule_frontmatter.py` / `lint-contract.py`**
   - Disposition: **Adopted in `244300c6`.** Wrapped `(OSError, UnicodeDecodeError)` in `FrontmatterError`, rejected malformed non-colon lines, orphan list items, block scalars (`|`/`>`), and trailing `#` comments in `parse()`, made `is_always_on()` return `True` for any rule omitting `paths:`, and added firing tests in `test-lint-contract.py` and `test-rule-frontmatter.py`.
2. **Serious — `.agents/export/README.md` `## Verify in the target` omitted `python3 .agents/test-rule-frontmatter.py`**
   - Disposition: **Adopted in `244300c6`.** Added `python3 .agents/test-rule-frontmatter.py` beside `.agents/test-agy.sh`.
3. **Minor — Stale `AGENTS.md §External actions` / `§Verify with user` references in docs and hook comments**
   - Disposition: **Partially adopted in `244300c6` / partially declined with evidence.** Updated docs/comments in `claude/README.md`, `install-device-policy.sh`, `stop-investigate.sh`, and `test-stop-investigate.sh`; declined runtime guard message edits in `guard-publish.py`, `guard-publish.sh`, and `hosted-scripts.py` per approved Revision 2/3 plan (root `AGENTS.md` anchor at line 97 states both conventions and points directly to `.agents/rules/conduct.md`, keeping guard tests stable).
4. **Minor — `report_sizes` >40 lines and `items[1:]` assumption when `AGENTS.md` is missing**
   - Disposition: **Adopted in `244300c6`.** Extracted `_collect_always_on_sizes()`, consolidated `policy.json` read into `_policy_budgets()`, and switched to `if rel == ROOT` checks.
5. **Minor — `style_body_bytes` duplicated `output_style.body()`**
   - Disposition: **Adopted in `244300c6`.** Reused `output_style.body()` in `lint-contract.py` and copied `output_style.py` in `test-lint-contract.py` fixtures.
6. **Minor — Missing `rules directory has rule files` guard in `test-rule-frontmatter.py`**
   - Disposition: **Adopted in `244300c6`.** Restored non-empty rules-directory assertion.
7. **Minor — Stale "scoped rules" / "Path or stack rule" wording in `test-agy.sh` and `.agents/AGENTS.md`**
   - Disposition: **Adopted in `244300c6`.** Updated both files.
8. **Minor — Pre-existing 5-parameter `fixture()` helper in `test-lint-contract.py`**
   - Disposition: **Accepted** (pre-existing test helper signature, no behavioral defect).

## Verification summary on `244300c6`

- `python3 .agents/lint-contract.py`: `AGENTS.md 15748/24000 bytes`, `always-on total 36614/56000 bytes (5 files)`, `39 pinned phrases hold`.
- `.agents/suite.sh`: 103/103 checks passed on `1cc51f14`, incremental rerun verified on final tree.
- `python3 .agents/redden.py db1b3434`: `test-lint-contract.py` reddened against `db1b3434`.
- Fresh headless QA (logged in `.agents/knowledge/research/2026-11-10-contract-wording-in-fresh-sessions.md`): 2/2 Claude Opus 5.6 + 2/2 `agy 1.6.7` on unconfounded `conduct.md` (`Decision 1 of 2` / `Decision 2 of 2`) and `communication.md` (`Labels`, zero standalone `F1`/`F2`).
- Exported-kit satellite simulation (+8 KB `AGENTS.md`, +8 KB `.agents/rules/my-app.md`): all 5 scaffold checks green with zero warnings (`23718/24000` B root, `51996/56000` B total) and both canaries loaded in live `agy 1.6.7`.
