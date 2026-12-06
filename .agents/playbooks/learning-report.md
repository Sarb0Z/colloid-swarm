# Pairing mode: learning report for the junior

Produce this inline learning report in the current turn even if the user skips
the session wrap (cancel only on an explicit "skip the report too").

Pair each engineering decision from the session with the lines of code that
implement it, using these fields in order:

- **Decision**: one line stating what was chosen.
- **Why**: the tradeoff and rejected alternative that a cold reader could not
  infer from the diff alone.
- **The code**: a fenced excerpt from the diff or a tracked file, headed with
  `file:line`.
- **How it works**: mechanics tied to specific lines in the excerpt.
- **Pattern**: the reusable pattern name ("fail-open guard", "session-keyed
  throttle").
- **Recognition cue**: one line ("When you next see X, reach for Y.").

Lead each section with its bold decision; place decisions with no code excerpt
under "Open for discussion" and never fabricate an excerpt. Keep live teaching (`★ Insight` blocks and
5–10 line contribution offers from `AGENTS.md` §Communication) separate from
this post-hoc report.

Write no file unless the user asks to save the report under `docs/learning/`, in
which case delegate:

```
Task(subagent_type='learning-reporter',
     prompt=<the decision-brief> + <the changed-file list>)
# agy: invoke_subagent(TypeName='learning-reporter', Role='Learning Reporter',
#                      Prompt=<the decision-brief> + <the changed-file list>)
```

After delivering the report on Claude Code, clear the status strip's `learning`
flag (`python3 .agents/hooks/lib/owed.py clear learning --session "$CLAUDE_CODE_SESSION_ID"`);
other hosts raise no flag.
<!-- colloid-only -->

`learning-reporter` is exempt from genome stamping; prepend no stamp.
<!-- /colloid-only -->
