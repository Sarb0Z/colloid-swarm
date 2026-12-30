# Hostile review: finish times, stalled work and slow commands

A session with background work says when it will finish and wakes once when that work goes silent or runs past 10 minutes; after a slow command the agent sees how long it took and the time.

Covers: 47f2f6a4..1f7e0ba5

## Plan

`reviewer` on opus read the plan twice before any edit. Round 1: CONFORMANCE no, 2 blocking, 9 serious, 8 minor. Round 2: 0 blocking, 5 serious, 6 minor. All were adopted. The operator then approved the plan as written, with 10 minutes meaning "stuck".

## Code: the two hooks

Reviewer: `reviewer` on opus (verbatim `.agents/playbooks/hostile-review.md` contract), on `47f2f6a4..2976316c`. CONFORMANCE: no. EFFECTS: none scarce, privileged or irreversible. Zero blocking, 1 serious, 8 minor.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | One server clause, or a quoted mention of one, takes the whole command line out of the watch, so work that ends by itself can hang unreported (`claude -p 'explain what vitest --watch does'`, `npm start & sleep 5; npm run e2e`) | Fix |
| 2 | minor | Servers in other forms are not recognised and wake the session: `python3 -I -m http.server`, `turbo dev` | Fix. The lead's check of 5,283 real background commands adds the commonest one, `npm run service:dev:local` |
| 3 | minor | After `/clear` the old conversation's waiter lives on and can wake the new one | Fix |
| 4 | minor | An agent stopped and resumed under its id is never reported again when nothing else ran in between | Fix: an item goes once a turn ends without it. "Once per agent" holds for one run of the agent, as the plan says |
| 5 | minor | One failed look ends the watch, and nobody sees the reason | Fix the first half: three failed looks in a row are let pass. Accept the second: a hook that does not wake the session cannot leave it a note, tried on 2.1.341 |
| 6 | minor | The 100 ms limit is printed and not asserted; 89 ms on an ordinary command, 116 ms with the note | Accept: the limit means every ordinary command. The note follows a command of 60 seconds or more, where 16 ms more is nothing |
| 7 | minor | Four statements are wrong: the shared server list, the cost of a fast call, when the 2-hour limit starts to miss a stall, and what the list test proves | Fix |
| 8 | minor | The state file is replaced by a copy of `agent_effects.write_atomic`; the command parser is loaded a fourth way | Fix the first. The second waits as a breadcrumb with the two server lists |
| 9 | minor | The number of waiters a day is not stated | Accept. Turns that ended with work out: 298 a day over 77 days, most of them for minutes; each costs one look every 30 seconds, about 12 ms of work and 31 MB while it waits |

The fixes were folded into the two commits and got no second round: finding 1 was not blocking. The wording commits after them, `fadf8ede..3658047f`, carry the texts reviewed in the plan; two lines were reworded afterwards because their first wording failed in fresh sessions.

## Code: the wording, the lint step and the baseline fix

Covers: 1f7e0ba5..d88827c9

`reviewer` on sonnet (verbatim contract). CONFORMANCE: no. EFFECTS: none. Zero blocking, 1 serious, 10 minor. The fixes follow in the commit after `d88827c9`.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The lint step does not say in which folder the ESLint baseline is made; made elsewhere, the post-edit hook never reads it and reports every old violation | Fix: in each folder that holds a config, with the lint script's arguments and the default name, proved on a file with an old violation |
| 2 | minor | The output style's "Are you sure you want X?" gives a subagent no exit; the root does | Fix. The sentence stays in both: the style also reaches projects without this root |
| 3 | minor | The step says "ESLint 9"; its options need 9.12, 9.24 and 9.28 | Fix: 9.28, with an exit for older ones |
| 4 | minor | An `off` block also silences the new selectors, Ruff's `select` is replaced in the same way, and the proof tries one rule | Fix |
| 5 | minor | With `--pass-on-unpruned-suppressions` a stale count lets old violations grow back | Fix: prune at each sync |
| 6 | minor | The reviewer contract reports a third copy, `review-axes.md` shares a copied function at the second file | Accept: the contract's list is what a reviewer reports, not the rule |
| 7 | minor | "Steps sit below it" cannot hold where a name must be defined first | Fix |
| 8 | minor | The finish-time line has no exit where `CronCreate` is missing | Decline: the two test sessions were headless and had it |
| 9 | minor | "A published paper is not proof" is in none of the quoted asks | Decline: it is in the plan the operator approved (`docs/notes/2026-12-30-daily-fixes-plan.md:95`) |
| 10 | minor | The root is 8 bytes under `agy`'s cut | Accept: `lint-contract.py` warns past it (decision `contract-size-warns-not-fails`) |
| 11 | minor | No review record covers this range | Fix: this section |

`redden.py f26453af`: the new row in `test-post-edit-check.sh` fails without the hook change.

## Live runs

On Claude Code 2.1.341, `claude-haiku`:

- `sleep 900` in an idle session, with and without `2>/dev/null`: woken once, 10 minutes and 1 second after the turn ended. A dev server, a busy agent and an agent on a permission prompt: no wake-up. A typed message ended the watch within 25 seconds.
- `claude -p` ended 16 to 21 seconds late with the hook on. Fix: headless runs are not watched.
- One stuck agent woke the session twice, once for itself and once for its command. A first fix left every agent's command out of the watch, and the same evening a planted-break run hung for an hour and a half unreported, because Claude Code stops listing an agent that has ended its turn to wait for its own command. Fix: a command is left to its agent only while that agent is listed.
- That case again, with a 1-minute limit: the idle session was woken about a minute after its turn ended.
