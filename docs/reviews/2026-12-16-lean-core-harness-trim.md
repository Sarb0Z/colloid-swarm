# Hostile review: lean-core harness trim

One round over the 3-commit stack implementing `docs/handoff/2026-12-16-lean-core-harness-plan.md`:
- `975d7fd` `chore(hooks): remove done-prime, research-prime, and label-warn hooks`
- `4800a4f` `fix(hooks): quiet 9 kept hooks and eliminate duplicate context noise` (review fixes folded via autosquash rebase)
- `5199218` `docs(workflows): tighten Critical workflow ceremony and cap plan review`

Covers: 4c5a090..5199218

Reviewer: `reviewer` (verbatim `.agents/playbooks/hostile-review.md` contract). Initial CONFORMANCE: no (4 serious, 2 minor; zero blocking). EFFECTS: unknown (no runtime execution in static review; `codex/trust-hooks.py` run separately).
Critical disprove pass: generic QA cell executed isolated `$TMPDIR` probes against `1d79c58` and returned **confirmed** on all 4 serious findings.

| # | Severity | Finding | Disprove | Disposition |
|---|---|---|---|---|
| 1 | serious | `untrusted-content.sh:33-50`: Python `urlparse` reads `http://evil.com\@localhost/` and `http://evil.com\@127.0.0.1/` as loopback while WHATWG/Chromium navigates to `evil.com` | confirmed | Fix: reject backslashes, control/whitespace chars, userinfo (`@`, `username`, `password`), and invalid ports in `is_loopback()`; added firing tests in `.agents/test-untrusted-content.sh` (folded into `4800a4f`) |
| 2 | serious | `workloop-inbox.py:331-351`: unguarded non-atomic `marker.write_text`/`marker.unlink` crashes with `PermissionError` when `.agents/` is read-only, dropping the digest | confirmed | Fix: atomic temp-file + `os.replace` writes and `try/except OSError` logging to stderr in `_write_marker`/`_clear_marker`, still returning the digest with exit 0; added read-only `.agents/` firing test in `.agents/test-workloop-inbox.sh` (folded into `4800a4f`) |
| 3 | serious | `agent_deaths.py:161-180`: exact slug matching and empty `.jsonl` handling falsely suppress and cache `ELSEWHERE` for own-checkout subdirectory slugs (`<repo>-apps-web`), raw/non-realpath worktrees, and empty-transcript corrupt-`meta.json` agents | confirmed | Fix: match real and raw worktree root slugs plus `<slug>-*` subdirectory prefixes, require observed `cwd`/`edits` (or corrupt JSON in non-empty `.jsonl`) before suppressing; added subdirectory and empty-jsonl firing tests in `.agents/test-agent-deaths.sh` (folded into `4800a4f`) |
| 4 | serious | `workloop-inbox.py:314-326,343-351`: `SessionStart` with cells out ran `main_block` twice (doubling Git/Docker work), and hourly `worktrees` hashed into `.inbox-lead-<safe>` caused the next prompt to spuriously re-emit unchanged lead digests | confirmed | Fix: factor `_main_blocks` to run `lane_notes`/`size_notes`/`foreign_orphans` once; hash `.inbox-lead-<safe>` over persistent sections only and append `worktrees` independently; added firing tests in `.agents/test-workloop-inbox.sh` (folded into `4800a4f`) |
| 5 | minor | Stale docstring in `workloop-inbox.py`, stale `session-start` and `untrusted-content` cards in `demo/scaffold-showcase.html`, and missing `→ <its result>` in local `.agents/decisions.md:535` | — | Fix: updated docstring, showcase cards (re-ran `demo/embed-src.py`), and restored `→ <its result>` in local `.agents/decisions.md` (folded into `4800a4f`) |
| 6 | minor | Structural size ceilings: `lead_block` >40 lines, plus pre-existing >300-line files (`agent_deaths.py`, `workloop-inbox.py`, `iterm_attention.py`, etc.) | — | Partial fix / deferred: extracted `_dedupe_lead`/`_write_marker`/`_clear_marker` bringing `lead_block` under 40 lines; deferred splitting pre-existing >300-line modules |

QA & Verification:
- `qa-verifier` verified Acceptance items 1–12 with zero failures (before fold, and re-verified after review fixes).
- `.agents/redden.py 4c5a090` reddened 11/13 changed test files; `.agents/test-agent-waits.sh` passed legitimately (marker-cleanup adaptation only); `.agents/test-provenance-gate.sh` was sharpened to pair `predates` with a defect noun (`failure`) so it reddens against unpatched `ratchet-claim.sh`.
- Fresh-session contract probes (Acceptance 11): 4/4 passed on `claude-opus-5-5` (2/2 Critical small-fix fast path routing `Workflow: Fix · Stakes: Critical` with containment + pre-fix operator OK and no `grill-me`/spec review; 2/2 primary-ask drift check pausing and asking before opening a nested sub-spec).
- Full `.agents/suite.sh` run on landed tree.
