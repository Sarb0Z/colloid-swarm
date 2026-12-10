# Agent scaffold

The vocabulary of the agent harness this repository carries and exports to the product repositories that adopt it.

## Language

**Product folder**:
The directory that holds one product's repositories side by side, together with that product's notes. It is not itself a repository. Agents may edit it without a prompt only where the repository's ignored `config.json` turns the grant on, and never in a checkout, a hidden folder or file below it, an `AGENTS.md`, `CLAUDE.md` or `CLAUDE.local.md`, or a risky part: a `tools`, `backups`, `node_modules` or `__pycache__` folder, or a `.py`, `.sh`, `.js` or `.mjs` file. The risky parts are a deny-list: a new risky folder is open until it is added.
_Avoid_: workspace, parent directory, product root

**Notes**:
The untracked working documents a product folder keeps outside every repository: worklogs, specs, plans, findings, and the raw data behind them. They are kept, not disposable. They live in visible folders: a hidden folder holds tool and account state, not notes.
_Avoid_: scratch, artifacts

**Launch folder**:
The folder an agent session was started or resumed from. It can differ from the folder the session is working in.
_Avoid_: project root, project directory

## Choosing a mechanism

**Conventional tool**:
What practitioners reach for first to meet a given goal: a platform feature, a maintained package or program, or the framework's documented procedure. Which tool is conventional depends on the goal: a one-off copy calls for a command, and a folder kept in step between machines calls for a sync program.
_Avoid_: standard solution, best practice, off-the-shelf

**Hint**:
A way of doing something that the user names offhand or with a hedge ("maybe rsync", "on a cron or something", a question), separate from the goal it serves. It is weighed against the conventional tools for that goal before anything is built on it.
_Avoid_: suggestion, instruction

**Ruling**:
The user's answer to a decision put to them with its options and trade-offs. It stands until the user changes it.
_Avoid_: decision (an entry in the decisions record), approval (consent to one outward action)

**Host default**:
The value a tool the harness runs on (Claude Code, iTerm2) uses for a setting when nothing on the machine sets it. Any release can change it without notice.
_Avoid_: Anthropic default (iTerm2 has them too), factory setting

**Weighted setting**:
A setting whose value changes cost, safety, privacy or how sessions behave. Its ruled value is written out even when it equals the host default, so a release that changes the default does not move it. Every other setting is cosmetic: its ruling records the default as accepted.
_Avoid_: important setting, key setting

**Default drift**:
Any gap between the rulings on host defaults and what the machine runs: a host release not yet reviewed, a host default that changed, a setting found in a place that does not own it, or a weighted value that moved.
_Avoid_: config drift, settings drift

## Delegation

**Cell**:
An agent the lead dispatches for one bounded task, with its own brief, model and tools.
_Avoid_: worker, helper, child agent

**Delegation shape**:
How the lead divides one objective among cells: one writer, parallel slices, a contract-first split, a read-only fan-out, a bake-off, or a mix of these.
_Avoid_: strategy, topology, pattern

**Run**:
One multi-cell delegation toward one objective, kept from its plan to its verified result: every cell the lead dispatches for it, writers and read-only cells alike.
_Avoid_: job, batch, swarm

**Lane**:
One writer's share of a run: the paths it owns, its commits and its review. A lone writer works in the main tree; writers working at once get a branch and a worktree each.
_Avoid_: track, stream, slot

**Contract**:
The written interface between a lane that produces data or an API and a lane that consumes it, such as types, a schema or sample data, fixed before both build against it.
_Avoid_: spec, agreement, handshake

**Bake-off**:
A delegation shape in which several cells attempt the same task and the lead keeps one. Every attempt is paid for in full.
_Avoid_: race, tournament, competition

**Read-only cell**:
A cell that writes nothing, such as a research, review or QA cell. Its run tracks it until it returns.
_Avoid_: reader lane, observer

**Shared file**:
A file several lanes need to change and none owns: a manifest, a lockfile, generated code, an index. Lanes' edits to a manifest or an index are merged; a lockfile or a generated file is rebuilt after the merge, never merged.
_Avoid_: common file, global file

## Web access

**Bot wall**:
A check a site puts in front of content it sends to a reader with no login, to turn automated readers away: a challenge page, a headless-browser block, a CAPTCHA, a metered paywall, or a login overlay over text already in the page. An agent may pass one.
_Avoid_: paywall (as a category), access control

**Access restriction**:
Content that needs a login or subscription the operator does not hold, or that is another person's account or data. An agent never passes one: it asks the operator how to go on, or in an unattended run skips the page and reports it.
_Avoid_: bot wall, hard wall

**Browser session**:
A browser a browsing server keeps open between calls, from the call that opens it to the call that closes it.
_Avoid_: session (which means an agent session), stealth session

**Bounded run**:
The pages one task reads from one site other than the product's own, across all its agents, within the page limit the rules set. Anything larger is a crawl.
_Avoid_: crawl, scrape, batch

**Own site**:
The website of the product an audit is for. An audit may read more of it than of any other site, two requests at a time, every address listed; a competitor's site is read as a bounded run.
_Avoid_: our site, target site, client site

## Terminal

**Prompt pane**:
The pane iTerm2 calls Code Review, kept beside a Claude tab with its Chat and Diff panes. The operator picks an entry from the prompt catalog there and starts it, and the pane sends the entry to the tab's own session as a message from another session.
_Avoid_: Code Review pane, review pane, reviewer tab

**Prompt catalog**:
Everything the prompt pane offers to start: the operator's saved prompts, the skills, the workflows and the playbooks an operator starts on purpose. Each entry says whether the lead runs it in a background cell or in its own turn, and with which model.
_Avoid_: prompt library, menu, snippets

**Pane review**:
A review the operator starts from the prompt pane. The tab's lead runs it as a background reviewer cell over a snapshot of everything not pushed, under the review contract. It is not the review the lead runs when a scope is delivered.
_Avoid_: peer review, iTerm2 review, auto review

**Open gate**:
A gate or ruling a session leaves waiting on the operator: a `needs_confirmation:` line in its final message, or a question it asks through the host's question tool that is not yet answered.
_Avoid_: open decision (an operator ruling a breadcrumb waits on), pending confirmation

## Testing

**Sanctioned test**:
A test the operator approved as encoding behaviour they care about. Changing or deleting one needs the operator's OK, and its failure is always a defect.
_Avoid_: golden test, protected test, canonical test, frozen test

**Disposable test**:
Any test that is not sanctioned: written by an agent, and open to pruning or rewriting in a cleanup.
_Avoid_: agent test, scratch test, temporary test

**Quarantined test**:
A sanctioned test the operator let stop blocking until a stated expiry date. It still runs, and its failures are still defects.
_Avoid_: skipped test, muted test, ignored test

## Audits

**Not-obtained item**:
A check, lookup or measurement still missing after the session tried every way open to it, reported with each way tried and the one thing that would obtain it: the operator's login, key, payment or approval, money, a vantage point the machine lacks, or a restart.
_Avoid_: not checked, unverified, skipped, out of scope

**Channel**:
One way people arrive at a product: search engines, AI answers, app stores, communities, social, review sites, email, partners, product-led loops, paid. The acquisition audit judges each channel's fit and whether it is measured.
_Avoid_: lane (which means one writer's share of a run), acquisition lane

**Project profile**:
The kept record of what an audit needs to know about one product before it reads anything: the owner's rulings, the project's own rules, target phrases, pages kept out of search on purpose, accepted exceptions, competitors and connections. The first audit drafts it; it lives in the product's repository once the owner agrees.
_Avoid_: SEO profile, site config, settings
