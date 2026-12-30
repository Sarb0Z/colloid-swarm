# Test cleanup

For a suite that has grown heavy. The operator starts it, one area at a time.

1. **Pick an area** by weight: the folder with the most test lines, or the slowest one. About 20,000 test lines is one run of `pruner`: some 25 minutes and 500,000 tokens.
2. **Prune a copy.** Clone the repository into a folder beside it, remove the clone's remote, and start `pruner` there. The brief names the folders, how to run their tests, how long they take now, and what would hurt real people if it broke quietly. Areas that share no file run side by side, one clone each.
3. **Read its MISSED MOST list yourself.** Put back what guards real and quiet damage. Check that no deploy pin, script or document still names what went. Run what is left, once, with the lint and the type check.
4. **One summary, one yes.** Tell the operator the tests, lines and seconds before and after, what still has a test, and the cut they would regret most. On their yes, fast-forward the branch to the clone's commits.

A test under `tests.sanctioned` in `.agents/policy.json` is one the operator asked for: `pruner` leaves it alone. The operator adds one by naming it, as `{ "tests": [globs], "depends_on": [globs] }`. When a sanctioned test turns flaky, `.agents/rules/testing.md` says how it is quarantined; a repository's own runner has to read `tests.quarantine`, as `.agents/run-checks.py` does here.
