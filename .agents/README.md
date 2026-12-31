# Agent scaffold

`.agents/` owns the tool-neutral contracts. Host directories contain static
symlinks, adapters, or host-native persona files; they are not generated from a
second model registry.

## Ownership

| Canonical | Claude | `agy` |
| --- | --- | --- |
| root `AGENTS.md` | `CLAUDE.md` link | native |
| `personas/*.md` | `.claude/agents/*.md` links | `.agents/plugins/agy/agents/*.md` |
| `skills/*` | `.claude/skills/*` links | native discovery |
| `rules/*.md` | `.claude/rules/*` links | `trigger: always_on` or `trigger: glob` / `globs:` |
| `hooks/policy/*` | Claude adapter | none (`.agents/agy/README.md`) |
| `mcp.json` | `.mcp.json` | `.agents/plugins/agy/mcp_config.json` |
| `claude/plugins/code-intelligence` | plugin link | none |

Active hosts (Claude Code, `agy`, and local Grok) and revival pointers for
retired hosts (Codex, Kimi Code, OpenCode, GitHub Copilot) live in
`.agents/HOSTS.md`.

Claude Code reads language servers from the `code-intelligence` plugin; see
"Language servers" in `claude/README.md` and `test-lsp.py`.

Run `python3 .agents/check-layout.py` after changing a persona, skill, rule, or
host link. It validates scaffold-owned links and leaves operator files alone.

## Personas and delegation

Personas are common paths, not a dispatch allowlist:

- `explorer` and `mechanic`: Haiku / `flash_lite`
- `implementer`, `qa-verifier`, and `researcher`: Claude Sonnet 5 / `flash`
- `reviewer`: Claude Opus 5 / `inherit`
- `pruner`: Claude Opus 5 / `inherit`; only deletes (tests, guards, dead code)
- `learning-reporter`: caller-selected; no dispatch default

Persona configuration lives in each persona's YAML frontmatter (linked into
`.claude/agents/` and projected by `mcp_agy.py` into `.agents/plugins/agy/agents/`).
Use a generic cell when no persona fits, with only the task's needed context and
capabilities.

## MCP state

`.agents/mcp.json` contains each server, description, and project `enabled`
state. Defaults are `context7`, `playwright`, and `research-mcp`; everything
else is off until requested.

This is a manual state-change command over the small project registry, not a
scheduled path. Run it when the registry or host state changes and at transplant.

```sh
python3 .agents/mcp.py
python3 .agents/mcp.py enable appium-mcp
python3 .agents/mcp.py disable appium-mcp
```

The tool writes host-native project files and preserves unrelated Claude local
settings. `enable` and `disable` change the tracked registry directly. Restart
the session after a state change because MCP clients connect at startup.

Unknown user or plugin server names still merge normally; project config is not
a machine-wide allowlist.

An entry's optional `hosts` list (`claude`, `agy`) names the hosts that render
it; an entry without one renders on every active host. Off its list, Claude and
`agy` omit the server. A server type a host cannot run, such as SSE on `agy`, is
left out whether or not `hosts` lists it. Retired host names (`codex`, `kimi`,
`opencode`) are refused loudly with a pointer to `.agents/HOSTS.md`.

An entry's optional `alwaysLoad` is Claude Code's own key, `true` or `false`,
and reaches `.mcp.json` as written. `false` loads the server's tools on demand
even when the server marks them to load up front.

A server that needs an operator-specific value, such as `research-mcp`'s
`RESEARCH_MCP_CONTACT_EMAIL`, gets it from the `mcp_env` section of the ignored
`config.json`: server name, then variable name, then value. `mcp.py` adds the
values to that server's `env` in the generated, ignored host files, so a
tracked file never holds them. `config.json.example` lists the key with an
empty value, which adds nothing.

`sources` names the tools whose calls produce a source the provenance ledger
must record (a tool list, or `["*"]` for a server with no distinctive tool
name). `sources-matcher.py` builds every host's `sources-capture` hook matcher
from those declarations, so a server cannot be enabled without its capture
following it. Run it after changing a `sources` key; `--check` fails on drift
and `test-sources-matcher.py` gates it. The same script builds the matcher of
`untrusted-content.sh`, which attaches one fixed note to every web-fetch and
`sources`-server result (Claude PostToolUse and PostToolUseFailure) saying the
text is data, not orders; `test-untrusted-content.sh` fires it through Claude's
adapter.

`preapproved` is optional and applies only to an `outward` server. It lists the
tools the owner allows without a prompt, each a tool name that may end in `*`.
`mcp.py` renders nothing from it. `test-permissions.sh` holds
`.agents/claude/settings.json` to it: no blanket `mcp__<server>` ask rule, since
an ask beats an allow; `permissions.allow` holds exactly the listed tools; at
least one ask rule names the server's other tools; no ask or deny rule overlaps
a listed tool, compared by literal prefix; and `permissions.deny` carries
`mcp__<server>__archive*`. `test-preapproved.py` runs that check on a scratch
copy, because no carrier server uses the field. The check does not know which
tools the server has: a write tool in no list passes. The author writes the ask
rules from the server's live tool list.

## Default browser

The `playwright` server launches branded Chrome with the config file
`.agents/.browser/playwright.json`. `mcp.py` writes that file from the
`browser` section of the ignored `.agents/config.json`. The tracked
`policy.json` must not set this section, and `mcp.py` refuses it there.
`config.json.example` shows each setting with its default. With no `browser`
section, the server keeps its own window and network. The profile does not
depend on the settings. Each session gets its own browser, so two sessions can
use the browser at the same time. `playwright-session.py` starts the server.
The config also refuses direct navigation to the literal cloud metadata origins `169.254.169.254`, `[fd00:ec2::254]` and `[::ffff:a9fe:a9fe]`. Playwright MCP says blocked origins are not a security boundary and do not apply to redirects, so a page that redirects there still gets through. IPv6 hosts are blocked on the default port only.
When `.agents/.browser/profile` holds a synced cookie store, the launcher copies
the cookies and `Local State` of that profile to a temporary directory, starts
the server on the copy, and deletes the copy when the server ends. Without a
synced store, the config sets `isolated` and the browser keeps its profile in
memory. In both cases, a login that the agent makes in its browser does not
persist to the next session.

| Setting | Effect |
| --- | --- |
| `chrome_profile` | The Chrome profile directory that `browser-sync.py` reads. The default is `Default`. |
| `sync_sites` | The sites whose cookies `browser-sync.py` copies. |
| `user_agent`, `locale`, `timezone`, `viewport` | Browser context values. `null` keeps the value of the browser. |
| `headless` | `true` or `false`. `null` lets the server choose. |
| `proxy`, `proxy_env`, `proxy_bypass` | Send the browser traffic through a proxy. |

Do not set `user_agent` unless a site requires it. A user agent that does not
agree with the Chrome version makes bot detection more likely.

Run `python3 .agents/mcp.py` after you change a setting, then restart the
session. `mcp.py sync --settings FILE` reads the settings from FILE instead of
`config.json`.

### Sync your Chrome into the Playwright browser

The Playwright browser never drives your Chrome. Each session starts from a
copy of its own profile, `.agents/.browser/profile`. The synced cookies load in
every session. No session opens that profile directly.
`browser-sync.py` copies into that profile only the
cookies of the sites that you list. It copies no other data.

1. List the sites in `.agents/config.json`, for example
   `{"browser": {"sync_sites": ["zillow.com"]}}`. `zillow.com` includes
   `www.zillow.com` and the other subdomains. A subdomain entry also copies
   the domain cookies of its parent, because Chrome sends them to the
   subdomain. Those cookies work on every sibling subdomain too: `mail.google.com`
   copies the `.google.com` session cookies, which sign the agent in on all of
   `google.com`. It does not copy the host-only cookies of the parent or the
   cookies of a sibling.
   `localhost` and IP addresses match only themselves. The script converts an
   international name to the ASCII form that Chrome stores. It refuses any other
   single-label name and a small built-in list of public suffixes, such as
   `co.uk` and `github.io`. That list is not the full Public Suffix List, so
   list sites, not hosting domains.
2. Quit Chrome. Chrome writes new cookies to disk, such as the cookie from a
   solved challenge, when it quits. The script refuses to run while Chrome
   uses the profile.
3. Run the script yourself. In an agent session, use the `!` prefix:
   `! python3 .agents/browser-sync.py`. An agent must not run it: the
   destructive-command guard refuses it, unless
   `--source` points to a synthetic profile in a temporary directory. The
   refusal stays on when `hooks.guard_destructive.enabled` is `false`. The
   guard stops an accidental run. It does not stop a command that hides the
   script on purpose, for example `python3 -c` with `runpy`.
4. Restart the agent session.

To remove the synced cookies, delete `.agents/.browser/profile`, run
`python3 .agents/mcp.py sync`, and restart the agent session.

The script reads `~/Library/Application Support/Google/Chrome/<chrome_profile>/Cookies`.
Use `--source DIR` for a different Chrome user data directory. The cookie store
must be inside that directory: the script refuses a store that a symbolic link
puts outside it or into the default Chrome directory. The script
works on macOS only, because Chrome seals the cookies with the macOS Keychain
key. It prints the number of cookies for each listed site and the listed sites
that have no cookies. It never prints cookie names or values. It replaces only
the cookie store, so the other state of the Playwright profile stays. You can
run it again at any time. A session that is already running keeps the cookies
that it copied at its start. Restart the session to load new cookies.

An agent that uses the `playwright` server acts as you on the listed sites. It
can read the cookie values through the network and evaluate tools. Claude
denies `browser_run_code_unsafe` on this server. The deny rule removes the tool
from the main thread's list. A subagent whose `tools` names the server still
sees it, so `qa-verifier` removes it with `disallowedTools`.
`hooks/policy/denied-tool.sh` answers any remaining call with the reason and
the tools to use instead, read from `hooks/lib/denied-tools.json`. Its toggle
is `hooks.denied_tool.enabled`. List only the sites
that the agent must use while you are signed in.

### Proxy

Set `browser.proxy` to `true`. Put the endpoint in the environment variable
that `proxy_env` names, `PLAYWRIGHT_PROXY` by default. Never put the endpoint
in a tracked file.

```sh
export PLAYWRIGHT_PROXY='http://user-session-{session}:password@proxy.example:8080'
python3 .agents/mcp.py
```

- `mcp.py` replaces `{session}` with a stored token. The browser then keeps
  one exit IP when the vendor supports sticky sessions.
  `python3 .agents/mcp.py sync --new-proxy-session` makes a new token.
- `mcp.py` stops with an error when `proxy` is `true` and the variable is not
  set, when the URL is malformed, and when a `socks5://` URL has credentials,
  which Chromium cannot send. The error never shows the URL.
- All traffic of the default browser goes through the proxy, and the vendor
  meters it. Loopback hosts (`localhost`, `*.localhost`, `127.0.0.1`,
  `[::1]`) always go direct. Other development hosts go to the vendor unless
  you add them to `proxy_bypass`.
- `mcp.py` reads the variable when it runs, not when the session starts. Run
  it again after you change the variable.

The config file and the token file are mode 0600 in `.agents/.browser/`. That
directory holds its own `.gitignore`, and `mcp.py` and `browser-sync.py` refuse
to write a file there that Git does not ignore.

The repository-owned server under `mcp-servers/` ships a committed `dist/` bundle
so clients can launch from a clean clone. Own a server only when every session
needs it: a tool for occasional work is installed on the machine that uses it,
from a skill, as `dynamic-security-scan` does with Nuclei and Katana.

<!-- colloid-only -->
After changing its source, run its `npm run build` and `npm run check`.
<!-- /colloid-only -->

A satellite holds only the bundle, its licence and its README. The bundle
arrives by sync from the carrier.

## Hooks

Policies read normalized JSON from stdin. Host adapters translate event names
and payload shapes; they do not own behavior. `config.json.example` contains
hook defaults; a repository states its own policy in the tracked
`policy.json` (a hook it runs without, the scripts its publish guard must ask
about under `hooks.guard_publish.outward_commands`, and under
`dry_run_commands` the ones whose `--dry-run` really rehearses), and an
operator's ignored `config.json` overrides either per machine, except that it
can only extend the outward list and cannot declare a rehearsal. The tracked
file's top-level `systems` list, the systems the product runs on and their
read-only commands, is read by `access.py` from `policy.json` alone, as are
`owed.critical_paths` (globs whose files need a review record) and `owed.suite`
(the command that runs the repository's checks), which `hooks/lib/owed.py`
reads: which paths need review and what the suite is are repository decisions.

A system's `logs` maps an environment (`local`, `staging`, `production`) to the
command that reads its log. Each log command carries exactly one window
placeholder, which `access.py` fills before running it: `{since}` is the
scenario's start as ISO 8601 UTC ending in `Z`, and `{minutes}` the whole
minutes since it, rounded up, for a tool that takes only a relative window
(`journalctl --since=-{minutes}min`). `access.py check` refuses a log command
with no placeholder or with two, and runs both guards on it with a sample window
filled in, so a write hidden behind a placeholder is still refused. QA reads a
scenario's log with `access.py logs --name NAME --env ENV --since ISO8601Z`,
which fills the placeholder, runs both guards on the result, and runs it in the
repository root with a 60-second timeout. A platform whose log read takes no
window or never exits declares no log command.

`wait-gate.sh` refuses a Bash call, under Claude only, that waits blind. Every
agent, lead or spawned cell, gets the same rules, because a cell ends its turn
and is woken by its own background call or child agent as the lead is. The gate
refuses, in this order: a sleeping loop that reads the load average to decide
when to go on (one that only prints it passes); any sleep in a command that
reads a background task's output file; a sleep whose length it cannot read
(`sleep $s`); sleeps longer than 5 s, summed at the top level or any one inside
a loop; a sleep inside a loop when Bash's `timeout` parameter, which the
normalizer passes through as `timeout` in milliseconds, is above the 2-minute
default; and a process started with a bare `&` and never waited for. A sleep of
5 s or less passes,
as does a short polling loop under the default limit. The denial names the wait
that ends when the thing happens: end the turn for a background call or agent,
a foreground call with `timeout` for up to 10 minutes, `run_in_background` for
a longer command, a capped poll in its own call for a condition, and `gh run
watch` for CI. A call the host runs in the background passes, unless it waits
for load. The toggle is `hooks.wait_gate.enabled`.

`command-time.sh` tells any agent, after a foreground Bash call that took 60
seconds or longer, how long it took and what time it is, and asks it to find a
shorter way before running it again. It reads Claude Code's `duration_ms`,
which leaves out approval waits, after a call that passed or failed. A command
launched in, or moved to, the background gets no note, because Claude Code
reports no length when it ends. The hook never blocks. `hooks.command_time.enabled`
turns it off and `hooks.command_time.seconds` moves the limit; a limit under 10
seconds counts as 10. A faster call pays for the adapter and its normalizer, as
for every hook, and one short script, but not for a second Python.

`agent-waits.sh` records, on Claude Code's `PermissionRequest`, a background
agent whose permission prompt just opened: such an agent is alive and silent,
and nothing else Claude Code writes names it. The record, in the ignored
`.agents/.readout/.agent-waits`, holds the session, the agent, its tool and the
command or path. It closes once the operator answers (the session's registry
entry leaves `waiting`), the agent writes a newer record, or its session ends
or is resumed. Every session start then shows `WAITING ON YOU: "<description>"
(<agent id>) <tool>: <command>`, and one line per background session (`claude
--bg`) of this checkout held on a prompt, with what it needs and `claude
attach <id>`; every lead prompt shows them too while
`hooks.workloop_inbox.enabled` is on. `workloop.py watch` names a lane or cell
whose agent waits as waiting on the operator, not silent. The hook never
answers the prompt, skips the lead's own, and runs under Claude only; a
session started before it was registered shows nothing.

`stall-watch.sh` starts when the lead's turn ends with agents or commands still
running, waits beside the idle session, and wakes it once for each agent whose
transcript had no new message for 10 minutes, each command that has run for 10
minutes and each agent that has run for 30, however busy, with a request to look
at it and tell the user when it will finish. An item's age counts from the first
turn that ended with it running. Claude Code runs it in the background (`asyncRewake`), so the turn's end never
waits for it. It leaves out an agent whose permission prompt `agent-waits.sh`
recorded and a command line that waits on a server or watcher, such as `npm run
dev` or `tail -f`; `hooks/lib/server_command.py` decides that from the line's
commands, so `npm start & npm test`, which gets past its server, is watched. A
command that a running agent started is left to that agent, whose silence covers
it. Once the agent ends its turn to wait for the command, Claude Code lists only
the command, so then the command is watched. A headless run (`claude -p`) is not
watched, because it does not exit before its hooks have. The hook ends without a
word when anyone speaks in the session, when a newer turn's waiter takes over,
when the session ends (`/clear` included) or Claude Code is gone, or after 2
hours. A look that fails is tried again; after four in a row the watch ends with
the reason on stderr, which Claude Code shows nobody. Its record in the ignored
`.agents/.readout/.stall-watch-<session>` passes from one waiter to the next, so
a user who types every few minutes does not restart an agent's silence or an
agent's or command's age. The time counts only while the machine is awake. The
toggle is `hooks.stall_watch.enabled`, the limit `hooks.stall_watch.minutes`; an
agent's age limit is three times that.

`keychain-notice.sh` names the agent's shell command that is about to read
the macOS login keychain. The keychain dialog names only the program, such as
`supabase`, and never the command or the session that ran it. The hook posts a
notification with the project folder, the reader, and the command line that
runs it, shows the same text in the tmux status line inside tmux, and appends
the whole command to the ignored `.agents/.keychain-notices.log`. The readers
are the Supabase CLI and `security find-generic-password` and
`find-internet-password`; a repository adds a script of its own that calls
`security` by name under `hooks.keychain_notice.readers` in `policy.json`.
Matching is textual, so a command that only mentions a reader, such as
`git add supabase`, also gets a notice. Once its adapter is found, the hook
never blocks a command: a notifier that hangs is stopped after five seconds.
It does nothing off macOS and runs under Claude Code. If no notification
appears, allow notifications for Script Editor in System Settings. The toggle
is `hooks.keychain_notice.enabled`.

`guard-publish.sh` also refuses, in every mode, a command that runs a script
writing to a hosted management API when that script is outside the
repository, untracked, or edited since the last commit, and inline code that
does the same (`hooks/lib/hosted-scripts.py`); the committed, unchanged script
asks like any outward mutation. No argument removes the refusal. The ask is
removed only for a script that `dry_run_commands` declares, and only when its
`--dry-run` is on: bare, followed by a word outside the boolean vocabulary, or
set to an on-value such as `true`. Any occurrence that is off, empty, or an
unknown `=` value makes the run live. Detection is textual (a management host and a
write signal in the file the command runs), so SDK clients and CLIs spawned
from a script are not seen. See decision `hosted-writes-need-committed-code`.

It also asks before a migration, seed, or schema push (Prisma, Alembic, Rails,
TypeORM, drizzle-kit, knex, sequelize, Django, Flask-Migrate, mongosh) whose
target database is hosted, and stays quiet when every source the tool reads (inline assignment, flags, the environment, Prisma's `env()` names,
`alembic.ini`, the env files) is local (`hooks/lib/database-target.py`). Over
`ssh` or under a platform runner such as `heroku run` it always asks. Its
reason names the host, never the URL. See decision `hosted-migration-target`.

`worktree-provision.sh` runs at subagent start under Claude only: a cell that
starts inside a linked worktree gets that worktree's dependencies installed by
`.agents/provision.sh` before its first turn, and a failed install blocks the
start. The session's own directory is never provisioned, so an operator who
launches from a worktree keeps their `node_modules`. A worktree whose
lockfile matches the session checkout's byte for byte links that checkout's
`node_modules` instead of installing (`hooks.worktree_provision.share`,
default on; measured here 1 s and 9 MB against 54 s and 262 MB), and drops
the link before any real install once its lockfile changes. Installs run with
lifecycle scripts off; `hooks.worktree_provision.allow_scripts` turns them on
for a repository whose native modules need a build step, at the cost of
executing whatever a branch's lockfile names with no prompt and outside every
`PreToolUse` guard. Parallel writers go through `workloop.py`, which provisions
each lane itself.

`worktree-sessions.sh`, under Claude only, keeps a session that enters a
worktree under `.claude/worktrees/` (mid-session or with `claude --worktree`)
listed by `/resume` in the repository root, where Claude Code would otherwise
file it under the worktree's own folder. It makes that folder in
`~/.claude/projects/` a symlink to the root's. Because that rearranges a
person's session store outside the repository, it is opt-in: the toggle is
`hooks.worktree_sessions.enabled`, default off, and the operator-wide
registration is in `.agents/claude/README.md`. See decision
`worktree-sessions-opt-in`.

No worktree an agent makes outlives the session that made it (decision
`worktrees-end-with-their-session`). `teardown-gate.sh` records each one a
tool call creates (`git worktree add`, `EnterWorktree`, an isolated cell's
worktree at its `SubagentStart`, `workloop.py add-lane`) and each run
`workloop.py init` creates, in `.agents/worktrees/.records/<session>.jsonl`.
A `PreToolUse` snapshot under the call's id makes it record only what
that call created, so a failed add or init adopts nothing. After a `git push`
it lists a worktree as due with `git worktree remove` or `workloop.py
teardown`. Each pending entry carries the agent that started it, and a stop
judges only its own agent's: a cell's stop never answers for the lead's
servers or worktrees. `session-end.sh` (Claude's `SessionEnd`) removes
nothing: it stamps the session's record with its end. `/clear` ends a session
as an exit does; a resume of the same conversation re-stamps its records, so
its worktrees are never a dead session's. At most once an hour per checkout,
`session-start.sh` and the per-prompt digest check each worktree a dead
session recorded, in this repository or another, unless a cell of its run
still runs (the death reader's `running` or `waiting` verdict). A worktree
whose branch is merged into its source branch (the branch it was cut from,
recorded at creation) or that branch's upstream, squash included, and that
holds nothing uncommitted, untracked, or ignored that would not come back
(judged as the heal judges it below), is removed, and its lane or `saved/`
branch deleted. Any other stays and gets one digest line, `dead session <id>
left <path>: <n> commits not in <source branch>, <m> uncommitted files,
ignored: <list>`, with the command for each answer the lead puts to the
operator: keep it, asked again after a week (`python3
.agents/hooks/lib/worktree_sweep.py keep <path>`); save and remove it
(`worktree_sweep.py remove <path> --save`, which puts a lane's uncommitted
work on `refs/workloop/<run>/<lane>/wip` and another worktree's on
`saved/<name>`); or discard it (`worktree_sweep.py remove <path>
--discard`). For a lane, `workloop.py park <run> <lane>` is named beside them.
Nothing that still holds work is removed without one of those answers.
A worktree stays and is named when it is locked (Claude Code's own `claude
session|agent` lock counts only while its session runs; the last worktree the
session entered, if the operator kept it at Claude Code's exit prompt,
stays), a running process works in it or lsof cannot tell, it holds another
worktree or a nested repository outside package folders (`node_modules`,
`.venv`, `Pods` and the others a package manager reinstalls from the
lockfile), it holds what a save cannot carry (skip-worktree or
assume-unchanged files, a bisect, rebase, merge or cherry-pick in progress),
or its unsaved work cannot be committed. Paths are compared by device and
inode, so a path git records in another case still matches.
`session-start.sh` sweeps the records of sessions whose process is gone: its
pid runs no process, or one with another start (on Linux the boot id and
`/proc` ticks, elsewhere the start within 5 s), which no time zone, locale or
clock step changes; a start that cannot be read keeps the record and prints
one stderr line naming the pid. It
names each lane folder that belongs to no run (`.claude/worktrees/<run>--<lane>`
on its branch `<run>/<lane>` or on none, or any under `.agents/worktrees/`),
closes a run no session leads only when it has lanes, its repository exists
and git lists none of its worktrees (dropping the entry, with no prune), names
the rest, and names each `saved/` branch. `git worktree lock` keeps any
worktree. Ignored folders are moved into the git directory and deleted in the
background, behind a manifest the sweep uses to move them back after a kill:
removing a lane with 45,000 files takes 2.8 s in place and 11 ms this way.
`hooks.teardown_gate.enabled` switches all of it off;
`hooks/lib/worktree_records.py`, `worktree_removal.py`, `worktree_sweep.py`,
`worktree_runs.py` and `worktree_heal.py` hold the rules, and
`process_start.py` when a process started.

The same start heals what older sessions left (`worktree_heal.py`). It removes
an idle worktree (24 hours) that no record or run in any checkout names,
other than a lane folder, only when nothing in it would be lost, and
saves nothing to `saved/`. No lock may hold it but Claude Code's lock of a
session that has ended, and no process may work in it. It must hold no
uncommitted or untracked file, however the repository's config hides them,
no skip-worktree or assume-unchanged file, and no operation in progress. Its
branch must be merged into its source branch (the branch it was cut from, as
recorded at creation; its upstream, then the default branch, for a worktree
recorded without one), squash included, or have every commit on its upstream
as of the last fetch; a detached HEAD counts only inside that source branch.
No commit may be reachable only from its HEAD log
or its `refs/worktree/` refs while git would keep it. It must contain no
other worktree and no `.git` outside package folders. Every ignored file must
lie in a package folder or a tool cache (`__pycache__/`, `.pytest_cache/`,
`.mypy_cache/`, `.ruff_cache/`) or be one a tool writes again: `.workloop/`,
`.DS_Store`, `next-env.d.ts`, the session-keyed scaffold ledgers in
`.agents/`, and `.agents/.workloop-state.json` while it holds no run. Any
other ignored file keeps it, build output included. The checks run again in
full just before each removal, which is `git worktree remove` without
--force; the branch goes only when HEAD contains it. Each line names the
worktree's work and either why it could go or why it stays, with the command
that shows it. A start begins no removal 20 s into the heal, and a compaction
start removes nothing; the next start removes the rest. Kept verdicts are
cached in `.git/colloid-heal-cache.json` until the worktree's HEAD, lock,
index, git folder or top folder changes, a branch tip the verdict turned on
moves, or a week passes. The first start lists every kept worktree; later
starts count them and print `python3 .agents/hooks/lib/worktree_sweep.py list
<repository>`, which lists them dated. Twenty kept worktrees cost 3.8 s at
the first start and 0.2 s after; twenty removals cost 12.3 s.

`edit-record.sh` lets the session wrap measure only its own session: it
appends each path an editor tool writes to `.wrap-edits-<session>` and each
commit the session makes or integrates to `.wrap-commits-<session>`, both
gitignored and reaped after seven days. A changed file no session claims counts
for the session that stops, so an unrecorded change fails toward review. The
remaining gaps are debt `colloid-wrap-concurrent-attribution`.

The work log is opt-in per operator: `hooks.worklog.enabled` in the untracked
`config.json`, default off. Enabled, `session-start.sh` injects
`playbooks/worklog.md` and the day's path, `.agents/worklog/YYYY-MM-DD.md`
unless `hooks.worklog.dir` names an existing folder outside the tree that sits
under the repository's parent, in no repository, with no hidden segment. For
such a folder it prints the one access setting the operator adds; the agent
grants itself nothing. See decision `worklog-toggled-in-tree-by-default`.

The product folder is the repository's parent directory minus every git
checkout inside it. `hooks.product_folder.enabled` in the untracked
`config.json`, default off, lets every agent edit it without a permission
prompt (`product-folder.sh`, built on `hooks/lib/product_folder.py`). The
switch is read from `config.json` alone, never `policy.json`: a tracked switch
would travel to clones whose parent folder can be anything. The grant is the
whole folder minus its risky parts. It never reaches a checkout, a hidden
folder or file below the product folder (tool and account state), or
`AGENTS.md`, `CLAUDE.md` and `CLAUDE.local.md`, which sessions in the sibling
repositories load. It also never reaches a folder named `tools`, `backups`,
`node_modules` or `__pycache__` at any depth, or a `.py`, `.sh`, `.js` or
`.mjs` file, names and extensions compared case-folded. These risky parts are
a deny-list: a new risky folder name is open until `product_folder.py` adds
it. The grant opens nothing when the repository has no `.git` directory or is
a linked worktree, or when the parent folder is outside `$HOME` or inside a
checkout; `product_folder.py` then prints one stderr line saying why. A cell
whose prompt opens with `NOTES-ONLY` passes the parallel-writers gate and may
write in the product folder only; one that opens with `READ-ONLY` writes
nothing. See decision `product-folder-notes`.

The grant's "allow" does not override a deny or ask rule, but Claude Code
consults file rules only in the `Edit(path)` and `Read(path)` forms. To keep a
path in the product folder behind a refusal, write `Edit(<path>)`: a
`Write(<path>)` rule is accepted and never consulted
([permissions](https://code.claude.com/docs/en/permissions)). With the grant
on, an `Edit(…/worklog/denied/**)` deny rule refused a write in live QA; the
same rule written as `Write(…)` did not.

`workloop-inbox.sh` turns the controller's durable inbox into push: at
subagent start a cell hears its host agent id and claims its lane with it;
between tool calls it hears each unread message for that lane once; at every
prompt and at session start the lead hears which lanes await review, carry
attention, are stale or broken, and when a run is ready to integrate. A prompt
that only delivers a background task's result carries none of this.
Delivery is remembered in `.agents/.inbox-seen-<session>-<agent>`; the toggle
is `hooks.workloop_inbox.enabled`. The toggle also carries the `AGENT DIED:`
lines at each prompt; session start shows them whether it is on or off.

A lane's writer that sits on edits for over 30 minutes hears, at its next tool
batch, `COMMIT: <n> of your edited files have been uncommitted since <time>
(<m> min). Commit each piece whose acceptance passes, staging by path, unless
this repository says commits wait for the operator.` It
repeats at most every 30 minutes and stops once those files are committed. A
cell with no lane and the lead never hear it. `workloop-inbox.sh` runs
`hooks/lib/commit_nudge.py` for a subagent's tool batch: it reads the agent's
own transcript for the files its Edit, Write, MultiEdit and NotebookEdit calls
named, dated by their records, and asks `git status --porcelain` in the lane's
tree which are still uncommitted, through the same read-only Git runner the
death reader uses (`--no-optional-locks`, so it never blocks another session's
`git add`). It sees edits made with the editor tools only: a change written
from Bash is never counted. Its state is
`.agents/.readout/.commit-nudge-<agent>`, under one shared lock file. The
toggle is `hooks.commit_nudge.enabled`, on by default, read by `commit_nudge.py`
itself; a `policy.json` or `config.json` that does not parse leaves the nudge
silent and says why on stderr. A repository whose contract makes commits wait
for the operator turns it off in its `policy.json`; the `AGENT DIED:` line
still names an agent's uncommitted files.

The death reader (`hooks/lib/agent_deaths.py`) finds each background agent
that died having touched this checkout, from Claude Code's own records and not
from a second ledger of ours. It shows one `AGENT DIED:` line per such agent
at every session start and lead prompt, with the cause, the uncommitted edits
and the remedy, until the agent is resumed, has left nothing, or
`workloop.py dismiss <agent id> --reason '<why>'` dismisses that death. The
status strip reads the reader's cache at each refresh and names a lane whose
claimant, or a cell whose agent, died (`<run>/<lane> died <cause>`) or is
parked; it runs no reader. See decision `agent-death-reader`.

`iterm-attention.sh` shows in iTerm2's Session Status sidebar what waits on
the operator in a tab when a turn ends. It runs async under Claude only, for
the main agent, on Stop and Notification `idle_prompt`, and writes the first
that applies: an open gate (a `needs_confirmation:` line of the turn's last
message) as `waiting` with `decide: <first gate> (+N more)`; a background
agent of this session that the death reader shows as dead, first seen in this
turn, as `error` with `agent died: <description>`; what the session owes, as
`owed: <items>` on `done`. Otherwise it writes nothing, and the next turn's
`working` removes what it wrote. A death shows at the end of the turn in which
the hook first sees it, a death found at `--resume` at the end of the resumed
session's first turn, and never again; the hook keeps when it first saw each
in `.agents/.readout/.iterm-deaths-<session>`. A pending question needs no
write: Claude Code and iTerm2 already show it as `waiting`. The hook acts only
for the tab's own interactive Claude: `ITERM_SESSION_ID` names the tab and
`claude-tab-state`'s record of that tab names the session, so a headless run,
a subagent and another tab's session stop before an interpreter starts or in
Python's first check. iTerm2's hook writes the same tab's status, and in some
sessions Claude Code itself does (OSC 21337), so the hook waits for neither:
it reads `it2 session get-status` about every 0.2 s for 6 s at most, writes
its status once a read shows the turn's end (`done`, `background`, or a status
of its own from an earlier turn), writes it again each time a later read shows
another writer covered it, and stops at the first `working`, question or
`idle` after that, which is a new turn. A turn end that never shows gets no
write. The write carries `--if-turn-open` where iTerm2 keeps a turn flag. A
failure, a crash included,
goes to one line of `.agents/.readout/.iterm-attention.log`. The toggle is
`hooks.iterm_attention.enabled`. Design:
`docs/notes/2026-11-15-iterm2-review-and-status-spec.md`, unit 2.

`parallel-writers-gate.sh` is the rail that makes that the default rather than
a choice, and it guards this checkout, not the session. On Claude it watches
every `Agent` dispatch, lets the first writer of a turn through, and denies a
second writer while another is live (in the same message or still running in
the background). The denial names the three commands that turn the dispatch
into a lane. A cell placed outside the checkout passes without counting: a
workloop brief for a lane in a worktree outside it, or one prompt line
`WORKSPACE: <absolute path>` naming an existing directory that neither contains
nor lies in the checkout and is no worktree or clone of this repository (a copy
made without Git cannot be told from an unrelated directory). Such a cell may
write anywhere but the checkout. The gate also denies the lead's own `Edit` or
`Write` while a writer is live. Read-only personas never count; a
generic cell declares itself read-only by starting its prompt with
`READ-ONLY`; an unknown persona counts as a writer. The gate also holds a
marked cell to its marker when it writes: a `READ-ONLY` cell writes nothing,
and a `NOTES-ONLY` cell writes only where the product-folder grant holds the
target. Every marker binds the file tools only: a marked cell can still write
through its shell (`colloid-shell-writes-skip-post-edit`) or through a cell it
dispatches. An edit whose every target lies outside the checkout passes. A
cell stops counting when it finishes (`SubagentStop`), dies of an API error or
usage limit (`StopFailure`), or is stopped by `TaskStop`; before it denies
anything, the gate also drops a live writer whose own transcript ends in an
interruption, which is all the user's Esc leaves behind for a foreground cell,
and one whose metadata now names a marker, so a marked cell that never writes
blocks nothing. A writer that left after `StopFailure` or an interruption
counts again once its transcript shows new work, since a cell can recover
from an API error, and a resumed writer registers again on its new start. The
denial lists the writers that still count. Live writers of every session in
the checkout share `.agents/.writers-live`, one line per cell led by its
session, under the lock `.agents/.writers-lock`: another session's live writer
refuses this session's writer dispatch and lets its own edits through with a
warning naming that session and cell, and its line is swept once its
transcripts show it ended. Per session stay `.agents/.writers-turn-<session>`,
`.agents/.writers-kinds-<session>` (the writer types each turn dispatched and
those of its writers that finished, which decides whether a started cell
registers: a long turn's finished writers grant nothing to a later marked cell
of their type) and `.agents/.cell-markers-<session>` (each marked or outside
dispatch's id and marker). `session-start.sh` drops the session's live lines
at startup and resume, and deleting a cell's line from the live file is the
manual reset for a cell known to have died that the gate still lists. The
toggle is `hooks.parallel_writers.enabled`.

`claude/statusline.sh` is the status strip, wired as Claude's project
`statusLine`, so it replaces each person's own status line in every scaffold
repository; it runs `claude/statusline.py`, one process per refresh. The strip
draws the account badge, project, git state, lines changed, PR and session,
then model, effort, the context fill, the rate-limit windows and the output
style: on one row where both fit the terminal less the 4 columns Claude Code
keeps, on two rows otherwise. Under them come the unit readouts, and under
those each running agent's tokens per second. It draws no cost. The badge
comes from `CLAUDE_PROFILE` when the launcher exports it, else from a
`~/.claude-<name>` config folder, and is cut at `@`, so it never names an
email. Claude Code reruns it every 5 s (`refreshInterval`), so the agent rates
move while the lead is idle; one run costs about 0.13 s (debt
`status-strip-refresh`). Its icons need a Nerd Font.

Two hook policies feed the strip readouts. `task-readouts.sh` writes `tests
pass` or `tests fail` when the lead's Bash call runs a test runner whose exit
status ends the command, writes nothing for an interrupted, timed-out or
background run, and turns the readout to `tests stale` when any agent edits a
code file in this checkout. At the end of each turn it writes `N callers
open`, the call and import sites `removed-callers.py` finds for the Python
definitions the session removed; that needs the session-wrap edit ledger
(`hooks.session_wrap.enabled`), and a session launched inside a worktree gets
no callers readout. `agent-rates.sh` writes `tok/s <agent> <n>` for each
running subagent: its output tokens divided by the time from each reply's API
request to its last block, so tool waits and API errors count for nothing. It
runs on a subagent's tool batches at most every 10 s and drops an agent at
`SubagentStop`. The toggle for the strip and both writers is
`hooks.status_strip.enabled`; switched off in `policy.json` or `config.json`,
the strip runs the person's own user `statusLine` instead and the writers
write nothing. See decision `status-strip-as-statusline-command`.

## Parallel work

For a durable, parallel implementation/review cycle, use the `workloop` skill
and `.agents/workloop.py`. It holds lane ownership, evidence, review references,
attention acknowledgements, and the QA completion gate in ignored runtime state;
it creates and provisions each lane's worktree, refuses a claim whose lockfiles
moved since the install, leases named exclusive resources between lanes,
verifies the merged lanes once with `integrate`, and removes what it created
with `teardown` (worktrees, branches it has landed, and Docker resources
labelled with the run and lane). A lane whose worker stopped without
submitting has its labelled resources reaped at the lead's next prompt that is
not a background task's result. The controller is portable and exports
with the scaffold; it prepares prompts but does not attempt host-specific agent
dispatch.

## Skills, rules, and stack packs

A skill's `SKILL.md` governs use; its `AGENTS.md` governs edits. Path rules live
in `rules/`. `stack-*.md` files additionally declare `detect:` markers, and `detect-deps:`
dependency names where a stack has no marker file, so a target cannot silently
keep guidance for a framework it does not run.

```sh
.agents/lint-skills.sh
python3 .agents/check-stack-packs.py
```

## Verification

`.agents/check-all.sh` lists every check, one command per line, and runs them
all; `.agents/suite.sh` runs it and records the tree it passed on, which
`hooks/lib/owed.py` compares with the session's edits. `suite.sh` stops at the
first failed check (`COLLOID_CHECK_FAIL_FAST=1`), so its `FAILED:` line names
that check alone; `check-all.sh` run by itself names every failure. A tree that
any checkout of the repository already passed on is not run again: `suite.sh`
prints `passed (recorded)` and exits 0 (`--again` runs it anyway). One
`suite.sh` runs at a time per machine user; a second waits for the first, then
reuses its pass when the tree is the same. On a changed tree `suite.sh` runs
only the checks the change can affect: it passes the checkout's last passing
tree to the runner as `COLLOID_CHECK_SINCE`, and `check-schedule.json`'s
`depends` maps each check to the path globs it reads (`@name` names a list in
`groups`). An unmapped check always runs, and a change to the runner, its list,
its schedule, `suite.sh`, `check-env.sh` or `policy.json` runs every check.
`lint-suite.py` fails a carrier check with no entry. CI runs every check.
The runner also gates CPU time: a passed check that uses more than 30 CPU-s
and more than 2.5x the median `cpu_s` of its last 10 passed rows in
`.agents/.readout/suite-times` fails the run, and one past 1.5x prints a
warning. A check with fewer than 3 such rows is not judged. The `check_time`
key of `policy.json` sets these numbers. The gate has no per-run off switch.
When `policy.json` cannot be read, the gate keeps these built-in numbers, applies
no rebaseline entry and prints a warning, and the run goes on.
To accept a deliberate, lasting cost increase, commit
`check_time.rebaseline: {"<check line>": "<YYYY-MM-DD>"}` in `.agents/policy.json`:
the check's baseline then counts only the rows written under that entry (each
table row ends with a `rebaselined` column holding the entry's date, or `-`), and
the check is not judged until 3 such rows exist. The `SLOW` message names this remedy.
Keep the entry until its check is renamed or removed (`lint-suite.py` fails an
entry for a check no longer listed): without it the check counts the old-cost
rows again.
`suite.sh` runs the
command from a copy of the tracked and unignored files under a temporary home,
so the checks see no gitignored file (`node_modules`, `.venv`, `.env`) and none
of the real home's settings; a check that changes the checkout's core or
extensions git settings, or writes a file of the copy, fails the run. Run one
surface by copying its line out of the script; that line runs in the checkout
itself.

`.agents/linux-check.sh [test-name.sh ...]` runs the hook tests its header
lists, and the death reader's `procStart` self-check, in an `ubuntu:24.04`
container, against the tree it is run from with uncommitted edits included.
It needs a running Docker daemon, so `check-all.sh` does not list it. It exits
0 when all pass, 1 when a test or the self-check fails and 2 on a setup
failure.
<!-- colloid-only -->
CI runs the script's list in one step, `.agents/check-all.sh --annotations`,
so quarantine applies there too; `lint-suite.py` fails when `ci.yml` runs the
list any other way, masks that step's status, or runs a repository script
outside the list and its CI-only steps.
<!-- /colloid-only -->

`revert-check.sh <base> --tests <paths> -- <command>` proves a fix's test
catches the defect. In one provisioned scratch worktree at the fix it runs the
command, which must pass; it then restores every file changed since `<base>`,
except the named test paths, to its `<base>` content and runs the command again,
which must fail. A command that fails at the fix exits 1 naming the environment,
since a missing dependency or test file cannot count as the failure; a command
that still passes reverted exits 1 saying the test does not catch the defect.
The scratch worktree is removed on every path, interrupts included.
`test-revert-check.sh` fires it on fixture repositories.

`test-review-contract.sh` runs `review-harness/bin/extract-contract.sh --check`,
which fails when `contract.md` differs from a fresh extraction of
`hostile-review.md`. Run the same script without `--check` to regenerate it.

<!-- colloid-only -->
## Export

`export-scaffold.py` reads Git, removes repository-only genome and research
artifacts, and emits canonical plus host-native paths. Run it only from the
reviewed commit intended for transplant. The target-specific procedure is in
`export/README.md`.
<!-- /colloid-only -->
