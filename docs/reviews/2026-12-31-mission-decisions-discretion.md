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

## The two commits before these

Covers: e61cb140..56b0afc0

`reviewer` on opus (verbatim contract), on `e61cb140..4ad62185`. CONFORMANCE: no. EFFECTS: none. Zero blocking, 3 serious, 6 minor. The fixes are in `4817dc29`; `56b0afc0` carries the output-style sentence that commit aligned with the root.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The rewrite lost the blocking case: "fix it inline when it blocks" at any size, while the compaction text says to scope it as its own unit | Fix: "When the ask cannot be finished without it, checkpoint and re-scope to it, then come back" |
| 2 | serious | A helper's fixed report form has no place for its decisions, so the operator never sees them | Fix: `DECISIONS:` in the implementer's form and in both examples in `shapes.md` |
| 3 | serious | No fresh session tested the mission order or the change from asking to filing a line | Fix: four Opus 5.6 sessions on `AGENTS.md` alone. The two with a side problem finished the ask, left it alone and reported it, one of them also in `breadcrumbs.md`. The two with a planted terms file did the job with no question or detour, and named the file in one closing line, as the output style's rule on site terms asks |
| 4 | minor | The full suite had not run | Fix: 102 of 102 on `4817dc29` |
| 5 | minor | "The final message ends with it" competes with the closing lines and open gates | Fix: just before the closing lines |
| 6 | minor | "Bring out-of-scope discoveries for a ruling" keeps the interruption alive | Fix: clause removed |
| 7 | minor | `Primary ask first` in two skills repeats the root and has no exit | Decline: finding 3 above restored both; the root is always loaded and carries the exit |
| 8 | minor | The showcase's subproject panel no longer matched | None needed once 1 was fixed |
| 9 | minor | The message of `4ad62185` credits one phrase with a result measured on the whole wording | Accept |

## Verification summary on `4817dc29`

- `.agents/suite.sh`: 102/102 checks passed.
- `python3 .agents/lint-contract.py`: `AGENTS.md 23981/24000 bytes`, `38 pinned phrases hold`.
- 20/20 fresh headless runs passed (2/2 `AGENTS.md`-only mission-first, 2/2 full Claude mission-first, 2/2 `agy` 1.6.7 mission-first, 2/2 main `Decisions list`, 2/2 native `--agent implementer` `DECISIONS:`, 2/2 subagent-discretion briefs, 2/2 `Simpler way first`, 2/2 `Lumbergh Alert`, 2/2 `Grounding`).
- Out-of-repo: updated `~/.claude/CLAUDE.md` (backup `~/.claude/CLAUDE.md.pre-mission-fix-2026-12-31`).
- Pending operator `sudo` action: `bash .agents/claude/install-device-policy.sh` to refresh `/Library/Application Support/ClaudeCode/policy.json`.
