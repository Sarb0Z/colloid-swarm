# Review: the status strip returns under the prompt (run `strip-return`)

Round 1, plan review, by an Opus `reviewer` cell with the reviewer contract.
Artifact: the run's plan (`.agents/worktrees/strip-return/scratch/lead/plan.md`,
ignored). Verdict: `CONFORMANCE: no`, 6 `P1` and 9 `P2`, no `P0`. Every finding
was adopted as the plan amendment of the same number (A1 to A15), which the
lanes built against.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | `normalize-hook.py` passes a policy with no branch only `project_dir`, so both new hooks would get no fields; registrations unstated | adopted (A1): each lane adds its policy's branch and registers its own hooks |
| 2 | P1 | "meta not finished" keeps a killed agent running for ever | adopted (A2): the verdict reader's rule, else no `finished`, no terminal notice and a transcript written in the last 2 minutes; `SubagentStop` drops the agent |
| 3 | P1 | Every lane cell's `agentType` is `implementer`, so labels cannot tell agents apart | adopted (A3): the workloop header name, else a 16-character description slug, else `agentType`; `#2` on repeats |
| 4 | P1 | F10 counted lines, not replies, and a reply does not start at the line before it | adopted (A4): each message id once, a reply starts at its `api-request` line |
| 5 | P1 | Restoring the old strip brings back an email in the badge | adopted (A5): the label is cut at `@` |
| 6 | P1 | New test scripts not listed in `check-all.sh` and `ci.yml` turn `lint-suite.py` red | adopted (A6) |
| 7 | P2 | Band references outside every lane | adopted (A7): lane 2 owns the licence file, the lead the comments and the playbooks |
| 8 | P2 | Running sessions keep the band until restart | adopted (A8): the operator restarts sessions after land |
| 9 | P2 | Hook cost per tool call | adopted (A9): exit in bash before python where the call cannot matter; Stop async; rates throttled to 10 s |
| 10 | P2 | Ledger paths are relative and include other trees | adopted (A10) |
| 11 | P2 | A foreground run that times out into the background | adopted (A11): `backgroundTaskId` counts as background |
| 12 | P2 | Two reader processes per refresh | adopted (A12): one `readout.py strip` call prints both rows |
| 13 | P2 | The golden captures live in the folder lane 1 deletes | adopted (A13): moved to `.agents/claude/statusline-golden/` |
| 14 | P2 | The code-file list differs from `task.ts:179` | adopted (A14) |
| 15 | P2 | A satellite's `hooks.status_band.enabled` stops working | adopted (A15): breadcrumb for the next satellite sync |

Round 2, code review of the three lanes, by three Opus `reviewer` cells with
the reviewer contract, one per lane. Each cell read its own lane whole and its
seams with the other two (the readout names, `stale_after`, the hook
resolution, the in-memory merges), not the other lanes whole.

Covers: 30c9d61..9b698fd
Covers: 30c9d61..0c6d873
Covers: 30c9d61..d0f8546

## agent-rates

Lane `agent-rates` at `3d98316`. Verdict: `CONFORMANCE: no`, 1 `P1` and 8
`P2`, no `P0`. Result: reopen. Fixes 1-7 landed as `9b698fd`; the lead
verified finding 1 on the transcript the reviewer named: 131 replies, 57,030
tokens, 63 tok/s, the reviewer's own figure. Result at `9b698fd`: accept.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | An API-error placeholder (`isApiErrorMessage: true`, model `<synthetic>`, 0 output tokens) counts as a reply timed from the previous line, so a laptop sleep books minutes of generation: one real transcript reads 34 tok/s against 63 | adopted: the placeholder is a timestamp-only line; a fixture case |
| 2 | P2 | An agent id in `done` never shows again, so a resumed agent stays off the strip | adopted: `done` keeps the time of the stop, and a later transcript write brings the agent back |
| 3 | P2 | Two async hooks load and save the ledger with no lock, so a `SubagentStop` drop can be lost | adopted: an `fcntl` lock across load and save |
| 4 | P2 | The `Parents` cache is never pruned, and every subagent tool batch starts the interpreter before the throttle is checked | adopted: prune with `Parents.keep`, check the throttle before the config read, state the budget |
| 5 | P2 | Lane, reviewer and QA cells carry `WORKLOOP WORKER/REVIEWER/QA BRIEF — run/lane`, which the label does not read | adopted: those headers name the label too; a fixture |
| 6 | P2 | No test covers a foreground agent's verdict, a resumed agent, an API-error line or a reply split across two reads; the real transcript's figures are not pinned | adopted |
| 7 | P2 | The header says engine-agnostic for a Claude-only policy; the docstring's liveness rule differs from the code | adopted |
| 8 | P2 | A further copy of the atomic JSON write already in seven `hooks/lib` modules | deferred to a breadcrumb: one shared writer |
| 9 | P2 | `.agents/test-data/agent-rates-reviewer.jsonl` lies outside the lane's paths | accepted: the test reads it, and it holds no prompt text |

## strip

Lane `strip` at `66cb09b`. Verdict: `CONFORMANCE: yes`, 6 `P2`, no `P0` or
`P1`. Result: accept; fixes 1 and 3 folded into their commits, tip `0c6d873`.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P2 | A failing readout reader shows `readouts: reader failed` and logs no cause, and the golden check forbids any stderr for that fixture | adopted: the cause goes to stderr, and the fixture expects it there |
| 2 | P2 | `refreshInterval: 5` reruns bash, `python3` and `git status` every 5 s in every open session, with no stated bound | accepted as debt `status-strip-refresh`, with the per-run cost in the Claude adapter README |
| 3 | P2 | `readout.py strip` prints an empty first line when only agent rates have text, a position-based format no caller reads | adopted: it prints the non-empty rows only |
| 4 | P2 | `statusline.py` is 311 lines, `identity_row` 47 | accepted: one linear drawing module |
| 5 | P2 | The READMEs, the profiles doc, the decision and the demo still describe the band; `embed-src.py` would embed only the wrapper | adopted: the lead's documentation pass before land, `statusline.py` added to `embed-src.py`; the four playbook lines were approved by the operator on 2026-12-03 |
| 6 | P2 | The lane renamed an existing `ci.yml` step, which the shared-path rule leaves to the lead | accepted: the rename is the planned one, and the merges are clean |

## task-readouts

Lane `task-readouts` at `9fdcc6d`. Verdict: `CONFORMANCE: no` (A9's cost
claim and A10's key reuse), 9 `P2`, no `P0` or `P1`. Result: accept; the
adopted fixes trail as `d0f8546`.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P2 | An interrupted run and a timed-out run write `tests fail`, though neither produced a result | adopted: both leave the readout as it was (AMBIGUITY on timeouts ruled (b) by the lead: the Bash timeout is the agent's budget, not a test verdict) |
| 2 | P2 | A writer cell's edit in the lead's tree never makes `tests` stale, while the lead's edit outside the repository does | adopted (AMBIGUITY ruled (b)): an edit by any agent inside the session's checkout, outside other worktrees, makes it stale; test runs stay the lead's |
| 3 | P2 | The registrations are synchronous, so the normalizer's `python3` start adds about 70 ms to every lead Bash and edit call | adopted: `async: true` |
| 4 | P2 | A session launched inside a worktree drops its own edits as another tree's, so `callers` never shows | deferred to a breadcrumb, and the limit is stated in the docs |
| 5 | P2 | The exit status is that of the `&&` chain ending in the runner, not always the runner's | adopted: the docstring says so |
| 6 | P2 | `transcript_path` and `tool_response` (a test run's whole output) are passed and never read | adopted: dropped; the response's `interrupted` flag is passed alone |
| 7 | P2 | `tests_text` builds the readout path itself, and the bash filter derives edit-record's ledger key again | adopted: `tests_text` reads through `readout.visible`; the filter names its owners; a test runs `edit-record.sh` and then the Stop, so a key drift fails |
| 8 | P2 | `pieces` is 82 lines | accepted: one linear tokenizer |
| 9 | P2 | No test for an interrupt, a timeout or a cell's edit; the garbage case never reaches the Python handler | adopted |
