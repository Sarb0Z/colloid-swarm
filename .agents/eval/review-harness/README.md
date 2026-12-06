# Review harness

Run the shipped hostile-review contract against real code with the whole
repository present. Check that it flags conformance and finds real defects.

## Why this exists

`fixtures/review-episodes/` holds 41 adjudicated findings, but each fixture
gives the reviewer a diff only. The reference findings were written with full
repository access over several rounds. A reviewer with a diff cannot reach what
the reference author reached, so recall floors and the corpus cannot rank
anything.

This harness reconstructs the repository as the original reviewer saw it, so reviewers can trace files several hops outside the diff.

## What it measures

The contract requires a conformance statement before the
findings; `bin/score.py` reports whether each run produced it, alongside descriptive reference recall.

CAUTION: Recall measures agreement with one earlier reviewer and cannot
separate "found fewer defects" from "found different defects". Treat low recall as an open question.

## Results so far

Eight runs across two fixtures, sonnet, one constant genome. Their reports are
`results/phase0/`, keyed by `results/phase0/blind-key.tsv`.

`runs.tsv` is the ledger `bin/run-review.sh` appends to, starting after
phase 0 (the eight runs above lack recorded contract hashes and base commits, so they cannot be backfilled).
Its two rows are runs that were materialised and never graded, which is what
`pending` says. Read `runs.tsv` for what the harness has measured since phase 0,
and this section for phase 0 itself.

- 4 of 8 runs opened with a conformance statement. A fifth stated one after a
  paragraph of process narration, which the mandatory line now rules out. Three
  of the four misses were on `saas-audit-web-disconnect-r1`. Re-measure after
  the next batch.

  NOTE: `score.py` detects the conformance line by keyword. That is crude and
  it disagrees with a careful read at the margin. Hand-check the column while
  the sample is this small.
- Recall was 1 of 12 on the best-documented fixture, below the diff-only
  baseline of 3.00. The unmatched findings were real. One run found that
  `clear_and_delete_domains` swallows `SoftTimeLimitExceeded` in a broad
  `except`, where `backend/database.py:114` and
  `backend/workers/dns_health_worker.py:1049` re-raise it on purpose.
- All four `saas-audit-web-disconnect-r1` runs found that `.btn--danger` is
  undefined, so the destructive confirm button renders as the primary action.
  That defect is absent from the 8-entry reference.

Raw reports are in `results/phase0/`.

CAUTION: Phase 0 and the two `pending` rows ran before the contract defined a
severity floor and `FINDINGS: none`. `runs.tsv` keys each run to a
`contract_sha`, and that value changed. Findings per run is therefore not
comparable across the change. Re-measure both fixtures under the current
contract before you read any movement as an effect.

## Run one review

```sh
bin/extract-contract.sh                          # sync contract.md with the shipped file
bin/run-review.sh <fixture> <replicate>          # materialise, print the prompt
# dispatch a subagent with that prompt; save its returned text to report.md
bin/build-reference.py ../../fixtures/review-episodes/<fixture>/ground-truth.md ref/<fixture>.md
bin/prepare-grading.py <fixture>                 # anonymise into a grading dir
# dispatch a grader with TASK.md; save its tables to grades.tsv
bin/score.py <fixture>
```

Scenario trees live under `$REVIEW_HARNESS_WORK`, default `$TMPDIR/rvw`. They
are not committed.

## Human evaluation

Primary evaluation is a blind human pick across shuffled labels (`results/*/blind-key.tsv`): the operator picks the review they would rather receive and states why in one line.

Record every verdict in `judgements.tsv` as `set, pick, criterion, note` with a transferable `criterion` ("named the failing constraint" instead of "B is better").

CAUTION: Write the row when the judgement is made instead of mining transcripts later; accumulated rows calibrate future preference judges.

Keep batches to 3–4 reports (~1,000–1,500 words each).

## Materialisation

DANGER: Never extract the tree at `commit_sha`. Four of the five artifacts are
working-tree snapshots taken at the moment of review dispatch. The commit that
followed folded the review fixes in. Its tree holds repaired code for the exact
defects the reviewer must find.

`run-review.sh` extracts at `base_sha` and applies the artifact. All three
`diff` artifacts apply clean. Both `file` artifacts have a target path that
exists at the base.

`fixtures-extra/` holds files an artifact carries as raw text instead of diff
hunks. `git apply` drops those silently, which removes real files from the
review and leaves a malformed tail in the diff.

Run directories are named by a hash. A reviewer reads its own working path, so
a path holding the fixture name tells it what it is reviewing. `index.tsv`
keeps the map, outside the tree.

## The reviewer prompt

The prompt must forbid `ReportFindings` and any other tool that emits findings.
Reviewers route findings there when it is available, which truncates the
returned report and makes finding counts unusable. Two of the first eight runs
were lost this way.

The prompt must also require plain text in the reply instead of writing a file, which can go missing, stay half-written, or land outside the grader's path.

## Intent files

`intents/<fixture>.md` reproduces what the original reviewer received, minus
the fixture machinery: session names, transcript line markers, `Review type:`
labels, and anything naming `ground-truth.md`.

WARNING: Do not strip defect vocabulary from these. The reference findings were
produced by a reviewer who read the original dispatch prompt.
`ms-domain-delete-fk-race` carries a list of binding requirements from an
earlier plan review, and several reference findings answer that list directly.
Removing it gives the reviewer less than the reference author had.

## Fixtures

`sources.tsv` maps each fixture to its repository, base commit, and apply mode.

`ms-unit0-quarantine-plan` has no tree. It is a plan document built on a stale
premise. No commit reproduces that on demand.

`fitness-app-rebrand-videos` is a 32-file rebrand, mostly documentation, and its
artifact edits `breadcrumbs.md` and `debt-log.md`. Those may name defects. Use
it last.

## Controls

- **Genome.** One persona held constant via `--seed` in
  `genome.txt` (currently EXTREMOPHILE; MYCELIUM biases toward FKs and dependencies, TARDIGRADE suppresses
  accessibility, QUASAR and SUPERNOVA bias toward rewrites).
- **Model.** One model across all runs, recorded.
- **No execution.** Static source read only; no builds or test runs.
