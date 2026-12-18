# Hostile review: client-facing channels rule

One round over the contract diff in `AGENTS.md`, `.agents/skills/workflow-write/SKILL.md` and `.agents/contract-pins.txt`.

Covers: 69d669ac..4e76c6e4

Reviewer: `reviewer` on opus. CONFORMANCE: no. EFFECTS: none.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | "leave no placeholder" contradicts the Placeholders bullet, so user-voice copy in a client repository has no allowed form | Fix (operator ruling): "with no placeholder in their place", 4e76c6e4 |
| 2 | serious | "Flag each … in the reply" dropped "to the operator", so a ticket reply can carry the flag | Fix (operator ruling): "Flag each to the operator … in your reply", 4e76c6e4 |
| 3 | serious | "assume yes when unsure" puts repository ledgers, handoffs and `debt:` comments in scope, against Durable state | Fix (operator ruling): "repository ledgers, handoffs and code excluded", 4e76c6e4 |
| 4 | serious | The staged satellite kit `.workloop/sync-2026-12-18/kit-new` was exported from d5d074a3 and carries the old wording with no pins | Escalated: that sync belongs to another session; re-export from 4e76c6e4 before applying it to the satellites |
| 5 | minor | "asks to anyone" bans routine assignments and review requests on client boards | Declined: operator ruled the rule stays strict (2026-12-18) |
| 6 | minor | The Write row and Done line paraphrase the root wording and drop its fallback and exception | Fix: both reuse the root wording verbatim, 4e76c6e4 |
| 7 | minor | `for the meeting:` lines have no slot in the Closing lines order, and nothing says a cell returns them to the lead | Deferred: breadcrumb; 114 bytes of contract budget remain |
| 8 | minor | No exit when the operator explicitly asks for a question to be posted on a client channel | Deferred: breadcrumb |
| 9 | minor | The fresh-session runs used only claude-sonnet-5-5 and recorded no pass condition | Fix: two fresh claude-opus-5-5 runs with stated pass conditions (ticket update, client-repo hero copy), 2/2 pass, recorded in 4e76c6e4's message |
