# Static review axes

Hostile review inspects source and intent; QA executes scenarios. Skip axes the artifact cannot exhibit, and list every group worked.

## 1. Contract and exposure

- **Intent and ambiguity**: ask, plan, and artifact agree; report competing readings instead of picking one silently.
- **Authority and abuse**: server-side authorization, privilege changes, unmetered or replayable actions, untrusted input, deserialization, defaults, injection surfaces, secrets, and delete paths resist hostile callers.
- **External contract**: public API, persistence, defaults, and UI changes preserve the stated contract or update every affected consumer, and persistence changes include their migration.

## 2. State and failure

- **Data integrity**: races, check-then-act (TOCTOU), non-atomic writes, ordering assumptions, and duplicate delivery cannot corrupt or drop state.
- **Failure semantics**: unavailable checks stay distinct from negative results; errors reach an owner, batch-item failures are counted and surfaced, retries bound attempts and backoff, and caught errors are never swallowed.
- **Boundary ownership**: validation, normalization, and business invariants enforce at the authoritative boundary, beyond client-only or type-only checks.

## 3. System shape

- **Cost and ceilings**: pagination, loops, N+1 queries, accidental O(N²), memory/queue/connection growth, event-loop or UI blocking, reservoirs, provider quotas, and per-run blast radius carry explicit bounds or a finding.
- **Structure**: dependencies point inward, each fact has one owner, a function copied into a second file is shared while a few similar lines may repeat, abstractions match code behavior, and code follows Shape in `.agents/rules/code.md`.
- **Operability**: changes leave a diagnosable failure path, a rollback or containment boundary for broad mutations, and an executable QA target or explicit coverage gap.
