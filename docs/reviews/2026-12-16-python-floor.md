# Code Review: Python 3.14+ Adapter Floor (`python-floor.sh`)

Covers: 296992d..4a33819

## Scope

- `.agents/hooks/lib/python-floor.sh`: pure-bash `python3 -V` floor check (`>= 3.14`), probing `${COLLOID_PYTHON_PROBE-/opt/homebrew/bin/python3}` (absolute paths only), re-verifying bare `python3` on the resulting `PATH`, and failing closed (`exit 2`) with found/probed version diagnostic.
- `.agents/claude/adapter.sh`, `.agents/codex/adapter.sh`, `.kimi/hooks/adapter.sh`: fail-closed bootstrap guard (`! -f || ! -r` → `exit 2`) sourcing `$repo/.agents/hooks/lib/python-floor.sh` before any `python3` invocation.
- `.python-version`: pinned to `3.14` (matching CI).
- `.agents/test-python-floor.sh` + `.agents/check-all.sh` + `.agents/check-schedule.json` + 13 adapter fixture tests updated to copy `python-floor.sh` + `demo/scaffold-showcase*.html` embeds refreshed (`2962170` also picked up `296992d`'s `.agents/debt-log.md` embed panel).

## Review Round 1 & Dispositions

Reviewed independently over `296992d..2962170` by `reviewer` (`7361ceb8-2c8a-4de9-9192-6429d6c29d7a`) under `.agents/playbooks/hostile-review.md` (0 blocking code defects, 0 serious code defects, 1 blocking verification handoff, 7 minor findings):

1. **[blocking / verification] Pending `.agents/suite.sh`, `qa-verifier`, and `test-keychain-notice.sh` rerun** — **Adopted & verified.** Completed full `.agents/suite.sh` on amended `4a33819` (100 of 100 checks passed, 0 skipped, including `test-keychain-notice.sh` in 43.1 s and `test-python-floor.sh` in 7.1 s) and post-fix `qa-verifier` (`5754e3ce-966b-49a0-9029-f01c7c26e248`, 9/9 scenarios PASS including direct live Claude/Codex probes and Kimi-absent exported copy).
2. **[minor / security] `python-floor.sh:26` relative probe & `dirname` subshell** — **Adopted & folded into `4a33819`.** Required absolute probe path (`== /*`), replaced `dirname` with pure-bash `${_colloid_py_probe%/*}`, exported `PATH` cleanly, and added Case 2c rejecting `./python3` in `test-python-floor.sh`.
3. **[minor / operability] `python-floor.sh:34` hide `< 3.14` probed version** — **Adopted & folded into `4a33819`.** Diagnostic now reports both initial and probed versions when they differ; added Case 2c assertion for `3.13.4` probe.
4. **[minor / test-correctness] `test-python-floor.sh:73` redirection order** — **Adopted & folded into `4a33819`.** Swapped to `python3 -V >"$dir/.dummy-ran" 2>&1`.
5. **[minor / structure] `test-python-floor.sh:92` `run_case` 5 parameters** — **Adopted & folded into `4a33819`.** Reduced to 3–4 positional parameters (unset `COLLOID_PYTHON_PROBE` when `$# -lt 4`).
6. **[minor / structure] 3-way bootstrap guard & `! -r` without `! -f`** — **Tightened & accepted in `4a33819`.** Tightened all 3 adapters to `! -f ... || ! -r ...`; accepted the irreducible 5-line bootstrap guard across the 3 host entrypoints.
7. **[minor / docs] Showcase prose line counts** — **Deferred** under existing `debt: showcase-prose-unchecked` (`.agents/debt-log.md:130`).
8. **[minor / contract] `Covers:` base SHA** — **Adopted.** Recorded `Covers: 296992d..4a33819` (excluding unrelated Unit 6 ledger commit `296992d`).

## Verification Evidence

- `.agents/redden.py 9183fb2` on `2962170`: `reddened .agents/test-python-floor.sh`.
- `.agents/suite.sh` on `4a33819`: **100 of 100 checks passed** (0 skipped, 918.0 s).
- Independent `qa-verifier` on `4a33819`: **PASS** across all 7 cases of `test-python-floor.sh`, live Claude/Codex adapter probes, Kimi-absent exported copy, `lint-suite.py`, `check-layout.py`, `demo/check-inventory.py`, `test-hook-lookup.sh`, and `test-codex.sh`.
