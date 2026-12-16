# Code Review: Simplify Non-Active Host Tooling (Keep Claude Code, `agy`, and Grok)

Covers: 409c763..d50e7199

## Scope

- **`120cddc` (`chore(scaffold): retire Codex, Kimi, OpenCode, and Copilot adapters and add HOSTS.md`)**: Deleted `.agents/codex/`, `.codex/`, `.agents/mcp_codex.py`, `.agents/test-codex.sh`, `.kimi/`, `.opencode/`, `.agents/opencode/`, `.agents/mcp_opencode.py`, `.agents/test-opencode.sh`, `.github/copilot-instructions.md`, `.github/instructions/`, `.github/lsp.json`, `.agents/lsp.json`, and `.github/agent-behavior-standards.md`. Created `.agents/HOSTS.md` mapping retired hosts to `.agents/` canonical sources and commit `409c763`. Simplified `mcp.py`, `mcp_hosts.py` (`HOSTS = ("claude", "agy")`, strict `RETIRED` rejection), `mcp.json`, `check-layout.py`, `sources-matcher.py`, `export-scaffold.py`, `lint-contract.py`, `check-all.sh`, `check-schedule.json`, `policy.json`, `.gitignore`, `export/gitignore-fragment`, `check-env.sh`, `run-checks.py`, shared hook policies/libraries, `debt-log.md`, `.agents/AGENTS.md`, tests, and demo source embeds.
- **`878756e` (`docs(scaffold): strip applyTo frontmatter and align docs, skills, and demo with active hosts`)**: Removed `applyTo:` frontmatter from all 39 canonical markdown files (retaining `paths:` for Claude Code and `trigger: glob`/`globs:` for `agy`); updated root `README.md`, `.agents/README.md`, `.agents/export/README.md`, active skills, `genomes.md`, `demo/demo.sh`, `demo/README.md`, and `demo/scaffold-showcase*.html`.
- **`d50e7199` (`fix(scaffold): restore sources-ledger, genome-inject, and persona tests and fix HOSTS.md`)**: Restored active Claude/carrier tests previously housed in `test-codex.sh` into `.agents/test-sources-ledger.sh` and addressed all Round 1 review findings.

## Review Round 1 & Dispositions

Reviewed independently over `409c763..878756e` by `reviewer` (`f421a8e3-b170-4679-9ef0-bf29fdabcd5f`) under `.agents/playbooks/hostile-review.md` (`CONFORMANCE: no`; 1 blocking, 1 serious, 5 minor findings):

1. **[blocking / contract] Deleted `test-codex.sh` held the sole tests for `sources-capture.sh`/`sources-ledger.py`, `genome-inject.sh`, and canonical persona Claude model pins** — **Adopted & fixed in `d50e7199`.** Extracted all `sources-ledger.py` unit/redaction/failure tests, Claude-adapter `sources-capture.sh` firing tests, canonical persona Claude `model:` pin assertions, and `# colloid-only` Claude-adapter `genome-inject.sh` firing tests into `.agents/test-sources-ledger.sh`; wired into `.agents/check-all.sh` and `.agents/check-schedule.json`; cleared resolved local breadcrumbs.
2. **[serious / contract] `.agents/HOSTS.md` claimed `agy` hooks and cited gitignored generated paths (`.kimi-code/`, `.opencode/`) under `409c763`** — **Adopted & fixed in `d50e7199`.** Removed `hooks` from `agy`'s row and updated revival paths to tracked `409c763` sources (`.kimi/`, `_kimi_config` in `.agents/mcp.py`, `.agents/opencode/`, `.agents/mcp_opencode.py`, `.agents/test-opencode.sh`).
3. **[minor / contract] `.agents/AGENTS.md` omitted `.agents/claude/settings.json` from `mcp_agy.py`'s source list** — **Adopted & fixed in `d50e7199`.** Restored `.agents/claude/settings.json` to `.agents/AGENTS.md:17`.
4. **[minor / state] `mcp_hosts.validate` emitted duplicate retired+unknown errors and fell into `set(hosts)` on non-list input under collecting callbacks** — **Adopted & fixed in `d50e7199`.** Added `return` after non-list check and subtracted `set(RETIRED)` from `unknown`; added collecting-callback coverage in `.agents/test-mcp.sh`.
5. **[minor / contract] Residual retired-host prose in `demo/README.md`, `.agents/mutagen.sh`, `.agents/claude/device/build.py`, and `.agents/skills/market-researcher/AGENTS.md`** — **Adopted & fixed in `d50e7199`** and refreshed demo embeds.
6. **[minor / operability] Independent QA had not directly run `test-session-start.sh`, `test-session-end.sh`, or `demo/demo.sh`** — **Addressed.** Post-fix `qa-verifier` (`8dae590a-6843-4216-abf4-55b28f16a983`) ran live `bash demo/demo.sh` (exit 0) plus all `d50e7199` checks; confirmed subagent sandbox blocks `/bin/ps` for `test-session-start.sh` and `test-session-end.sh` (both passed in the unsandboxed `.agents/suite.sh --again` run on `878756e`, untouched by `d50e7199`).
7. **[minor / structure] Pre-existing size/complexity threshold crossings in modified files** — **Deferred** per reviewer recommendation (all modified files shrank; zero new crossings introduced).

## Review Round 2

Re-reviewed independently over `409c763..d50e7199` by `reviewer` (`f421a8e3-b170-4679-9ef0-bf29fdabcd5f`): **`CONFORMANCE: yes`**, **`FINDINGS: none`**.

## Verification Evidence

- **Full carrier suite (`.agents/suite.sh --again` on `878756e`):** 99 of 99 checks passed (0 failures, 0 skips, 439.4 s).
- **Redden check (`python3 .agents/redden.py 409c763` on `878756e`):** exited 0 (`reddened .agents/test-mcp.sh`, `inconclusive .agents/test-browser-sync.py` due to `409c763`'s `mcp_codex` import, remaining 17 modified test files still pass on both sides).
- **Post-fix narrow verification on `d50e7199`:** `.agents/test-sources-ledger.sh`, `.agents/test-mcp.sh`, `.agents/test-export.sh`, `.agents/test-device-policy.sh`, `.agents/test-showcase.sh`, `.agents/test-agy.sh`, `lint-suite.py` (100 checks, 102 test files reached), `demo/check-inventory.py`, `check-layout.py` (90 scaffold links valid), `lint-contract.py` (23500/24000 bytes, 31 pinned phrases hold), and `.agents/lint-skills.sh` (37 clean) all exited 0.
- **Independent QA (`76398aa5-7097-4ce3-8a6d-8acee4baedf0` on `878756e` + `8dae590a-6843-4216-abf4-55b28f16a983` on `d50e7199`):** PASS across A1–A5, A7, live `bash demo/demo.sh`, fresh exported kit `.agents/test-sources-ledger.sh` (`GENOME_COUNT=0`, `COLLOID_ONLY_COUNT=0`), `mcp_hosts.validate` single-error probes, and `409c763` path verification for `.agents/HOSTS.md`.
