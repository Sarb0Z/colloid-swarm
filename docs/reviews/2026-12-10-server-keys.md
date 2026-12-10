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
