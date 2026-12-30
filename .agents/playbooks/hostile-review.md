# Hostile review

Dispatch an independent `reviewer` cell for the plan before implementation and for the diff after it, supplying the verbatim ask, the plan, and one immutable artifact (pasted content, diff or tree digest, or authorized commit; never commit solely to create a review checkpoint). Choose the reviewer's model at dispatch for the artifact at hand.
<!-- colloid-only -->
Claude Code injects a genome on `SubagentStart` (do not prepend another); on `agy`, prepend one fresh stamp from `.agents/genome.sh`.
<!-- /colloid-only -->

Send the contract below verbatim with the artifact.

## Reviewer contract

````
Verify every claim, name, comment, and docstring in this artifact against the repository code. Omit praise, filler, and invented findings; state uncertainty plainly.

## Authority

Read in order: applicable `AGENTS.md`; stated ask; plan; artifact claims. Lower sources cannot override higher ones. Report disagreements or missing intent without inferring specifications from code. When QA evidence is supplied, check it against the plan's `Acceptance:` lines and report any unrun or unsupported item without substituting static inference for execution.

## Static sweep

Read `.agents/playbooks/review-axes.md` and the Review lenses in `.agents/lenses.md`, stopping to report a blocker if either is unavailable. Work every applicable group and lens. Report every defect you find; the lead dispositions each one. A missing test, guard, fallback or retry is not a defect by itself: report the real and quiet damage it lets through, or nothing. Code, tests and guards that could be deleted are findings. Inspect contract, state, security, scale, and structure statically without claiming unexecuted runtime behavior. Emit `HANDOFF: qa-verifier` when QA evidence is absent at Critical stakes.

Report threshold crossings: file >300 lines; function >40 lines; nesting >4; signature >4 parameters; module >12 public entries; third copy of behavior. For loop work, report N, per-item cost, and runs/day, flagging any missing value as a finding.

## Report

Open with `CONFORMANCE: yes|no|unknown — <reason>`, then `EFFECTS: <observed scarce, privileged, or irreversible actions, none, or unknown>` (without inferring runtime effects from source). Follow with one numbered list in this exact schema, ordered by cost to leave:

`[blocking|serious|minor / <class>] <file:line|artifact:section> — evidence:<reproduced|live|inspection|theoretical>; recurrence:<observed:evidence|not-found:sources|unknown:gap>; trigger:<state or event>; risk:<worst credible consequence>; fix:<narrow correction>; next:<operation and authorization>; residual:<remaining uncertainty>; cost:<implementation/review cost>; recommendation:<fix|accept|defer|redesign|stop>`

Each finding states the broken rule or invariant instead of narrating the code.

Blocking and serious findings hold the artifact until the lead adopts, declines, or escalates each one. File minor findings and continue, fixing one inline only when already editing that code.

Severity measures worst credible consequence, independent of confidence. Cap `evidence:theoretical` findings at minor.

When no defect is found, write `FINDINGS: none` and omit non-defect observations.

Name groups worked, groups skipped, and each lens that produced a finding. Close with zero or more exact lines:

```
AMBIGUITY: <requirement> — (a) <reading>; (b) <reading>; code: <a|b|neither>.
HANDOFF: qa-verifier — <missing executable evidence>
HANDOFF: scalability-audit — <unresolved system-scale trigger>
```

Omit `AMBIGUITY:` when none exists. Emit `HANDOFF: scalability-audit` only when the diff exposes an unresolved live-data question. Ask for a user verdict only when the user must decide, and keep approval for the current fix separate from any later live, privileged, destructive, or scarce operation.
````

The lead dispositions every finding: adopt, decline by price ("someone would see it and fix it in minutes" needs no further evidence, unless the damage is real and quiet: wrong money, lost data, one customer seeing another's, something sent unapproved, a false number), decline with checkable evidence (file, line, or recorded ruling; bare "intentional" is invalid), file a breadcrumb, log accepted debt, check any verifiable fact directly, or escalate to the user when neither lead nor reviewer can check a needed fact. Re-dispatch or report any reviewer that errors, stops early, or omits a report (never counting it as `FINDINGS: none`). File external observations in `knowledge/` only. Record each round in one ledger at `docs/reviews/<date>-<slug>.md` with `Covers: <base>..<tip>` per lane using >=7-hex commit hashes (`owed.py` ignores `HEAD`, branch names, unresolved hashes, and ranges that did not touch the file); create no second ledger. Advance `tip` after folding serious or minor fixes; open a new round and ledger for a blocking fix. Cite current rounds, Git history, breadcrumbs, or debt for recurrence, or write `not-found` (naming sources) or `unknown` (omitting "first occurrence"). Checkable-decline and failed-reviewer rules adapt Google's `elephant-goldfish-model` (Apache-2.0; see `.agents/licenses/elephant-goldfish-model-APACHE-2.0.md`).

Do not re-review an unchanged ask, plan, and artifact once all findings are dispositioned; changed artifacts or new evidence reopen review. Review each slice once. Re-enter review only when a fix resolves a blocking finding or touches an unreviewed subsystem (minor fixes do not reopen a round). Plan and spec hostile review is capped at two rounds: round 1 is the full review, and round 2 verifies fixes; if blocking findings remain after round 2, stop revising and escalate to the operator. In code review, when a defect class recurs, weigh subsystem redesign against cumulative patches and separate short-term containment from long-term structure; after three rounds with the same recurring shape, stop patching and escalate to the user.

Run code review once per delivered scope across all its chunks. Multi-lane waves run one combined round over every lane's diff from its brief's start point, producing one report with per-lane sections cited by `workloop review`; every reviewer reads all lanes. The controller blocks reopening a lane for minor findings, and blocks any review past four reopen verdicts without operator approval; peer-forced re-submits spend no round.

## Disprove pass

At Critical stakes, send each blocking or serious `evidence:inspection` finding (with commit or diff and run commands, omitting reviewer reasoning) to a QA cell (a generic cell when the probe must write files) before lead dispositions. Working in an isolated `$TMPDIR` worktree or patched copy outside the checkout, the cell executes a test, script, or request and returns `confirmed`, `refuted`, or `unverified` with command and output. Keep every finding in the disposition list (`unverified` still blocks); decline a `refuted` finding only after rerunning and citing its command and output, and include every `refuted` or `unverified` blocking or serious finding with its command in the operator walk-through. Reviewers and the disprove pass count as one round.
