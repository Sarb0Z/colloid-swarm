# Session report: implementation

Summarize what the diff changes and what it costs. Gloss every newly named file,
symbol, or setting on first mention, stating observable behavior before code
mechanism:

- **Root cause** (for defects): proximate and underlying.
- **Decisions**: what was chosen and which alternative was rejected.
- **Verification**: exact commands run, passing tests, and exercised flows.
  Mark curl checks, spot checks, and local-only runs as partial; reserve
  "verified" for the end-to-end user path.
- **Remaining blockers, risks, or next steps**, if any.
- **Declined or filed review findings**, each with its reason.

Include a conventional commit message draft. On Claude Code, clear the status
strip's `report` flag after sending
(`python3 .agents/hooks/lib/owed.py clear report --session "$CLAUDE_CODE_SESSION_ID"`);
other hosts raise no flag.
