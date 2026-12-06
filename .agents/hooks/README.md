# Hooks

Policies live in `policy/`; shared code lives in `lib/`. A host adapter
(`.agents/claude/README.md`) normalizes each payload for a policy.

| Policy | Events | What it does | Toggle |
| --- | --- | --- | --- |
| `qa-fingerprint.sh` | PreToolUse, PostToolUse and PostToolUseFailure on Agent; PostToolUse on TaskStop; StopFailure; UserPromptSubmit; PostToolBatch | Fingerprints the paths in `qa.state_paths` (`policy.json`) when a QA cell is dispatched. It compares them when the cell ends, and tells the lead at its next prompt or tool batch which paths changed. A cell that was stopped or died is reported as orphaned. It never blocks. Rules: `lib/state_fingerprint.py`. | `hooks.qa_fingerprint.enabled` |
