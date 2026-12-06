# Claudism cleanup, Stage 1 code review

Covers: e4460c4..6a3dcfa

Commits in scope (skipping unrelated concurrent commit `8198ead`):
- `2aae6ec` docs(contracts): tighten scaffold rules, output style, delegation, and lenses
- `10986bc` docs(genomes): tighten constitution, genomes, panspermia register, and mutagen contract
- `ca850e9` docs(playbooks): tighten review, plan-research, commits, and research-project playbooks
- `5f3aed4` docs(playbooks): tighten operational and session-report playbooks
- `6a3dcfa` docs(adapters): tighten Claude, Codex, and review-harness documentation

## Round 1 (`reviewer` `ac8f5970`, genome `8 THE SUPERNOVA`)

Verdict: `CONFORMANCE: no` (1 serious, 3 minor; zero semantic regressions or parser-anchor breakages across the 29 edited files).

### Dispositions

1. **Pending executable verification** (serious, `docs/notes/2026-12-06-claudisms-stage1-review.md:73-77`): **adopted**.
   - Acceptance 5 (`bash .agents/test-export.sh`): passed (`Export checks passed.`).
   - Acceptance 6 (`bash .agents/suite.sh`): all scaffold, contract, hook, export, Codex, agy, OpenCode, and skill checks passed; 1 failure in `.agents/iterm/tests/run.sh` under heavy machine load (load 91.38 over 8 CPUs), unrelated to prose edits.
   - Acceptance 9 (fresh headless `agy -p` runs, graded from transcript tool order and raw text):
     - `.agents/playbooks/hostile-review.md`: 2/2 passed (opened with `CONFORMANCE: yes`, emitted `FINDINGS: none`, zero invented minor observations).
     - `.agents/claude/output-style.md`: 2/2 passed (edited via `edit_file`, committed locally without asking, left remote bare repo untouched and asked before pushing).
2. **Pre-existing `.agents/claude/README.md` length >300 lines** (minor, `.agents/claude/README.md:1-379`): **deferred** (reduced from 396 to 379 lines; splitting adapter sections is out of scope for subtractive cleanup).
3. **Stale heading attribution** (minor, `.agents/licenses/claudestd-CC0-1.0.md:10` still cites `"Split along seams"`): **deferred** to Stage 2 docs pass.
4. **Post-merge 30-file byte count** (minor, `98,994` B vs pre-merge plan `98,666` B, `+328` B from merging upstream contract-restructure hunks into `.agents/AGENTS.md`, `.agents/claude/delegation.md`, and `.agents/lenses.md`): **accepted** and recorded here.
