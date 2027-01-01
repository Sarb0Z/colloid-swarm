---
trigger: glob
globs: '**/*.test.*, **/*.spec.*, **/*_spec.*, **/*_test.*, **/test_*.py, **/test-*, **/tests/**, **/test/**, **/spec/**, **/__tests__/**'
paths:
  - '**/*.test.*'
  - '**/*.spec.*'
  - '**/*_spec.*'
  - '**/*_test.*'
  - '**/test_*.py'
  - '**/test-*'
  - '**/tests/**'
  - '**/test/**'
  - '**/spec/**'
  - '**/__tests__/**'
---

# Testing Rules

This rule governs test code in every stack. A stack pack's own testing lines add to it.

## What to test

- **The default is no test.** `.agents/rules/code.md` ("Nothing on speculation") says what earns one: damage that is real and quiet. One test per such rule, nearest the real use, not one per input and not one per layer. A tool that agents can easily break by accident gets one end-to-end check.
- **How:** make the bad state impossible in the type; otherwise test pure logic with plain values, or the boundary against the real dependency; mock only outgoing effects (an email sent, a payment charged), never what the code reads.
- Never special-case a test, weaken an assertion, or edit what a test runs against to make it pass. Delete a disposable one that guards nothing real; a sanctioned one that looks wrong is a reason to stop and say so.

## Sanctioned and disposable tests

- A **sanctioned test** is one the operator approved as encoding behaviour they care about; `tests.sanctioned` in `.agents/policy.json` lists it with what it depends on (fixtures, setup files, runner and test-selection files). Its failure is always a defect. Change or delete one only with the operator's OK: name the change and its reason to the operator in your reply. A hook warns when you touch one. The publish-approval dialog names the protected changes a push carries, and the operator's yes to that push is the approval; run `git push` as its own command, since the guard refuses a push chained to other commands where tests are sanctioned. Never add an entry yourself; propose candidates at `workflow-build`'s feedback checkpoint.
- A **disposable test** is every other test. Delete one whenever it stops no real and quiet damage; `pruner` does it on every finished unit. A failing disposable test is not a veto, but one that shows a real regression gets the code fixed, not the test.
- **A flaky sanctioned test** is a defect too: never retry it to green or skip it. One rerun on the same commit is evidence for the report, not a pass. Only the operator quarantines one, as a `tests.quarantine` entry with an expiry date and a breadcrumb; it keeps running and reporting, and fails the suite again after the date.

## Test form

When the behaviour worth pinning is an invariant over all inputs ("this indexer doesn't forget files", "a retry is bounded"), write a property-based test, or a proof where the stack has a tool, in preference to example tests.

| Stack | Property tests | Proofs |
|---|---|---|
| TypeScript, JavaScript | fast-check | none; property tests plus database constraints |
| Python | Hypothesis | CrossHair finds counterexamples; it proves nothing |
| Rust | proptest | Kani on ordinary code; Verus or Creusot on modules annotated for them |
| Dart | kiri_check | none |
| Ruby | pbt | none |
| SQL schemas, Firestore rules | — | none; constraints and rules tests |

An invariant of a design rather than of code (retries, idempotency, ordering) is checked as a model: TLA+ with TLC or Quint, or P for message protocols.

- Keep a property only after a planted bug makes it fail.
- Take its expected answer from something simpler than the code (a round trip, a small model, an invariant), never a copy of the logic.
- When your property fails and the intended behaviour is unclear, ask the operator instead of changing the code.
- A property is a sanctioning candidate, since a wrong one passes silently.
- Property tests fit the normal suite's time budget; long runs go in a separate job that does not block.

## Business Invariants
- Expected values come from an independent source of truth: a known-good literal, a worked example, the spec. An assertion that recomputes the expected value the way the code does (`expect(add(a, b)).toBe(a + b)`) passes by construction and can never disagree with the code.
- Test behaviour through the public interface, so a refactor that keeps behaviour keeps the test green. Assert on an operation's outcome, never on which internal methods ran. The tell of an implementation-coupled test: it breaks when you refactor and behaviour has not changed.
- Never mock between internal functions. Verify through the interface, not through a side channel such as querying the database the code just wrote.
- A test that never fails is as useless as one that always fails. Before calling a new test done, invert one condition it covers (drop a negation, swap `&&` for `||`), run it, see it fail, then restore the file from a copy. A mutation that stays green means a test case is missing. At review, the lead's `.agents/redden.py` checks the same from the other side: each new test must fail once the change it was written for is reverted.
- Prefer a self-contained test that reads like a specification over shared helpers the reader must trace. In tests, descriptive repetition beats DRY.
- Avoid a snapshot test unless every change to the snapshot gets reviewed; an unreviewed snapshot is a tautology recorded once.
- **Held-out operator data:** Tests that validate against model-inaccessible fixtures read `HELDOUT_TEST_DATA_DIR` (skipping cleanly with a printed count when unset, failing loudly when set and unreadable). Never read `/var/colloid-vault`, invoke `colloid-vault`, or probe any directory listed in `tests.heldout_paths` in `.agents/policy.json`.

## Abnormal Cases and Rationale
- `**/test-*` and `**/test/**` also match a few non-test paths, such as a `test-data/` fixture folder. Loading this rule there costs a few lines of context and changes nothing.
- The adapted lines come from mattpocock/skills `tdd` and addyosmani/agent-skills `test-engineer`, `test-driven-development` and `code-review-and-quality`; `.agents/licenses/mattpocock-skills-MIT.md` and `.agents/licenses/addyosmani-agent-skills-MIT.md` record the sources.

## Out of Scope
- Which seams to test and the order of slices are planning decisions; `workflow-build` owns them, because this rule loads only once a test file is open.
- Test runners, commands and framework syntax belong to the stack packs.
- The harness around the tests (the suite command, isolation, waits and clocks, the runner, suite time, CI parity, flaky tests, the push gate) belongs to the `test-harness` skill.
