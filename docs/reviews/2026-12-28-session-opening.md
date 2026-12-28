# Hostile review: a smaller session opening

One round over the whole scope and one check of its fixes: a session is told to search the settled decisions instead of being shown every name, tool definitions load on demand, and the text agents load has no line breaks inside a paragraph. The same search instruction went to a second, private repository.

Covers: 27357d29..03116c84

## Plan

`reviewer` read the plan twice before any edit. Round 1: CONFORMANCE no, 1 blocking, 3 serious, 6 minor. The blocking finding was that the plan unwrapped contract files without the operator's OK; the 17 playbooks and `.agents/lenses.md` are held for it. Declined in part: `.agents/decisions.md` is copied to a second repository rather than linked, since Claude Code's Edit and Write tools refuse to write through a symlink. Round 2: CONFORMANCE yes, 2 minor, both adopted.

## Code

Reviewer: `reviewer` on opus (verbatim `.agents/playbooks/hostile-review.md` contract), on `27357d29..ab79d97b`. CONFORMANCE: yes. EFFECTS: none. Zero blocking, 1 serious, 5 minor.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The decision entry on line breaks reads as if the operator had approved unwrapping the held contract files | Fix: the entry names the files that wait and quotes the operator in full |
| 2 | minor | `workflow-spec` and `grill-me` tell a session to record each decision and do not carry the test for what deserves one | Defer: breadcrumb; `workflow-spec` is a contract file |
| 3 | minor | The second repository's `test-session-start.sh` stops at a list of switched-off servers that no longer holds, so the checks after it never run | Fix (`c7d4e63f`): the test uses a registry of its own, in both repositories. Breaking the server list, or its first-sentence rule, turns it red |
| 4 | minor | The search has no bound on the lines it prints | Defer: breadcrumb. Replaying 22 recorded searches with entries ranked by words matched put the right entry in the first six in 21 |
| 5 | minor | The post-compaction text and `genomes.md` are still wrapped | Fix (`03116c84`), with `panspermia.txt`, `.agents/mutagen.md` and 32 skill reference files. The messages of the gate hooks `stop-investigate.sh` and `post-edit-check.sh` wait with the contract files |
| 6 | minor | The debt log counts the workloop skill as over 300 lines and leaves out `session-start.sh` | Fix (`03116c84`) |

The check of the fixes, on `ab79d97b..03116c84`: CONFORMANCE yes, 1 serious, 2 minor.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 7 | serious | The entry that records the search instruction leaves out the test arm that beat it: the names with an equally clear instruction, 1 look-up against 4 | Fix: the entry gives that result, why the names still went, and the shipped wording's own figures |
| 8 | minor | The plan no longer describes what landed | Fix |
| 9 | minor | `.agents/mutagen.md` changed although the plan and `ab79d97b` said it waits for the operator | Accept: it is not a contract file, so the hold was the lead's own; the operator is told |

## Evidence

- `.agents/suite.sh` passed on `ab79d97b` and on `03116c84`. `.agents/redden.py 27357d29` reddened the one changed test file.
- Interactive sessions in this repository opened at 67,743 tokens with 55 tool definitions before, and at 41,875 with 14 after.
- A fresh session on the committed setting loaded the browser tools through `ToolSearch` and used them.
- With the shipped instruction, 12 of 12 fresh sessions here and 10 of 10 in the second repository read the ruling that declined the idea they were asked for.
- Every joined file has the same words as before, and all eight genome stamps match word for word.
