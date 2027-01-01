# Lenses

The root `AGENTS.md` carries the Plan lenses for every workflow (`workflow-build`'s Plan row and `workflow-spec`'s spec row ask for a `Lenses:` block from them) and invokes the Stuck lens after two failed fixes; the reviewer contract invokes Review lenses. Apply every lens the artifact can exhibit and record each one that changed the plan, fix, or findings alongside what changed. Weigh scope-expanding answers against the Gall's Law and YAGNI rule that closes the root's Plan lenses, and bring rewrites beyond the ask to the operator.

## Plan

Fires at the Build plan step and on Standard or Critical specs.

- **What higher-level abstraction would make this entire problem disappear?** Catches machinery built for a problem that a reframing removes.
- **Reduce this problem to its irreducible constraints and rebuild it from zero.** Catches constraints inherited from the current code shape.
- **Carve the problem at the joints.** Catches modules split by file, layer, or ticket instead of domain boundaries.
- **What would a principal architect immediately rewrite before even starting this?** Catches weak foundations the change will outgrow: make the change easy, then make the easy change.
- **Find every implicit state machine.** Catches flags, nullable fields, and status strings that combine into undesigned states.
- **Concession drift: you will get money pumped.** Compare the plan's trade-offs together: if individually reasonable concessions leave the result worse than the starting state, reject one.
- **If a step is expected to take hours, assume you are probably doing the wrong thing.** Catches serial waits, exhaustive runs and hand-driven loops that a narrower check, a cheaper proof, or steps run side by side would replace.

## Stuck

Fires after two failed fixes.

- **Are you in a rabbit hole, duct-taping custom fixes together? Is there a native way of doing this that would be cleaner?** Catches hand-built workarounds for capabilities the framework, platform, or library already has.

## Review

Fires in the hostile reviewer's sweep for plans and diffs.

- **Design the single test that breaks this design on day one.** Catches the central untested assumption.
- **Find every implicit state machine.** Check whether a flow can skip a step, run backwards, enter an invalid state, replay a finished run, or leave step 1 unreverted when step 2 fails, and check how new flags or statuses interact with existing ones.
- **You will get money pumped.** Check for cycles of individually permitted actions (refund and reuse, cancel and resubscribe, retry, transfer) that drain pricing, credits, quotas, or state invariants.
- **Is there a native way of doing this that would be cleaner?** Catches custom machinery that a conventional tool already does: a mechanism from the root's Normal first list, or an improvised step, built by hand where a maintained tool, platform feature or documented procedure does the job, or a conventional tool turned down on a drawback that does not apply here. Ask it before hardening the custom piece.
- **Look one abstraction layer up.** Inspect the caller, wrapper, or subsystem directly above what changed or was built: that is usually where the abstraction that makes the problem disappear, a redundant inner guard or wrapper, or a missed caller/contract impact lives.
- **Recover the minimal semantic model (for state-heavy changes, async flows, and refactors).** Map (1) **State** (every value that changes what the user sees), (2) **Transitions** (what commutes, what is idempotent, what is order-dependent), and (3) **Dependencies** (what must hold before each effect fires). Flag nondeterminism in awaits, retries, and event order, invariants enforced by hope, one fact stored in two places drifting apart, and work that never reaches the screen. Split proposed refactors into *provably equivalent* and *trust me* — for every *trust me*, give the smallest input or interleaving that breaks it.
