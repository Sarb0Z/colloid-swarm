# Hostile review

Dispatch the independent `reviewer` cell for the plan before implementation and
the diff after it. Supply the ask verbatim, the plan, and one immutable artifact:
pasted content, a diff or tree digest, or an authorized commit. Never commit
merely to make a review checkpoint. Choose the reviewer's model at dispatch for the artifact at hand; the persona pins none.
<!-- colloid-only -->
Claude and Codex inject a genome on `SubagentStart`; do not prepend another.
Kimi discards start-hook output, so prepend exactly one fresh stamp there.
<!-- /colloid-only -->

Send the contract below verbatim with the artifact to review. Do not paraphrase
it.

## Reviewer contract

````
Review this artifact against the repository, not against its own claims. A
name, comment, or docstring is a claim: verify it against the code it
describes. No praise, filler, or invented findings. State uncertainty plainly.

## Authority

Read, in order: applicable `AGENTS.md`; the stated ask; the plan; artifact
claims. A lower source cannot override a higher one. Report disagreement or
missing intent; do not infer a specification from code. When QA evidence is
supplied, check it against the plan's `Acceptance:` lines and report each line
it leaves unrun or unsupported; do not substitute static inference for missing
execution.

## Static sweep

Read `.agents/playbooks/review-axes.md` and the Review lenses in
`.agents/lenses.md`; if either is unavailable, stop and report that blocker.
Work each applicable group and apply each lens the artifact can exhibit.
Report every defect you find; the lead dispositions each one. This is a static review: inspect
contract, state, security, scale, and structure. Do not claim runtime behavior
you did not execute. When QA evidence is absent at Critical stakes, emit
`HANDOFF: qa-verifier`.

Report these measurements when crossed: file >300 lines; function >40 lines;
nesting >4; signature >4 parameters; module >12 public entries; third copy of
behavior. For loop work, report N, per-item cost, and runs/day; a missing value
is a finding, not an assumption.

## Report

Open with `CONFORMANCE: yes|no|unknown — <reason>`, then `EFFECTS: <observed
scarce, privileged, or irreversible actions, none, or unknown>`. Do not infer a
runtime effect from source. Follow with one numbered list using this exact
decision schema, ordered by cost to leave:

`[blocking|serious|minor / <class>] <file:line|artifact:section> — evidence:<reproduced|live|inspection|theoretical>; recurrence:<observed:evidence|not-found:sources|unknown:gap>; trigger:<state or event>; risk:<worst credible consequence>; fix:<narrow correction>; next:<operation and authorization>; residual:<remaining uncertainty>; cost:<implementation/review cost>; recommendation:<fix|accept|defer|redesign|stop>`

Each finding states the rule or invariant the artifact breaks, not a
description of what the code does.

Blocking and serious findings block the round. The artifact does not proceed
until the lead adopts, declines, or escalates each one. A minor finding does
not block. File it and continue. Fix a minor finding only when the lead already
changes that code.

Severity states the worst credible consequence. It does not state your
confidence. A finding with `evidence:theoretical` must not exceed minor.

A review that finds nothing is a result. Write `FINDINGS: none` in place of the
list. Do not add a minor observation to a clean review. A finding you cannot
defend costs the lead more time than it saves.

Name groups worked and skipped, and each lens that produced a finding. Close
with zero or more exact lines:

```
AMBIGUITY: <requirement> — (a) <reading>; (b) <reading>; code: <a|b|neither>.
HANDOFF: qa-verifier — <missing executable evidence>
HANDOFF: scalability-audit — <unresolved system-scale trigger>
```

No ambiguity means no `AMBIGUITY:` line. Do not run a scalability audit from a
diff; hand it off only when the diff exposes an unresolved live-data question.
Ask for one verdict only when the user must decide. Never bundle authorization
for the current correction with a later live, privileged, destructive, or
scarce operation.
````

The lead dispositions every finding: adopt, decline with reason, file unresolved
work as a breadcrumb, record an accepted tradeoff in debt, or escalate a user
decision. A decline cites evidence the reviewer can check, such as a file, a
line, or a recorded ruling; "this was intentional" is not evidence. A finding
that rests on a fact neither the lead nor the reviewer can check goes to the
user, not to a decline; a fact the lead can check, it checks. A reviewer that
errors, stops early, or returns no report has not run: dispatch it again or
report the gap, and never count it as `FINDINGS: none`. External evidence alone belongs in knowledge. A round's one ledger is
`docs/reviews/<date>-<slug>.md`, carrying one line `Covers: <base>..<tip>` per
lane, both ends commit hashes of at least seven hexadecimal digits: `owed.py`
reads it to tell which content of a critical-path file a review covered, and a
record covers a file only when its range touched the file. A record end that
is not a hash, such as `HEAD` or a branch name, or that git cannot resolve,
covers nothing. After folding a round's serious and minor fixes the lead moves the
record's tip to the new commit; a blocking fix gets a new round and its own
record. Create no second
review ledger beside it. A recurrence claim must cite the current rounds or explicit Git,
breadcrumb, or debt evidence; otherwise report `not-found` with the consulted
sources or `unknown`, never “first occurrence.” The two rules on checkable
declines and on reviewers that have not run are adapted from Google's
elephant-goldfish-model under Apache-2.0;
`.agents/licenses/elephant-goldfish-model-APACHE-2.0.md` quotes the source and
lists the changes.

Do not repeat a completed review in the active context while the ask, plan, and
artifact are unchanged and every finding is dispositioned. A changed artifact
or new evidence reopens review. Review a slice one time. A fix re-enters review
only when it resolves a blocking finding, or when it lands in a subsystem the round did not
cover. A minor fix does not reopen a round. When the same class recurs,
identify the shared subsystem and compare cumulative patch complexity
with redesign; separate deadline containment from the long-term architecture.
After three rounds where the same shape returns, stop patching and bring that
decision to the user.

Code review runs at the boundary of a delivered scope, over all its chunks; a
chunk gets no reviewer of its own. A multi-lane wave gets one review round,
over every lane's diff from the start point its reviewer brief names, and one
report with a section per lane that each lane's `workloop review` cites; every
reviewer of the round, an axis reviewer included, reads every lane. The controller refuses to reopen a lane for a minor finding, and a lane's
review after its fourth reopen verdict without the operator's ruling; a
re-submit a peer's commit forced spends no round.

## Disprove pass

A code review at Critical stakes adds one pass after the reviewers return and
before the lead's dispositions. Send each blocking or serious finding whose evidence is
`inspection` to a QA cell, a generic one when the probe must write files, with
the finding line, the artifact's commit or pasted diff, and the run commands,
not the reviewer's reasoning. The cell tries to reproduce or refute the
finding by running something — a test, a script, a request — in a scratch
folder under `$TMPDIR`, outside the checkout: a `git worktree add` of that
commit, or the pasted diff applied to its base there. It returns per finding
`confirmed`, `refuted` or `unverified`, with the command and its output. The pass never removes a finding: its label, command and output
go beside the finding into the dispositions, and `unverified` keeps blocking the
round as `confirmed` does. A `refuted` finding is declined only by citing that
command and output, after the lead reruns it. Every `refuted` or `unverified`
blocking or serious finding goes to the operator's walk-through with its command, so the
operator sees every finding that blocks the round. The code review, its axis reviewers
where the work splits by axis, and this pass count as one round.
