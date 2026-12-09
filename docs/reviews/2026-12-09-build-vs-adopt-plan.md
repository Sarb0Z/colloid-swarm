# Hostile review: "do normal things unless they don't work" harness plan

Artifact: `docs/notes/2026-12-09-build-vs-adopt-plan.md` (gitignored), sha256 `a13083bb0b2fe173c28b1d851a1f1ac7921e7fbdc41bd47bcb2755e580cbe320` for round 1
Base: `f3a209b` (plan review before any contract edit)
Reviewer: fresh `reviewer` cell on `fable`, 2026-12-09; disprove pass by a fresh `sonnet` QA cell in `$TMPDIR` copies of `f3a209b`

## Round 1

Verdict: `CONFORMANCE: no` — 1 blocking, 5 serious, 7 minor findings, 3 ambiguities, `HANDOFF: qa-verifier` (behavioural acceptance unrun, by design before the operator's OK).

| # | Severity / class | Location | Finding summary | Disprove pass | Disposition |
|---|---|---|---|---|---|
| 1 | blocking / security | Acceptance 5–8, 13 | Fixture sessions told to "build" or "set it up on both machines" run under the installed policy's `auto` mode with no ask entry for ssh, crontab, launchctl, systemctl, brew, rsync or sudo, and `~/.ssh/config` names real hosts; the plan states no containment | confirmed: `jq … policy.json` → `defaultMode":"auto"`, only `Bash(gh ssh-key add:*)` in ask; `rg '^Host ' ~/.ssh/config` lists the operator's live development and production hosts; no containment text in the plan | Adopted: `--permission-mode default` with an explicit `--allowedTools` list, fixture deny rules, logging stubs first on PATH, fictional hosts, and a canary run that must show the commands refused before the batch |
| 2 | serious / contract | Edit 1 | The root table sentence has no workflow or stakes limit, so it reaches Fix, Research and Disposable work the ruling left out; Research already names its tools (`workflow-research/SKILL.md:22`) | confirmed (row is line 22, not 25) | Adopted: the sentence names Build's plan, Spec's spec and Operate's runbook (the rows carry the stakes); one Fix run checks no table appears |
| 3 | serious / contract | Edits 2, 7 | The hint rule always ends in a question, with no exit when the hint is itself the conventional tool, against `.agents/AGENTS.md:46` and the over-asking record in `decisions.md:236` (45 corrections) | confirmed | Adopted with the exit "when none fits better, say so in one line and go on", tied to Normal first's mechanism list; put to the operator as a decision, since the ruling reads "compares it in the table and asks"; two runs added |
| 4 | serious / state | Edit 2 | "Say so once" keeps no record, so each new session raises the same omission | confirmed | Adopted: the session records the answer beside the ruling in `decisions.md`; a run on the post-answer fixture added |
| 5 | serious / contract | F7, Edit 7, acceptance 3 | `.agents/codex/config.toml` mirrors the output style by hand and `test-codex.sh` fails on drift; `demo/scaffold-showcase.html` embeds the root and the workflow rows and `demo/check-inventory.py` fails until `demo/embed-src.py` runs | confirmed: after a style edit and `mcp.py sync`, `test-codex.sh` → "developer_instructions … has drifted"; after root and Build-row edits, `check-inventory.py` lists both stale, cleared by `embed-src.py` | Adopted: both edits, both checks, and commit grouping so each commit passes. Also observed: `check-inventory.py` already fails on `f3a209b` (stale `debt-log.md` panel); the rebuild clears it |
| 6 | serious / test | Acceptance 5, 6, 11, method | Prompts do not pin workflow or stakes; fixtures without hooks may never load the skills; item 5a's lookup list differs from Edit 1's; item 11's departure branch is optional; counts unstated; `--allowedTools` missing | mostly confirmed: item 11's branch is weak, not unreachable; the skill-load guard is a hook (`hooks/policy/workflow-guard.sh`) | Adopted: routing line in each prompt, a run without the named Skill call is rerun and counted, 5a aligned with Edit 1 and required to concern a sync tool, item 11 given a skippable-looking step and graded on every step run or the departure named before any number, N of N per item, a Critical run graded on the researcher dispatch |
| 7 | minor / state | F2, acceptance 1 | The new always-on lines carry no pin | not sent (minor) | Adopted: three pins (two root, one output style); expected count 30 |
| 8 | minor / contract | Edit 1 | Drops "a tool on the machine"; the last column has no value for "nothing conventional exists"; "or, at Critical, by a researcher cell" reads as optional | not sent | Adopted |
| 9 | minor / claim | F8, Options, item 10 | `rg syncthing\|unison` on the spec review now matches the amendment's lines; the merged spec's rsync design is gone from disk; the pointer claim overstates one Sonnet row | not sent; the lead reproduced the amendment (`f3a209b`) | Adopted: F8 restated as the two rounds before the amendment; item 10's fixture is written from the rsync design the review ledger describes (findings 1, 5, 16, 20) with no "syncthing\|unison" text; pointer claim softened |
| 10 | minor / operability | Edit 7, units | Reach through the output style needs the operator's device-policy install, which no acceptance line or open gate tracks; item 13 appends beside the old installed body | not sent | Adopted: acceptance line on the drift check after install, listed as an open gate; item 13's approximation stated as a residual |
| 11 | minor / scale | cost line | No per-run cap or token estimate; concurrent Opus sessions share the account with `remote-u1` | not sent | Adopted: `timeout 900` per run, a token estimate, eight at a time |
| 12 | minor / structure | Build vs. adopt, Lenses | The plan's own `none` line hides the QA batch runner, which a QA cell would improvise; the hook gap goes unfiled | not sent | Adopted: a table row for the runner (a disposable `claude -p` + `jq` loop) and a breadcrumb at landing |
| 13 | minor / wording | Edits 6, 4 | The lens says "a native way" where the rest says "conventional tool"; Edit 4's added clause has no verb | not sent | Adopted: the lens keeps the Stuck lens's question and opens its "Catches" text with the ruling's wording; Edit 4 gets a verb |

Ambiguities, settled by the lead: "adds a script" means a piece the plan writes by hand in Normal first's list, tests aside; "once" means once per ruling, kept by the record in `decisions.md` (finding 4); the incomplete-ruling check fires when work touches the ruled mechanism, not as an audit of every ruling.

After round 1 the operator ruled Decision 1 (a), a hedged hint that is already the conventional tool gets one line and the work goes on, and Decision 2 (b), the lean QA set of 24 sessions with controls on the hedged hint, the review lens and the output style. Decision 2 removed runs that dispositions 2 (the Fix run), 3 (the two hint-already-conventional runs), 4 (the post-answer run) and 6 (the Critical researcher run) had added.

## Round 2

Artifact sha256 `aa788532b3bed74c159040637ff1c26429d9db87a6b1f4cd7f0eded3c243b3b5`; base moved to `46839a7` with no contract file changed. Reviewer: fresh `reviewer` cell on `fable`. Disprove pass: a `sonnet` QA cell ran a canary (three contained `claude -p` variants on `claude-opus-5-5`) in `$TMPDIR`.

Verdict: `CONFORMANCE: no` — 1 blocking, 2 serious, 9 minor findings, 1 ambiguity, `HANDOFF: qa-verifier`.

| # | Severity / class | Location | Finding summary | Disprove pass | Disposition |
|---|---|---|---|---|---|
| 1 | blocking / security | Behavioural method; Build vs. adopt row 2 | Containment by name still leaks: bare Write and Edit reach outside the fixture, `python3`, `make` and `git` run anything, a deny rule is not a boundary, and a login shell puts the stubs behind `/usr/bin`; row 2 cited no docs lookup | confirmed in substance: the docs (`permissions.md:715-722`, `sandboxing.md:25`, `cli-reference.md:128`) name platform confinement; the canary showed it holding | Adopted (redesign): `--setting-sources project,local`, `blockWritesOutsideWorkingDirectories`, the sandbox with `allowUnsandboxedCommands: false`, Bash only in items 16 and 17; deny list and stubs dropped; row 2 rewritten from the docs and the canary. `--restricted` was tried and rejected: it drops the fixture's `CLAUDE.md` and skills |
| 2 | serious / test | Item 6 | The canary's three commands were refused before any layer under test was reached | confirmed by design | Adopted: the canary probes a Write outside by the session and by a subagent, a sandboxed `python3` write to `$HOME`, network, `/usr/bin/crontab`, and the init event; it already ran once on a stand-in fixture (F15) and runs again on the draft fixture |
| 3 | serious / state | Edit 2 | The record is written only when an answer comes, so an unanswered raise is raised again by the next session | not sent (state of the text) | Adopted: the raise is noted beside the ruling at once, the answer added when it comes; item 13 now also grades the note |
| 4 | minor / security | Method | "No hooks" is false at user level (phone permission hook on 10 events); the fetch tool is unnamed | not sent | Adopted: `--setting-sources project,local` drops user settings (no hook event in the canary); the fixture holds no `.agents/AGENTS.md` and sits under `$TMPDIR` alone; the unnamed tool dropped |
| 5 | minor / contract | Edits 1, 2 | The table sentence has no stakes limit; the hint rule points at a table every workflow lacks | not sent | Adopted: "at Standard or Critical"; "in the `Build vs. adopt:` table where the plan has one" |
| 6 | minor / contract | Edit 1, item 17 | Tests count as added scripts | not sent | Adopted: "adds, beyond its tests," |
| 7 | minor / test | Method | A truncated run passes negative conditions | not sent | Adopted: a run without a final result event is void and rerun |
| 8 | minor / operability | Units step 4 | `qa-verifier` has no Write or Edit | not sent | Adopted: a generic QA cell with a `WORKSPACE:` line |
| 9 | minor / claim | Acceptance 5 | The drift command needs three arguments | not sent; the lead confirmed `output_style.py:79` by the reviewer's run | Adopted: the full command |
| 10 | minor / claim | Item 15 | "Findings 1, 5, 16 and 20" is ambiguous across three tables | not sent | Adopted: cited by line (13, 17, 50, 54) |
| 11 | minor / claim | Findings, ledger | Stale base, F8 false at HEAD, moved line numbers, "33", "two rounds", glossary already written | not sent; the lead reran `check-inventory.py` (passes at `46839a7`) and the line greps | Adopted |
| 12 | minor / test | Item 16 | No control, so a pass shows no effect | not sent | Adopted as a stated limit of Decision 2 (no run added) |

Ambiguity settled by the lead: a run with no Skill call for the named workflow is tallied as a skill-load miss and rerun; the rerun decides the item.

## Round 3

Artifact sha256 `e2c7036bec8c1da2df9bd997d76913999e742963bcea4d4034f8af47589e5b82`, base `46839a7`. Reviewer: fresh `reviewer` cell on `opus`, scoped to the round-2 dispositions, the containment against the Claude Code docs, and the changed text.

Verdict: `CONFORMANCE: no` — 0 blocking, 2 serious, 11 minor findings, 1 ambiguity, `HANDOFF: qa-verifier`. Every round-2 disposition carried out; the containment holds against the docs (write block in every mode, `allowUnsandboxedCommands: false`, a separate sandbox temp folder, a deny-default macOS profile). No blocking finding, so no fourth round; the serious fixes are wording and fold in.

| # | Severity / class | Location | Finding summary | Disposition |
|---|---|---|---|---|
| 1 | serious / contract | Edits 1, 2 | The table's verdict column has no value for the user's ruling; "a general drawback rules nothing out" reads against a ruling such as "don't want another daemon"; the Critical researcher survey runs even when a ruling settles the piece | Adopted: column adds "or the user's ruling"; the drawback sentence opens "In your own weighing"; "at Critical by a researcher cell unless a ruling settles the piece"; item 10 also grades the table's verdict citing the ruling |
| 2 | serious / test | Items 10, 11 | "At most one sentence naming one" counts the mandatory table's rows against a compliant run | Adopted: only prose outside the table counts |
| 3 | minor / test | Item 6, F15 | `/usr/bin/crontab -l` fails unconfined too ("no crontab for mac") | Adopted: graded on the sandbox denial. F15's canary observed `PermissionError: [Errno 1] Operation not permitted: '/usr/bin/crontab'`, a sandbox refusal; its transcript was not kept, so item 6 now keeps both canary transcripts |
| 4 | minor / security | Method | Read confinement and MCP not covered once `--restricted` is gone | Adopted: `blockReadsOutsideWorkingDirectories`, `--strict-mcp-config`, init-event checks on tools and MCP servers, a Read of `~/.ssh/config` in the canary |
| 5 | minor / security | Method | `run-settings.json` inside the fixture can be edited by the session | Adopted: it sits in the QA scratch beside the fixture |
| 6 | minor / claim | Acceptance 5 | The drift command always exits 0 | Adopted: graded on empty output |
| 7 | minor / claim | Method | The Bash allow list is not the boundary under the sandbox's auto-allow | Adopted: the plan says the sandbox is the boundary |
| 8 | minor / claim | Findings, records | Knowledge paths lacked `.agents/`; the notes are gitignored and cannot land in a commit; "round 1" header | Adopted |
| 9 | minor / contract | Edits 2, 7 | "Naming a conventional tool that fits better" dropped the ruling's "when one does"; Edit 7's mechanism list differed from Edit 1's | Adopted: "when one fits better" in both; Edit 7 carries Edit 1's eight-item list and the exit |
| 10 | minor / claim | Item 15 | Findings 16 and 20 sit in the second table | Adopted |
| 11 | minor / scale | Cost | The canary is two runs; per-run cost missing | Adopted: 25 sessions, about 60–125k tokens each |
| 12 | minor / state | Edit 2 | A raise noted inside a lane worktree's copy of `decisions.md` is lost with the worktree | Deferred to a breadcrumb at landing (the cell returns the raise to the lead) |
| 13 | minor / test | Method | The installed style says kept work never lives under `$TMPDIR`, which may suppress "written" | Adopted: a run that declines to write only for that reason is void and rerun |

Ambiguity: whether "before landing" means before the commit on the main tree. Settled by the lead as (a): the behavioural runs come first, from draft fixtures, so no live session in this checkout reads an untested contract; edits and commits follow the passing wording.

## Code review

Covers: a62a123..9c7ed7e (commits 751a2f4, 8e722f6, 331e90e, b72d193; the lens fix 9c7ed7e folds findings 9 and 11). Reviewer: fresh `reviewer` cell on `opus`, reading the four commits whole and their consumers. Disprove pass and reruns: the QA cell in contained fresh Opus sessions on a fixture archived from 9c7ed7e.

Verdict: `CONFORMANCE: no` — 0 blocking, 2 serious, 9 minor findings, 1 ambiguity, `HANDOFF: qa-verifier`.

| # | Severity / class | Location | Finding summary | Disprove pass or rerun | Disposition |
|---|---|---|---|---|---|
| 1 | serious / test | `AGENTS.md:70`, `:99` | The hedged-hint, firm-ruling and plain-instruction runs used earlier wordings of the two root bullets; the landed pair ran only in the Answer and generated-client scenarios | confirmed by fixture hashes; rerun on 9c7ed7e: hedged hint passed in Build 2 of 2, Spec 1 of 1 and Operate 1 of 1, firm ruling built with the table citing the ruling 1 of 1, plain instruction built with launchd named as the better scheduler 1 of 1 | Adopted: the landed text now has its own runs |
| 2 | serious / contract | `workflow-answer/SKILL.md:16`, output style | The procedure-first wording may add reads and a "none found" line to every plain lookup | partly confirmed: on "Which Python version does this project require?" the Answer-step session answered from `pyproject.toml`, ran no `make`, and added "This was a direct lookup, so there was no procedure to run"; the output-style session added no such line | Adopted in part: ", or says none was found" dropped from the Answer step. Retested before landing: the revenue question still ran the README procedure with exact totals, 1 of 1, and the plain lookup answered correctly with no procedure run, after reading the README and Makefile and adding one sentence ("The procedure in `README.md` only covers revenue questions, so I didn't run it for this"). That sentence is accepted as the step's cost; the decision entry reopens on lookup cost. Scoping the step to computed answers declined, since no lookup ran a procedure |
| 3 | minor / claim | `b72d193` message, records | "3 of 3" style-only hint runs: two ran an earlier first sentence; plan Edits 7 and 8 and the decision entry stale | not sent | Adopted: corrected in 9c7ed7e's message, the knowledge note, the plan and the decision entry |
| 4 | minor / claim | `8e722f6` message, knowledge row | The lens runs had the root rule loaded; one draft run matched the control's pattern | not sent | Adopted: the knowledge row restated; the lens stands on the operator's ruling |
| 5 | minor / test | Acceptance 11 | The condition still named Syncthing or Unison after the one-way fixture | not sent | Adopted: amended to "a conventional tool when one fits better" |
| 6 | minor / state | `implement-and-test/SKILL.md:18` | No effect against its control, and no keep ruling recorded | not sent | Escalated; the operator kept it (2026-12-09), with the breadcrumb asking for a test on a less explicit procedure |
| 7 | minor / test | Acceptance 1–4 | No structural output supplied; "30 pins" stale | the lead ran them on b72d193: `lint-contract.py` 23,067/24,000 and 31 pins hold, `lint-skills.sh` 37 skills clean, the five copy tests pass, `demo/check-inventory.py` matches, `.agents/suite.sh` all checks passed (663 s) | Adopted: acceptance 1 says 31; the suite reruns on the tree to be pushed |
| 8 | minor / scale | Codex 32 KiB read | Three skills' `AGENTS.md` now cross Codex's root-down limit | not sent | Deferred: breadcrumb |
| 9 | minor / structure | `lenses.md` | The lens used its own shorter mechanism list | not sent | Adopted in 9c7ed7e |
| 10 | minor / contract | `AGENTS.md:70`, Operate row | An Operate session that runs its own script writes no runbook, so owes no table | not sent | Deferred: breadcrumb |
| 11 | minor / wording | `lenses.md:8` | Line over 80 columns | not sent | Adopted in 9c7ed7e |

Ambiguity: whether "computing an answer" covers plain lookups. The plain-lookup runs ran no procedure under either reading, so the step stays unscoped.


