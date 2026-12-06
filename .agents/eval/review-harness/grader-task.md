# Grading task

Match findings across review documents accurately.

## Inputs

- `CHANGE.diff`: the reviewed change.
- `REVIEW-INTENT.md`: intended behavior of the change.
- `REFERENCE.md`: previously reported findings, each with ID `R<n>`.
- `reviews/`: independent review documents, each with a numbered finding list.

## What to do

For each numbered finding in each review document:

1. Decide whether it matches a `REFERENCE` entry on the underlying defect,
   independent of wording.
2. Require the same defect, location, and mechanism for a match; shared
   functions with different failure modes or bare topic overlap do not match.
3. Record its 1-based position across the whole document using the document's
   own numbering (ignoring section headings).
4. Mark any finding with no reference match `UNMATCHED` (normal, unpenalized).

Read every review document to the end regardless of length.

## Output

Write only these two tab-separated tables to `OUTPUT`:

Table 1, header `review<TAB>position<TAB>reference_id<TAB>note`:
one row per numbered finding across all review documents (`reference_id` = `R<n>`
or `UNMATCHED`; `note` <= 12 words stating why).

Blank line, `## COVERAGE`, then Table 2, header
`review<TAB>reference_id<TAB>covered`: one row per `(review, reference_id)` pair
with `covered` = `yes` or `no`.

Do not rank, compare, or evaluate the review documents, comment on their
structure, or speculate on their origin.
