# Handoff: remote coding over Tailscale, mosh and tmux — transport unit in review

## Objective

Build the approved spec `docs/notes/2026-12-08-remote-workflow-spec.md`: server
tabs that never drop and echo instantly (mosh over Tailscale, plain tmux on the
development host `contabo`), one session list across the Mac and servers, an
`~/Exchange` folder kept in step by rsync, a manual conversation transfer, VS
Code Remote-SSH, and retirement of `it2ssh`, `tmux -CC`, `et` and the Signal
phone link. The spec's units, in order: 0 probes, 1 transport, 2 tmux 3.8 and
tabs (`rem`), 3 VS Code, 4 session list (`dev-sessions`), 5 Exchange, 6
conversation history, 7 retirement.

Read first, in the main checkout (all under `docs/notes/`, which git ignores):
the spec; `2026-12-08-remote-workflow-runbook.md` (each unit's runbook and
results); `2026-12-08-remote-dev-report.md` (pain points and the operator's
rulings word for word). External facts:
`.agents/knowledge/research/2026-12-08-remote-dev-landscape.md`. Review
ledgers (tracked, commit `a2cff05`): `docs/reviews/2026-12-08-remote-workflow-spec.md`
and the two source specs' ledgers beside it.

## Current state

- **Spec:** approved by the operator on 2026-12-08 ("approve"); this Claude
  session owns it ("This session takes over" — an Antigravity session that also
  edited it was stopped by the operator).
- **Unit 0 (probes):** done except step 5, the operator's look at iTerm2 ›
  Settings › General › Magic › API access over ssh for a `contabo-dev` /
  `62.171.166.213` / `vmi3124318` grant.
- **Unit 1 (transport), Mac side — done on 2026-12-08, each step approved:**
  - Tailscale connected, mesh only: `ExitNodeStatus` `null`, the Mac's public
    address unchanged (`39.34.122.128`).
  - `~/.ssh/config` has `Host contabo-ts` (100.90.166.113, `HostKeyAlias
    62.171.166.213`, `ControlMaster auto`, `ControlPath ~/.ssh/cm/%C`,
    `ControlPersist 4h`); backup `~/.ssh/config.pre-mosh-20261208`;
    `~/.ssh/cm` mode 700. The master was closed (`ssh -O exit contabo-ts`) and
    must stay closed until the guard lane lands.
  - `brew install mosh` → `mosh 1.4.0`.
- **Unit 1, repository side — workloop run `remote-u1`, both lanes submitted
  and in review, nothing on `main` yet:**
  - Lane `guard` (implementer, Opus), worktree
    `.agents/worktrees/remote-u1/guard`, branch `remote-u1/guard`, tip
    `4417a6e` (commits `44d6489`, `4417a6e`): `guard-destructive.py` refuses
    ssh forwards and tunnels (`-L -R -D -W -w`, `LocalForward`,
    `RemoteForward`, `DynamicForward`, `Tunnel`), every `-O` but `check`, the
    local-command options (`ProxyCommand`, `LocalCommand`,
    `PermitLocalCommand`, `KnownHostsCommand`), and `mosh` / `et` outright;
    reads options placed after the host; follows `xargs` and `find -exec`.
  - Lane `server` (implementer, Sonnet), worktree
    `.agents/worktrees/remote-u1/server`, branch `remote-u1/server`, tip
    `69434b3` (commits `a9c1f9e`, `e5fe207`, `b93b913`, `3ba366f`, `69434b3`):
    helpers split into `.agents/iterm/server/server-lib.sh`; new
    `setup-remote.sh` (mosh and fzf, exit-node advertisement off, ufw
    `tailscale0` rules only when `ts-input` does not already accept
    `tailscale0`); `apply` stages and runs it after `setup-server.sh`;
    offline suite `test-remote.sh`, listed in `.agents/check-all.sh`.
- **In flight in the old session:** one `reviewer` cell (Opus, hostile-review
  contract verbatim, both lanes in one round, `.agents/redden.py` on the new
  tests) and one `qa-verifier` cell (both suites, an independent `verdict()`
  pass over acceptance 18, and `setup-remote.sh --check` fed the live
  firewall output). Their reports reach only the session that dispatched them.
  If their findings are not appended below, run both again.

## Evidence

- Unit 0, from commands on 2026-12-08 (full text in the runbook):
  - Round trip: tailnet 165.4 ms average, public 147.2 ms; `tailscale ping`
    direct via `62.171.166.213:41641`. ssh login 2.99 s; over the master
    0.34 s.
  - Server firewall (operator's root read): INPUT jumps to `ts-input` first,
    and `ts-input` accepts `-i tailscale0`, so tailnet traffic passes before
    ufw; ufw `LIMIT` on 22; `etserver` on 2022; Signal proxy's
    `docker-proxy` on 8443; `signal-proxy-renew.timer` active.
  - Tailnet devices: the Mac `ileum-basor` (100.73.116.122) and the server
    `vmi3124318` (100.90.166.113) only.
  - Server history: 2,621 distinct conversation files; 2,618 in all four
    account folders at the same size; 3 only in the personal account.
  - Server packages: tmux `3.4-1ubuntu0.1`, no mosh, Tailscale 1.104.7, `et`
    installed with a boot link; `~/.tmux/resurrect` absent (continuum never
    saved); `/etc/environment` puts `/usr/local/bin` first.
  - Server accounts: `~/.claude-work` and `~/.claude-personal` both on the
    Mac's personal account; family and guest not signed in.
- Lanes, as their writers reported (rerun in review and QA):
  - Guard: `python3 .agents/test-guard-destructive.py` and
    `python3 .agents/test-guard-publish.py` both `ALL PASS`; the new rows fail
    against the guard at `a2cff05`; pyright in standard mode 0 errors at
    `4417a6e` (7 at `44d6489`).
  - Server: `test-remote.sh` "remote tests passed"; `test.sh` "server tests
    passed" before `69434b3` (not rerun after that brace-and-directive
    commit); 8 planted reversals each fail the suite; `setup-server.sh` 800 →
    664 lines.

## Decisions

- The operator's 13 rulings are listed in the spec's "Rulings" section and
  quoted in the report's "Open decisions". The ones that steer the next steps:
  mosh plus plain tmux; tailnet only for daily use with public port 22 kept as
  the rescue route; development stays on `openclawops`; Exchange by rsync
  (push on change, pull every 30 s, no deletes); conversations moved by hand
  about every two weeks; a host registry for more servers later; the server
  address pinned (MagicDNS stays off on the Mac); no special screenshot
  handling; the older ssh-guard gap folded into unit 1.
- Recorded in `.agents/decisions.md` (ignored by git): `exchange-folder-by-rsync`,
  `conversations-moved-by-hand`, `dev-hosts-registry`,
  `cross-machine-session-list`; `server-tabs-through-ssh-integration` and
  `phone-link-through-signal` already cite the merged spec.
- Lead defaults L1–L8 in the spec's "Decisions (lead defaults)" table.

## Limitations

- The server lane's commit subjects do not follow `.agents/playbooks/commits.md`
  (`type(scope): what changed`); reword them before landing (the branch is
  unpushed and unintegrated).
- `setup-remote.sh` reads only IPv4 `iptables`, and the shape of
  `tailscale debug prefs` (`AdvertiseRoutes`) is modelled, not read live.
- The guard does not cover `autossh`, options set in an ssh config file
  (outside the scope of decision `ssh-remote-read-only-allowlist`), or
  `-o ControlMaster` given on the command line.
- Decision `ssh-remote-read-only-allowlist` does not yet describe the new
  refusals; update it when the guard lane lands.
- Open breadcrumb: `put`, `move-conversations` and `apply` write to the live
  host past the guards (review finding 22).

## Remaining gates

1. Review and QA of both lanes, the disprove pass on blocking or serious
   inspection findings, each finding dispositioned in a ledger
   `docs/reviews/2026-12-08-remote-u1.md`, then `.agents/workloop.py
   integrate` and `land` for run `remote-u1` (lead).
2. Unit 1 step 3 (operator): `! .agents/iterm/server/apply --check`, then
   `! .agents/iterm/server/apply`, then `--check` again showing no change.
3. Unit 1 step 4, the gate (operator): one mosh tab survives a 10-minute lid
   close with a Claude turn running (runbook, unit 1 step 4). A failure goes
   back to the operator before anything else is built on mosh.
4. Unit 0 step 5 (operator): the iTerm2 grant look.
5. Every later Operate unit's runbook is reviewed by the operator before it
   runs; the tmux 3.8 switchover runs at a moment the operator picks; the
   operator unlinks the Signal device on the phone (unit 7) and signs in the
   server accounts.

## Next action

In a fresh session in the colloid-swarm checkout: state `Workflow: Build ·
Stakes: Critical`, load `workflow-build`, and run
`.agents/workloop.py status remote-u1`. If no review findings are appended
below this line, dispatch again, in one message: one `reviewer` cell (Opus)
with `.agents/playbooks/hostile-review.md`'s contract verbatim over
`git -C .agents/worktrees/remote-u1/guard diff a2cff05..4417a6e` and
`git -C .agents/worktrees/remote-u1/server diff a2cff05..69434b3` (briefs in
each worktree's `.workloop/BRIEF-reviewer.md`), and one `qa-verifier` cell
reproducing the lanes' suites, spec acceptance 18 through `verdict()`, and
`setup-remote.sh --check` against the live firewall text in the runbook's unit
0 step 4 result. Disposition every finding, send fixes to the lane writers,
reword the server lane's commit subjects, land the run, then give the operator
the two `apply` commands. No authorization is pending for that review work;
`apply` and every server change need the operator.

## Appended: QA result (2026-12-08, from the old session)

The `qa-verifier` cell passed all five items; no failures:
1. Guard worktree: `test-guard-destructive.py` and `test-guard-publish.py`
   both `ALL PASS`.
2. `verdict()` loaded with `python3 -I`: all 11 required refusals non-None
   (including `ssh -O exit contabo-ts`, `mosh contabo-ts -- ls`,
   `ssh contabo-ts -R 9000:localhost:22 true`, `xargs ssh -D 1080 …`); all 4
   required allows None (`ssh -O check`, `ssh contabo-ts cat /etc/os-release`,
   `ssh -G`, `ssh -J contabo-hop mail cat /etc/hostname`).
3. Server worktree: `test-remote.sh` "remote tests passed"; `test.sh` "server
   tests passed", exit 0, 0 FAIL lines (at `69434b3`).
4. `setup-remote.sh --check` fed the live firewall text: "INPUT jumps to
   ts-input before ufw's chains and ts-input accepts tailscale0 … no ufw rule
   is added"; 2 changes (install mosh fzf; exit-node advertisement off); no
   state-changing call.
5. `bash -n` clean; `shellcheck -S warning` exit 1 with three SC2034 warnings
   (`prog`, `home` read only by `server-lib.sh`). Sent back to the server lane
   writer, with the commit-subject rewording; the lane's tip moves when it
   resubmits.

The code review (`reviewer` cell) had not reported when this was appended.
