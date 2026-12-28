# Hostile review: finished agents' reports stay quiet

One round over the fix that stops `workloop-inbox.sh` adding the run status to a finished background agent's report.

Covers: 73009d75..b5c9db6e

Reviewer: `reviewer` on opus (verbatim `.agents/playbooks/hostile-review.md` contract), on `cb51f289`. CONFORMANCE: yes. EFFECTS: none privileged or irreversible. Zero blocking, zero serious, 6 minor.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | minor | `skills/workloop/SKILL.md` and `.agents/README.md` say the lead hears run status at every prompt | Fix: both name the exception (folded) |
| 2 | minor | `state_fingerprint.py` `notified` knows only `<task-notification>`, so `sweep` can close a QA record as "orphaned" while its report arrives; one live case, 2026-12-25 | Deferred to a breadcrumb: outside the ask |
| 3 | minor | A running agent that quotes the frame at the start of a line is read as finished | Accept: none of 126 such messages in local transcripts holds the frame, and the next prompt brings the status back |
| 4 | minor | No test case for `<cross-session-message>` | Fix: case added to `test-workloop-inbox.sh` (folded) |
| 5 | minor | The commit message's 681 injections did not reproduce; the reviewer counted 917 by latest preceding prompt | Decline the number, fix the wording: 681 is 601 plus 80 in the two repositories that carry `4800a4f2`, following each injection's `parentUuid` to its prompt; the message states that rule |
| 6 | minor | `test-workloop-inbox.sh` is over 300 lines | Accept: over the limit before this change |

QA: `qa-verifier` passed 5 of 5 acceptance items. In live `claude -p` sessions, with the once-per-session marker removed between prompts, the hook at `73009d75` added 210 bytes to the agent's report and the fixed hook added 0. `.agents/redden.py` reddened `.agents/test-workloop-inbox.sh`.
