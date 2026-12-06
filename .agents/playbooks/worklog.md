# Work log

Maintain the agent's daily working record when `hooks.worklog.enabled` is `true`
in `.agents/config.json` (`session-start.sh` prints today's path: gitignored
`.agents/worklog/YYYY-MM-DD.md` by default, or `hooks.worklog.dir` beside the
repository once write access is granted). Exempt from user-voice and external-deliverable
rules.

## When

Amend today's single `YYYY-MM-DD.md` file after each feature unit, fix round,
migration, deploy, or customer-facing decision.

## Sections

| Section | Contains |
|---|---|
| Summary | Status table plus items affecting customers or the business |
| Work completed | Per item: change, customer/business outcome, deliverable |
| Findings | Customer/business impact first, technical detail second |
| Needs a decision | Open questions with owners, mirroring `breadcrumbs.md` |

End with one verification line: suites run, results, build state, and unchecked
surfaces.

## Rules

- Lead with customer/business outcomes before functions or `file:line` paths
  ("An order can be charged twice when the customer retries checkout").
- Record outcomes only, omitting dead ends and revised assumptions (except to
  correct a false conclusion someone might still act on); put durable rationale
  in `.agents/decisions.md`.
- Mirror open questions from `.agents/breadcrumbs.md` and settled rulings from
  `.agents/decisions.md` without storing standalone state, forward plans, or
  artifact indexes.
- Never log secrets, credentials, or customer personal data.
