---
name: release-hardening
description: Hardens an already-built project into a production-grade release without adding new features. Covers property-based and fuzz testing, performance profiling and flame graphs, native security scanning, edge-case and nonfunctional polish, and synced docs. Run only when the user explicitly requests or approves a pre-release hardening pass.
disable-model-invocation: true
---

# Release Hardening

## Hard Boundaries

- **Explicit opt-in only.** Run this skill only when the user explicitly invokes `/release-hardening` or explicitly replies yes to a first-launch / major-release offer. Never start or push a hardening pass unasked on routine commits, PRs, or drafts.
- **No new features.** Adding new user-facing capabilities during hardening breaks expectations and reopens design. File any feature idea discovered along the way as one line in `.agents/breadcrumbs.md` and keep moving.

## Five Hardening Tracks

Work the tracks that apply to the project's stack and architecture; skip inapplicable tracks with a one-line reason (for example, no network server to DAST-scan).

### 1. Property-Based & Fuzz Testing

Target the surfaces where handcrafted example tests miss edge cases: parsers, serializers, validators, state transitions, pricing/money math, and boundary inputs.

- Use the stack's standard property/fuzz tool:
  - Python: `hypothesis` (plus `atheris` for native/parser fuzzing)
  - TypeScript / JavaScript: `fast-check`
  - Rust: `proptest` / `cargo-fuzz`
  - Go: `go test -fuzz`
  - Dart / Ruby: `kiri_check` / `pbt`
- Derive expected invariants from something simpler than the implementation (round-trips, conservation laws, idempotency, monotonicity, crash/panic freedom). Keep each property only after a planted defect makes it fail.
- Keep normal-suite property runs within the suite's time budget; place long fuzz corpora in a non-blocking job or manual command.

### 2. Performance Profiling & Flame Graphs

Measure real hot paths under realistic data sizes and concurrency before optimizing anything.

- Capture an actual profile or flame graph with the stack's native profiler:
  - Python: `py-spy record -o flame.svg -- <cmd>` or `cProfile` + `snakeviz`
  - Node / TypeScript: `node --cpu-prof`, `clinic flame`, or Playwright/Chrome DevTools Performance trace for web UIs
  - Go: `go test -cpuprofile` / `go tool pprof`
  - Rust: `cargo flamegraph`
- Pair hot-path profiling with the `perf-budget` skill (bundle size, cold start, API p95) and `scalability-audit` when load or data growth (`N`) drives latency or memory.
- Fix measured bottlenecks and record before/after numbers from commands; revert any optimization that does not measurably improve the bottleneck.

### 3. Security Hardening

Route directly into the harness's native security capabilities rather than inventing a checklist:

- Run **`security-scan`** (secrets and vulnerable dependencies) and the package manager's native audit (`npm audit`, `pip-audit`, `cargo audit`, `govulncheck`).
- Run **`security-audit`** (systematic OWASP source review: auth, authz, sessions, validation, rate limits, SSRF, injection).
- Run **`pentesting`** (adversarial red-team static recon + exploit chains) on high-value surfaces.
- When a live localhost or authorized staging target runs, escalate leads into **`dynamic-security-scan`** (Nuclei + Katana active checks).

### 4. Edge Cases & Nonfunctional Polish ("Round the Corners")

Audit the operational failure modes first drafts leave rough:

- **Timeouts & bounded retries:** every outbound HTTP, DB, queue, and subprocess call carries an explicit timeout and capped backoff; no unbounded waits or silent hangs.
- **Idempotency & graceful shutdown:** retried webhooks/jobs do not double-charge or corrupt state; servers drain in-flight requests on `SIGTERM` and close pools cleanly.
- **UI & API failure states:** loading, empty, partial, offline, and error states render clearly with zero internal IDs, raw stack traces, or dead controls.
- **Observability & rollback:** structured logs redact secrets/tokens, health/readiness endpoints check real dependencies, and rollback/backup steps are verified.

### 5. Documentation Sync

Align every operator- and user-facing document with the shipped code:

- Check `README.md`, runbooks, environment-variable tables, CLI flags, API examples, and setup commands against actual behavior; run documented commands where safe and fix or remove stale instructions.
- Verify no internal codenames, dead scripts, or outdated defaults remain.

## Exit Report

Close the hardening pass with one summary table covering all five tracks, followed by open risks and `not obtained:` items:

| Track | Tool / Command Run | Findings Fixed | Skipped / Not Obtained |
| --- | --- | --- | --- |
| 1. Property & fuzz testing | `<command>` | `<count + summary>` | `<reason or none>` |
| 2. Profiling & flame graphs | `<command>` | `<before -> after>` | `<reason or none>` |
| 3. Security hardening | `<skills / commands>` | `<count + summary>` | `<reason or none>` |
| 4. Edge cases & nonfunctionals | `<checks>` | `<count + summary>` | `<reason or none>` |
| 5. Documentation sync | `<docs checked>` | `<count + summary>` | `<reason or none>` |
