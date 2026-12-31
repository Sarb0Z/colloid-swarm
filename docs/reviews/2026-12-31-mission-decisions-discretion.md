# Hostile review — mission-first contract, decisions list, and subagent discretion

Covers: 56b0afc0..4817dc29
Reviewer: independent `reviewer` subagent (`6eefcd37-4363-4349-8f91-33e2402706e2`), Round 1
Verdict at review time: `CONFORMANCE: no` (6 findings: 1 blocking, 4 serious, 1 minor) — all 6 adopted and verified before commit `4817dc29`.

## Findings and dispositions

1. **Blocking — Full suite not yet complete (`Acceptance #4`)**
   - Disposition: **Adopted.** Ran `.agents/suite.sh` after all review edits landed; all 102/102 checks passed (`elapsed total: 364.1s`, `all checks passed`).
2. **Serious — Post-compaction restatement omitted gate/approval/simpler-way carve-out (`.agents/hooks/policy/session-start.sh:294-296`)**
   - Disposition: **Adopted.** Added `Only a gate, approval, simpler-way check, or ruling stated here interrupts it.` to the compaction restatement, added firing assertions for both sentences in `.agents/test-session-start.sh`, and rebuilt `demo/scaffold-showcase*.html`.
3. **Serious — Unplanned deletion of `Primary ask first` in `workflow-build` and `workflow-spec` (`.agents/skills/workflow-build/SKILL.md`, `.agents/skills/workflow-spec/SKILL.md`)**
   - Disposition: **Adopted.** Restored `Primary ask first` in both skills (introduced by a concurrent session) and rebuilt `demo/scaffold-showcase*.html`.
4. **Serious — Subagent-discretion wording had 0 fresh headless runs (`AGENTS.md:92`, `.agents/skills/workloop/SKILL.md:40`)**
   - Disposition: **Adopted.** Added the rule to `.agents/claude/delegation.md` (auto-loaded at Claude Code launch), ran 2 fresh Opus 5.6 headless sessions inspecting dispatched `explorer` prompts (2/2 gave goal, context, and boundaries without step-by-step scripts), and logged results in `.agents/knowledge/research/2026-11-10-contract-wording-in-fresh-sessions.md`.
5. **Serious — `implementer` `DECISIONS:` header tested via `--append-system-prompt` (1/2) instead of native `--agent implementer` (`.agents/personas/implementer.md:25`)**
   - Disposition: **Adopted.** Reran 2 fresh Sonnet sessions with native `--agent implementer` and no system-prompt override; 2/2 emitted `RESULT:`, `ACCEPTANCE:`, `BOUNDARY:`, and `DECISIONS:` with alternatives considered, logged in `.agents/knowledge/research/2026-11-10-contract-wording-in-fresh-sessions.md`.
6. **Minor — Stale header comments in `.agents/hooks/policy/session-start.sh:2-3,32-34`**
   - Disposition: **Adopted inline** while fixing finding 2.

## Verification summary on `4817dc29`

- `.agents/suite.sh`: 102/102 checks passed.
- `python3 .agents/lint-contract.py`: `AGENTS.md 23981/24000 bytes`, `38 pinned phrases hold`.
- 20/20 fresh headless runs passed (2/2 `AGENTS.md`-only mission-first, 2/2 full Claude mission-first, 2/2 `agy` 1.6.7 mission-first, 2/2 main `Decisions list`, 2/2 native `--agent implementer` `DECISIONS:`, 2/2 subagent-discretion briefs, 2/2 `Simpler way first`, 2/2 `Lumbergh Alert`, 2/2 `Grounding`).
- Out-of-repo: updated `~/.claude/CLAUDE.md` (backup `~/.claude/CLAUDE.md.pre-mission-fix-2026-12-31`).
- Pending operator `sudo` action: `bash .agents/claude/install-device-policy.sh` to refresh `/Library/Application Support/ClaudeCode/policy.json`.
