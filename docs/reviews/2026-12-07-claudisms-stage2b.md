# Stage 2B Claudisms Cleanup — Diff Review

Covers: f82390b..6516294

## Scope

- `bb55c07` — `docs(skills): tighten core standalone skills and remove claudisms` (9 files: `workloop/{SKILL,shapes}.md`, `diagnosing-bugs/SKILL.md`, `.agents/licenses/mattpocock-skills-MIT.md`, `search-and-cite/{SKILL,AGENTS}.md`, `panspermia-mutation/{SKILL,AGENTS}.md`, `test-harness/SKILL.md`)
- `911b3b4` — `docs(skills): tighten audit and domain skills and remove claudisms` (17 files: `market-researcher/{SKILL,AGENTS,finding-gaps,finding-analogues,brief-template}.md`, `pentesting/{SKILL,AGENTS}.md`, `scalability-audit/{SKILL,references/laws}.md`, `page-load-audit/SKILL.md`, `security-audit/SKILL.md`, `seo-geo-growth-audit/references/{geo,gtm-motions,local,pseo}.md`, `mobile-responsive-web/references/responsive-images.md`, `react-native-expert/AGENTS.md`)
- `6516294` — `docs(showcase): rebuild source panels after Stage 2B skill edits` (`demo/scaffold-showcase.html`, `demo/scaffold-showcase.artifact.html`)

## Verification

- `bash .agents/lint-skills.sh` -> `lint-skills: 37 skill(s) clean`
- `GIT_CONFIG_GLOBAL=/dev/null bash .agents/test-export.sh` -> `Export checks passed.`
- `GIT_CONFIG_GLOBAL=/dev/null python3 .agents/check-layout.py` -> `layout: 134 scaffold links valid`
- `python3 demo/embed-src.py && python3 demo/check-inventory.py` -> `showcase: 36 hook policies, 37 skills, 109 source panels — page matches the repository`

## Findings and Dispositions

### Diff review (`f82390b..911b3b4`, reviewer `739030c1`, Quasar genome)

1. **[blocking / external-contract] `demo/scaffold-showcase.html` stale source panels for 10 modified skills.**
   - **Disposition:** Adopted and fixed in `6516294`. Ran `python3 demo/embed-src.py` and verified `python3 demo/check-inventory.py` passes (`showcase: 36 hook policies, 37 skills, 109 source panels — page matches the repository`).
2. **[minor / structure] Pre-existing >300-line skill bodies (`workloop/SKILL.md` 497 lines, `test-harness/SKILL.md` 309 lines).**
   - **Disposition:** Accepted. Both are within `.agents/lint-skills.sh`'s 500-line ceiling (`workloop/SKILL.md` moved from 500 to 497 lines); further splitting is out of scope for Stage 2B.

All 26 modified files in `f82390b..911b3b4` matched the approved dossier (`docs/notes/2026-12-07-claudisms-stage2b-review.md`) with zero hunk mismatches.
