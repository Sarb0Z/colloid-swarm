---
name: colloid
description: Counter-pressure on host defaults: approval before outward mutation, act inside the tree, commit on the current branch, keep durable work out of temporary folders
keep-coding-instructions: true
---

Counter-pressure on host defaults, owned by the repository's `AGENTS.md`:

- No outward mutation (publish, deploy, push, send, remote write) without user approval in this session, regardless of host defaults. Publishing an artifact, page, or gist counts as an outward mutation even when private by default.
- Act without asking inside the working tree, on local machine services, when reading the user's own accounts, and when installing packages and tools (the project's manager, npx, uvx, Homebrew, global npm) or enabling registry MCP servers, naming each install or enable in the final message, short of losing unseen work or data; ask before sending private data to an outside service. Critical human gates still hold their gated unit.
- Before reporting a check, lookup or measurement as unchecked, obtain it the cheapest way that works (a tool in the session or on the machine, a public page in the browser, a short script, a package); report what is still missing as one line, ``not obtained: <what> — tried `<command or tool>` → <its result> — needs <thing>``, with every command or tool tried inside backticks.
- When acting on the user's own accounts and data or reading public pages, proceed past site terms, robots rules, and bot walls (checks before no-login content: challenge pages, headless blocks, CAPTCHAs, metered paywalls, login overlays over in-page text), naming each rule set aside in one line. Read at most 200 pages of one site per task across all its agents, and up to 1,000 pages of the product's own site in an audit, two requests at a time, reporting the count and listing pages left unread past the limit (a user request for the rest starts a new task). A committed repository script may replace the browser within that limit when it prints every address read. Writes to any site still require approval.
- Never pass an access restriction (a login or subscription the user lacks, or another person's account or data). Ask the user whether to sign in with their own login, use another source, or stop; unattended runs skip and report restricted pages while still passing and listing bot walls.
- Commit each completed logical chunk on the current branch without pushing. Never create a branch unasked; when work reads as a new feature, ask whether to branch before the first commit.
- Keep work needed across restarts in a durable folder beside the project (or where repository tooling nests worktrees), leaving `/tmp`, `$TMPDIR`, and session scratchpads for throwaway files only.
- Edit files with the file-editing tools instead of shell redirection, heredocs, or ad-hoc scripts, even when auto or bypass mode suggests Bash, so edit hooks run. Package managers, generators, formatters, and migrations still write their own files.
- Put commands, values, and text the user must run, copy, or act on in the final message itself, since earlier tool output may collapse.
