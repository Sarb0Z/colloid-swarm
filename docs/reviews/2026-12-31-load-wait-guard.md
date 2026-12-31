# Hostile review — waits for load and overlong agents

Covers: 1f68e323..50bafc99

Ask: "we need to guard against this kind of thing", after a tester spent 80 minutes on a check, 13 of them waiting for the machine's load to drop; then to build it all here and be reminded to port it.

## Code review (round 1 on `1f68e323..f2570f3b`, fixes folded in)

Reviewer: one independent `reviewer` (Opus). `CONFORMANCE: no`: 0 blocking, 1 serious, 9 minor.

1. **Serious — a load loop whose sleep length is a variable passed in the background** (`wait-gate.py`, `note_sleep`). Reproduced by the lead: exit 0 before, exit 2 after. **Adopted.**
2. **Minor — some loops that only print the load are refused** (two substitutions in one unquoted `echo`; a value assigned, then printed). **Declined by price:** the refusal is visible and reworded in seconds, and none of the 16 refusals in a 60-day replay was one.
3. **Minor — `eval/cell-time.py` did not count the new refusal or background load waits.** **Adopted:** a number would have been false.
4. **Minor — the demo card claimed every wait for load; the gate reads `loadavg` only.** **Adopted** in the wording. Load loops inside a script written by heredoc still run: 2 in 60 days, both timing the suite.
5. **Minor — time spent on an open permission prompt counted towards the 30 minutes.** **Adopted;** checked by driving `observe` and `complaint` directly.
6. **Minor — the 30 minutes count from the first turn that ends with the agent out, not from its start.** **Adopted** in the README; the clock stays.
7. **Minor — two policy headers, `stall_watch.py`'s docstring and `delegation.md` described the old rules.** **Adopted** for the first three. Declined for `delegation.md`: every session loads it, and the wake-up explains itself.
8. **Minor — a guard fix routed as Fix never loaded the `Port:` rule.** **Adopted** in `workflow-fix`: this very change was routed that way.
9. **Minor — an agent recorded before the change has no `since`.** **Accepted:** one session's watch, once.
10. **Minor — `watch` is over 40 lines.** **Accepted:** it was before the change.

## Evidence

- **Gate replay:** 311,189 Bash commands of 60 days; 16 refused as waits for load, each read and real, 9 of them background waits the old gate passed; no other verdict changed in the 96 that name `loadavg` or in 44,442 others.
- **QA on `f2570f3b`, live:** an idle session with a 3-minute agent limit was woken once, 180 s after its turn ended, by an agent that kept working for 9 minutes; a silent agent was reported after one limit; 20 of 20 gate calls through the registered command as expected.
- **`redden.py`:** both changed tests fail without the change.
- **Wording, fresh Opus sessions:** a correct `Port:` line in 2 of 2 as Scaffold and 2 of 2 as Fix; 0 of 1 without the rule, which noticed the gap but offered a full sync.
