# Delegation on Claude Code

The root `AGENTS.md` states delegation in host-neutral capability tiers; this file binds them to Claude Code. `.claude/rules/delegation.md` links here without `paths:`, so every Claude session loads it at launch. (`agy` binds the same tiers in `.agents/agy/README.md`.)

| Tier | Model |
| --- | --- |
| light | `haiku` |
| medium | `sonnet` |
| heavy | `opus` |
| frontier | `fable` |

- Pick the delegation shape from the `workloop` skill's six questions (file writes, single-writer feasibility, disjoint paths, producer/consumer interface, multi-attempt value, per-cell tier). **One writer** is the default, editing the main tree with read-only cells around it via five controller commands (`init … --lane`, `submit`, `review`, `qa`, `land`). Each lane owns one behaviour and merges within about a day. A **read-only fan-out** uses three cells by default (up to ten for broad research); standalone read-only cells record under `fanout-<session>`. `land` verifies and fast-forwards the source branch (re-composing if it moved); `park` saves uncommitted lane work on its wip ref and frees the worktree, and `resume` restores both. **Parallel slices** use up to three writers, one lane each. A **contract-first split** commits the interface before lanes start. A **bake-off** runs two or three attempts with a pre-set selection rule, preferring read-only design cells since every attempt pays full token cost. Each extra writer adds a worktree, install, review, and merge.
- When a turn ends with agents or a command still running, say, before the closing lines, what is running and the clock time you expect it to finish. A hook wakes you when an agent goes silent or a command runs past 10 minutes. For a workloop run, also schedule the loop from `workloop` ("Peer messages and supervision").
- **Broad searches go to Haiku.** When a question needs many files read ("every script that …", "everywhere we …", "how does X flow through …"), your first step is one or more `explorer` cells, split by folder, and you work from what they return. Re-find in the source each quote or count you act on. Look up a single name, file or line yourself.
- Print only the failures of a long test suite; one that takes over 10 minutes runs in the background.
- Writing and QA cells follow `.agents/skills/workloop/working-practice.md` (testing, servers, waiting, editing); writing cells also follow `implement-and-test` (evidence, test seams, and test budget). `brief` writes what the role needs into `.workloop/BRIEF.md` and prints the dispatch prompt to paste unchanged; `implementer` and `qa-verifier` include it, and the lead pastes it into generic cell prompts.
- Generic cells use `general-purpose` with an explicit model; use a named persona when effort must also be pinned (`reviewer` leaves model selection to dispatch).
- Constrain each generic cell's handoff and sandbox boundary. Prefix read-only generic prompts with `READ-ONLY` so the gate blocks Edit, Write, MultiEdit, and NotebookEdit. Prefix product-folder note writers with `NOTES-ONLY` (allowed only when `config.json` enables `hooks.product_folder.enabled`, excluding `.py`, `.sh`, `.js`, `.mjs` files and `tools`, `backups`, `node_modules`, `__pycache__` folders). Cells return reports in their reply and omit `REPORT`, `SUMMARY`, `FINDINGS`, or `ANALYSIS` `.md` files, which Claude Code blocks; product conventions name any other note file.
- Route two or more concurrent writers in one checkout through `workloop` (`parallel-writers-gate.sh` blocks uncoordinated writers and prints the commands). A writer targeting an external non-clone directory prefixes its prompt with `WORKSPACE: <absolute path>` and writes only outside this checkout.
- Plan mode blocks edits until interactive terminal approval; unattended runs (`claude -p`, background cells) and auto mode lack that prompt, so they hold the gated unit and emit a `needs_confirmation:` line.
