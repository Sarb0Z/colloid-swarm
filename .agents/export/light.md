# A light harness

The full kit suits a product with customers, several writers and hosted state.
A tool that one person uses, or an internal one, needs a small hand-picked part
of it. In the third repository to take this route, 453 harness files became 186,
the contract went from 24.7 KB to 6.3 KB, and a session opened at 18,000 tokens
in place of 40,000. Two fresh sessions then each built one small feature in
about five minutes, with one commit and no plan document, reviewer or tester.

## When to use it

Use it when all three hold:

- one person, or a few who sit together, use the product and see its output;
- a mistake shows itself and is undone with git, or the few that cannot be
  undone are easy to name;
- the operator wants speed over proof.

Use the full kit (`README.md`) where customers' data, money or hosted state is
involved. The remover and the pricing rule below help there too.

## What to keep

Keep a part only when you can finish this sentence for this repository: "it
stops ...". Nothing stays because it is small, already written, or used
elsewhere.

| Keep | Because it stops |
|---|---|
| The guards for what cannot be undone here: publish and push, destructive commands, secrets, and the repository's own (a message sent, a record lost) | the few mistakes that git does not undo |
| `wait-gate`, `command-time`, `stop-investigate`, the untrusted-content note | hanging commands, unfinished work, instructions hidden in a page |
| The tools the work uses, through `mcp.json` and its generator | hand-kept settings that drift |
| `rules/code.md` and one linter that reads new code only (enabling native blanket-suppression rules: Ruff `PGH004`/`RUF100`, ESLint `eslint-comments`, `golangci-lint` `nolintlint`) | unreadable new code and silent suppressions, without touching the old |
| Five short helpers, and `pruner` | - |
| The parallel-run controller, its skill and its hooks, only when the operator runs several writers at once | two writers overwriting each other |

Leave out the workflow skills, the lenses and review playbooks, the
session-start and wrap-up hooks, the readouts, and the self-tests of any file
that matches the kit: the kit is tested where it is changed. A file that differs
from the kit keeps its test.

## The contract

Write `AGENTS.md` new, in the repository's own words, under 8 KB. Do not trim the
full one: a trimmed contract still thinks in stakes, workflows and gates. It
holds:

1. what the repository is, in five lines, and which file answers what;
2. what must never happen without the operator's yes, by name;
3. one flow for all work: change it, run it for real, commit it, say what it does
   now;
4. the one exception to that flow: the guards, and the code behind point 2;
5. the pricing rule;
6. how to talk to the operator.

### The pricing rule

> Be bold. Git undoes everything here except the things named above. Try the
> direct version, run it, and let it break. Add no test, check, guard, lint,
> fallback or setting for something the operator would see and could fix in
> minutes. Add one only where the damage is real and quiet. Judge the pile, never
> the item: "it only takes 0.01 seconds" is how a proof comes to take twenty
> minutes.

A rule alone does not hold. Two repositories carried "tests are a budget, not a
goal" from 5 December: one went from 303 tests to 1,222 in the next 26 days. The
agent that builds always finds a reason to add. So a second agent,
`.agents/personas/pruner.md`, has the opposite job and no other: it deletes. On
its first two runs it took five folders of a Go tool from 353 test functions to
31, and the demo-data scripts of a large Python service from 943 tests to 4. The
second went too far once: a file named after a demo held the only tests of the
real numbers, and 11 tests came back. Read its MISSED MOST list before you land
its work.

## Steps

1. **Measure.** Count the harness files and the hook registrations, and open a
   fresh headless session with one short question: its first usage record is the
   opening size.
2. **Pick.** List what stays with its "it stops ..." line. Follow the imports of
   every kept script, those inside functions too. Get the operator's yes on the
   list: this is the only gate.
3. **Build** in a detached, locked worktree beside the repository. Merge a file
   that differs from the kit three ways, against the commit in
   `.agents/scaffold-base`. Make two commits: the harness, then the linter.
4. **Try it.** Run each registered hook once by its exact command, with a call it
   must stop and a call it must pass. When the parallel-run controller stays, land
   one run with two writers in a throwaway clone. Then ask two fresh sessions for
   one small real feature.
5. **Land** by fast-forward, run `python3 .agents/mcp.py`, and look at
   `git status` for files the shorter `.gitignore` no longer hides.
6. **Prune** the product's own tests and guards with `pruner`, as separate work.

The kit's merge script never runs on a light harness. A fix is copied by hand,
when asked.

## What went wrong, so it need not again

- The controller did not start: one file it imports was left out, and no guard
  test showed it. Only a real run does.
- `golangci-lint` complained about every print and every deferred close: its
  `std-error-handling` preset ends that.
- The controller refused to start a writer with under 10 GB free. For a
  repository with small copies, set `workloop.disk_floor_gb` in `policy.json`.
- Landing was held back for open sessions. It did not need to be: Claude Code
  2.1 took up the new hook settings while running, and a writer in the middle of
  its work went on without a refusal.
