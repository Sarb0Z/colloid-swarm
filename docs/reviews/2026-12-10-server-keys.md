# Hostile review: server-keys

Run: `server-keys`. It brings the Mac's shortcuts to server tabs and moves the
shortcut sheet into colloid-swarm, per the approved plan
`~/.claude-guest/plans/gentle-singing-lemon.md`.

Date: 2026-12-10. Stakes:

- Unit M (Mac: `bin/shortcuts`, `connect/dev-server.json`): Standard.
- Unit S (server: `.agents/iterm/server/**`, a policy critical path): Critical.

## Round 1: the plan

Reviewer: one `reviewer` cell (`opus`), given the hostile-review contract
verbatim and the plan file as the artifact. Covers: the plan, before any code.

Researcher cell (`sonnet`): Build vs. adopt for lazygit, the fzf keys and the
pane-key pass-through, as Critical stakes require.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | The plan routed the whole change Standard; `.agents/policy.json:26` makes `.agents/iterm/server/**` Critical. | Adopted: two units, M Standard and S Critical, with a rollback line per server change. |
| 2 | serious | "Open a new server tab" reattaches to the running tmux server, which keeps the old config (`tmux-project-picker:139-153`). | Adopted: the runbook step is Ctrl-a r (`source-file`), then a new pane for bash. |
| 3 | minor | The server clone's 021a2f7 is in no local ref, so a fast-forward may refuse; the pull also changes the system prompt. | Adopted: the runbook checks `merge-base --is-ancestor` first and names the system prompt. Breadcrumb filed. |
| 4 | minor | Adding lazygit to a plain run breaks every existing plain-run row, and the apply end-to-end rows would call the real GitHub. | Adopted: lazygit fixtures in every such row, counts updated. |
| 5 | minor | lazygit belongs with the dev tools in setup-server.sh section 6. `fetch_pinned`'s "nothing was changed" is false after earlier steps. setup-remote.sh is over thresholds. | Adopted: `fetch_pinned` and `sha256` move to server-lib.sh; lazygit goes in setup-server.sh section 6; the message is made accurate. |
| 6 | minor | The fzf test row cannot pass where the key-bindings file is absent (CI installs only tmux and jq). | Adopted: CI installs fzf; the row skips with a reason where the file is absent. |
| 7 | minor | Comments that become false: tmux.conf lines 4-5 and 56, the setup-remote.sh header, TERMINAL-SPEC Unit 5. | Adopted: each is edited in the change that falsifies it; TERMINAL-SPEC is committed in personal-infra. |
| 8 | minor | Sheet rows wrong in server tmux: C-a C-e, C-k, ⌘⌥arrows. | Adopted: notes on those rows, and a Server tabs section. |
| 9 | minor | Copying Main's 9 entries duplicates ⌘←; the arrow bytes were unstated. | Adopted: 8 copied, ⌘← replaced under Main's spelling; arrow bytes pinned in the test. |
| 10 | minor | The Darwin/Linux locale branch is unnecessary, since macOS lists C.UTF-8. | Adopted: `LC_ALL=C.UTF-8` on both; the test counts characters in Python. |
| 11 | minor | A verbatim import fails shellcheck; the bash 3.2 shebang is untested. | Adopted: import and edit in one commit; the test runs the sheet through its `/bin/bash` shebang. |
| 12 | minor | A plain `is_vim=` assignment leaks into every pane's environment, and the name misdescribes a test that matches Claude. | Adopted: `%hidden pass_keys`. |
| 13 | minor | The `-r` prefix arrows make a plain ← right after ⌘⌥← move panes. | Adopted: the arrows are rebound without `-r`. |
| 14 | minor | The Mac install had no undo, and the phone-link pass was unnamed. | Adopted: the plan names the undo and the pass. |
| AMBIGUITY | — | Ruling "sections that apply per machine": hide, or label? | Reading (a), hide: the operator chose "each machine shows the sections that apply to it". |

Researcher conclusions:

- **lazygit:** noble has no package, so the pinned upstream release with `checksums.txt` is the conventional route. Adopted.
- **fzf:** source the packaged `key-bindings.bash`; `fzf --bash` needs 0.48 or later. Adopted.
- **Pane keys:** the researcher preferred vim-tmux-navigator's plugin with `@vim_navigator_pattern`. Declined in favour of the README's documented manual snippet. It matches the Mac's config, needs no fourth pinned clone or test fixture, and a pinned clone would not bring upstream fixes either.

Operator rulings on the plan: Ctrl-h/j/k/l bound with pass-through, made
knowing unit 2 had left them unbound. ⇧Enter is mapped, since the operator's
test showed it submits.

## Round 2: the code

Covers:

- Unit M: 826dec1..e6ee587 on main (216b54c, 57baa8f, f035adc; fixes c7afb38 and e6ee587). The other commits in that range are another session's documents.
- Unit S: f4e3086..4db5da7 on main (d28bf24, 7cd41d9, ba6a2a8, 4db5da7; merged as a4b2e49). Reviewed at d898599. The fixes were folded in on the lane (ab7e03e), which was then rebased onto f4e3086, another session's Proton-routes commit; the only conflict was `test.sh`'s change counts (server 57, remote 5). 4db5da7 adds finding 5's row.

Reviewer: one `reviewer` cell (`opus`), given the hostile-review contract
verbatim, reading both units and their boundary. It ran the narrow tests in a
scratch copy and in an `ubuntu:24.04` container (real fzf 0.44.1 and tmux 3.4),
and checked the lazygit pins against the downloaded release.

Reddening (`.agents/redden.py`):

- Mac, base 826dec1: `test-rem.sh` and `run.sh` reddened. `test-shortcuts.sh` still passes, since it is an added test of an added file. Manual red runs fail 9 rows on the old sheet, fail the width rows under `LC_ALL=C`, and fail the exact-sections row with Mac sections shown on Linux.
- Server, base 96fa6a3: `test.sh` reddened.

QA: a `qa-verifier` cell on d898599 and main 57baa8f passed acceptance 1, 2, 3,
8 (static), 9, 11 and 12, recorded with `workloop.py qa`. It was rerun on
ab7e03e after the fixes.

Disprove pass: not needed. The one serious finding was `evidence:reproduced`;
the lead's reading of the fix diff confirmed `-w 90%`.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | `bind ?` used `display-popup -w 100`; tmux refuses a popup wider than the client, so Ctrl-a ? failed under 100 columns (reproduced, 80x24 client on 3.8). | Adopted: `-w 90%`, and a test.sh row requiring percentage widths in every popup binding, seen failing with `-w 100` (bb7edc2). |
| 2 | minor | The debt entry said Main's map was "stable"; `main.json` was rewritten to a stub twice. | Adopted (e6ee587). |
| 3 | minor | A run that stopped after earlier changes said "this step changed nothing" and named no backups folder (plan S2). | Adopted: `die` prints the started-change count and the backups folder, with a row (b0494f5). |
| 4 | minor | No rows for a matching archive with the wrong binary, or for replacing a differing installed lazygit. | Adopted: both rows (b0494f5). |
| 5 | minor | No test that every prefix sequence the Dev server profile sends is bound in the server tmux.conf. | Adopted: one test.sh row after the lanes join on main, since each side exists only in one lane. |
| 6 | minor | The server sheet's section list was not pinned. | Adopted, reading (b) of the AMBIGUITY: "Tabs come back" stays for its server-tab row; the exact list is pinned (c7afb38). |
| 7 | minor | TERMINAL-SPEC still said Ctrl-h/j/k/l are unbound on the server. | Adopted: personal-infra ef7e047. |
| 8 | minor | Lane commit subjects broke `type(scope): what changed`. | Adopted: rebuilt as bb7edc2, b0494f5, ab7e03e. |
| 9 | minor | setup-server.sh, test.sh and setup-remote.sh are over 300 lines; a third copy of the scratch-folder EXIT trap. | Deferred: breadcrumb "Three copies of the scratch-folder trap"; none nest today. |
| 10 | minor | CI ran `test-shortcuts.sh` only on `ubuntu-latest`, not on the server's 24.04. | Adopted: a contabo-hop job step (ab7e03e). |
| 11 | minor | `pass_keys` matches a background claude/nvim/fzf process on the pane's tty, not only the foreground one. | Accepted: upstream vim-tmux-navigator behaves the same; a backgrounded Claude in a shell pane is rare, and the key then reaches the shell (evidence: theoretical). |
