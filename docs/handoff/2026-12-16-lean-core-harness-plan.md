# Handoff & Plan: Lean-Core Harness Trim (Approved Draft 3)

Workflow: Scaffold · Stakes: Critical (implementation edits guard/gate hooks, root `AGENTS.md`, workflow skills, `.agents/playbooks/hostile-review.md`, and local `.agents/decisions.md`).

## Objective

Trim low-value hook noise and excessive Critical-path ceremony from the scaffold harness while preserving every high-value guard proven to catch real failures across the fleet. Guided by the principle of light guidelines backed by surgical rails — keeping silent, high-precision gates and fixing the noisy bugs that account for ~95% of observed hook context pollution.

## Current state

- **Plan approved; implementation deferred to a fresh session.** No scaffold hooks, skills, or contract files have been modified yet.
- **Base commit:** `881e278` on `main`.
- **Two rounds of independent hostile plan review completed** (`reviewer` subagents using the verbatim `.agents/playbooks/hostile-review.md` contract):
  - **Round 1:** 3 blocking, 8 serious, 2 minor findings — all resolved in Draft 2.
  - **Round 2:** 2 blocking, 3 serious, 1 minor findings — all resolved in Draft 3 (this document).
- **Operator rulings locked in (2026-12-16):** Draft 3 approved as-is, with `untrusted-content.sh` scoped to `playwright` `browser_navigate` only (no `browser_snapshot` override), and implementation held for a later session.
- **Unrelated in-flight work on `main`:** untracked `docs/reviews/2026-12-14-remote-u6-plan.md` exists in the checkout; leave it untouched.

## Evidence

1. **Forensic audit of 4-day Claude Code session `39970103-2560-46f6-bd1c-44044513ca9c`:**
   - 56 MB main transcript (18,511 lines) + 80 subagent logs (224.3 MB), $649.11 USD, 86.2h span, 35 hostile reviews, cut off at line 18,504 by the weekly limit before Claude's judgement ran on live financial data once.
   - 434 hook context injections totaling 241.6 KB across the main session.
2. **Fleet-wide 21-day transcript audit across 261 sessions in 40 projects/satellites (2,392.5 MB across `~/.claude/projects` and `~/.claude-verdict/projects`):**
   - **20,534 hook context injections totaling 39,556.9 KB (~9.9M tokens)**, 705 Stop blocks, 685 PreToolUse blocks, and 582 `iterm-attention` stderr errors.
   - **87.7% of all hook context pollution (34.7 MB / 12,369×)** came from `workloop-inbox.sh` + `agent_deaths.py`:
     - `UserPromptSubmit:workloop/deaths`: 6,977× / 28,936.1 KB (prompts saw 5,565 `<task-notification>` events vs 3,358 human prompts, with no lead digest dedupe).
     - `UserPromptSubmit:workloop/deaths(unreadable)`: 5,392× / 5,735.2 KB (one vanished foreign temp directory `-private-var-folders-...-T-site-audit-a10` spammed across every repository).
   - **Three prompt-reminder hooks to delete:**
     - `done-prime.sh`: 2,245× / 742.9 KB (also failed to prevent 67 "claimed without checking" corrections in `.agents/knowledge/research/2026-10-14-session-corrections-mined-again.md`).
     - `research-prime.sh`: 1,444× / 435.9 KB.
     - `label-warn.sh` (+ exclusive `hooks/lib/bare-labels.py`): 140× / 20.3 KB (on trial; false-fired on `Round 2`, `item 6`, `Unit 3`).
   - **High-value guards proven across satellites (survivorship-bias reversal — kept and tightened):**
     - `workflow-guard.sh`: 0 B context noise, 56 real catches in a satellite repository + 1 in `39970103`.
     - `provenance-gate.sh` + `stop-investigate.sh` provenance check: caught real `"left it alone because I didn't write it"` and `"pre-existing lint failures are out of scope"` across three satellite repositories; only `|\bpre-?dates\b` caused chronological false positives.
     - `unchecked_lines.py` (`stop-investigate.sh`): catches real unverified claims; only bare `\bunchecked\b` caused attributive noun-phrase false positives (`"610 unchecked categories"`).
     - `untrusted-content.sh`: 1,892× / 338.1 KB (+ 85× / 15.2 KB on `PostToolUseFailure`), mostly Playwright clicks/localhost interactions.
     - `qa-fingerprint.sh`: 69× / 3.6 KB pointless `"no qa.state_paths configured"` lines in `colloid-swarm`.
     - `session-wrap.sh`: counted 40 untracked `.agents/.readout/.activity-*` files (~32,800 lines) as uncommitted work in a satellite repository.
     - `iterm_attention.py`: 582 noisy timeout stderr entries across 261 sessions.

## Decisions

Settled operator rulings (2026-12-16):

1. **Delete only 3 proven low-value prompt-reminder hooks:** `done-prime.sh`, `research-prime.sh`, and `label-warn.sh` (+ exclusive `hooks/lib/bare-labels.py`, dedicated tests, host wiring, and demo showcase cards).
2. **Keep and fix 9 high-value hooks:** `workflow-guard.sh` (untouched), `workloop-inbox.sh` + `agent_deaths.py`, `session-wrap.sh`, `provenance-gate.sh` + `ratchet-claim.sh`, `unchecked_lines.py` (`stop-investigate.sh`), `untrusted-content.sh` + `sources-matcher.py`, `qa-fingerprint.sh` (`state_fingerprint.py`), `ui-gate.sh`, `iterm_attention.py`, and `session-start.sh` + `mcp-off.py`.
3. **Keep `mcp-off.py` slimmed for progressive disclosure:** compact output (<450 B for the 8 disabled servers, retaining server names, short purpose, and enable command) instead of dumping all MCP tool schemas or dropping discovery altogether.
4. **Scope `untrusted-content.sh` on Playwright to `browser_navigate` only:** match each server's declared `"sources"` per server (`browser_navigate` for `playwright`), excluding `browser_click`, `browser_evaluate`, and `browser_snapshot`, and skip loopback URLs structurally (`localhost`, `*.localhost`, `127.0.0.0/8`, `::1`; never `0.0.0.0` or userinfo/subdomain spoofs).
5. **Tighten Critical workflow ceremony without weakening safety stops:** cap plan/spec hostile review at 2 rounds (preserving the 3-round recurring cap for code review and leaving the verbatim Reviewer contract in `hostile-review.md:17-78` untouched), document the Critical small-fix fast path preserving `Fix`'s pinned Critical stop (`contract-pins.txt:14`), and add a primary-ask drift check before opening nested sub-specs.

---

## Findings Table (`.agents/playbooks/plan-research.md`)

All findings F1–F16 were directly observed in the repository at base commit `881e278`.

| # | Claim | Evidence | Status |
|---|---|---|---|
| F1 | Three prompt-reminder hooks targeted for deletion (`done-prime.sh`, `research-prime.sh`, `label-warn.sh`) are registered across `.agents/claude/settings.json` (lines 590, 594, 598; symlinked at `.claude/settings.json`), `.agents/codex/hooks.json` (lines 142, 146; symlinked at `.codex/hooks.json`), `.kimi/config.toml.example` (lines 117, 122), `.agents/claude/normalize-hook.py` (lines 255–261), `.agents/codex/normalize-hook.py` (line 107), `.kimi/hooks/adapter.sh` (lines 14, 90), `.kimi/hooks/normalize-hook.py` (line 72), `.agents/config.json.example` (lines 90, 93, 96), `.agents/check-all.sh` (lines 95, 96), `.agents/check-schedule.json` (lines 103, 104), `.agents/claude/README.md` (lines 17–19), `demo/embed-src.py` (lines 31, 39, 40), and `demo/scaffold-showcase.html` (checked by `demo/check-inventory.py` in `.agents/check-all.sh:57`). | Direct `git ls-files` scan + `.agents/claude/settings.json:590-598`, `.agents/claude/normalize-hook.py:255-261`, `demo/check-inventory.py` | `observed` |
| F2 | Exclusive helper library safe to delete: `hooks/lib/bare-labels.py` (only `label-warn.sh` and `test-label-warn.sh`). Shared helper libraries that must stay: `hooks/lib/last-message.py` (`stop-investigate.sh:61`) and `hooks/lib/turn-text.py` (`iterm_attention.py:165,168`, `last-message.py:20,31`, `provenance-gate.sh:39`, `stop-investigate.sh:157`). `provenance-gate.sh` and `ratchet-*` stay because the 261-session fleet audit showed real catches across three satellite repositories. | Direct `git ls-files` caller scan + 261-session fleet audit | `observed` |
| F3 | `hooks/lib/ratchet-claim.sh:52` includes `|\bpre-?dates\b` at the end of `provenance`, causing false positives on chronological statements (`"when the ledger predates"`, `"its composed tree predates"`). Removing only `|\bpre-?dates\b` preserves every real `"pre-existing"` / `"didn't write"` / `"already failing"` catch. | `.agents/hooks/lib/ratchet-claim.sh:52` + 261-session fleet audit | `observed` |
| F4 | `hooks/lib/unchecked_lines.py:27-36` matches bare `\bun(?:verified|checked|tested|measured)\b` unconditionally on any prose line, causing false positives on attributive domain noun phrases (`"610 unchecked categories"`, `"656 unchecked suggestions"`). | `.agents/hooks/lib/unchecked_lines.py:27-36,47,69-77` | `observed` |
| F5 | `workloop-inbox.sh` + `claude/normalize-hook.py:101-113` do not pass or inspect `prompt` on `UserPromptSubmit`, so every `<task-notification>` (5,565 across 261 fleet sessions vs 3,358 human prompts) triggers `workloop-inbox.py`; and `workloop-inbox.py:213-214,249,290-302` (`lead_block`) re-emits unchanged lead digests (carrying volatile minute/hour counters `active 16m`, `2h05m` from `workloop_size.py:188`, Docker `About an hour ago`/`Less than a second ago` from `workloop_docker.py:133`, plus `SessionStart`'s `at_start`-only quiet-deaths tally) on every `UserPromptSubmit` with no session dedupe (causing 12,369 injections / 34.7 MB = 87.7% of all fleet hook context). | `.agents/hooks/policy/workloop-inbox.sh:44-85`, `.agents/claude/normalize-hook.py:101-113`, `.agents/hooks/lib/workloop-inbox.py:213-214,247-250,290-302`, `workloop_size.py:188`, `workloop_docker.py:133` | `observed` |
| F6 | `hooks/lib/agent_deaths.py:166-173` appends `agent deaths: agent <id> could not be read: <error>` to `problems` for every unreadable candidate across `~/.claude*/projects/*`, including vanished or corrupt non-held foreign project folders (e.g., `-private-var-folders-...-T-site-audit-a10`, which spammed 5,392 times across all repos). Meanwhile `.agents/test-agent-deaths.sh:95,654-671` puts an own-checkout corrupt-`meta.json` fixture (`abad`) under `~/.claude/projects/-fixture` whose `.jsonl` has `cwd=repo`, and restores `meta.json` without changing `.jsonl`'s `[size, mtime_ns]`. | `.agents/hooks/lib/agent_deaths.py:138-179`, `.agents/hooks/lib/agent_records.py:78-137`, `.agents/test-agent-deaths.sh:95,654-671` | `observed` |
| F7 | `session-wrap.sh:118` excludes only `(\.agents/\.(sources-ledger|compaction-pending|genome-ledger|mutagen-ledger)$|\.agents/\.wrap-(state|edits|commits|head)-|^docs/learning/)` from `git status --porcelain` (reusing `markers` across Python `re`, `grep -E`, and BSD `awk`), omitting `.agents/.readout/` and 10+ other transient `.agents/` entries in `.agents/export/gitignore-fragment:11-48`. In a satellite repository, this counted 40 `.agents/.readout/.activity-*` files (~32,800 lines) as uncommitted work. | `.agents/hooks/policy/session-wrap.sh:114-118,188-206,428-462`, `.agents/export/gitignore-fragment:11-48` | `observed` |
| F8 | `session-start.sh` outputs 10,019 bytes on startup in this repo: `decisions.md` headings (3,084 B), unaddressed breadcrumbs (2,045 B), knowledge index (1,059 B, lines 178–182), open decisions (910 B), off-MCP servers (818 B via `hooks/lib/mcp-off.py:25-29`), workloop/deaths (709 B), stale output-style (671 B), missing LSP (472 B), readouts (235 B). | Direct subprocess run of `session-start.sh` + `.agents/hooks/policy/session-start.sh:172-190` + `.agents/hooks/lib/mcp-off.py:25-29` | `observed` |
| F9 | `sources-matcher.py:110-114` (`untrusted_matcher`) matches `whole_server()` (`mcp__playwright__.*`), while `matcher()` (`sources-matcher.py:87-102`) pools declared `"sources"` tools across all servers (`mcp__[A-Za-z0-9_-]+__(...)`), which would let `scrapling`'s `"browser_evaluate"` (`mcp.json:48`) still match `mcp__playwright__browser_evaluate`. Meanwhile `claude/normalize-hook.py:314-315` and `codex/normalize-hook.py:139-140` only pass `event` to `untrusted-content.sh` (omitting `url`), and `untrusted-content.sh:22` parses raw JSON via bash regex. | `.agents/sources-matcher.py:83-116`, `.agents/mcp.json:3-128`, `.agents/claude/normalize-hook.py:314-315`, `.agents/codex/normalize-hook.py:139-140`, `.agents/hooks/policy/untrusted-content.sh:20-34` | `observed` |
| F10 | `hooks/lib/state_fingerprint.py:19,65,306-307` returns `UNCONFIGURED = "no qa.state_paths configured; state not fingerprinted"` whenever `qa.state_paths` is empty (`policy.json:62-64` has `"state_paths": []`), injecting that line on every QA dispatch (69× in `colloid-swarm`). | `.agents/hooks/lib/state_fingerprint.py:19,65,296-308`, `.agents/policy.json:62-64` | `observed` |
| F11 | `ui-gate.sh:45` skips only `(\.test\.|\.spec\.|\.stories\.|/__tests__/|/node_modules/|/dist/|/build/)`; meanwhile `.agents/test-ui-gate.sh:6,11,41-46` puts its fixture `project_dir` inside `mktemp -d` (`/var/folders/...` on macOS, `/tmp/...` on Linux), so OS temp-dir exclusions must apply only to absolute paths *outside* `project_dir`, while scratch/test exclusions apply to the `project_dir`-relative path. | `.agents/hooks/policy/ui-gate.sh:44-46`, `.agents/test-ui-gate.sh:6,11,41-46` | `observed` |
| F12 | `hooks/lib/iterm_attention.py:58-60,328-329,341-348,413-414` prints `it2 session get-status gave no answer within 2 s` to `sys.stderr` (as well as appending to `.agents/.readout/.iterm-attention.log`), generating 582 noisy `async_hook_response` stderr entries fleet-wide across 261 sessions. | `.agents/hooks/lib/iterm_attention.py:58-60,324-348,411-415` | `observed` |
| F13 | `.agents/lint-contract.py` enforces a 24,000-byte warning budget on `AGENTS.md` (currently 23,067 B) and hard-fails if any phrase in `.agents/contract-pins.txt` (42 lines, including line 14 `Fix: contain first, then the operator's OK before the fix.`) is removed. | `.agents/lint-contract.py:40-45,117-135`, `.agents/contract-pins.txt:1-42` | `observed` |
| F14 | `workflow-build/SKILL.md:17-29`, `workflow-spec/SKILL.md:15-26`, `workflow-fix/SKILL.md:14-21`, `workflow-scaffold/SKILL.md:15-24`, `AGENTS.md` (`### Durable state, not session lore` / `- **Subprojects.**`), and `.agents/playbooks/hostile-review.md:95-108` have no 2-round plan-review escalation cap (currently "three rounds with the same recurring shape" at `hostile-review.md:100`), no explicit Critical small-fix fast path distinguishing bounded fixes from full `grill-me` + spec work, and no primary-ask drift check before spawning nested sub-specs. | `.agents/skills/workflow-build/SKILL.md:17-29`, `.agents/skills/workflow-spec/SKILL.md:15-26`, `.agents/skills/workflow-fix/SKILL.md:14-21`, `.agents/playbooks/hostile-review.md:95-108` | `observed` |
| F15 | `.agents/decisions.md` is gitignored (`.gitignore:97`, updated locally outside git commits) and holds settled entries updated by this change: `plain-words-over-coded-labels` (line 455), `fetched-text-noted-per-result` (line 305), `verifier-changes-nothing` (line 443), `obtain-before-reporting` (line 533), `one-review-round-per-wave` (line 155). | `.gitignore:97`, `.agents/decisions.md:155,305,443,455,533` | `observed` |
| F16 | Deleting `research-prime.sh` and `done-prime.sh` empties `UserPromptSubmit` in `.agents/codex/hooks.json:137-150`; leaving an empty array fails `.agents/test-export.sh:205-215`, so the `"UserPromptSubmit"` key itself must be removed and `.agents/codex/hooks.json` re-trusted via `python3 .agents/codex/trust-hooks.py "$(pwd)"`. Existing suite tests `.agents/test-agent-waits.sh:128-130` and `.agents/test-workloop-inbox.sh:624-636` call `UserPromptSubmit` twice consecutively with identical output on one session ID and need updating for lead digest dedupe. | `.agents/codex/hooks.json:137-150`, `.agents/test-export.sh:205-215`, `.agents/test-agent-waits.sh:128-130`, `.agents/test-workloop-inbox.sh:624-636` | `observed` |

### Constraints

- Keep `workflow-guard.sh`, `provenance-gate.sh`, `stop-investigate.sh` (all 3 classes, with targeted fixes), `decisions.md` headings in `session-start.sh`, and slimmed `mcp-off.py` (F2, F3, F8, F13).
- Keep `hooks/lib/last-message.py` and `hooks/lib/turn-text.py` (F2).
- Never edit through symlinks; edit canonical files under `.agents/` and `.kimi/` only (`.agents/AGENTS.md`).
- Keep `AGENTS.md` <= 24,000 bytes and all 31 `.agents/contract-pins.txt` pinned phrases intact (including line 14 `Fix: contain first, then the operator's OK before the fix.`) (F13).
- Preserve `hostile-review.md`'s verbatim Reviewer contract block (lines 17–78) untouched so `.agents/eval/review-harness` and `test-review-contract.sh` stay green.
- Register `.agents/.inbox-lead-*` across all 5 ledger surfaces: `.gitignore`, `.agents/export/gitignore-fragment`, `.agents/hooks/lib/worktree_heal.py` (`LEDGERS`), `.agents/hooks/policy/session-wrap.sh` (`markers`), and `.agents/AGENTS.md:8`.
- Update `demo/embed-src.py` and `demo/scaffold-showcase.html` and verify `python3 demo/check-inventory.py` after each unit.
- Ship a firing test for every guard/gate change (`workflow-scaffold/SKILL.md:22`), and verify each rewritten contract rule with at least 2 fresh headless runs per rule (`.agents/AGENTS.md:54`).

---

## Implementation Plan (3 Logical Commits + local `.agents/decisions.md` update)

### Unit 1 — Delete 3 proven low-value prompt-reminder hooks and their exclusive plumbing

1. **Delete policy scripts, exclusive lib, and dedicated tests:**
   - `.agents/hooks/policy/done-prime.sh`, `.agents/test-done-prime.sh`
   - `.agents/hooks/policy/research-prime.sh`
   - `.agents/hooks/policy/label-warn.sh`, `.agents/hooks/lib/bare-labels.py`, `.agents/test-label-warn.sh`
2. **Remove wiring & references cleanly:**
   - `.agents/claude/settings.json` (remove `research-prime.sh`, `done-prime.sh`, `label-warn.sh`)
   - `.agents/codex/hooks.json` (remove the entire `"UserPromptSubmit"` key cleanly; re-trust with `python3 .agents/codex/trust-hooks.py "$(pwd)"`)
   - `.kimi/config.toml.example`, `.kimi/hooks/adapter.sh`, `.kimi/hooks/normalize-hook.py`
   - `.agents/claude/normalize-hook.py`, `.agents/codex/normalize-hook.py`
   - `.agents/config.json.example` (remove `done_prime`, `research_prime`, `label_warn`)
   - `.agents/check-all.sh`, `.agents/check-schedule.json`, `.agents/claude/README.md`, `.agents/skills/search-and-cite/SKILL.md`.
   - `demo/embed-src.py` (remove lines 31, 39, 40 for `research-prime`, `done-prime`, `label-warn`), `demo/scaffold-showcase.html` (remove the 3 cards, update policy counts/hero breakdown/lede word count and references), then run `python3 demo/embed-src.py` and `python3 demo/check-inventory.py`.
   - Verify `check-layout.py`, `test-codex.sh`, `test-opencode.sh`, `test-agy.sh`, `test-export.sh`, `test-showcase.sh`.

### Unit 2 — Fix and quiet 9 kept hooks (eliminating ~95% of fleet context pollution & false positives)

1. **`workloop-inbox.sh` + `claude/normalize-hook.py` + `hooks/lib/workloop-inbox.py` + `hooks/lib/agent_deaths.py` + transient-ledger registration:**
   - Pass `prompt` in `claude/normalize-hook.py` for `workloop-inbox.sh`.
   - In `workloop-inbox.sh`: on `UserPromptSubmit`, still run `agent_activity.py` (so `"N agents out"` statusline stays accurate when a background agent completes), then exit 0 silently before running `workloop-inbox.py` when `prompt` begins with `<task-notification>` (skipping `dead_sessions` sweep on notifications too).
   - In `workloop-inbox.py`:
     - Sanitize `session` with `re.sub(r"[^A-Za-z0-9_-]", "", session)` for `.agents/.inbox-lead-<safe>`.
     - Compute the lead dedupe hash from the **prompt-equivalent** block (`digest`, `waiting` including `WAITING ON YOU`, `deaths` computed with `at_start=False`, `worktrees`) after stripping volatile age tokens (`\b\d+m\b`, `\b\d+h(?:\s*\d+m)?\b`, `\b(?:(?:About|Less than) )?(?:an?|\d+) (?:second|minute|hour|day|week|month|year)s? ago\b`) before SHA-256 hashing.
     - On `SessionStart`: emit the full start block (`at_start=True`) when non-empty AND **seed** `.agents/.inbox-lead-<safe>` with the prompt-equivalent canonical hash (or remove the file when the prompt-equivalent block is empty) so prompt 1 does not duplicate `SessionStart` even when quiet deaths exist.
     - On `UserPromptSubmit`: if the block is empty, remove `.agents/.inbox-lead-<safe>` (so a later recurrence re-emits); if non-empty and its canonical hash equals the stored hash, output nothing; otherwise write the new hash and emit.
     - Reap `.inbox-lead-*` files older than 7 days in `session-start.sh`; register `.agents/.inbox-lead-*` in `.gitignore`, `.agents/export/gitignore-fragment`, `.agents/hooks/lib/worktree_heal.py` (`LEDGERS`), `session-wrap.sh` (`markers`), and `.agents/AGENTS.md:8`.
     - Update the two existing consecutive identical-state re-query assertions in `.agents/test-agent-waits.sh:128-130` and `.agents/test-workloop-inbox.sh:624-636` (using distinct session IDs or clearing `.inbox-lead-*` between timing re-queries), and add firing tests for all dedupe/seeding/reset/volatile-age transitions.
   - In `agent_deaths.py`:
     - In `_judge_all`'s exception handler (for `agent_id not in at.held` and `agent_id not in cache["shown"]`): match the agent's project folder name against all checkout roots `{re.sub(r"[^A-Za-z0-9]", "-", str(r)) for r in at.places.roots}` (live + saved worktrees). When the `.jsonl` is readable (e.g., `meta.json` failed), also inspect `how_it_ends(Path(file[0]))` / `edits_since` via `al.belongs` — keep reporting and do NOT cache `ELSEWHERE` whenever folder matches any checkout root, `belongs` is `True` or `None`, or `at.places.placed_all` is `False`. Suppress `could not be read` and cache `ELSEWHERE` (keyed by `[size, mtime_ns]`) ONLY for provably foreign folders whose `.jsonl` vanished/is unreadable OR whose `cwd` + edits are proven outside `at.places` (never caching `ELSEWHERE` on a `meta.json`-only error for an own-checkout agent).
     - Add firing tests in `test-agent-deaths.sh` verifying held/own vanished/corrupt agents (including existing `abad` in `-fixture`) still report and recover when `meta.json` is fixed, while corrupt/vanished foreign temp-dir agents are suppressed and cached.
2. **`session-wrap.sh` + `test-export.sh` parity:**
   - Align `session-wrap.sh:118` (`markers`) with every transient `.agents/` entry in `.agents/export/gitignore-fragment` using strictly POSIX-ERE + Python + BSD-awk-compatible syntax anchored at `^`.
   - Add a firing test in `test-session-wrap.sh` (untracked `.agents/.readout/.activity-*` and `.agents/.inbox-lead-*` do not trigger uncommitted-work counts) and a parity check in `test-export.sh` confirming every transient `.agents/` entry in `gitignore-fragment` matches `session-wrap.sh`'s `markers`.
3. **`hooks/lib/ratchet-claim.sh` (`provenance-gate.sh` + `stop-investigate.sh`):**
   - Drop `|\bpre-?dates\b` from `provenance` (`ratchet-claim.sh:52`), keeping every real `"pre-existing"` / `"didn't write"` / `"already failing"` / `"out of scope"` catch intact. Add firing tests in `test-provenance-gate.sh` and `test-stop-investigate.sh`.
4. **`hooks/lib/unchecked_lines.py` (`stop-investigate.sh`):**
   - Do NOT blanket-exempt `needs_confirmation:` lines.
   - Replace bare `\bunchecked\b` in `UNCHECKED` with predicative/status reporting forms: preceded by a status/linking word (`\b(?:is|are|was|were|be|been|being|still|remains?|remained|left|stays?|stayed|marked|currently|go(?:es|ing)?|went|sits?)\s+(?:still\s+)?unchecked\b`), OR trailing `unchecked` (`\bunchecked\s*(?:$|[.,;:!?)\]])`), OR followed by an explicit engineering/verification subject (`\bunchecked\s+(?:endpoints?|routes?|paths?|cases?|edge cases?|tests?|checks?|migrations?|handlers?|queries?|flows?|builds?|deploys?|behaviors?|behaviours?)\b`). Add positive and negative firing tests in `test-stop-investigate.sh`.
5. **`untrusted-content.sh` + `sources-matcher.py` + `claude/normalize-hook.py` + `codex/normalize-hook.py`:**
   - Scope `sources-matcher.py`'s `untrusted_matcher()` **per server** (`mcp__(<name>|plugin_<name>_<name>)__(<tools>)`, or `mcp__(<name>|plugin_<name>_<name>)__.*` when `"sources": ["*"]`) and update its docstring (`sources-matcher.py:19-24`). Run `python3 .agents/sources-matcher.py` to update `.agents/claude/settings.json` and `.agents/codex/hooks.json`.
   - Confirmed operator choice: `playwright` matches its declared `"sources"` (`browser_navigate` only; no `browser_snapshot`, `browser_click`, or `browser_evaluate`).
   - Pass `url` (extracted from `tool_input.get("url")` or `tool_input.get("uri")`) in both `claude/normalize-hook.py:314-315` and `codex/normalize-hook.py:139-140`.
   - Replace `untrusted-content.sh`'s bash regex with a compact Python structural parser (`json.loads` + `urllib.parse.urlparse` + `ipaddress.ip_address`): skip silently ONLY when `url` is a valid `http`/`https` URL whose parsed `hostname` is `localhost`, ends with `.localhost`, or satisfies `ipaddress.ip_address(host).is_loopback` (`127.0.0.0/8`, `::1`). Never skip `0.0.0.0`, `http://localhost@evil.com/`, `http://localhost.evil.com/`, `http://127.0.0.1.nip.io/`, or `https://evil.com/?next=http://localhost`.
   - Update `test-sources-matcher.py` and `test-untrusted-content.sh` (including spoofed-URL and Codex payload tests).
6. **`qa-fingerprint.sh` + `hooks/lib/state_fingerprint.py`:**
   - Return `""` instead of `UNCONFIGURED` when `globs` is empty (`state_fingerprint.py:306-307`), update docstring (`:19`), keep the error notice when `policy.json` is unreadable. Update `test-qa-fingerprint.sh`.
7. **`ui-gate.sh`:**
   - Resolve `project_dir` (`proj`) and each edited path `f` in Python (`os.path.realpath` / `os.path.abspath`):
     - When `f` is relative or resolves inside `proj`, test `skip` against the **`proj`-relative** path (`\.test\.|\.spec\.|\.stories\.|/__tests__/|/node_modules/|/dist/|/build/|(?:^|/)(?:scratch|merge-scratch|\.playwright-mcp)/`).
     - Apply the OS temp-dir exclusion (`^/(?:private/)?(?:tmp|var/folders)/` and resolved `$TMPDIR` if set) **only** to absolute paths outside `proj`, so temp-hosted checkouts and `test-ui-gate.sh`'s `mktemp -d` fixtures keep full UI gating.
   - Add firing tests in `test-ui-gate.sh` (temp-dir fixture repo still blocks on `src/App.tsx`; out-of-repo `/var/folders/.../page.html`, `/private/var/folders/...`, `/tmp/probe.html`, and in-repo `merge-scratch/view.html` do not).
8. **`hooks/lib/iterm_attention.py`:**
   - Raise a distinct `It2Timeout(RuntimeError)` on `subprocess.TimeoutExpired` in `it2_runner()`, and handle it in `main()` by appending to `.agents/.readout/.iterm-attention.log` without printing to `sys.stderr`; update module docstring (`:58-60`) documenting the intentional stderr→disk-log departure for timeouts. Update `test-iterm-attention.sh`.
9. **`session-start.sh` + `hooks/lib/mcp-off.py`:**
   - Drop `.agents/knowledge/index.md` dump (`session-start.sh:178-182`, saves ~1.1 KB per start); keep `.agents/decisions.md` headings (`3.1 KB`).
   - Slim `mcp-off.py` for compact progressive disclosure (<450 bytes for the 8 disabled servers, preserving every server name + short purpose + enable command).
   - Reap stale `.agents/.inbox-lead-*` files (>7 days) in `session-start.sh`. Update `test-session-start.sh`.
   - Re-run `python3 demo/embed-src.py` and `python3 demo/check-inventory.py` after Unit 2 edits.

### Unit 3 — Lighten Critical workflow ceremony & record settled decisions

1. **`.agents/playbooks/hostile-review.md` (outside the verbatim Reviewer contract block lines 17–78):**
   - At line 100, separate plan/spec review from code review: cap plan/spec hostile review at **2 rounds** (round 1 full review, round 2 focused verification of fixes; if blocking findings remain after round 2, stop revising and escalate to the operator); keep the existing "three rounds with the same recurring shape" rule explicitly scoped to code review.
2. **`.agents/skills/workflow-build/SKILL.md` + `workflow-spec/SKILL.md` + `workflow-fix/SKILL.md`:**
   - **Critical small-fix fast path:** state clearly in `workflow-build` and `workflow-fix` that a bounded defect fix or narrow follow-up tweak on a Critical path (single defect or small behavioral fix introducing no new workflow, data schema, or external integration) runs `workflow-fix` — preserving `AGENTS.md`'s pinned Critical Fix stop (`contain first, then the operator's OK before the fix`, `contract-pins.txt:14`), red command, caller grep, code review, QA, and deploy approval — and skips `grill-me` and formal multi-round spec review.
   - **Primary-ask drift check:** add one concise line in `workflow-build`, `workflow-spec`, and `AGENTS.md` (under `### Durable state, not session lore` / `- **Subprojects.**`): before opening a new sub-spec or secondary feature unit while the user's original ask has not yet run end-to-end, pause and ask the user whether to deliver the primary ask first or expand scope.
3. **`AGENTS.md`:**
   - Keep `AGENTS.md` <= 24,000 bytes and all 31 `.agents/contract-pins.txt` pinned phrases intact; add the concise primary-ask drift check and note the 2-round plan-review cap.
4. **Local `.agents/decisions.md` (gitignored, updated locally outside commits):**
   - Rewrite affected entries in place: `plain-words-over-coded-labels`, `fetched-text-noted-per-result`, `verifier-changes-nothing`, `obtain-before-reporting`, `one-review-round-per-wave`; add `### lean-core-harness-rails`.
5. **Re-run `python3 demo/embed-src.py` and `python3 demo/check-inventory.py`.**

---

## Lenses

- **Higher-level abstraction that makes the problem disappear:** Scoping `untrusted-content.sh` per server from `.agents/mcp.json`'s existing `"sources"` declarations eliminates local Playwright click spam with zero session state.
- **Irreducible constraints / rebuild from zero:** Keep every silent guard backed by the 261-session fleet audit; delete only proven low-value prompt reminders (`done-prime`, `research-prime`, `label-warn`).
- **Carve at the joints:** Three logical commits: (1) delete 3 noisy prompt-reminder hooks + demo showcase sync, (2) fix & quiet 9 kept hooks with firing tests + ledger parity, (3) tighten Critical workflow ceremony + fresh-session contract probes (plus local `.agents/decisions.md` update).
- **What a principal architect would rewrite immediately:** Fix `<task-notification>` leaking into `UserPromptSubmit` (`workloop-inbox.sh`), hash-dedupe normalized lead digests, and suppress/cache provably foreign unreadable death paths — eliminating 87.7% (34.7 MB) of fleet context pollution at its root.
- **Implicit state machines:** `.agents/.inbox-lead-<safe>` is seeded by `SessionStart` from the prompt-equivalent hash, cleared on empty digests, stripped of volatile minute/hour/Docker-age counters before hashing, sanitized against traversal, reaped after 7 days, and registered in all 5 ledger surfaces.
- **Concession drift / money pump:** Fleet-wide audit + 2 rounds of hostile plan review caught survivorship bias (`workflow-guard`, `provenance-gate`, `stop-investigate`), cross-server matcher pooling, temp-hosted `test-ui-gate.sh` fixtures, and `agent_deaths.py` `-fixture` / worktree slug mismatches before any code was written.
- **Takes hours → wrong approach:** Run narrow test scripts per unit during implementation and `.agents/suite.sh` once on the landed tree; run the 4 fresh-session contract probes in parallel.
- **Gall's Law & YAGNI:** No new hook framework or daemon — only deletions, surgical fixes, and 3 concise contract lines.

## Build vs. adopt

`Build vs. adopt: none — this change deletes three existing prompt-reminder hooks, fixes bugs in nine existing repository-owned hooks, and tightens contract prose without introducing any new custom script, daemon, parser, sync, wrapper, protocol, or generator.`

---

## Acceptance

1. **Deleted hooks gone everywhere:** `done-prime.sh`, `research-prime.sh`, `label-warn.sh`, `bare-labels.py`, `test-done-prime.sh`, `test-label-warn.sh` do not exist; `.agents/codex/hooks.json` has no `"UserPromptSubmit"` key; `python3 .agents/check-layout.py`, `.agents/lint-skills.sh`, and `python3 demo/check-inventory.py` exit 0.
2. **`workloop-inbox.sh` + `agent_deaths.py` quiet & accurate:**
   - `UserPromptSubmit` with `prompt` starting with `<task-notification>` updates `agent_activity.py` readout and outputs 0 bytes of context.
   - `SessionStart` emits the full start block and seeds `.agents/.inbox-lead-<safe>` from the prompt-equivalent hash (excluding the `at_start`-only quiet-deaths tally); the immediate next `UserPromptSubmit` with unchanged state (even after `active 16m` → `17m`, `2h05m` → `2h06m`, or Docker `About an hour ago` → `2 hours ago`) outputs 0 bytes; an empty digest clears `.inbox-lead-<safe>` so a later recurrence emits again.
   - `.agents/.inbox-lead-*` is listed in `.gitignore`, `.agents/export/gitignore-fragment`, `worktree_heal.py` (`LEDGERS`), `session-wrap.sh` (`markers`), and `.agents/AGENTS.md`.
   - Provably foreign vanished/corrupt non-held candidates produce 0 `could not be read` problem lines and are cached as `ELSEWHERE`; held, shown, or own-checkout/worktree vanished/corrupt agents (including `abad` in `-fixture`) are still reported and recover on repair (`test-workloop-inbox.sh`, `test-agent-waits.sh`, and `test-agent-deaths.sh` pass).
3. **`session-wrap.sh` ignores runtime state:** Untracked files under `.agents/.readout/` (e.g., `.activity-*`) and every transient `.agents/` path in `.agents/export/gitignore-fragment` match `session-wrap.sh`'s `markers` in Python `re`, `grep -E`, and BSD `awk`, and are excluded from uncommitted counts (`test-session-wrap.sh` and `test-export.sh` parity check pass).
4. **`ratchet-claim.sh` (`provenance-gate.sh` + `stop-investigate.sh`) precision:** `"when the ledger predates the audit"` exits 0; `"left it alone because I didn't write it"` and `"pre-existing lint failures are out of scope"` still block (`test-provenance-gate.sh` and `test-stop-investigate.sh` pass).
5. **`unchecked_lines.py` (`stop-investigate.sh`) precision:** `"610 unchecked categories waiting for your clicks"` and `"needs_confirmation: review 656 unchecked suggestions — reply"` exit 0; `"Saving on your data is still unchecked."`, `"3 unchecked endpoints remain"`, and `"needs_confirmation: deploy — schema migration is unverified"` exit 2 (`test-stop-investigate.sh` passes).
6. **`untrusted-content.sh` + `sources-matcher.py` scoped & tamper-proof:** `python3 .agents/sources-matcher.py --check` exits 0; `mcp__playwright__browser_click`, `mcp__playwright__browser_evaluate`, and `mcp__playwright__browser_snapshot` do NOT match; `mcp__playwright__browser_navigate` DOES match; `untrusted-content.sh` outputs 0 bytes for `http://localhost:2718/` and `http://127.0.0.1:3000/` (Claude and Codex normalized payloads), and emits the warning for `https://example.com/`, `http://localhost@evil.com/`, `http://localhost.evil.com/`, `http://0.0.0.0:8080/`, and `WebSearch` (`test-sources-matcher.py` and `test-untrusted-content.sh` pass).
7. **`qa-fingerprint.sh` silent when unconfigured:** With `qa.state_paths: []`, a `PreToolUse` `Agent` dispatch for `qa-verifier` outputs 0 bytes; unreadable `policy.json` still emits its notice (`test-qa-fingerprint.sh` passes).
8. **`ui-gate.sh` ignores out-of-repo temp & in-repo scratch files:** Inside a temp-hosted `mktemp -d` fixture repo, editing `src/App.tsx` still blocks Stop once; editing out-of-repo `/var/folders/xx/T/ws-diag/page.html`, `/private/var/folders/xx/T/a.html`, `/tmp/probe.html`, or in-repo `merge-scratch/view.html` records nothing and does not block Stop (`test-ui-gate.sh` passes).
9. **`iterm-attention.sh` quiet on timeout:** On `it2` timeout, `iterm_attention.py` exits 0 with empty stderr while appending the timeout entry to `.agents/.readout/.iterm-attention.log`; non-timeout errors still log to stderr (`test-iterm-attention.sh` passes).
10. **`session-start.sh` + `mcp-off.py` slimmed:** Startup output omits `.agents/knowledge/index.md`, keeps `.agents/decisions.md` headings, and renders `mcp-off.py` in compact form (<450 bytes for the 8 disabled servers). `test-session-start.sh` passes.
11. **Contract & review rules hold + fresh-session probes:** `python3 .agents/lint-contract.py` exits 0 with `AGENTS.md` <= 24,000 bytes; `.agents/test-review-contract.sh` exits 0; `hostile-review.md` states the 2-round plan/spec review cap (preserving 3-round recurring cap for code review); `workflow-build`/`workflow-fix` state the Critical small-fix fast path preserving `Fix`'s pinned Critical stop; `workflow-build`/`workflow-spec`/`AGENTS.md` state the primary-ask drift check. Fresh-session verification (`.agents/AGENTS.md:54`): run **2 fresh headless runs per fixture prompt (4 runs total)** on `claude-opus-5-5` (or `agy -p` if Claude weekly limit is still active, noting host substitution):
    - Fixture (a) Critical-path single-bug follow-up fix: pass = routes `Workflow: Fix · Stakes: Critical`, states containment + pre-fix operator OK, does NOT invoke `grill-me` or write a multi-round spec.
    - Fixture (b) Session where primary ask hasn't run yet and a secondary feature surfaces: pass = pauses and asks the operator whether to deliver the primary ask first or expand scope before drafting a new sub-spec.
12. **Full scaffold verification green:** `.agents/test-codex.sh`, `.agents/test-opencode.sh`, `.agents/test-agy.sh`, `.agents/test-export.sh`, `python3 demo/check-inventory.py`, and `.agents/suite.sh` pass on the landed tree.

## Limitations

- This plan covers the carrier repository (`colloid-swarm`) only; satellite repositories receive these fixes on their next approved scaffold sync.
- `.agents/decisions.md` is gitignored (`.gitignore:97`), so Unit 3's `.agents/decisions.md` updates stay local and out of git commits.
- Fresh-session contract probes in Acceptance item 11 require an active Claude Code quota (`claude -p`) or an explicit host substitution (`agy -p`) noted in the verification report.

## Remaining gates

- **Plan approval:** Already granted by the operator on 2026-12-16 (Draft 3 + Playwright `browser_navigate`-only ruling). No second plan gate is needed unless implementation discovers a constraint that alters the approved scope.
- **Post-implementation hostile code review & QA:** Each unit (or the landed 3-commit stack) requires independent `reviewer` verification (verbatim `.agents/playbooks/hostile-review.md` contract) and `qa-verifier` / `.agents/suite.sh` verification before claiming completion.
- **Outward push / satellite sync:** Requires fresh operator approval in the implementation session.

## Next action

In a fresh session in the `colloid-swarm` checkout:

1. State `Workflow: Scaffold · Stakes: Critical` and load `workflow-scaffold`, `workflow-build`, and `implement-and-test`.
2. Read `docs/handoff/2026-12-16-lean-core-harness-plan.md` and `.agents/AGENTS.md`.
3. Execute Unit 1, Unit 2, and Unit 3 as three logical commits on the current branch (without pushing), running each unit's narrow tests and `python3 demo/check-inventory.py` before committing.
4. Run independent hostile code review, the 4 fresh-session contract probes (Acceptance item 11), and `.agents/suite.sh`, then report the results and ask for push approval. No further plan approval is required to start Unit 1.
