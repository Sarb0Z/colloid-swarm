# Infrastructure as code

Read before changing hosted, production, or staging state (`.agents/rules/conduct.md`, Changes live in the repository).

Declare hosting settings, environment variables, auth config, secret names, DNS, schemas, and seed data in the repository and apply them via committed code (CI workflow or idempotent plan/apply tool that reports drift before mutating) so state stays reproducible, auditable, and comparable across environments.

Limit dashboard edits and ad-hoc scripts to diagnosis or containment, landing the repository declaration and apply path in the same session. Keep secret values in the secret store or gitignored env files; commit only secret names and sources.
