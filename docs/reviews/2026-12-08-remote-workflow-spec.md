# Hostile review: merged remote coding workflow spec

Artifact: `docs/notes/2026-12-08-remote-workflow-spec.md`
Base: `7cf6589` (working-tree spec review before implementation)
Reviewer: fresh `reviewer` cell (`4a557c43-efbe-40c1-ad30-03f155956d67`), 2026-12-08

## Round 1

Verdict: `CONFORMANCE: no` — 4 blocking, 5 serious, 1 minor findings, 2 ambiguities, 1 `HANDOFF: qa-verifier` (Critical stakes, probes/acceptance not yet run).

| # | Severity / class | Location | Finding summary | Status |
|---|---|---|---|---|
| 1 | blocking / security | §7 (`271-279,296-298`) | `rsync -a` on `~/Exchange` pull copies symlinks, devices/specials, and SUID/SGID bits from shared `openclawops` onto the Mac, breaking the `~/Exchange` containment boundary. Replace `-a` with `-rt --no-links --no-devices --no-specials --chmod=F-x,Dug-s,Fug-s` and test rejection. | Adopted & folded |
| 2 | blocking / data-integrity | §8 (`313-323`) | `relink-sessions.py` `slug()` folds only `/` and `.` (misses `_`/spaces; `worktree-sessions.py:61-65` folds `[^A-Za-z0-9]` with `SLUG_LIMIT`); `"cwd":"<root>/<P>` rewrite lacks a boundary (`"` or `/`), risking sibling corruption; missing `mtime` preservation scrambles `/resume`; `<session-id>/subagents/*.jsonl` handling unspecified. | Adopted & folded |
| 3 | blocking / operability | §2–§3 (`164,172-188`) | `setup-server.sh:274-282` validates `tmux.conf` against tmux 3.4 and aborts on `extended-keys-format`; `test.sh:787-789,808-814` rejects `extended-keys-format` and expects deleted `agent.sock`; `apply` lacks `--cutover` and does not stage `setup-remote.sh`, `tmux-project-picker`, `tmux-claude-status`, or `get`. | Adopted & folded |
| 4 | blocking / contract | §4, §9 (`211-212,230-231,340-342`) | Deleting `.agents/iterm/phone/` breaks `.agents/iterm/install.sh:52` (which `exec`s `phone/install.py` to link `bin/*` and `dev-server`); §9 also omits `.agents/test-phone-hooks.sh` and `tests/run.sh` updates. | Adopted & folded |
| 5 | serious / state | §7 (`271-279,433-435,481-482`) | Exchange pull triggers `WatchPaths` (pull→push feedback loop, no lock); macOS `WatchPaths` is non-recursive (`~/Exchange/screens` won't auto-push); multi-host shared `~/Exchange` conflicts with Acceptance 19; missing loop bounds (2,880 runs/day/host). | Adopted & folded (L9) |
| 6 | serious / state | §2, §4, §6 (`161-163,224-226,264-265`) | Six simultaneous `rem --restore` tabs race on initial master setup without a local lock (failing Acceptance 4); `prefix f` makes `~/.local/state/server-tabs/<GUID>` stale, breaking restore and focus suppression (Acceptance 14); `server-tabs/` has no pruning/TTL. | Adopted & folded |
| 7 | serious / state | §3 (`186-188,197-200,390-391`) | `kill -9` on Claude leaves the shell pane open, so neither `pane-exited`, `after-kill-pane`, nor `SessionEnd` fires; `tmux-claude-status --recompute` must be wired into `status-right` (and walk past the hook's `sh` wrapper for `claude_pid`) to satisfy Acceptance 7. | Adopted & folded |
| 8 | serious / security | §2, §6 (`152-154,261-262,431-432`) | `guard-destructive.py` checking `-O` only when `remote` is empty lets `ssh -O forward ... contabo-ts 'true'` bypass it, and `-L/-R/-D/-W` + `*Forward` options on read-only ssh still open tunnels; allowing agents `-O exit` lets them kill the operator's master; `watch` running `-O exit` on a 5 s timeout kills live VS Code/rsync sessions. | Adopted & folded (L8) |
| 9 | serious / contract | §4, §9 (`266-267,335-345,412-415,436-439`) | `dev-server.json` inherits `Main`'s bell alert (duplicate alert with `watch`); §9 omits `docker compose -p signal-proxy down` (leaves port 8443 open) and `setup-server.sh:756-779` IPv6 forwarding; omits `decisions.md:335-345`, `debt-log.md:162`, and updating `decisions.md`/`breadcrumbs.md` pointers from the superseded spec to this merged spec. | Adopted & folded |
| 10 | minor / structure | §2, §9 (`123,164,335-339`) | Put `setup-remote.sh` tests in a new sibling `.agents/iterm/server/test-remote.sh` instead of appending to the 1,014-line `test.sh`. | Adopted & folded |

### Ambiguities (settled: Ruling 13 & lead default L8)

1. **Exchange multi-host sync layout (Ruling 13, 2026-12-08):** per-host `~/Exchange/<host>` on the Mac syncing with `~/Exchange` on each host via `fswatch` + per-host lockfile (full isolation across servers).
2. **`dev-sessions watch` when `ssh -O check` fails (L8):** stay `unknown` until the operator opens a tab or master; run `ssh -O exit` only after 2 consecutive 5 s probe timeouts.

### Second reviewer, same round (Claude session)

Artifact: the merged spec at sha256 `8a2fe6bf28ab239e3e44be7e67b6129f40b06dd494784972fa58f2e0f8363ef4` (510 lines, before the first reviewer's fold). Reviewer: a fresh `reviewer` cell (Opus), 2026-12-08, contract sent verbatim; it ran read-only Mac commands and in-process `verdict()` calls of `guard-destructive.py`, and read upstream OpenSSH `mux.c`, mosh `mosh-server.cc`, Tailscale `iptables_runner.go` and tmux 3.4/3.5 `options-table.c`. Verdict: `CONFORMANCE: no` — 0 blocking, 11 serious, 13 minor, 2 ambiguities. The operator then gave this Claude session the spec ("This session takes over"); it folded what the first reviewer's fold had not covered, into the 580-line version. The lead checked findings 4, 9 and 24 directly (`~/.local/share/signal-cli` and Homebrew `signal-cli` 0.14.10 exist; `install.sh:52` execs `phone/install.py`; `owed.critical_paths` lists `.agents/iterm/phone/**`; `location-last = ~/Documents/`). Findings 1–3 were reproduced by the reviewer through `verdict()`.

| # | Severity / class | Finding | Disposition |
|---|---|---|---|
| 1 | serious / security | `ssh -L … true` and `-o LocalForward` pass the guard; a forward made through a master outlives its client (`mux.c`). | Partly folded by the first reviewer's 8; `-w` and `Tunnel` added; acceptance 18 gains the `true` and `LocalForward` forms. |
| 2 | serious / security | `ssh -o ProxyCommand=…`, `LocalCommand` run destructive local commands past the guard (predates the spec). | Operator ruling 2026-12-08: fold into unit 1. Guard denies `ProxyCommand`, `LocalCommand`/`PermitLocalCommand`, `KnownHostsCommand`; acceptance 18. |
| 3 | serious / security | `mosh host -- <cmd>` and `et -c` run remote commands the read-only rule does not inspect. | Adopted: the guard denies `mosh` and `et` for agents; acceptance 18. |
| 4 | serious / security | Signal teardown leaves a linked device (`~/.local/share/signal-cli`), Homebrew `signal-cli`, the state folder, `/var/lib/lego`, the timer's unit files; public 8443. | Adopted (8443 already folded by the first reviewer's 9): §9 runs the phone link's `--uninstall`, the operator unlinks the device on the phone, data and packages removed, the TLS-proxy plan's Undo followed; acceptance 20. |
| 5 | serious / data integrity | The `cwd`-only comparison cannot match the 2026-11-27 copies, which `relink-sessions.py --remote` rewrote everywhere. | Adopted: comparison normalises both roots to one token; writes stay `cwd`-only; acceptance 17 gains a `--remote`-copied fixture; F15 states the corpus. |
| 6 | serious / contract | `extended-keys-format` breaks `setup-server.sh`'s 3.4 check; the cutover has no entry point. | Folded by the first reviewer's 3 (`apply --cutover` first, `%if` guard). |
| 7 | serious / state | `kill -9` leaves no recompute trigger; `claude_pid` source unnamed. | Folded by the first reviewer's 7. |
| 8 | serious / contract | Script staging, absolute paths under mosh, Mac install paths and agents unstated. | Staging folded by the first reviewer's 3; adopted: absolute server paths in `rem`'s remote part (§4), the installer writes the three launchd agents. |
| 9 | serious / contract | Removing `phone/` breaks `install.sh`; `test-phone-hooks.sh`, `policy.json`, profile deployment missing. | Mostly folded by the first reviewer's 4; adopted: `.agents/iterm/phone/**` leaves `owed.critical_paths` (§9). |
| 10 | serious / state | `breadcrumbs.md:27` and two decisions point at the superseded spec. | Fixed by the Antigravity session at 18:20 (both now cite the merged spec); this session adds its own decision entries. |
| 11 | serious / process | VS Code Remote-SSH installs a server on the live 8 GB, no-swap host at Standard stakes. | Adopted: unit 3 Operate · Critical; `free -m` before and after, telemetry off (§5, acceptance 12). |
| 12 | minor / security | Tailscale's `ts-input` accepts `tailscale0` before ufw, so the two ufw rules may do nothing and every port is open to tailnet devices. | Adopted: unit 0 reads the chains and lists tailnet devices; the ufw rules are added only when needed (§2, F14, acceptance 2). |
| 13 | minor / contract-authority | Ruling 9's refinement has no recorded wording. | Adopted: the report records the exchange. |
| 14 | minor / conformance | The loss of Chat and Code Review on the server is not stated; server `pane-run` links become dead. | Adopted: ruling 1 states it; §9 removes the server `pane-run` links and `test-pane-run-server.sh`, keeping `pane-diff`. |
| 15 | minor / data integrity | Exchange temp files, non-recursive `WatchPaths`, symlinks. | Folded by the first reviewer's 1 and 5. |
| 16 | minor / scale | Pull loop values, timeout, retention. | Loop values folded by the first reviewer's 5; adopted: `--timeout=20`, a 1 GB warning, pruning by hand (§7). The clipboard folder went with ruling 12. |
| 17 | minor / state | No lock decides the first restored tab. | Folded by the first reviewer's 6. |
| 18 | minor / data integrity | Hard-link backups grow with appends to files left in place. | Adopted: the manifest check runs right after the merge, before any server session (§8). |
| 19 | minor / contract | IPv4/IPv6 forwarding and `et` comments left in `setup-server.sh`. | Folded by the first reviewer's 9. |
| 20 | minor / operability | `-O exit` on a slow host ends VS Code's and rsync's sessions. | Folded by the first reviewer's 8 (L8). |
| 21 | minor / contract | `dev-server` deleted in units 2 and 7 and restored by unit 2's Undo. | Adopted: the profile switches in unit 2; the script goes in unit 7; unit 2's Undo restores the profile only. |
| 22 | minor / security | Agents running `put`, `move-conversations` or `apply` write to the live host unguarded. | Deferred: breadcrumb. |
| 23 | minor / structure | `setup-remote.sh` would copy `setup-server.sh`'s helpers; `ufw_allow_in` has no position. | Adopted: `server-lib.sh` shared and staged; a position argument (§2). |
| 24 | minor / docs | F19 wrong (screenshots go to `~/Documents/`); ruling 7's wording. | Adopted: F19 corrected; ruling 12 notes where screenshots go; ruling 11 settles the pinned address. |

Ambiguities: ruling 9's timed pull is the Mac pulling (no Remote Login, which ruling 9's declined options exclude); `dev-server` goes in unit 7 (finding 21).

Disprove pass: not run as a separate QA cell. Findings 1–3 were reproduced by the reviewer and 4, 9 and 24 checked by the lead; the rest were adopted as spec changes whose cost is a sentence each, so no finding was declined on unverified grounds. `HANDOFF: qa-verifier` stands for the live acceptance, which unit 0 and later units produce.

## Amendment 2026-12-09: the Exchange folder by Syncthing (ruling 14)

Artifact: the spec at sha256 `6843ac7199eb6e1b995173622d18097599ad9329c4245f2f4c48744c6ea08353` (731 lines), the amended parts and their fit with the rest. Reviewer: a fresh `reviewer` cell (Opus), 2026-12-09, contract sent verbatim. After the fold: sha256 prefix `a53cb2ce45ebc0ac`, 823 lines.

CONFORMANCE: no — the tailnet lock fails during each side's first start, section 7 left the pairing order, `apply`'s handling of the Mac's ID and `--check` before install undefined, acceptance 15 did not test the outbound lock, the earlier 1 GB bound was dropped, and Open question 1 understated the symlink risk.

| # | Severity / class | Finding | Disposition |
|---|---|---|---|
| 1 | serious / security | A fresh config listens on `0.0.0.0:22000` (TCP and QUIC), joins a relay and announces to public discovery; section 7 started each daemon before the REST calls locked it, and `generate` has no flag to prevent it (`optionsconfiguration.go`, `generate.go`). | Adopted: options written into `config.xml` after `generate` and before the first start; a failed write stops the start; options read back after it; `/rest/config/restart-required` checked. |
| 2 | serious / operability | Pairing circular; how `apply` gets the Mac's ID unstated; `--check` before install would simulate noble's 1.27.2; addresses hard-coded; "enables" should be "enables and starts". | Adopted: three-step order under "Order"; `apply` stages `exchange.env` and skips with a printed line when the Mac has no Syncthing; `--check` before install lists every step as a change; addresses from `tailscale ip -4`; "enables and starts". |
| 3 | serious / contract | Acceptance 15 checked only listeners: no config read, no established-peer check, no Mac UDP row, no `get`, `allowedNetworks`, `autoAcceptFolders`, `.DS_Store`, `cleanoutDays`, ufw, wake, login or `CLAUDE.md` rows; `MemoryPeak` had no pass condition; `lsof` lacked `-n`. | Adopted: each added; `MemoryPeak` below 448 MiB with no out-of-memory kill. |
| 4 | serious / state | The earlier review's finding 16 bound (1 GB warning) was dropped; deletes plus 30-day versions can hold two copies on a live host. | Adopted: `minDiskFree` 10 GB, a 2 GB trashcan cap, `put` warns past 1 GB (L13). |
| 5 | serious / security | Open question 1 named only a read through a planted link, not a write through one (`~/.zshrc`, a LaunchAgent: code on the Mac); `put`'s taken-name test unspecified for a dangling link; option (b) missed Write, NotebookEdit and Glob; a sweep option missing; "Accepted risk" read as settled; unit 5 not held. | Adopted: question restated with both, `put` and `get` treat a link as taken, (b) widened, sweep added as (c), heading now "Risk", unit 5 held on it. |
| 6 | serious / contract | The status line did not say whether the amendment is approved, and its list of amended parts was short. | Adopted: the amendment awaits the operator's review; the list completed. |
| 7 | serious / contract | Unit 5 installs a package source, a package and services, so its installs are Operate, whose stop is a reviewed runbook. | Adopted: row split into Build (scripts) and Operate (installs). |
| 8 | minor / contract | Acceptance 19 cannot pass for the Exchange's server half: `apply` targets `contabo-hop` alone. | Adopted: acceptance 19 covers the Mac side; `apply --host` named as a later change. |
| 9 | minor / operability | Repeated out-of-memory kills fail the unit silently; the Go runtime does not see the cap; `put` hands out paths while the peer is down. | Adopted: `GOMEMLIMIT=400MiB` in the drop-in; `put` warns when the host is disconnected. |
| 10 | minor / state | Missing states: delete-wins conflict, failed items (case clash, permission, disk), stopped folder, pending offers, unconfigured bootstrap; concession drift omitted the lost symlink refusal. | Adopted in section 7 and Lenses. |
| 11 | minor / security | With Tailscale down, the dial to `100.90.166.113` follows the default route; device-ID pinning still holds; inbound is closed (`net.inet.ip.check_interface` 1). | Accepted, stated in section 7's risk paragraph. |
| 12 | minor / operability | macOS Local Network privacy unknown for a launchd Syncthing; ports 8384/22000 unprobed on the server; keyring handling, `exchange-setup` in section 4, `test-exchange.sh` in acceptance 21, a Mac `--check`, and `get`'s host name unstated. | Adopted: runbook probes `ss -tlnp` first; keyring committed with its fingerprint; each added. Local Network privacy stays a probe for unit 5's runbook. |
| 13 | minor / docs | F21 marked observed where the research marks summary reads and unobserved behaviour; LaunchAgent claim not in F21; the Findings intro did not cover a 12-09 cell. | Adopted: F21 split by confidence, LaunchAgent added, intro widened. |
| 14 | minor / contract | "That side's `.stversions`" ambiguous; ruling 14 and L12 both claimed delete behaviour; Terms said "within seconds" for deletes. | Adopted: "receiving side's", ruling 14 points to L12, Terms gives a minute for deletes. |
| 15 | minor / scale | Rescan per-item cost missing. | Adopted: a metadata walk, one `stat` per file, hashing only changed files. |
| 16 | minor / state | Undo missed a ufw rule, `get`, the staging, the Mac links and `daemon-reload`; `decisions.md` `dev-hosts-registry` and the remote-workflow handoff still say rsync agents. | Adopted: Undo widened; the decision text corrected; the handoff is rewritten at this session's end. |
| 17 | minor / structure | The spec is 823 lines, over 300. | Accepted: a spec, read by section. |

Ambiguities: acceptance 15's `.stversions` side (settled: the receiving side); the amendment's approval (settled: it awaits the operator's review).

Disprove pass: not run as a QA cell; every finding is a spec change adopted at the cost of a sentence or a paragraph, and finding 1's defaults were read from source by the reviewer. Not obtained, left to unit 5's runbook: whether macOS Local Network privacy gates a launchd Syncthing dialling a 100.x address; whether Claude Code's Write and macOS `cp` write through a symlink (option (b) and the `put` rule assume they do); Syncthing 2.2.0's idle memory on the server.
