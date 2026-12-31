---
name: implement-and-test
description: "How a writer implements a change, and what earns a test or a guard. Load before the first code edit."
---

# Implement and test

## When

- **Who.** Whoever writes the change: the lead, or a writing cell.
- **Moment.** Before the first code edit of a Build or a Fix.

## Steps by stakes

At Disposable stakes, run the change once, for real. At Standard and Critical, every step below.

- **Stale findings.** First re-open each findings row whose file changed since the table was read (`git diff --stat <commit> -- <paths>`).
- **Documented procedure.** Before writing your own method for a step, open the project's README, Makefile and scripts and the framework's docs for the documented way, and use it; skip or replace one of its steps only after it fails or a constraint observed here rules it out, and say so.
- **Decisions list.** From the first edit, keep a running list of the taste, design and approach decisions that weren't in the prompt, each with the other options you considered. The final message carries it just before the closing lines; a cell returns it to the lead as `DECISIONS:`, and the lead passes it on.
- **One piece at a time.** Build one behaviour, run it for real, then start the next. Try the direct version first and let it break: git undoes it.
- **The default is no test.** The same goes for a guard, a lint, a fallback, a retry and a setting. Ask what happens if it is not there and the thing breaks. Someone would see it and fix it in minutes: add nothing, and do not offer it. Add one only where the damage is real and quiet: money is wrong, data is lost, one customer sees another's, something goes out that nobody approved, or a number is false. Then one test per such rule, nearest the real use, not one per input and not one per layer.
- **Judge the pile, never the item.** "It only takes 0.01 seconds" is how a proof comes to take twenty minutes.
- **Data is checked once,** where it comes in. Code after that trusts it.
- **Lines the user will write.** When the user says they will write a part, or you will offer them one (the root's Contributions rule), write a working default there first and run it, never a stub that raises; then give them its 5–10 lines to replace.

The root `AGENTS.md` holds the rest of how a change is tested, for every workflow: its Tests, Evidence for a fix, Regressions, Verification and Orchestration rules.

## Done when

- The change has run for real, and each test you added names the quiet damage it stops.
