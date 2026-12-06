# Test cleanup

Start this only when the operator asks for it. It is its own unit of work: it
never rides along with the change that happened to show a noisy suite. The
rules it applies are in `.agents/rules/testing.md` ("Sanctioned and disposable
tests"); the settings it reads and writes are the `tests` and `qa` keys of
`.agents/policy.json`.

The operator decides what is sanctioned, what is quarantined and what is
deleted. This playbook proposes, shows evidence and waits; it deletes nothing
before the operator's reply.

## 1. Measure churn

```sh
python3 .agents/churn-report.py
```

Without `tests.files` in `policy.json`, the script prints `tests.files is not
configured in .agents/policy.json` and exits 2: write `files`, `support`, `run`
and `generated` first, from the repository's own test layout. Keep the report;
step 8 compares against it. Put the 28-day and 14-day shares and the preceding
period's beside them in the first message to the operator. Set
`tests.formatter_commits` for any bulk reformat that the `style:` prefix does
not mark, then measure again.

## 2. Propose what to sanction

A sanctioned test encodes behaviour the operator cares about; its failure is
always a defect. Propose candidates and show, for each one:

- the behaviour it pins, in one sentence;
- `depends_on`: the fixtures, setup files, runner and test-selection files it
  needs, so a change to them is treated as a change to the test;
- the evidence for it: a requirement, a spec line, or a fixed bug it pins.

Tests that pin spec behaviour and properties over all inputs are the usual
candidates. The operator picks. Write only the entries they pick, as
`tests.sanctioned` entries `{ "tests": [globs], "depends_on": [globs] }`.

Tell the operator, in the same message, that no push prompt names protected
changes yet: until the push-prompt unit lands, a change to a sanctioned test is
warned about at edit time only.

`qa.state_paths` lists the files a QA run must not change. When it is empty,
ask the operator which saved state, seed files and fixtures a QA run reads,
and write the answer. Leave it empty only when none exists, and say so in the
report.

## 3. Wire quarantine into the runner

A flaky sanctioned test is never retried to green. The operator may quarantine
one as a `tests.quarantine` entry `{ "path", "expires": "YYYY-MM-DD", "why" }`,
honoured only when its `path` matches a sanctioned `tests` glob. Make sure the
repository's suite runner reads those entries: it must run the quarantined
check, print `quarantined <path> (until <date>): pass|fail`, and not fail the
suite on it through the expiry date. This repository's `.agents/run-checks.py`
does. In another repository, wire its runner on the first run of this playbook,
and name the entry in a breadcrumb with its expiry date.

## 4. Shortlist disposable tests

A disposable test is any test the operator did not sanction. Shortlist one
only for a named reason; list the reason beside every candidate:

| Reason | Evidence to bring |
|---|---|
| Pins behaviour a change replaced on purpose | The commit that replaced it |
| Checks what a type or schema already guarantees | The type or schema line |
| Tests glue | The line of glue, and what a failure would still not show |
| Duplicate coverage | The other test that covers the same behaviour, with both files named |
| Flaky | The runs that passed and failed on one commit |
| Slow for what it covers | Its runtime against the suite's |

## 5. Plant bugs

Before a candidate stays on the list, plant a bug in the code it covers and
run the candidate alone. Plant it in a scratch worktree, never in the
checkout:

```sh
scratch="$(mktemp -d "${TMPDIR:-/tmp}/cleanup.XXXXXX")"
git worktree add --detach "$scratch/tree" HEAD
```

Link the checkout's `node_modules` and `.venv` into it when the tests need
them. Remove it when step 5 ends: `git worktree remove --force "$scratch/tree"`.

- By hand: change one condition or constant in the covered code inside the
  scratch worktree, and run the candidate there.
- With a tool: when `tests.mutation_command` is set, `.agents/churn-report.py`
  runs it over the non-test lines changed in the period and prints its score.

Drop any candidate that alone catches a planted bug. Drop any candidate that a
commit message or an issue ties to a fixed bug: it is a regression test.
Drop the candidates a tool cannot judge, and say so.

## 6. Show the shortlist

Send the operator one list. Each row has the file, the reason from step 4, the
evidence, and the result of step 5. Name the candidates dropped in step 5 and
why. Stop there; the operator replies with the files to delete.

## 7. Delete what the operator approved

One commit per file, in the order they approved. Each commit message names the
deleted file and gives a one-line reason, as `.agents/playbooks/commits.md`
requires. Run `.agents/suite.sh` after the last one.

## 8. Measure again

```sh
python3 .agents/churn-report.py
```

Report the two reports side by side. The new figures describe lines added
after this cleanup only once their 28 days have passed; say when that is, and
do not claim an improvement before it.

## Reddening check

This playbook does not run `.agents/redden.py`; the lead runs it at code
review, after changes that add or change tests: `python3 .agents/redden.py
<base>`. Its unit is the file, so a changed file that reddens can still hold a
case that passes without the change.
