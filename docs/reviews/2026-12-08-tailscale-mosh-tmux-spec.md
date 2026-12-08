# Hostile review: Tailscale + Mosh + native tmux remote workflow spec

Artifact: `docs/notes/2026-12-08-tailscale-mosh-tmux-spec.md`
Base: `7cf6589` (working-tree spec review before implementation)
Reviewer: fresh `reviewer` cell (`f4d8c4ad-cf03-4e72-bb0b-279211bf9157`), 2026-12-08

## Round 1

Verdict: `CONFORMANCE: no` — 3 blocking, 5 serious, 4 minor findings, 2 ambiguities. All blocking, serious, and 3 minor findings folded into the spec; 1 minor (`setup-server.sh` 800-line threshold) noted as a build constraint; both ambiguities settled as lead defaults (Rulings 5–6).

| # | Severity / Class | Finding summary | Disposition |
|---|---|---|---|
| 1 | blocking / contract | `setup-server.sh:401` `merge_settings` `$legacy` omits the current guard-wrapped `it2` hook string in `settings.json:33`, leaving 40 stale `it2` hooks across 4 accounts. | **Adopted.** Added exact `$legacy` update + `test.sh` coverage to Unit 2 and Acceptance 7. |
| 2 | blocking / operability | `setup-server.sh:300-348` re-enables `et` + `2022/tcp`, and `791-793` fails on missing TCP 2022 listener. | **Adopted.** Unit 4 now specifies removing Section 3 (`300-348`), `have_ppa` (`171`), and the port-2022 check (`791-793`), replacing with idempotent teardown + `test.sh` updates. |
| 3 | blocking / state | Claude status badge state machine omitted `SessionStart`/`SubagentStop`, over-triggered on all `Notification` types, lacked dead-pane/dead-PID pruning on `kill-pane`/`SIGKILL`, and needed `\a` to `#{pane_tty}` + active-window styling. | **Adopted.** Unit 2 now defines the exact 10-event transition table, `notification_type` filter, `claude_pid` recording, `pane-exited`/`after-kill-pane` + status-refresh recomputation owner, `\a` to `#{pane_tty}`, and active-window badge rendering. |
| 4 | serious / contract | `tmux-project-picker` and `tmux-claude-status` lacked explicit staging/install paths in `apply:40-44` and `setup-server.sh:254-258`. | **Adopted.** Placed both in `.agents/iterm/server/`, added to `apply:40-44` and `setup-server.sh:254-258`, installed via `put ... 755`. |
| 5 | serious / contract | `phone/install.py:171-175`, `install.sh`, `tests/run.sh:200-207,223`, `test-dev-server.sh`, and `DynamicProfiles/` deployment were unaddressed for `rem` vs `dev-server`. | **Adopted.** Added `install.sh` / `tests/run.sh` / `test-rem.sh` / `DynamicProfiles/` deployment to Units 2 and 4 (with Signal `phone/` retirement per operator Ruling 4). |
| 6 | serious / security | Unquoted `<project>` interpolation into `mosh` remote shell risks command injection; tmux `.` / `:` session-name translation and 0/>1 match behavior were unspecified. | **Adopted.** Delegated to `tmux-project-picker --attach <query>` via `printf '%q'`, `tr '.:' '__'` sanitization, and explicit 0 / 1 / >1 match rules (Lead default 6). |
| 7 | serious / state | Bare `rem` with 0 tmux sessions tried to open `prefix f` (`display-popup`), which fails outside tmux. | **Adopted.** `tmux-project-picker` runs plain `fzf` + `tmux new-session -A` when outside tmux and `display-popup` + `switch-client` when inside tmux (Acceptance 4). |
| 8 | serious / state | Removing `~/.ssh/agent.sock` in `launchers.bash:42-46` without removing `tmux.conf:32-37` leaves a broken `SSH_AUTH_SOCK` in tmux. | **Adopted.** Unit 1 now removes both blocks together. |
| 9 | minor / operability | `ufw_allow` in `setup-server.sh:232-245` opens ports on all interfaces, not `tailscale0` only. | **Adopted.** Unit 1 specifies a dedicated `ufw_allow_in <iface> <port/proto> <why>` helper + `test.sh` stub. |
| 10 | minor / operability | Unit 4 referenced a nonexistent `et` undo procedure and an incomplete rollback (missing UFW `60000:61000/udp` deletion and `it2ssh` reinstall). | **Adopted.** Named exact `et` removal commands and full rollback steps in Unit 4. |
| 11 | minor / structure | `setup-server.sh` is 800 lines (>300-line threshold, recurring from `.agents/breadcrumbs.md:35`). | **Deferred to build** with constraint added: keep net line count negative by deleting Section 3 (`et`) and avoid adding another rewrite-a-file copy. |
| 12 | minor / docs | Line ranges in F1 (`20-43` → `20-75`) and F12 (`318-348` → `300-348,791-793`), plus assigning `.agents/decisions.md` rewrite to Unit 4. | **Adopted.** Corrected F1/F12 and assigned `.agents/decisions.md` rewrite. |
