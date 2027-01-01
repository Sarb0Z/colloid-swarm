# Transplant guide

The kit is a reviewed snapshot, not an installer. Merge it into the target's
current branch after inspecting that repository's stack, existing instructions,
dirty state, host configuration, and tracked symlinks. A tool for one person, or
an internal one, takes a small hand-picked part instead: `light.md`.

## Preserve first

Back up or inventory existing `AGENTS.md`, `CLAUDE.md`, `.agents/`, `.claude/`,
and `.mcp.json` (plus any retired host folders if syncing an older satellite).
Do not overwrite untracked operator state. Keep unrelated host features such as
commands, plugins, output styles, or project-specific agent definitions.

## Build the kit from a commit

`export-scaffold.py` reads `git archive HEAD`, so an uncommitted scaffold fix
does not travel. It prints a warning and still exits 0, and the kit silently
ships the old file. Commit first.

Satellites vendor their own copies of the scaffold and drift behind at
different rates. Propagating one hook or feature is an adaptation against the
target's current copy, never a `cp` from this repository.

Moving a satellite's directory is its own procedure: every host keys session
history by absolute path. Follow `.agents/playbooks/move-project-directory.md`.

## Two passes, not one

A **sync** brings a target to the current kit. An **adaptation** tailors the
kit to the work that repository does: only the skills, servers, and hooks it
needs, each tuned to it, and instructions in the repository's own terms. A
sync without an adaptation leaves a backend carrying a React Native skill and
a browser gate; a repository is not adapted until each item below has been
decided for it, by name.

## Profile the work first

Read before deciding anything: the manifests and lockfiles, the CI workflow
(what it runs, what it refuses to do, and why the comments say so), the lint
config and its per-file exemptions, the test runner config, the deploy path,
every script that touches a hosted system, and the repository's existing
instructions and decision records. Verify each claim you intend to write by
reading the code that makes it true: a rule file that states an invariant
backwards is worse than none, and the hostile review of the plan will look.

Then hostile-review the plan (`.agents/playbooks/hostile-review.md`) before
touching the target. The transplant itself is not high-stakes; gating a
production deploy is, so write the acceptance QA must reproduce from a fresh
clone as numbered observable behaviours with expected values.

## Sync

A target that already carries the scaffold has edited its copy. Copying the
new kit over it erases those edits, so a re-sync is a three-way merge against
the kit it was last synced from:

```sh
# in the carrier: the commit in the target's .agents/scaffold-base; without that
# file, the commit whose scaffold the target holds most of, byte for byte
# (the oldest among equal counts)
python3 .agents/export/merge-kit.py --find-base <target>
git worktree add --detach /tmp/carrier-base <base-commit>
/tmp/carrier-base/.agents/export-scaffold.py /tmp/kit-base
git worktree remove /tmp/carrier-base
.agents/export-scaffold.py /tmp/kit-new
# report first, then write; conflicts carry git merge markers
python3 /tmp/kit-new/export/merge-kit.py <target> /tmp/kit-base /tmp/kit-new
python3 /tmp/kit-new/export/merge-kit.py <target> /tmp/kit-base /tmp/kit-new --apply
```

A target that still holds the retired `security-mcp` server switched on needs
one step before the report: run its own `python3 .agents/mcp.py disable
security-mcp` and commit. The merge then removes the server and its registry
record cleanly; with the server on, the record conflicts. Live scanning stays
available through the `dynamic-security-scan` skill, which needs no server.

The merge keeps every file the target deleted (a pruned skill or stack pack
stays pruned) and does not add a carrier file under a directory the target
pruned. It applies a change to the executable bit, and a three-way merge keeps
CRLF line endings. It decides every path before it writes: a kit directory
where the target has a file is a conflict, not a partial apply.

The root `AGENTS.md` merges three ways like every other file, and a conflict
in it is written with merge markers for step 3. `CLAUDE.md` is never written:
a link to `AGENTS.md` follows the merged root, and a file of the target's own
is reported for a hand merge whenever the kit's root changed. A path the kit
moved, listed in `export/renames.tsv` (`<old path><TAB><new path>`), takes the
target's edits to its new path, merged against the base kit's old file; the
old path is deleted and the pair is reported as `moved`, or as a conflict
written with markers at the new path. A target without the old file takes
the new one as an addition.

Every kit carries `export/base`, one line: the full carrier commit it was
exported from. The merge reports it, and `--apply` writes it to the target's
`.agents/scaffold-base`; commit that file with the sync. `--find-base` prints
it as the base at the next sync, and ranks instead when the file is absent or
does not hold a full commit hash. A first sync has no base; it copies the kit
and copies the kit's `export/base` to `.agents/scaffold-base`.

1. Reconcile `export/gitignore-fragment` on every sync, not only the first:
   each carrier release can add a runtime state file, and a missing line means
   the target commits that state. An unanchored
   `dist/` already in the target also matches `.agents/mcp-servers/*/dist/`;
   the negation only works after it. Then confirm nothing the kit ships is
   ignored: `git ls-files --others --ignored --exclude-standard .agents .claude`
   must print nothing.
2. Exclude `.agents/` from every linter and formatter that walks the
   repository root (an ESLint flat config's `ignores`, `.prettierignore`,
   ruff's `extend-exclude`). The committed server bundles under
   `.agents/mcp-servers/*/dist/` are not the target's code, and a root
   `eslint .` reports them as errors and turns CI red. In the target's own
   linter config, prefer native suppression-comment rules over ad-hoc prose
   (ESLint `@eslint-community/eslint-plugin-eslint-comments` for blanket/unused
   disables, Ruff `PGH004` + `RUF100`, `golangci-lint` `nolintlint`).
3. Resolve the root `AGENTS.md` by section. The target owns its sections and
   their position and depth; the kit owns the sections it ships. Resolve each
   conflict the merge marked with that split: a target paragraph inside a
   kit-owned section (an intro sentence, a note under Routing) stays where the
   target put it, and a repository that nests the contract under its own
   heading needs every kit heading shifted to match. After the merge, diff the
   heading list against the previous commit and check every change against
   the heading map below; a missing title the map does not account for is a
   lost section. Then run `python3 .agents/lint-contract.py`: it names each
   phrase of `.agents/contract-pins.txt` the root lost and each line of the
   target's `.agents/overrides.txt` that no longer holds (Adapt, Overrides).

   A target last synced before the workflow skills (2026-12-06) holds a root
   whose every line the kit rewrote, so the merge marks nearly the whole file
   as one conflict. Before that sync:
   1. List the target's differences from its base kit root, its own
      `## <Repository>` section aside, as `.agents/overrides.txt`, each line
      an override, a drift, or the target's own rule.
   2. The operator reviews that list.
   3. Take the new kit root and skills, and apply each reviewed override in
      place: a workflow step into the target's copy of that workflow skill, a
      root rule into the root, and a `### <Repository> workflow` section split
      between them. Move each product guide out of the root, to a path-scoped
      rule or to its app folder's `AGENTS.md` with a `CLAUDE.md` link beside
      it.
   4. `python3 .agents/lint-contract.py` passes with that list.

   A target last synced before the workflow router (2026-10-05) or the
   workflow skills (2026-12-06) carries old headings. Map them, and re-parent
   each target-owned section and paragraph under its new parent, keeping its
   depth relative to that parent:

   | Old heading | New home |
   |---|---|
   | `## Workflow` (six steps) | `## Routing` and `## Rules for every workflow`; a target paragraph there moves under `## Routing` as its own `### <Repository> workflow` |
   | `## Behavior` | `.agents/rules/conduct.md` (was `## Conduct`); a target `###` under it moves to `.agents/rules/conduct.md` or `.agents/rules/<repo>.md` |
   | `### Fixes live in the repository` (older kits) | `.agents/rules/conduct.md` (`## Changes live in the repository`) |
   | `## Conduct` (kits before 2026-12-31) | `.agents/rules/conduct.md` (`trigger: always_on`, symlinked into `.claude/rules/conduct.md`); root `AGENTS.md` keeps a concise convention anchor |
   | `## Communication` (kits before 2026-12-31) | `.agents/rules/communication.md` (`trigger: always_on`, symlinked into `.claude/rules/communication.md`) |
   | `### Comments and documentation`, `### Tooling for agent development`, `### No backwards compatibility`, `### Latest stable by default`, `### Estimate in tokens, not time` | `### Craft`, one bullet each |
   | `### Long-running work`, `### Tear down what you start` | `## Commits and processes`, detail in `.agents/playbooks/processes.md` |
   | `### Commits split along seams` | `## Commits and processes`, detail in `.agents/playbooks/commits.md` |
   | `## Subagent Delegation` | `## Delegation`; the model names move to `.agents/claude/delegation.md` |
   | `### Build`, `### Fix`, `### Answer, Ship, Operate` (kits before 2026-12-06) | the `workflow-build`, `workflow-fix`, `workflow-answer`, `workflow-ship` and `workflow-operate` skills, and Build's Implement and test step the `implement-and-test` skill; each workflow's stop stays under `### Critical stops`, and the lines that hold for all work under `## Rules for every workflow`. A target note there moves into its copy of the skill, or stays in the root when it holds for all work |

   Every other kit heading keeps its title. A target rule that restates a moved
   paragraph (a satellite's "commit and push only when asked") stays the
   target's: it outranks the output style there. When syncing across the
   2026-12-31 Conduct/Communication split, migrate any satellite edits from
   those root sections into `.agents/rules/conduct.md`,
   `.agents/rules/communication.md`, or `.agents/rules/<repo>.md`, repoint any
   matching `.agents/overrides.txt` lines (including `!AGENTS.md` deletions,
   which `lint-contract.py` checks across always-on rules so deleted text
   cannot silently return), and add `.agents/rules/conduct.md` and
   `.agents/rules/communication.md` to `owed.critical_paths` in the satellite's
   `.agents/policy.json` (since the export omits `policy.json`).
4. Delete every `stack-*.md` whose `detect:` markers the target does not have,
   with its `.claude/rules/` link. A pack that
   also declares `detect-deps:` (dependency names, `npm:`/`pypi:`/`gem:`
   prefixed) is kept when a manifest outside `.agents/` names one, even with no
   `detect:` file. Keep every stack the target runs.
5. Never `--delete` on the sync; the target's own CI workflows and skills live
   beside the kit's files.
6. Merge `export/debt-log-entry.md` into the target's debt log when it carries
   entries. The kit drops `.agents/breadcrumbs.md`, `.agents/debt-log.md`, and
   `.agents/decisions.md`; a target's copies are a create, not a merge.
7. A generated host config that carries an absolute path (`.mcp.json` or
   `.agents/plugins/agy/` once a bundled server is enabled) must not be
   tracked; it breaks every other clone. The fragment ignores them;
   `git rm --cached` the ones a target already tracks and say so in the commit.
8. Declare `dry_run_commands` for a target that lacks it. A target synced
   before the key existed asks on every `<listed script> --dry-run`. Read the
   argument parser of each script in `hooks.guard_publish.outward_commands`
   and list in `policy.json` under `hooks.guard_publish.dry_run_commands`
   only the scripts whose flag truly rehearses: it reads a bare `--dry-run`
   and every `--dry-run=<v>` with `v` in the guard's `SWITCHED_ON` set
   (`true`, `1`, `yes`, `on`, ...) as on, takes no value word other than a
   boolean, and writes nothing hosted when on. The guard treats those forms
   as a rehearsal, so a script matching only the exact word `--dry-run`
   (`args.includes('--dry-run')`) deploys on `--dry-run=true` unprompted.
   argparse `store_true` qualifies: it rejects `--dry-run=true`. A script
   that ignores the flag stays off the list.
9. Diff each skill the satellite has edited against the carrier's kit
   (`diff -ru /tmp/kit-new/.agents/skills/<name> <target>/.agents/skills/<name>`).
   The satellite keeps its edits; report the ones that fill a general gap, not
   a local adaptation, so the carrier can fold them back into its own skill.
10. Delete any `.agents/mcp-servers/*/node_modules`.
11. Resolve a conflict under `.agents/mcp-servers/` by taking the kit's side:
    delete the file outside `dist/`, and take the kit's copy inside it. A
    satellite receives each repository-owned server as its bundle only, so the
    kit holds no file outside `dist/`, `LICENSE` and `README.md`.
12. Remove `research-01-duplicate-ssrf-tables` from the satellite's
    `debt-log.md`. The code it describes no longer ships.
13. Remove the `export/` directory last; the steps above read from it.

## Adapt

Each item is a decision for this repository, recorded where the repository
will keep it.

- **Rules** (`.agents/rules/<repo>.md`, linked into `.claude/rules/`): use
  three cross-host tiers so root `AGENTS.md` stays well under `agy`'s 24,000-byte
  per-file cap and total always-on rules stay below `agy`'s 20,000-token
  aggregate budget:
  - Always-on repository invariants: `.agents/rules/<repo>.md` with
    `trigger: always_on`, a concise `description:`, and no `paths:`/`globs:`
    (auto-loaded at session start on both Claude Code and `agy`).
  - File-scoped elaborations: `.agents/rules/<area>.md` with `paths:` and
    `trigger: glob` + `globs:` (zero always-on bytes; scope globs to every path
    a bullet governs, including lint config and `.github/`).
  - Task- or topic-triggered elaborations: `.agents/skills/<name>/SKILL.md`
    (progressive disclosure on both Claude Code and `agy`; never use
    `trigger: model_decision` in `.agents/rules/`, because Claude Code loads
    `.claude/rules/*.md` without `paths:` unconditionally).
  Record only the things an agent gets wrong here without being told, each
  verifiable from the code: which directory is the product, which file is the
  real gate, what the linter makes an error and why, what a test marker means,
  what deploys and what never must. Do not restate what a README or a runbook
  already owns; point at it.
- **Policy** (`.agents/policy.json`, tracked): hooks the repository runs
  without (the browser UI gate in a repository with no browser surface, and
  `hooks.commit_nudge.enabled: false` in a repository whose contract makes
  commits wait for the operator, since the kit ships it on), and
  under `hooks.guard_publish.outward_commands`, every script that writes to a
  hosted system: the deploy script, anything that sets hosted environment or
  secrets, applies a schema to a remote database, or writes hosted rows or
  blobs. Enumerate from `git ls-files` instead of `scripts/` alone (CI
  workflows, package scripts, `tools/`, and `infra/` deploy too), state the
  criterion,
  and leave the read-only ones off. The operator's ignored `config.json` may
  extend this list and never shrinks it. Under
  `hooks.guard_publish.dry_run_commands`, name only the listed entries whose
  code reads `--dry-run` and rehearses; every other listed script asks even
  with the flag, because a script that ignores it deploys anyway. The same
  list governs a committed script that writes to a hosted management API.
  Declare a script only when it reads a bare `--dry-run` and every
  `--dry-run=<on-value>` as on (Sync step 8) and takes no word other than a
  boolean as the flag's value.
- **Skills**: keep what the work uses, by name, and delete the rest with their
  host links. A backend keeps security, scalability, code review, research,
  QA, and workloop; a customer web app adds frontend, responsive web, and
  performance; a repository with no marketing surface drops SEO and market
  research; nothing keeps a mobile-native skill without a mobile app. A kept
  skill can name a dropped one in its frontmatter, so grep the kit and the
  authored `AGENTS.md` for every dropped name; `.agents/knowledge/README.md`,
  the root's Rules for every workflow and the workflow skills all do. The
  eleven workflow skills (`workflow-*`) and `implement-and-test` are never
  pruned: the root routes every task to one, and `workflow-build` requires
  `implement-and-test`.
- **Overrides** (`.agents/overrides.txt`, tracked): a target's override
  replaces the kit's text in place, a workflow step in its copy of that skill
  and a root rule in the root, so the next sync merges it three ways. Each
  override gets one `<file><TAB><phrase>` line, the file named from the
  repository root, holding a phrase of the target's text; a line whose file
  starts `!` holds kit text the target deleted, which must stay out. `#` lines
  and blank lines are skipped. `python3 .agents/lint-contract.py` fails naming
  each phrase that is gone or has returned. It checks the kit's
  `.agents/contract-pins.txt` the same way: the Critical stops, the load rule,
  the open-gates line, and one phrase of each rule that holds for every
  workflow. A target that overrides a pinned phrase edits that phrase's line
  in `contract-pins.txt`, which the sync merges three ways.
- **Contract budget** (`contract.budget` and `contract.aggregate_budget` in
  `.agents/policy.json`, tracked): `contract.budget` (default `24,000`) is the
  per-file byte ceiling for each always-on file (`AGENTS.md`,
  `.agents/AGENTS.md`, always-on `.agents/rules/*.md`, and
  `.agents/claude/output-style.md` body), matching `agy`'s silent 24,000-byte
  cut; `contract.aggregate_budget` (default `56,000`) is the combined byte
  ceiling across those files, keeping headroom below `agy`'s 20,000-token
  aggregate demotion limit. `lint-contract.py` warns past either and never
  fails on size, reading both keys from `policy.json` only (never
  `config.json`). Raise them only in a repository no `agy` session reads.
- **Servers** (`.agents/mcp.json`): `context7` and `research-mcp` on
  everywhere; `playwright` on where there is a browser surface; the rest
  registered and off until a task turns one on. A satellite receives each
  repository-owned server as its bundle only; a server changes in the carrier
  and reaches the satellite at the next sync. Keep repository-owned bundles
  only when their tools make sense; a removed bundle needs
  `export/drop-server.py <repo> <name>` so the registry does not point at a
  missing executable.
- **Hosts**: the kit ships active support for Claude Code (`.claude/`) and
  Antigravity (`agy` via `.agents/mcp_agy.py`), plus `.agents/HOSTS.md` pointing
  other hosts at root `AGENTS.md`. Preserve the target's CI and adapt its
  checks; never copy this repository's workflow over it.
- **Runtime**: a Python repository needs `.python-version` for the provisioner
  to build the right venv, and the linter the post-edit hook runs must be in
  the pinned dev requirements: a venv without `ruff` skips the check
  silently, and exit 0 reads as a pass. Let CI install that pin from the file
  rather than restate it.
- **Code shape** (the product's own linter config): turn on the rules that hold
  Shape in `.agents/rules/code.md`, all at `error`, for new code only. Change
  no product source, and leave out generated code (a FlutterFlow app).
  - ESLint 9: `max-depth` 4, `complexity` 15 with `variant: "modified"`,
    `max-lines` 300 outside tests, `no-nested-ternary`, `no-else-return`, and
    `no-restricted-syntax` for a failure turned into nothing: an empty
    `.catch(() => {})`, and `[]` or `{}` returned from a `catch`, with a
    message that says to throw or return an error:

    ```text
    CallExpression[callee.property.name='catch'] > ArrowFunctionExpression > BlockStatement[body.length=0]
    CatchClause ReturnStatement > ArrayExpression[elements.length=0]
    CatchClause ReturnStatement > ObjectExpression[properties.length=0]
    ```

    Add those selectors to the product's existing `no-restricted-syntax` list:
    a second block replaces the first, and one product keeps a data-leak ban
    there. A block that sets the rule to `off` for some files switches the
    selectors off there too. Then, in each folder that holds an ESLint config,
    run `eslint --suppress-all` once with the lint script's own file
    arguments, and commit the `eslint-suppressions.json` it writes there. It
    keeps today's violations quiet. Keep that name and place: the post-edit
    hook reads the list from the config's folder and takes fixed violations
    off it. Give the lint script `--pass-on-unpruned-suppressions`, so that a
    fix made without the hook does not turn CI red, and run
    `eslint --prune-suppressions` at each sync. These options need ESLint
    9.28; on an older one, set the rules to `warn` with no baseline, and name
    the upgrade as open work.
  - Ruff: `C901` with `lint.mccabe.max-complexity = 15`, `RET505`, and
    `PLR1702` with `lint.pylint.max-nested-blocks = 4`, added to the existing
    `select`. `PLR1702` is a preview rule: set `preview = true` and
    `explicit-preview-rules = true` under `[lint]`, or the other groups bring
    in preview rules too. Ruff has no baseline, so name each file that has a
    violation today in `per-file-ignores`.
  - Go: golangci-lint 2 with `cyclop` (`max-complexity: 15`), `errcheck`,
    `nilerr`, and `revive`'s `max-control-nesting` 4, `early-return`,
    `indent-error-flow`, `superfluous-else` and `file-length-limit` 300, with
    `cyclop` and `revive` excluded from `_test.go`. Add
    `linters.exclusions.presets: [std-error-handling]`, or `errcheck` fails
    every `fmt.Fprintln` and `defer f.Close()`. `issues.new-from-rev`,
    set to the commit the transplant lands on, keeps older code quiet and
    needs no list. Run it from the repository's real path (`cd "$(pwd -P)"`):
    through a symlinked folder it reports nothing and exits 0. It carries `staticcheck`, `exhaustive`, `govet` and
    `gofmt`, so it can take the place of separate runs of those.
  - Prove it: the lint command passes on the tree as it is, and fails on a
    scratch file with one case of each rule. Where a baseline exists, edit a
    file that has an old violation and read the post-edit hook's output: it
    says nothing about that violation.
  - What it does not hold: a file already over 300 lines may still grow, Go
    reports a function only when its first line changed, and Python files
    named in `per-file-ignores` are exempt from that rule.
- **Instructions**: the authored `AGENTS.md` carries the kit's contract plus one
  `## <Repository>` section right after the intro, in the root's format of
  headers and short bullets and in the repository's own words, for what
  governs every session there:
  where the record of decisions lives, when to commit, what needs the owner's
  yes. Machine facts (an absolute path to a sibling folder, an access
  snapshot, a credential path) go to the repository's gitignored
  `CLAUDE.local.md`, never to a committed file.
- **Systems** (`systems` in `.agents/policy.json`, tracked): every system the
  product runs on that a command line can read (the host, the database, the
  error tracker, CI). Each entry has a `name`, a `probe` that exits 0 when the
  system answers with the operator's own login, `read`, a list of read-only
  commands an agent may run, and optionally `logs`, a log command for each of
  the three environments `local`, `staging` and `production`. A declared
  command is literal, with no `$` or backtick, and `check` refuses one either
  guard would ask about. Names and commands only: the credential
  route and the account snapshot stay in `CLAUDE.local.md`. A system reachable
  only through a signed-in browser is left out and filed as a breadcrumb.
  Then:
  - run `python3 .agents/access.py check`: it passes each declared command
    through the destructive and publish guards and names any they refuse, which
    is a write declared as a read;
  - add a publish-guard row to `.agents/hooks/lib/guard-publish.py` and its
    test for each vendor command line the guard lacks, so `check` can see it
    (the carrier ships none beyond today's), then rerun `check`;
  - run `python3 .agents/access.py probe` for the first readout, and fix or
    remove a system that reports unreachable;
  - verify the product's own MCP connectors for the same systems, and enable
    each that answers with `python3 .agents/mcp.py enable <name>`.
- **Owed work** (`owed` in `.agents/policy.json`, tracked): the satellite
  declares its own `critical_paths`, the globs whose files need a review record
  (its contract — `AGENTS.md`, `.agents/AGENTS.md`, `.agents/rules/conduct.md`,
  `.agents/rules/communication.md` — its workflow skills and playbooks, its
  hooks), and its own
  `suite`, the one command that runs its checks; `.agents/suite.sh` runs that command and
  records the tree it passed on. It runs the command from a copy of the
  tracked and unignored files under a temporary home, without the gitignored
  files (`node_modules`, `.venv`, `.env`) or the real home's settings: a suite
  that needs its dependencies installs them as one of its commands. The
  export drops the carrier's `policy.json`
  and with it the carrier's values. A satellite that declares neither gets no
  `review` or `suite` flag.
- **Testing settings** (`tests` and `qa` in `.agents/policy.json`, tracked):
  the satellite declares its own `tests.files` (its test-file globs, such as
  `tests/**/test_*.py` or `**/*.test.ts`), `tests.exclude`, `tests.support`
  (helpers and fixtures its tests use), `tests.run` (a run entry per glob: a
  command template, `{path}` for the file, or an object with `command` and an
  optional `inconclusive` pattern, a Python regular expression searched in
  each line of a failing run's output; a match makes `redden.py` print
  `inconclusive` for a run that could not judge, in addition to its built-in
  cases, and the first matching glob in file order wins; for example
  `"**/*.test.js": {"command": "npx vitest run {path}", "inconclusive": "^Error: Cannot find module"}`), an empty `tests.sanctioned` list, optional `tests.heldout_paths` (a list of local directories or files guarded by `heldout-data-guard.sh` alongside the default `/var/colloid-vault`), and
  `qa.state_paths` (the fixtures, seed files and saved state a QA run could
  touch). Without `tests.files`, `.agents/redden.py` refuses with
  "not configured" instead of reporting; with empty `qa.state_paths` every QA
  dispatch reports that state was not fingerprinted. The operator adds sanctioned
  entries by naming them; `.agents/playbooks/test-cleanup.md` thins a heavy suite.

## Materialize host state

The kit already carries static `.claude/` links and canonical persona files.
After merging:

```sh
python3 .agents/check-layout.py
python3 .agents/mcp.py
```

`mcp.py` refuses a registry entry that still carries retired host names
(`codex`, `kimi`, `opencode`) or old `codex_enabled` / `kimi_enabled` flags,
pointing to `.agents/HOSTS.md`. Remove retired names from `hosts` (active hosts
are `claude` and `agy`) or drop `hosts` when the server renders on both.
Start a new Claude Code or `agy` session after MCP state changes.

## Verify in the target

```sh
python3 .agents/check-layout.py
.agents/lint-skills.sh
python3 .agents/lint-contract.py
python3 .agents/test-lint-contract.py
python3 .agents/check-stack-packs.py
.agents/test-session-start.sh
python3 .agents/test-guard-destructive.py
python3 .agents/test-wait-gate.py
.agents/test-keychain-notice.sh
.agents/test-session-wrap.sh
python3 .agents/test-guard-publish.py
python3 .agents/test-hosted-scripts.py
.agents/test-mcp.sh
.agents/test-agy.sh
python3 .agents/test-rule-frontmatter.py
```

`check-stack-packs.py` keeps a pack on a `detect:` file match or a
`detect-deps:` name in a tracked manifest. A pack it reports stale has neither:
remove it, or correct the marker if the target does run the stack.

Then run the target's own focused checks. Drive one deployed hook through its
host adapter and verify the host sees the intended personas and project MCP
records. A parsed file proves syntax; it does not prove host discovery.

Drive the deployed post-edit adapter with a file carrying a real error per
language, using a violation the tool will not auto-fix: `ruff check --fix`
repairs an unused import before the reporting pass, so that reads as success.
Place the probe outside every per-file exemption in the repository's lint
config, and assert on the finding text (`T201`, `no-console`), never on the
exit code. A gate that ran nothing and a gate that passed look identical from
exit 0.

Drive the deployed publish adapter with every invocation form of each listed
script (`./x.sh`, `bash x.sh`, `VAR=1 ./x.sh`, `python3 ../tools/x.py`,
`cd dir && ./x.sh`, `x.sh -n`, `x.sh --dry-run`) and expect an ask; expect
quiet on `cat` and `grep`, and on `--dry-run` only for a script declared in
`dry_run_commands`. Never declare a script to quiet a failing probe: one that
ignores the flag deploys with it. Then `workloop.py init --verify` with the
deploy script and with `rm -rf /`, expecting a refusal that names the guard.

Once committed, have `qa-verifier` reproduce the gating claim from a fresh
clone that carries no `.agents/config.json` and no `CLAUDE.local.md`. A
clone is what every other machine has; a gate that holds only in the working
tree is not a gate. Hostile-review the diff last; its findings land as a
follow-up commit in each repository.

Review `git status --porcelain --untracked-files=all` before staging. Stage only
the intended scaffold and target-instruction paths; never `git add -A` in a
repository that may hold in-flight work.
