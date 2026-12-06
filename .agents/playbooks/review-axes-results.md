# Review axes for results

Read alongside `review-axes.md` when reviewing an artifact that reports
empirical results. Compare claims statically against cited files without
executing code; skip inapplicable axes and list every axis worked:

- **Traceability**: verify every reported number in an opened results file; list
  untraceable numbers and uncited results files.
- **Label and content**: verify headlines and column names match measured units
  (flagging, for example, a "revenue" column holding regional bookings).
- **Strength of wording**: match causal or categorical verbs ("shows", "nothing
  explains") to significance, interval width, sample size, and executed checks.
- **Omitted qualifiers**: surface qualifying runs from the author's own tables
  (non-significant robustness checks, alternate estimators, leave-one-out runs)
  beside the headline claim.
- **Hidden failures**: check for suppressed warnings, dropped rows, silent
  exclusions, and filter-altering defaults.
- **Independence**: verify checks labeled independent share no inputs, tuned
  parameters, variance estimates, or sample units with the primary run.
- **Multiplicity and flexibility**: account for total looks, outcomes, models,
  and subgroups behind nominal p-values.
- **Counts and denominators**: check that every count states its unit and
  matches command output.
- **Sources**: verify outside claims against `claims.csv` quotes, state
  retraction/preprint/COI status, represent counter-evidence, and avoid treating
  citation counts or recency as consensus.
- **Method disclosure**: verify non-standard formulas, degrees of freedom,
  continuity corrections, and estimators are stated.
