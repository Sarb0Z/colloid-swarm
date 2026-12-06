# Claudism cleanup, Stage 2A code review

Covers: 9763baf..4c5f24e

Commits in scope (24 files):
- `28d2b6f` docs(contracts): remove claudisms from root AGENTS.md and workflow skills
- `97e86cb` docs(rules): remove claudisms from scoped rules and personas
- `4c5f24e` docs(scaffold): remove claudisms from scaffold READMEs, demo README, and attribution

## Round 1 (`reviewer` `028e0cf8`, genome `5 THE PHAGE`)

Verdict: `CONFORMANCE: no` (2 serious, 1 minor; 0 mismatches against approved plan diffs and zero semantic drift across all 24 files).

### Dispositions

1. **Over-broad artifact range** (serious, `ea57306..4c5f24e` included unrelated concurrent commit `9763baf`): **adopted** — narrowed `Covers:` above to `9763baf..4c5f24e` so `owed.py` covers only the 3 Stage 2A commits (`28d2b6f`, `97e86cb`, `4c5f24e`) and leaves `9763baf` to its own review.
2. **Pending Acceptance 4 (`test-export.sh`)** (serious, `docs/notes/2026-12-07-claudisms-stage2a-review.md:47`): **adopted** — `GIT_CONFIG_GLOBAL=/dev/null bash .agents/test-export.sh` completed on committed tree `4c5f24e` with exit 0 (`Export checks passed.`), alongside `lint-contract.py` (`19,715/24,000` B, 22 pinned phrases hold), `test-lint-contract.py`, `lint-skills.sh` (`37 skill(s) clean`), `check-layout.py` (`134 scaffold links valid`), `test-agy.sh`, `test-opencode.sh`, and `test-codex.sh`.
3. **Pre-existing README lengths >300 lines** (minor, `.agents/README.md` 704 lines, `.agents/export/README.md` 413 lines): **accepted** (pre-existing reference manuals, neither grew in this change).
