# Debt log

Standing tradeoffs and deferred *decisions* — the "naive O(n³) here, fine until
N>10k, rework needs a spatial index" record. Committed, and pulled on demand when
you touch the code that carries the pointer. Not auto-surfaced; its sibling
`breadcrumbs.md` is the actionable queue, this is the reference.

Reference an entry from code as `debt: <id>` — the pointer goes inline, never the
reasoning. One `### <id>` heading per entry (a kebab slug, e.g.
`colloid-07-naive-scan`), with one line each for:

- **Condition** — what the code does now, and why it's acceptable today.
- **Trigger** — the observation that would justify paying it off.
- **Rework** — what the fix costs.

### iterm-tab-liveness-copies

- **Condition** — "this pid still runs `claude` with the recorded start, read under `LC_ALL=C TZ=UTC`" exists three times: `~/.local/bin/claude-tab-state` (`ps`, `is_running`), `.agents/iterm/bin/pane-run`, and `.agents/hooks/lib/process_start.py` with `worktree_records.stamp_state`. `pane-run` also copies the tab-id pattern and the config-folder split from `claude-tab-state`. Acceptable: `claude-tab-state` lives outside the repository (`~/.config/docs/TERMINAL-SPEC.md`, Unit 3), so `pane-run` cannot import it, and each copy is a few lines (review `2026-11-16-prompt-pane`, finding 10).
- **Trigger** — `claude-tab-state` changes its record format, its `ps` environment or its liveness rule; or a fourth copy appears.
- **Rework** — move `claude-tab-state` into `.agents/iterm/bin/` with `install.sh` linking it, and have `pane-run` import one shared reader; about 60 lines moved and the TERMINAL-SPEC Unit 3 paths updated.

### colloid-guard-destructive-honest-mistake-only

- **Condition** — `guard-destructive.sh` matches regexes against a raw command string, so it cannot stop shell indirection: `eval $(base64 -d <<<…)`, `R=$(echo rm); $R -rf /`, and `echo / | xargs rm -rf` all pass, verified. A regex over a Turing-complete shell cannot win that fight. Acceptable: the guard's threat model is the model's own honest mistake, not an adversary with shell access — an adversary who can run `Bash` has already won. The header does not say this, which invites the guard being read as a security boundary it is not.
- **Trigger** — anyone proposing the guard as a control against a hostile operator or a prompt-injected agent, or a satellite repository citing it as one.
- **Rework** — none available at this layer; the honest fix is to state the threat model in the header and in `README.md`'s "The invariant" section. Real containment needs a permission layer or a sandbox, not a pattern list. Separately, the *honest-mistake* set is closeable and is filed as work in `breadcrumbs.md`.

### colloid-wrap-concurrent-attribution

- **Condition** — `session-wrap.sh` measures the files this session's editor tools wrote and the commits HEAD gained during its shell calls (`edit-record.sh`); a change or commit no session recorded counts for the session that stops. Residual: a peer's commit landing during this session's shell call is credited here; a peer's shell-made edit to an unclaimed file lands in whichever wrap fires; a commit made by a shell call that exits non-zero, or by `rebase --continue` after a conflict, is unrecorded and falls to the stopping session; Kimi shares one HEAD snapshot across concurrent shell calls. Each gap adds review rather than hiding work.
- **Trigger** — a wrap that sends a review over a peer's work often enough to be skipped by habit.
- **Rework** — record shell writes by diffing the tree around each shell call, and record commits on the host's failure event once one is confirmed. ~60 lines.

### githook-variant-strip-anywhere

- **Condition** — `.githooks/commit-msg` strips attribution-variant lines anywhere in the message, not only in the trailer block; body prose that starts a line with "Authored by:" is eaten. Acceptable: such prose is rare and the strip is what delivers variant normalization.
- **Trigger** — a real commit loses a legitimate body line to the strip.
- **Rework** — locate the trailer block (e.g. via `git interpret-trailers --parse`) and confine the strip to it; ~40 lines plus tests.

### codex-mcp-transport-collision

- **Condition** — Codex merges user and project MCP records per key. If the same name uses stdio in one layer and HTTP in another, the merged record carries both transports and Codex rejects the workspace configuration. Project output cannot safely predict every user or plugin layer. Acceptable: every project record carries an explicit transport, `test-codex.sh` loads the effective configuration with a timeout, and the transplant guide makes that loader check mandatory.
- **Trigger** — `codex mcp list` rejects a workspace because another layer declares one of the project registry names with a different transport.
- **Rework** — add a read-only preflight over the effective user/plugin configuration when Codex exposes a stable enumeration API, or adopt a managed machine-wide allowlist.

### codex-network-proxy-fd-leak

- **Condition** — Codex 0.147.0 retains managed HTTP/SOCKS loopback listeners and MCP children across completed work in a long-lived process. One observed process held 170 listeners and reached numeric descriptor 255 under macOS's inherited soft limit of 256; hooks, child-process startup, and transcript persistence then failed with `Too many open files`. Acceptable only with containment: `repo-autonomous` is network-off by default, while `repo-localhost` enables exact loopback access for a short, explicitly selected QA session.
- **Trigger** — qualify each candidate Codex release once before adoption: run 200 sequential local-QA commands at the measured current cost of one HTTP/SOCKS listener pair per command and require the descriptor count to return to baseline after every command. This is one qualification run per candidate release, not a daily gate (runs/day: 0 normally; 1 on a qualification day).
- **Rework** — remove the profile split only after that regression passes on the supported Codex version; until then, exit the entire opt-in QA thread when its local-network work completes. Raising `ulimit` is headroom, not rework.

### research-01-duplicate-ssrf-tables

- **Condition** — `research-mcp/src/core/url-policy.ts` carries its own copy of the blocked-subnet tables and its own pinned-lookup transport, duplicating `security-mcp/src/core/policy/target-policy.ts` and `.../scanner/http-client.ts`. The verdicts genuinely differ — the scanner *requires* loopback or an allowlisted staging host, the reader *refuses* anything non-public — so only the address tables and the pinning technique are shared, not the policy. Acceptable: two callers, each server bundles to a self-contained `dist/`, and a shared package would have to be built and versioned for both.
- **Trigger** — a third server needing the same tables, or the two copies observed to disagree about a range.
- **Rework** — hoist `.agents/mcp-servers/shared-net/` as a sibling package holding the tables plus the pinned-lookup transport, and have both servers depend on it. Neither file appears in `security-mcp/UPSTREAM.json`'s `selectedInputs` or `modifiedUpstreamFiles`, so this touches no upstream-tracked file and does not complicate the fork's three-way merge; ~80 lines moved, plus a build wiring change in both servers.

### colloid-shell-writes-skip-post-edit

- **Condition** — a file written through a `Bash` heredoc or `sed -i` skips the lint gate entirely: `post-edit-check.sh` runs on `Edit|Write|MultiEdit|NotebookEdit`, and a shell redirect is none of them. Acceptable: the agent is told to use the editor tools, and a shell-written file is linted at the next editor write to it.
- **Trigger** — shell-written files reaching commits unlinted often enough to matter, or a generator that emits code through redirects.
- **Rework** — widen the PostToolUse matcher to the shell tools and derive the touched paths from the command, which needs the shell parse `guard-destructive.py` carries, on every edit. The cheap alternative is to state in the hook header that the gate covers editor writes only.

### colloid-post-edit-no-process-cap

- **Condition** — `post-edit-check.sh`'s `check` entry runs under `asyncRewake` with no per-session cap, so a burst of edits can leave several `tsc --noEmit` and `pyright` processes resident at once. Acceptable: dropping `--incremental` removed the shared-file corruption, which was the harmful half, and no session has been observed exhausting memory or descriptors.
- **Trigger** — a measured session where concurrent typecheckers exhaust memory or descriptors.
- **Rework** — a per-session cap keyed on a lock directory, ~30 lines. Held deliberately: the diff cannot state how many processes are concurrent, and a cap that fires wrongly is a gate that stops gating. Measure a real 200-edit session first.

### colloid-ui-gate-subagent-session-id

- **Condition** — `ui-gate.sh` and the session-wrap edit recorder key state on `session_id`. Claude Code passes a subagent's edits under the parent's id (observed 2026-10-11 on 2.1.296: a delegated `.tsx` write landed in the parent's `.ui-pending-` file); Codex and Kimi subagents are unobserved, so there a delegated edit may never reach the main Stop. Acceptable: the gate is a reminder, and the wrap falls back to unclaimed files.
- **Trigger** — routine delegated edits under Codex or Kimi, or a delegated UI change there shipping without its screenshot step.
- **Rework** — run one delegated edit on that host and read the state filename; if the id differs, key the PostToolUse half on `project_dir`.

### codex-trust-hooks-lost-update

- **Condition** — `trust-hooks.py` read-modify-writes `~/.codex/config.toml`, which Codex itself writes when the operator toggles a setting. `os.replace` prevents a torn file but not a lost update, and nothing serialises the two writers. Acceptable: the window is narrow, no loss has been observed, and Codex writes that file on operator action rather than on a schedule.
- **Trigger** — Codex writing the file on a timer or in the background, or an observed lost toggle.
- **Rework** — take an advisory lock around the read-modify-write, ~15 lines; it only helps if Codex takes the same lock.

### provision-pip-no-closure

- **Condition** — `provision.sh` treats a `requirements.txt` whose every requirement is `==`-pinned as a lockfile and installs it into a `.venv`. Such a file pins direct dependencies only; transitive ones resolve from the index at install time, so two lanes provisioned days apart can differ in a package neither branch names. Accepted because the alternative was no environment at all for a repository that ships this way, and lanes of one run provision minutes apart from the same index.
- **Trigger** — a lane's suite goes red on a package absent from both requirements files, or a repository adopts `pip-compile` / `uv pip compile` output (recognisable by `# via` provenance lines) — then the pin check should require the closure and this entry retires.
- **Rework cost** — ~15 lines in `pinned_requirements`, plus the target repository generating a compiled requirements file.

### publish-token-forgeable

- **Condition** — the `publish-approval` mod's approval is a plain file, `.agents/.publish-approved-<tool_use_id>`, and `guard-publish.py` turns its ask or deny into allow for that one call while `hooks.publish_approval.enabled` is on. A process the model started earlier, such as a background shell or a parallel subagent, can read a pending call's id from the session transcript on disk and write the file itself. That is most likely while the mod holds the call in its dialog: if the user then dismisses the dialog, the forged token still allows the call. Acceptable: the guard's threat model is the model's honest mistake, not an adversary with a shell (`colloid-guard-destructive-honest-mistake-only`), and forging takes a deliberate sequence of transcript reads and a file write that no honest mistake produces.
- **Trigger** — a transcript showing a model write or read a `.publish-approved-*` path, or the guard being relied on against a prompt-injected agent.
- **Rework** — make the writer one the model's processes cannot imitate: Claude Code's Bash sandbox with `denyWrite` on `.agents/.publish-approved-*` plus permission deny rules for Write and Edit on that path, or drop the guard-side allow and let the dialog only explain the deny. Either is a new review of the boundary, a few hundred lines with tests.

### gate-reads-cell-metadata

- **Condition** — `parallel-writers-gate.sh` links a started cell to its `READ-ONLY`, `NOTES-ONLY` or `OUTSIDE` marker (`OUTSIDE`: a workloop lane, or a cell with a `WORKSPACE` line) through Claude Code's own `<session>/subagents/agent-<agent_id>.meta.json`, whose `toolUseId` equals the dispatching Agent call's `tool_use_id` (observed on 2.1.286, 2.1.294 and 2.1.296). The file is not a documented interface. Acceptable: the gate fails closed where it matters, since a cell that is not a registered writer and has unreadable metadata is denied, and a registered writer keeps today's behavior with a stderr notice. Lanes and `WORKSPACE` cells are not registered writers, so they are among the denied. Codex and Kimi do not run this gate. The gate's sweep also reads each live writer's own transcript, `<session>/subagents/agent-<agent_id>.jsonl` beside the metadata (observed on 2.1.299): a writer whose last user or assistant record is a user text starting `[Request interrupted by user` leaves the live writers, since the user's Esc on a foreground cell fires no hook at all, and a writer that left after `StopFailure` or that sweep comes back when the transcript grows past its size at leaving with a user or assistant record that is neither an API error nor an interruption. An unreadable transcript or one ending in a partial line keeps the writer live.
- **Trigger** — a Claude Code release moves or renames that file or field, so marked cells, every workloop lane included, are denied every write, even in their own worktrees, or cease to be recognized; or it moves the cell transcript or rewords the interruption text, so an interrupted foreground writer keeps blocking until its session restarts; or a hook payload gains the dispatch id, or a hook fires for an interrupted cell.
- **Rework** — read the dispatch id from the payload and drop `cell_markers.py`'s metadata read; ~30 lines and a test row. A hook for an interrupted cell replaces the transcript sweep and the restore-on-growth rule; ~120 lines and five test rows.

### colloid-product-folder-switch-agent-writable

- **Condition** — an agent in acceptEdits or auto mode can write the ignored `.agents/config.json` and set `hooks.product_folder.enabled` itself, switching the product-folder grant on with no prompt. The file's other toggles only switch off guards inside the checkout; this one widens access outside it. Acceptable: the grant keeps its boundary, so a self-granted switch opens notes and never a checkout, a hidden path, an instruction file or a risky part, and no agent has been observed setting it.
- **Trigger** — an observed agent edit to that key.
- **Rework** — a PreToolUse deny on agent file-tool writes to `.agents/config.json`; ~10 lines plus a test row.

### fanout-rule-copies

- **Condition** — the rule that a run declared without `--verify` is finished once it holds a cell and every cell is back lives in three places: the controller's `completion_problems` (`workloop_main.py`), the digest's cell notes (`hooks/lib/workloop-inbox.py`) and the session start's lead-less close (`hooks/lib/worktree_runs.py`). The hooks import nothing from the controller, so a trimmed export without it still runs them. Acceptable: the copies disagree only on a run holding lanes and no `verify`, which only a run made before `--verify` was required can be.
- **Trigger** — a change to the fan-out rule, or a fourth reader of it.
- **Rework** — one pure `fanout_state(run)` in `hooks/lib`, which the controller loads as the hooks do; ~30 lines and the three callers' test rows.

### owed-shared-helpers

- **Condition** — `owed.py` (652 lines, an 80-line `main`) repeats three pieces other scaffold code carries: the glob translation (`owed.glob_regex`, `workloop_git._glob_regex`, `check-stack-packs.py`), the session key, which is the session id's `cksum` (`owed.cksum_key`, `edit-record.sh`, `session-start.sh`, `session-wrap.sh`), and the work-log check (`owed.worklog_flag`, and `session-wrap.sh` for Codex and Kimi). Acceptable: each copy is short with its own test rows, and `test-owed.sh` checks the shell's `cksum` key against `owed.py`'s (review harness-u4, finding 17).
- **Trigger** — a change to the glob syntax `critical_paths` or lanes accept, to how a session is keyed, or to the work-log rule; or `owed.py` passing 500 lines.
- **Rework** — a `hooks/lib/globs.py` the Python callers import, the key computed once by `edit-record.sh` and passed on, and the Codex and Kimi wrap reading `owed.py`'s work-log answer; ~60 lines.

### scrapling-pin-frozen

- **Condition** — the `scrapling` registry entry launches `uvx --python 3.12 --exclude-newer 2026-11-09T00:00:00Z --from 'scrapling[ai]==0.5.1'`, so every dependency resolves as it stood on that date, and a security release of any of them never arrives. Acceptable: the same environment on every machine is what the launcher's tool-surface test and the live QA measured, and the server is off by default and Claude only.
- **Trigger** — a security advisory against Scrapling or any package in its resolved environment, or the next Scrapling release worth taking.
- **Rework** — move the version and the date together in the entry's `args` and `description` in `.agents/mcp.json`, the install line in `skills/search-and-cite/SKILL.md` and `PINNED_ARGS` in `test-scrapling-launcher.sh`, the pin sentence of `scrapling-stealth-tier` in `decisions.md`, then rerun that test and the stealth tier's live check; a few lines, plus a browser download.

### scrapling-session-limits

- **Condition** — the ledger's Scrapling session rows (`page_of` in `hooks/lib/sources-ledger.py`) accept four limits. The page is the address of the session's last `browser_fetch`, so a click or an evaluate that navigates leaves it stale. An address keeps its query string, credentials in it included (userinfo is dropped). A call that fails (PostToolUseFailure) leaves no row, so a `browser_actions` that fails part-way with its effects kept is unrecorded. The matcher also runs the hook on every server's `browser_evaluate`, Playwright's included, which costs about 70 ms a call and writes nothing. Acceptable: the row's job is a trail of addresses read, the transcript holds the full call, and none of the four writes a wrong address.
- **Trigger** — an audit that needs the page after a navigating click, a credential seen in a ledger query string, a failed action sequence that must be traced, or Scrapling gaining a navigating action.
- **Rework** — record the page from the call's result in `source_row`, strip known credential parameters in `clean_url`, add a PostToolUseFailure trigger to the three hosts' hook files and the matcher, and key the matcher on the Scrapling server alone; about 40 lines and a test row each.

### showcase-prose-unchecked

- **Condition** — `demo/check-inventory.py` keeps a card for every hook and skill and the lede's counts true, and `demo/embed-src.py` keeps each source panel current; nothing compares a card's hand-written sentence with the code it describes. The 2026-11-13 audit found 40 false statements accumulated since August, and its review five more. Acceptable: a reader can open each card's source panel beside its sentence.
- **Trigger** — an audit that again finds a card contradicting its source, or an operator acting on a claim the code does not make.
- **Rework** — generate each card's description from a summary line its source carries (a docstring's first sentence), or give each card a checked quote; about 80 lines in `check-inventory.py` and a convention for the sources.

### worktree-records-local-stamps

- **Condition** — every worktree record stamp keeps `host`, [pid, `ps` start text in the writer's locale and zone], beside its zone-free `start` (`hooks/lib/worktree_records.py`), because a session started in a worktree or branch whose hooks predate `start` reads `host` alone against the main checkout's shared records. A stamp with no `start`, written before it or by such hooks since, is read as before, its text exactly against `ps` in the reader's locale and zone (`stamp_state`), and the first sweep that reads it live writes it again with `start` (`worktree_sweep.upgrade`). The same text reads live, and is written again, a stamp whose `start` reads gone: such hooks write one when a session resumes while their sweep holds its record, since their write-back replaces `host` and keeps the entry's old `start`. Acceptable: a live session leaves the text-only form at its first sweep, so only a zone or locale change with no sweep between reads such a session gone, once.
- **Trigger** — in one repository: its last sync names a base at or after the commit that added `start`, and no worktree or branch checked out there runs hooks from before it; for the carrier, `git worktree list` shows none.
- **Rework** — drop the text branch of `stamp_state`, `upgrade` and the start text in `host`, keeping the pid; about 25 lines, and the test rows that write text-only stamps.

### inline-thinking-full-reads

- **Condition** — the `inline-thinking` mod rereads the whole main conversation (`$.session.messages({ as: 'api' })`, up to 4096 messages with media inline) after every main-thread tool call and turn, and walks it again (`hooks/register.tsx` `refresh`, `hooks/anchors.ts` `collect`). Reads run one at a time with one more queued, only where a terminal draws, so a `claude -p` cell reads nothing. Acceptable: one walk is a pass over blocks with short string work, and the live sessions it was tested in showed no delay.
- **Trigger** — a session where tool calls visibly lag with the mod loaded, a conversation past 4096 messages losing its early summaries before a compaction, or a debug log showing reads queued back to back.
- **Rework** — keep the walk's state (the pending summaries, the keys below the last row, the row counts) in `$.state` and advance it from `session.append`, which hands each main-thread row before it is stored; keep one full read at `session.start` for a resume. About 80 lines, and firing tests that raise rows through `session.append`.

### tailscale-key-rotation

- **Condition** — contabo-hop's apt list for Tailscale trusts only the key shipped in `.agents/iterm/server/tailscale-archive-keyring.asc` (fingerprint 2596A99EAAB33821893C0A79458CA832957F5868), and `setup-server.sh` installs tailscale with `--no-install-recommends`, leaving out the `tailscale-archive-keyring` package that would carry a rotated key. Acceptable: the key has signed Tailscale's packages since 2020 and carries no expiry, and one source owns the trusted key (review of the server step, 2026-11-18, finding 8).
- **Trigger** — `apt-get update` on contabo-hop reports a signature error for pkgs.tailscale.com, or Tailscale announces a new repository key.
- **Rework** — fetch the new key, check its fingerprint against Tailscale's announcement, replace the shipped `.asc`, and run `apply`; a few minutes, no code change.

### lego-aside-per-second

- **Condition** — `.agents/iterm/server/signal-proxy/lego.sh:113` names the folder a certificate is put aside in `certificates-<YYYYmmddHHMMSS>`, so two moves in one second collide on `mkdir`. On the server the moves are days apart. `signal-proxy/test.sh` switches back to staging right after a move, so its `--staging --staging-over-production` rows skip off macOS, and on a fast Mac they can still fail now and then (operator's choice of 2026-11-28: skip on Linux, no product change).
- **Trigger** — that row fails on the Mac with `mkdir: …/certificates-…: File exists`, or a real switch on the server runs within a second of a renewal.
- **Rework** — add the process id to the folder name (`…-$$`); the tests glob `certificates-*`. One line, then drop the skip.

### status-strip-refresh

- **Condition** — `statusLine.refreshInterval` is 5 in `.agents/claude/settings.json`, so every open session runs bash, `python3` (with the readout and agent-death modules) and one `git status` every 5 s, idle or not, and so does a person's own status line when `hooks.status_strip.enabled` is off. One run took about 0.13 s on this repository (ten runs, 1.26 s); 17,280 runs per open session a day. Without it Claude Code reruns the status line only on events, and the agent-rates row would freeze while the lead waits for agents.
- **Trigger** — `git status` in a satellite takes over 1 s, several open sessions show in the machine's load, or Claude Code offers an event when a readout changes.
- **Rework** — raise the interval, pass `--untracked-files=no` to the strip's `git status`, or cache the git segment for a few seconds keyed by the index's modification time; a few lines in `statusline.py`.

### audit-skills-duplicate-detection

- **Condition** — the three audit skills each carry their own copy of two things. Store-link, header/nav/footer and app-banner detection lives in `seo-geo-growth-audit/scripts/analyze-pages.py` and again in `acquisition-audit/scripts/surfaces.py`; reading a Search Console CSV lives in `seo-geo-growth-audit/scripts/gsc-intent.py` and again in `acquisition-audit/scripts/segments.py`. Each skill must run in a repository that carries no other skill, and the scripts run under `python3 -I`, which drops the script folder from the import path, so they cannot share a module.
- **Trigger** — a store or profile host is added to one detector and not the other and an audit reports it both ways; or a third script needs the same detection.
- **Rework** — one data file per fact (store and profile host patterns, CSV column names) that each script reads by path, as `iso-codes.txt` is read today; about 80 lines moved and both test suites rerun.

### workflow-guard-claude-only

- **Condition** — the workflow guard (`hooks/policy/workflow-guard.sh`, deciding in `hooks/lib/workflow_guard.py`) is registered for Claude Code only. It reads Claude Code's transcript rows: `Workflow:` lines, `Skill` and `Read` calls and their results, `compact_boundary`. Codex, agy and Kimi write other transcripts, and opencode has plugins, not hooks. On those hosts the root's load rule and its Critical stops are the floor, so a session there can write a file or push with no workflow skill loaded. Acceptable: Claude Code carries most sessions, and each port first needs that host's transcript shape and a pre-write hook that can deny confirmed (spec `2026-12-06-contract-restructure`, §3.10).
- **Trigger** — a Codex, agy or Kimi session that wrote or pushed without loading its workflow's skill, seen in a transcript or a review; or one of those hosts becoming a daily driver.
- **Rework** — per host, a reader for its transcript rows beside `apply()` in `workflow_guard.py`, a registration in its hook file (`.agents/codex/hooks.json`, agy's plugin hooks, `.kimi/config.toml.example`), and firing tests from transcript fixtures of that host; about 150 lines and a test file each.

### vendored-site-engine-size

- **Condition** — The vendored site engine (`seo-geo-growth-audit/engine/`, about 27,000 lines with its import closure) carries 33 files over 300 lines (`crawl/catalog.mjs` 1,904, `seo-crawl.mjs` 997, `crawl/page.mjs` 996, among others), and reading robots.txt, sitemaps and `sameAs` now exists three times: in the engine, in `quick-audit.sh` and in `acquisition-audit/scripts/surfaces.py`. Acceptable: the engine is tested upstream code taken whole (decision `vendored-site-engine`), and splitting it would cost the fork its test parity on the first day.
- **Trigger** — A fix needed in two of the three readers, or an audit reporting the same robots.txt or sitemap fact two ways.
- **Rework** — Route `quick-audit.sh`'s live-site robots, sitemap and per-page checks through the run's `seo-crawl.json`, keeping its repository checks, and read `sameAs` in `surfaces.py` from the crawl as well; about 300 lines removed and both test suites rerun.

### site-audit-scripts-size

- **Condition** — The audit's own collection scripts in `seo-geo-growth-audit/scripts/` cross the structure thresholds: `coverage.py` (over 500 lines, about 21 public functions), `collect.py` (over 450 lines, `collect()` about 65 lines), `main` in `third_parties.mjs`, `index_status.mjs` and `hosts.py` (53–75 lines each), and signatures over four parameters (`_resolve`, `failed_step`, `engine_items`, `loadOne`); the host key that strips `www.` exists four times (`coverage.host_key`, `hosts.zone_of`, `third_parties.pairOf`, `index_status.hostsToAsk`). Acceptable: each grew through review fixes with a test row each, and the suites cover them end to end (review round 4, 2026-12-07).
- **Trigger** — A fix needed in two copies of the host key, or the next feature in `coverage.py` or `collect.py`.
- **Rework** — Split `coverage.py` into item states, merge and check modules; move the host key into one shared helper read by the Python and Node probes; about a day with the existing test rows rerun.

### workflow-guard-shell-writes

- **Condition** — the workflow guard holds back file-editing tools and the shell commands the publish or destructive guard acts on. A local mutation through the shell (`brew install`, `launchctl load`, `git commit`, `sed -i`, a `>` redirect into a source file) is neither, so it runs with no workflow skill loaded; each of these returns no scope from `scope()` (probed 2026-12-07). Acceptable: telling a local write from a read in an arbitrary shell command needs a classifier the scaffold does not have, and the file-editing tools carry most writes.
- **Trigger** — a session that changed the machine or committed through the shell with no workflow skill loaded, seen in a transcript or a review.
- **Rework** — a shell-write classifier (redirects into files, in-place flags, package and service managers, `git commit` and `git merge`) built on `guard-destructive.py`'s shell split and consulted by `scope()`; about 200 lines and a fixture table.

### ssh-guard-honest-scope

- **Condition** — `guard-destructive.py`'s ssh rules model the forms an honest model writes (an `-o` keyword allowlist, refused file, master and forward options, sftp refused, the rsync and scp options that delete or run programs refused) and not every route: environment variables ssh and rsync read (`SSH_ASKPASS` with `SSH_ASKPASS_REQUIRE=force`, `RSYNC_CONNECT_PROG`, `GIT_SSH_COMMAND`, `git -c core.sshCommand`) and ssh flag letters outside its checks (`-E` appends a log to a local file, `-K`, `-P`) pass. Acceptable by the operator's ruling of 2026-12-09 ("Honest scope + ssh config") after three review rounds found a new route each time (review `2026-12-08-remote-u1`, round 3, findings 3 and 4): the module's threat model is an honest mistake, and `~/.ssh/config`'s `Match exec` block on `CLAUDECODE=1` makes ssh itself start no master and drop forwards in agent shells (runbook `2026-12-08-remote-workflow-runbook.md`, unit 1 step 1b).
- **Trigger** — a transcript or review showing an agent reach one of these routes in ordinary work, or a host whose ssh config lacks the `Match exec` block.
- **Rework** — an assignment allowlist on ssh, scp and rsync calls (refuse any prefix or `export` outside `SAFE_ASSIGNMENT`), and an ssh flag-letter allowlist in place of `SSH_REFUSED_FLAGS`; about 60 lines and rows, after the shared hand-off walker (breadcrumb "One shared hand-off walker for the destructive guard").

### dev-server-keymap-copy

- **Condition** — the Dev server profile (`.agents/iterm/connect/dev-server.json`) carries its own `Keyboard Map`: the server-tab keys plus a copy of 8 entries from the Main profile's map (⌥←/→, ⌥⌫, ⌘⌫, ⌘→, fn⌫, ⌥fn⌫, ⌘/), because a child profile's map replaces its parent's. Main lives only on the Mac, untracked, so a later change to Main's keys does not reach server tabs. Acceptable: the map's entries have not changed since 2026-11-06, although iTerm2 cut `main.json` to a 4-key stub on 8 Nov and 8 Dec 2026 and it was restored each time (it is now locked `uchg`), and `test-rem.sh` pins the copy.
- **Trigger** — a key added to or changed in Main's map, a rewrite or restore of `main.json`, or a server tab where a Mac key behaves differently from a local tab.
- **Rework** — track the Main profile in a repository and have `install.sh` render the Dev server map from Main's plus the server-tab keys; about 40 lines and one test row.

### session-liveness-copies

- **Condition** — the rule that a Claude `sessions/<pid>.json` is live when its pid runs and `ps -o lstart=` (LC_ALL=C, TZ=UTC) matches its start time exists in three copies: `dev-sessions` `read_local_sessions` and its remote parse, and `.agents/iterm/server/merge-claude-history`. The merge script also repeats the one-step folder swap (`renameat2` / `renamex_np`) from `.agents/hooks/lib/worktree-sessions.py`. Acceptable: the merge script runs standalone on the server through `ssh … 'python3 -' < file`, so it cannot import the others, and each copy has its own tests (unit6 code review 2026-12-16, finding 3).
- **Trigger** — Claude Code changes its session-file fields or start-time format, a fourth copy appears, or one copy reports a live session as dead.
- **Rework** — ship one stdlib module that both the Mac tools import and the merge script inlines at send time (the way `move-conversations` sends `conv_remote.py`); about 60 lines plus a shared test row.

### git-env-scrub-copies

- **Condition** — ten non-test modules each strip the `GIT_*` variables before running git with their own subprocess call (`rg 'startswith\("GIT_"\)' .agents`), `hooks/lib/push_refs.py`'s `run()` the newest. `owed.git` is the shared runner, but it drops the exit code, stdout and stderr when git fails, and the push dry run needs stdout on exit 1 (a partly rejected push), so `push_refs.py` could not use it. Acceptable: each copy is a few lines with the same rule, and the guards' tests cover the git calls they make.
- **Trigger** — a git variable that must also be cleared (or kept) changes in one copy and not the others, or an eleventh copy.
- **Rework** — give `owed.git` a form that returns the exit code, stdout and stderr, and route the ten modules through it; about 40 lines across ten files, each with its own test run.
