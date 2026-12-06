---
applyTo: '.claude/**'
paths:
  - '.claude/**'
---

# Claude Adapter Layer Rules

## Business Invariants
- `.claude/` symlinks mirror canonical files owned elsewhere; edit the canonical target directly and never write through a symlink.

## Abnormal Cases and Rationale
- `settings.local.json` holds gitignored per-operator local config; never commit it.

## Out of Scope
- Tool documentation owns Claude Code settings semantics; omit them here.
