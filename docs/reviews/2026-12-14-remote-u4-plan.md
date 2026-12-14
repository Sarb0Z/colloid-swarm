# Hostile plan review: Unit 4 (`dev-sessions`)

Artifact: `docs/notes/2026-12-14-remote-u4-plan.md` (plan for Unit 4 of `docs/notes/2026-12-08-remote-workflow-spec.md`).
Date: 2026-12-14. Stakes: Critical.
Reviewer: `reviewer` cell (hostile-review contract verbatim).

CONFORMANCE (initial draft): no — 3 blocking, 6 serious, 1 minor. All 10 findings adopted and folded into `docs/notes/2026-12-14-remote-u4-plan.md`.

## Dispositions

1. **[blocking / security] AppleScript/shell injection on untrusted session metadata (`waitingFor`, `cwd`, `tmux_session`, `host`, `sessionId`)** — **adopt**: pass all dynamic values to `osascript` via `on run argv`, `shlex.quote` all shell args with `--`, and regex-validate `window_id`, `pane_id`, and `sessionId`.
2. **[blocking / contract] Remote background attach via `rem` / `claudew` unworkable (`rem` only calls `tmux-project-picker`; `claudew` is a `~/.bashrc` function)** — **adopt**: add `rem --attach-bg <account> <sessionId>` invoking `CLAUDE_PROFILE`/`CLAUDE_CONFIG_DIR` + `~/.local/bin/claude attach -- <sessionId>` over mosh with `ensure_master`.
3. **[blocking / contract] `install.sh` LaunchAgent `kickstart` breaks `fake-launchctl` and `test-phone-install.sh`; foreign plist check undefined/post-mutation** — **adopt**: use `print`/`bootout`/`bootstrap`, define and run foreign-plist check pre-mutation, and update `test-phone-install.sh` cleanly.
4. **[serious / contract] `dev-server.json:11` still has `"Send Bell Alert": true` (duplicate bell alerts)** — **adopt**: set `"Send Bell Alert": false` and `"Show Bell Icon": true` in `dev-server.json` + test coverage.
5. **[serious / bug] `tmux list-panes -F` `\t` mangled in tmux 3.4** — **adopt**: use `#{pane_pid}:#{window_id}:#{pane_id}:#{session_name}` split with `maxsplit=3`.
6. **[serious / state] `--json` lacked explicit per-host `"ok"|"unknown"` status (unsafe for Unit 6 history merge); undecided `--connect?` wording** — **adopt**: emit explicit `hosts` array with `status` + `sessions` array; remove `--connect?`.
7. **[serious / bug] AppleScript tab-focus check didn't guard `is running`, `frontmost`, or `count of windows > 0`** — **adopt**: add all three guards and never suppress background sessions (`tmux_session is None`).
8. **[serious / bug] Enter on non-project tmux session fails `tmux-project-picker --attach` and new-tab path skipped `select-window`/`select-pane`** — **adopt**: run `select-window` + `select-pane` in both paths and add `rem --session <tmux_session>`.
9. **[serious / bug] `ps -E` truncates at 80 columns on macOS without `-ww` and scanned all processes** — **adopt**: use `ps -ww -E -o pid=,command= -p <comma-separated-live-pids>`.
10. **[minor / scale] Loop bounds, `watch.log` cap, dead-session pruning, `ssh -O exit` timeout, and counter reset unspecified** — **adopt**: carry Spec §6 loop bounds, cap `watch.log` at 256 KB, prune dead sessions on `"ok"` hosts only, bound `ssh -O exit` with `timeout=5`, and reset `consecutive_timeouts` on healthy probe or `ssh -O check` failure.
