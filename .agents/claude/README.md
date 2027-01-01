# Claude adapter

`.claude/settings.json` and `.claude/hooks/*` link here. The adapter normalizes
Claude hook payloads and passes JSON on stdin to engine-neutral policies under
`.agents/hooks/policy/`.

| Policy | Normalized fields |
| --- | --- |
| `guard-destructive.sh` | `project_dir`, `command` |
| `guard-publish.sh` | `project_dir`, `tool_name`, `tool_input`, `permission_mode`, `cwd`, `tool_use_id` |
| `post-edit-check.sh` | `project_dir`, `files` |
| `sources-capture.sh` | `project_dir`, `agent`, `tool_name`, `tool_input` |
| `session-start.sh` | `project_dir`, `source`, `session_id`, `transcript_path` |
| `session-wrap.sh` | `project_dir`, `stop_hook_active`, `session_id`, `transcript_path` |
| `provenance-gate.sh` | `project_dir`, `transcript_path`, `session_id` |
| `stop-investigate.sh` | `project_dir`, `stop_hook_active`, `last_assistant_message`, `transcript_path` |
| `protected-warn.sh` | `project_dir`, `tool_name`, `files`, `command`, `cwd` |
| `ui-gate.sh` | `project_dir`, `event`, `session_id`, `tool_name`, `files`, `stop_hook_active` |
| `teardown-gate.sh` | `project_dir`, `event`, `session_id`, `tool_name`, `tool_input`, `stop_hook_active` |
| `qa-fingerprint.sh` | `project_dir`, `event`, `session_id`, `agent_id`, `tool_name`, `tool_input`, `tool_use_id`, `transcript_path`, `cwd`, `prompt`, `agent_status`, `agent_started` |
| `iterm-attention.sh` | `project_dir`, `event`, `notification_type`, `session_id`, `transcript_path`, `last_assistant_message` |
| `pre-compact.sh` | `project_dir`, `trigger` |
| `worktree-sessions.sh` | `project_dir`, `event`, `tool_name`, `tool_input`, `cwd` |
| `style-inject.sh` | `project_dir` |
<!-- colloid-only -->
| `genome-inject.sh` | `project_dir`, `subagent_type` |
<!-- /colloid-only -->

`worktree-sessions.sh` (Claude only) keeps a session that enters a worktree under `.claude/worktrees/` listed by `/resume` in the repository root. It symlinks the worktree's folder in `~/.claude/projects/` to the root's, which rearranges the operator's session store outside the repository, so it is opt-in: `hooks.worktree_sessions.enabled` defaults off and is read from the session repository. An operator who wants it in every repository adds this command to user settings under PreToolUse and PostToolUse (matcher `EnterWorktree`) and SessionStart, with `<checkout>` the absolute path of a scaffold checkout:

```sh
[ -x "<checkout>/.agents/hooks/policy/worktree-sessions.sh" ] || { echo "worktree-sessions: no policy at <checkout>" >&2; exit 0; }; WORKTREE_SESSIONS_DEFAULT=true "<checkout>/.claude/hooks/adapter.sh" worktree-sessions.sh; exit 0
```

The guard keeps a moved or older checkout from reaching the adapter's missing-policy answer, which asks or denies on PreToolUse. A repository that says `false` in `policy.json` or `config.json` still wins, so a `config.json` copied whole from `config.json.example` turns the operator's registration off in that repository; delete the key there to inherit it. `python3 .agents/hooks/lib/worktree-sessions.py sweep --dry-run` lists folders that predate the hook. Never run `claude purge` on a worktree's folder: it follows the symlink to the root's history.

<!-- colloid-only -->
The device policy (below) appends `output-style.md`'s body to the end of every session's system prompt on a machine where `install-device-policy.sh` has run; a machine without it gets the root `AGENTS.md` but not the style.
<!-- /colloid-only -->
`settings.json` selects no output style: on a machine whose machine-wide policy already appends the style, selecting it puts the text in the prompt twice. `.claude/output-styles/colloid.md` links to `output-style.md` for an operator who selects it with `outputStyle` in `.claude/settings.local.json`; `keep-coding-instructions: true` keeps the host's coding instructions then. `settings.json` sets `includeGitInstructions: false`: the style says when to commit, and the host's built-in git section says otherwise; `.agents/playbooks/commits.md` carries that section's other rules.
<!-- colloid-only -->
The device policy sets `includeGitInstructions` for every repository too.
<!-- /colloid-only -->
The host does not send the style to a subagent, so `style-inject.sh` hands each one the style's body as SubagentStart context (`hooks.style_inject`).
<!-- colloid-only -->
In the carrier, `session-start.sh` reports an installed copy (the device policy or the account's `output-styles/colloid.md`) that differs from this file.
<!-- /colloid-only -->
An operator who wants another style sets `outputStyle` in `.claude/settings.local.json`.

## Keeping edits on the Edit tool

`settings.json` sets `CLAUDE_CODE_THRIFTY_SONIC=0` in `env`. From Claude Code
2.1.238, auto mode routes file changes through the Bash tool (`sed`, heredocs,
short scripts) instead of Read and Edit. `ui-gate.sh` and `post-edit-check.sh`
register on `PostToolUse` for `Edit|Write|MultiEdit|NotebookEdit`, so a change
made through Bash matches nothing and both policies go quiet without failing.
A UI file was edited and shipped unlooked-at that way before this was set.

The flag reads through a tri-state parser where `"0"` resolves to false. An explicit value wins over the release gate that
would otherwise turn the behavior on.

Keep it here instead of a shell profile. A machine-wide export would satisfy
the flag in a transplanted repository that never set it, so the harness would
look correct on one machine and be silently ungated everywhere else.

## Loading tools on demand

`settings.json` sets `ENABLE_TOOL_SEARCH=true` in `env`: a session starts with the names of most tools and loads a tool's definition through `ToolSearch` the first time it needs it. That is also the host's default; it is written out so that no one sets `auto` or `auto:<percent>` to save tokens. Under those, whether a session sends every definition in full changes from run to run: under `auto:5`, 5 of 17 sessions in one product repository opened with all 56 definitions, about 65,500 tokens, and 12 opened on demand with 14, about 45,900 (17 to 28 December 2026).

A server can mark its tools to load up front all the same, as `context7` does. `"alwaysLoad": false` on its entry in `.agents/mcp.json` puts them behind `ToolSearch` with the rest.

## Skills by name, and tools switched off

`skillOverrides` in `settings.json` lists most non-core skills to Claude by name only (`"name-only"`): every repository skill except the workflow skills, `implement-and-test`, `workloop`, and the four native security skills (`pentesting`, `dynamic-security-scan`, `security-audit`, `security-scan`), plus built-in skills. Their descriptions cost about 8,000 tokens in every opening. In 40 fresh sessions on 20 everyday requests, one run each, Claude loaded a fitting skill 17 of 20 times with descriptions and 16 of 20 with names (2026-12-28).

- A skill in no `skillOverrides` shows its description, so a new one does until someone adds it.
- To show a description again, delete the line, or set the skill to `"on"` in `.claude/settings.local.json`. The `/skills` menu writes that file. Do it when a session misses a skill because the name alone does not tell what it is for.

`permissions.deny` also names one built-in tool and two built-in agent types, `ReportFindings`, `Agent(claude-code-guide)` and `Agent(statusline-setup)`: 0, 4 and 0 of 364 sessions used them in 60 days, and a bare deny takes the definition out of every request. `test-permissions.sh` admits no other built-in.

What only one operator's machine needs goes in `.claude/settings.local.json` the same way: personal skills, and tools or skills that machine cannot use. A `ScheduleWakeup` deny belongs there too, since `/loop` without an interval needs that tool.

## Gating outward mutations

Two layers enforce `.agents/rules/conduct.md` §External actions (anchored in `AGENTS.md`).

`guard-publish.sh` parses the shell command. It catches shapes that a prefix
rule cannot state, such as `git -C dir push`, `npx -p vercel vercel --prod`,
and a bare `vercel` that deploys with no verb. `config.json` can disable this
hook. A host without an ask-equivalent PreToolUse decision cannot run it.

`settings.json` `permissions.ask` matches a command prefix. This layer outranks
an `allow` entry and applies to subagent tool calls. It holds the plain forms
listed as `PLAIN_FORMS` in `test-guard-publish.py` when `guard_publish` is
disabled. It does not hold the shapes in the paragraph above; with the hook off, coverage is the listed prefixes
only.

In auto, bypassPermissions and dontAsk modes no prompt reaches the user, so
`guard-publish.sh` denies instead of asking (`publish-guard-denies-where-no-prompt`
in `decisions.md`). The `publish-approval` mod (see Mods below) gives the user
an approval that reaches them in every mode. Before the call runs, it asks
`guard-publish.py` by argv whether it would ask. If so, it opens Claude Code's
own question dialog with the whole command, quoted so control characters show,
and the guard's reason; a command too long to show whole gets no dialog. "Run it" writes
`.agents/.publish-approved-<tool_use_id>`. The guard consumes that token within
120 seconds and answers "allow" on its ask path only. "Refuse" denies the call.
Anything else leaves the guard's answer standing: a dismissal, text typed under
Other, a dialog that resolved while the user was idle, or a run with no one to
ask. The hosted-write refusal never reads a token, and a deny from any other
hook, such as `guard-destructive.sh` on `git push --force`, still wins. With
`hooks.publish_approval.enabled` off, the guard reads no token and behaves as
described above. The token is a plain file guarding against accidental model execution
(`debt: publish-token-forgeable`).

`test-guard-publish.py` asserts both directions. Every rule must name a command
that `guard-publish.sh` also treats as an outward mutation, so no rule prompts
on a benign command. Every plain form must have a rule, so disabling the hook
cannot silently drop one.

The `Artifact` rule names the whole tool, so the settings layer prompts on the
read actions that `ARTIFACT_READ_ACTIONS` lets through. On this host the hook's
read set therefore changes nothing for Artifact. That set still governs a host
that runs the hook without the settings layer, and it decides the reason text
the prompt shows.

`gh api` carries no rule. A prefix rule cannot separate a read from a write, and
a prompt on every read teaches the operator to approve without reading. The
parser inspects the method and gates the writes.

The `gcloud` and `firebase` writes are hook-only, except `firebase deploy`.
`gcloud` puts its verb at the end of a group path of any depth (`gcloud
services api-keys delete`), and `firebase` puts it after a colon namespace
(`firestore:delete`). A prefix rule cannot state either shape. A global flag
before the verb (`firebase -P prod deploy`) also defeats the one prefix rule.
With `guard_publish` disabled, no prompt gates these writes.

### MCP tools

Both layers above read a shell command, so an outward mutation issued through an
MCP tool reaches neither. `permissions.ask` covers those instead, because rule
order is deny, then ask, then allow: the rule still prompts after an operator
answers "don't ask again" for the same tool. `guard-publish.sh` stays out of the
MCP path: it would run on every documentation lookup and browser read to gate a
handful of calls, and the settings layer already outranks the rule it would race.

A registry server whose tools write to a remote system carries `"outward": true`
in `.agents/mcp.json`, and `test-permissions.sh` fails when one has no matching rule.
That keeps `python3 .agents/mcp.py enable <name>` from outrunning the gate.
Plugin and connector servers are not in the registry, so their rules are written
by hand. The Vercel, Slack and Google Drive rules were copied from tool names
observed in a live session. The three Expo rules (`mcp__expo__*`,
`mcp__plugin_expo_expo__*`, `mcp__claude_ai_Expo__*`) follow the same naming
patterns, but no Expo server was seen in a session, and `test-permissions.sh`
holds them. Check a new one against a live session: a rule naming no known tool
normally warns at startup, but that check exempts names containing an
underscore, so every MCP rule is exempt and a typo is silent. `test-permissions.sh`
validates rule shape, which catches a wrong separator but not a well-formed
wrong name.

`permissions.deny`
holds destructive verbs (`delete`, `remove`, `destroy`) for each outward
server. Deny evaluates first and removes the tool from the model's context
along with its reason text; the capability survives on the shell route,
where `vercel rm` meets `permissions.ask` and `guard-destructive.sh`.

Every MCP deny rule uses the one glob shape the host documents: a glob-free server
segment and a trailing star. `test-permissions.sh` rejects a wildcard anywhere else,
because nothing documents a mid-pattern match and a glob that matches nothing
fails open in silence. It also fails when a rule would match a read tool (a failure a deny cannot announce; `drop` as a verb would take
`browser_drop` with it).

Slack and Google Drive use whole-server `ask`. Both already
prompt on every call, and a Drive delete moves the file to the trash.

Two gaps remain: an outward server is gated whole, including
its read tools, because tool names load only once the server runs; and
`playwright` stays ungated because prompting on every navigation would train the
operator to approve without reading (the same reason `gh api` relies on
the parser).

<!-- colloid-only -->
Both layers stop at this repository. To cover every session on a machine, use a
Claude Code policy helper. `managed-settings.json` names an executable file.
The executable writes `{"appendSystemPrompt": ..., "managedSettings": ...}` to
stdout. `appendSystemPrompt` is the only key that adds text to the system
prompt without a command-line flag. Claude Code accepts this key from helper
stdout only, and rejects it in a static managed payload. `device/` holds that
kit and `install-device-policy.sh` installs it. The managed settings also set
`permissions.defaultMode` to `auto`, so every session starts in auto mode
instead of reaching it through plan mode on the Shift+Tab cycle; Claude Code
ignores `auto` as a project setting's `defaultMode` (`sessions-start-in-auto`
in `.agents/decisions.md`). `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1` defeats this:
Claude Code then forces every session to default mode, even with
`--permission-mode auto`, so the user settings keep it at `0`. The managed
settings deny `ArtifactComments` (`build.py`'s
`DEVICE_DENY`), because a reply on a published page reaches every viewer and
the operator keeps that tool off.

One machine can limit one signed-in account more than the others. A
machine-local file, `~/.config/claude-policy/account-limits.json` by default
(`CLAUDE_ACCOUNT_LIMITS` names another), maps an account email to the managed
settings it adds; only `deniedModels` is accepted, for example
`{"guest@example.com": {"deniedModels": ["fable"]}}`. The file stays untracked because the accounts belong to the machine.
`build.py` writes one full payload per account under `accounts/`, and the
helper serves it when the starting profile is signed in to that
account (resolved via `CLAUDE_CONFIG_DIR`, or `CLAUDE_PROFILE` after environment scrubbing). To
lift a limit, delete the account's entry and reinstall. Anyone who can edit the profile's `.claude.json`
can change the email the helper reads, and a sign-in after start takes effect
at the next hourly refresh.
<!-- /colloid-only -->

The adapter fails closed on an unknown or non-executable policy. Policies own
their behavior and exit contract; do not duplicate that logic here.

Every hook command and the `statusLine` command in `settings.json` finds its
script the same way. It looks in the launch folder first (`CLAUDE_PROJECT_DIR`),
then in the working folder and each folder above it, and it exports the folder
it found as `CLAUDE_PROJECT_DIR` so the policies read the right project. A
working folder under `<checkout>/.claude/worktrees/<lane>` maps back to the
checkout when the checkout holds the adapter, so an isolated cell shares the
checkout's parallel-writers ledgers. When nothing is found, a `PreToolUse` hook
prints the relaunch line and exits 2, which blocks every tool call, reads
included. Every other event prints the same line and exits 1, a visible notice
that blocks nothing, because exit 2 on a prompt, stop or compaction event would
erase the prompt, loop the agent or stop the compaction. The status line prints
`guards unavailable: relaunch Claude Code from inside the repository` and exits
0. Known residue: a session that moved from one scaffolded repository into
another runs the first repository's adapter and `policy.json` against the
second's hook list; per-session state (wrap, UI, teardown and writer ledgers)
follows the working folder, so it splits across repositories when the session
moves; after a `cd` out of every repository, every later tool call is blocked,
the `cd` back included, and only a relaunch recovers; a workloop lane
provisioned outside its checkout, such as in a product folder, resolves to its
own adapter; and a satellite whose `.claude/hooks/adapter.sh` link is dangling
moves, at its next sync, from silent exit-127 failures to every tool call
blocked; switching a session to a branch or commit that predates the scaffold
(no `.claude/hooks/adapter.sh`) blocks every later tool call, the switch back
included, until relaunch; and with nothing found, the walk tests every ancestor
up to `/`, so an `adapter.sh` under an ancestor's `.claude/hooks/`, including
Claude Code's own `~/.claude/hooks/`, would run as the repository's adapter
(`colloid-hook-lookup-walk-unbounded`).

`sources-capture.sh` receives the raw tool name and input. The
shared `sources-ledger.py` classifies native search/fetch, Context7, readable
fetch, open-access resolution, and browser navigation calls, so each host does
not carry a separate mapping. Unsupported or empty tool shapes write no row.

| Tool shape | Ledger row |
| --- | --- |
| `WebSearch` with `query` | `search`, query |
| `WebFetch`, `FetchURL`, or `*__fetch_readable` with `url` | `fetch`, URL |
| `*__browser_navigate`, `*__browser_fetch_once` with `url` | `browse`, URL |
| Scrapling `*__browser_fetch` with `url` | `browse`, URL; with `session_id`, `<URL> session=<id> [host=<host session>]` |
| Scrapling `*__browser_actions`, `*__browser_evaluate` with `session_id` | `browse`, `<page> session=<id> [host=<host session>] [<address> ...]`: the page is the session's last `browser_fetch` URL (`-` before one), the addresses are those in the call, omitting its script |
| `*__resolve_open_access` with `query` | `search`, query |
| Context7 `*__resolve-library-id` / `*__query-docs` with `query` | `search`, query |
| plugin Exa with `url`, otherwise `query` | `fetch` URL, otherwise `search` query |

## Mods

A mod is a Claude Code plugin whose hooks are a TypeScript module loaded once
into the session. The rule for what becomes one is
`mods-where-value-exceeds-portability` in `decisions.md`; the plan is
`docs/handoff/2026-10-02-claude-code-mods.md`.

Each mod lives in `mods/<name>/`: `.claude-plugin/plugin.json`,
`hooks/hooks.json`, `hooks/register.ts` (`register.tsx` when it draws with
JSX), and `tests/*.test.ts`.
`.claude/skills/colloid-<name>` links to it, because Claude Code loads a
plugin folder it finds under the project's `.claude/skills/`.
`check-layout.py` derives that link from the folder. For an editor, Claude Code
writes type declarations into `.claude-plugin/types/` when it loads a mod, and
a `tsconfig.json` extending them when it loads the folder through
`CLAUDE_CODE_PLUGIN_DIRS`; both are gitignored, and validate needs neither.

A mod reads its switch at session start through `hooks/lib/config.py`, so
`policy.json` and `config.json` switch it like a settings hook:
`hooks.<name>.enabled`. It runs existing Python policy by argv and never ports
it.

`test-mods.sh` runs `claude plugin validate` and `claude plugin test` on every
mod. Validate type-checks the module and the tests but reports a TypeScript
error as a warning and still exits 0, so a mod fails when validate prints an
`error TS` line; a copy of a mod with planted type errors proves the check
still runs. Both commands run with no login. CI runs them against the Claude Code version that
`ci.yml` pins. A Claude Code release older than 2.1.287 loads no mods.

| Mod | What the user sees |
| --- | --- |
| `publish-approval` | A dialog before a push, deploy or publish, in every permission mode (see Gating outward mutations) |
| `inline-thinking` | Claude's thinking summaries in the collapsed transcript, dim and marked `∴`, between the rows they came between; opt-in (below) |

`inline-thinking` draws what Claude Code shows only in the expanded view
(`Ctrl+O`, `--verbose`), which also expands every tool call. Each summary goes
above the tool call that follows it, else below the previous call's result or
the user's prompt, since those rows say which view they are in; under `Ctrl+O`
the mod draws nothing and Claude Code's own copy shows. A summary between two
replies or narration lines, or after a prompt with no typed text (an image
alone, a slash command), has no such row, so it draws above the next reply or
narration line and shows twice under `Ctrl+O`. The mod knows a row by its
opening 160 characters, so a summary beside a row that repeats an earlier one
("yes", "Done.") could belong to either and draws at neither; `Ctrl+O` still
shows it. A repeated prompt hides the summary as it is sent. A repeated reply
can show the older one above it until its next tool call or the end of the
turn, because the event that would catch it earlier (`session.append`) goes to
Claude Code's own security plugin first on a machine with managed settings,
and that plugin does not pass it to user plugins. It needs `showThinkingSummaries: true` in settings, without which the
API sends redacted thinking. It skips the narration lines Claude Code draws
itself (`· summary`) by the kind each thinking block's signature carries,
decoded as Claude Code 2.1.325 does; when a release changes that format,
narration shows twice or not at all, and `test-mods.sh` does not notice, since
its signatures are built to the old format.

It changes what every session in a repository shows, so it is opt-in:
`hooks.inline_thinking.enabled` defaults off and is read from the session
repository (its main checkout, for a worktree), once for each folder a session
runs in. As with `worktree-sessions.sh`, a `policy.json` or `config.json` there
that does not parse turns it off, and the transcript says so once. Unlike that
hook, it also runs outside git, where the session folder's own
`.agents/config.json` decides. An operator who wants it in every repository
adds these two entries to the `env` block of user settings, with `<checkout>`
the absolute path of a scaffold checkout; where `CLAUDE_CODE_PLUGIN_DIRS`
already names other folders, append this one after a `:`.

```json
"CLAUDE_CODE_PLUGIN_DIRS": "<checkout>/.agents/claude/mods/inline-thinking",
"INLINE_THINKING_DEFAULT": "true"
```

The first loads the mod in every session. In a scaffolded repository its
`.claude/skills/colloid-inline-thinking` link offers the same plugin name, and
Claude Code keeps the `CLAUDE_CODE_PLUGIN_DIRS` copy, the session-only plugin
taking precedence: the debug log records the link's copy as not loaded, and
nothing draws twice. The second turns it on wherever a repository is silent; a
repository that says `false` still wins, so a `config.json` copied whole from
`config.json.example` turns it off there. A moved checkout leaves a path Claude
Code skips with a warning in the debug log, and the session runs without it.

The registration loads the mod from the checkout's working tree, and every interactive session watches that folder. An uncommitted edit
or branch switch there changes the mod in every session on the
machine at once, reporting any broken hook in each transcript. A lane
editing the mod in a worktree still runs the checkout's copy interactively; run `claude plugin test` on the worktree's folder to test its copy.

## Language servers

With the servers installed, every session in the repository gets the LSP tool
(go to definition, find references, symbol search, call hierarchy) for
TypeScript, JavaScript and Python. After each edit Claude also sees the type
errors the edit introduced, except under TypeScript 7's built-in server (below),
which offers them only on request, and Claude Code asks for none. Nothing is installed per account:
the `code-intelligence` plugin in `plugins/code-intelligence/` loads from the
checkout through its `.claude/skills/colloid-code-intelligence` link, as a mod
does, and `check-layout.py` derives that link from the folder. Claude Code
loads it only in a folder the operator has trusted; a session in an untrusted
folder, such as a headless run in a new directory, gets no servers.

| Language | Server | Install |
| --- | --- | --- |
| TypeScript, JavaScript | `scripts/typescript-server` chooses | `brew install typescript-language-server` |
| Python | `pyright-langserver` | `brew install pyright` |

`typescript-server` runs `typescript-language-server`, which uses the project's
own TypeScript, when `node_modules/typescript` holds TypeScript 5 at the
project root. Anywhere else, such as a clone before its install or a monorepo
whose root holds no TypeScript, it runs a TypeScript 7 compiler's built-in
server (`tsc --lsp --stdio`), the project's own `node_modules/.bin/tsc` before
one on `PATH`. Homebrew's `typescript-language-server` brings that compiler as
its `typescript` dependency. That server navigates but sends no type errors
after an edit; in a scaffold repository the post-edit `tsc --noEmit` check
still reports them. Its errors, as `tsc` reports them, can differ from the
project's: measured on seven satellites, they matched in three and gained one
or two in four, mostly `TS5102` for an option TypeScript 7 removed. `--probe`
prints the command it would run and starts nothing.

Install with Homebrew instead of `npm install -g`: fnm keeps one global package set
per Node version, so a global npm install disappears in a project that pins
another version. At a Claude Code session start, `hooks/lib/lsp-missing.py`
names each language that has tracked files here but no server that can start,
with its install command, unless the plugin is switched off as below.

`settings.json` turns off Anthropic's `typescript-lsp` and `pyright-lsp`
plugins, which run the same servers, so a user who enabled them does not run
two servers for one file type. To turn this plugin off for yourself, add
`"enabledPlugins": {"code-intelligence@skills-dir": false}` to
`.claude/settings.local.json`; `policy.json` and `config.json` do not reach it,
because it has no hook to read them.

`test-lsp.py` validates the plugin manifest and launcher, and `test-mods.sh` validates the
manifest with `claude plugin validate`.

## Personas

`.agents/personas/*.md` are Claude-native definitions linked at
`.claude/agents/*.md`. Their frontmatter directly names tools, model, effort,
MCP servers, and permission mode where applicable, and never a turn cap (see
`no-persona-turn-cap` in `decisions.md`). Edit the canonical persona and run
`python3 .agents/check-layout.py`; no generation step exists.

Models use the explicit host aliases `haiku`, `sonnet`,
`opus`, and `fable`. The Agent tool's `model` parameter accepts only those
aliases, so a versioned model id fails validation on a generic cell. Generic
delegation remains valid when no cached persona fits.

## Local state

`.claude/settings.local.json` is operator-local and gitignored. `.agents/mcp.py`
updates only `enabledMcpjsonServers`, preserving unrelated keys. MCP changes
take effect in a new session.

Use `.agents/test-session-start.sh` for SessionStart behavior and
`.agents/test-hook-lookup.sh` for adapter lookup and policy wiring. Host-native Claude persona discovery has no non-interactive list
command in this scaffold; verify it from Claude's `/agents` UI after transplant.
