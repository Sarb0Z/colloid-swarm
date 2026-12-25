# Expo cloud commands ask, and one parser reads package-manager lines

Reviewer: `reviewer` persona on Opus. Stakes: Critical (a guard hook). Part of a
harness transplant into an Expo repository.

Covers: 5a9a1c12..cb8f2c14

## Plan review, rounds 1 and 2

Round 1: CONFORMANCE no, 11 findings (2 blocking, 6 serious, 3 minor). Both blocking
findings were routes to Expo's cloud the plan left silent: a local `eas build` can create
an Android signing key on Expo, and `--eas`, `npx testflight` and `npx create-launch` were
not covered. Adopted, or closed by the operator's rulings that every push asks and that
GitHub protection waits.

Round 2: all 11 closed, nothing blocking, 7 new findings (3 serious, 4 minor), all adopted.

## Code review, round 1 (`5a9a1c12..4e5424c1`)

CONFORMANCE: no. Twelve findings, none blocking.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | A folder or workspace option hides the command (`bun run --cwd apps/mobile eas submit`) | Fixed in `04eb0872`, then rebuilt in `60bf4517` |
| 2 | serious | No permanent test holds the `preapproved` check | Fixed: `test-preapproved.py`. The lead first deleted the check and saw the suite stay green |
| 3 | serious | The README claimed more than the check holds | Fixed |
| 4 | serious | `npm create -y launch` and `bun c launch` are silent | Fixed |
| 5 | serious | Unknown wrappers hide the command | `cross-env`, `env-cmd`, `gtimeout` and `fnm exec` added; the rest is debt `guard-forms-never-typed` |
| 6 | minor | No test holds the Expo MCP ask rules | Fixed |
| 7 | minor | The overlap check tried one made-up name | Fixed |
| 8 | minor | `eas config` prints evaluated variables | Fixed: silent only with `--eas-json-only`, a hidden flag in eas-cli 28.5.0 |
| 9 | minor | `eas` was read as taking a space for a colon | Fixed |
| 10 | minor | Version and help asked, with an untrue reason | Fixed |
| 11 | minor | A docstring was wrong | Fixed |
| 12 | minor | File sizes | Debt `scaffold-files-over-size-limits` |

## Code review, round 2 (`4e5424c1..5a30bd0f`)

CONFORMANCE: no. Ten closed, one as debt, the first only in part. Six new findings
(3 serious, 3 minor), all adopted. Four places each read a package-manager line their own
way, so `60bf4517` replaced them with one parser.

## Code review, round 3 (`5a30bd0f..52025593`)

CONFORMANCE: no. All six closed. The same class had two reachable holes, in yarn and pnpm
repositories, one of them a regression. At the three-round cap this went to the operator,
who ruled on 2026-12-26: fix those two, accept that an unlisted option stays silent, and
redesign at a fourth case (debt `guard-option-tables`). Three minor findings: the endless
walk and the lost test row were fixed, and the function size is debt.

## Containment check (`52025593..e12b55b8`)

Not a new round. All four fixed findings closed; about 480 command lines, nothing newly silent
in ordinary use. One narrow silence (a symlinked package under `**`) and one untrue debt
sentence, both fixed in `cb8f2c14`.

## QA

`qa-verifier` ran the plan's acceptance lines at `4e5424c1`, `5a30bd0f` and `52025593`: every
line passes in default and auto mode, through 26 command wrappers. The 16 slip-throughs it
found at `5a30bd0f` ask at `52025593`. The later commits rest on `test-guard-publish.py`
and the containment check.
