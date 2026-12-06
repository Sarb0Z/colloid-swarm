# Session report: investigation

Record the findings of a no-diff debugging or research session before the
context closes. Gloss every newly named file, symbol, or setting on first
mention, stating observable behavior before mechanism.

Lead with the root cause (proximate and underlying) for debugging, or the
question and answer for research, followed by:

1. **Question**: what was investigated and why.
2. **Findings**: conclusions tied to supporting files, commands, or sources.
3. **Ruled out**: eliminated hypotheses and why, so later passes skip them.
4. **Open questions, risks, and next step.**

On Claude Code, clear the status strip's `report` flag after sending
(`python3 .agents/hooks/lib/owed.py clear report --session "$CLAUDE_CODE_SESSION_ID"`);
other hosts raise no flag.
