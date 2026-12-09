# Handoff: remote coding over Tailscale, mosh and tmux — transport unit landed, the server steps wait on the operator

## Objective

Build the approved spec `docs/notes/2026-12-08-remote-workflow-spec.md`:
server tabs that never drop and echo at once (mosh over Tailscale, plain tmux
on the development host `contabo`), one session list across the Mac and
servers, an `~/Exchange` folder kept in step by Syncthing, a manual
conversation transfer, VS Code Remote-SSH, and retirement of `it2ssh`,
`tmux -CC`, `et` and the Signal phone link. The spec's units, in order: 0
probes, 1 transport, 2 tmux 3.8 and tabs (`rem`), 3 VS Code, 4 session list
(`dev-sessions`), 5 Exchange, 6 conversation history, 7 retirement.

Read first, in the main checkout (all under `docs/notes/`, which git ignores):
the spec; `2026-12-08-remote-workflow-runbook.md` (each unit's runbook and
results); `2026-12-08-remote-dev-report.md` (pain points and the operator's
first rulings word for word). External facts:
`.agents/knowledge/research/2026-12-08-remote-dev-landscape.md` and
`.agents/knowledge/research/2026-12-09-syncthing-over-tailscale.md`. Review
ledgers (tracked): `docs/reviews/2026-12-08-remote-workflow-spec.md` (the
merged spec's round and the 2026-12-09 amendment) and
`docs/reviews/2026-12-08-remote-u1.md` (the transport unit's three rounds).

## Current state

- **Spec:** approved 2026-12-08 ("approve"); amended 2026-12-09 for the
  Exchange folder by Syncthing (rulings 14–16) and approved ("Approve as
  written"). The amendment had one hostile review; its 17 findings are folded.
  No open questions.
- **Unit 0 (probes):** done except step 5, the operator's look at iTerm2 ›
  Settings › General › Magic › API access for a `contabo-dev` /
  `62.171.166.213` / `vmi3124318` grant.
- **Unit 1, Mac side:** done. Tailscale connected, mesh only; `Host contabo-ts`
  with a shared connection (backup `~/.ssh/config.pre-mosh-20261208`);
  `mosh 1.4.0`. Step 1b, applied 2026-12-09 on the operator's review: a
  `Match exec` block on `CLAUDECODE=1` at the top of `~/.ssh/config` makes ssh
  from a Claude session start no master and drop forwards (backup
  `~/.ssh/config.pre-agent-limits-20261209`). The operator's own check of it in
  an iTerm2 tab is owed.
- **Unit 1, repository side:** workloop run `remote-u1` landed on `main` at
  `99e8190` (lane `guard` at `6f1d37e`, lane `server` at `4209ce7`); the demo
  showcase was re-embedded after it (`46839a7`). The ssh guard now accepts only
  14 `-o` keywords, read as ssh reads them; refuses forwards, `-O` other than
  `check`, `-M`, `-S`, `-F` files and `-I`; refuses `mosh`, `et` and `sftp`;
  checks the ssh options `scp` and `rsync -e`/`RSYNC_RSH` pass on; and refuses
  rsync's and scp's deleting and program-running options. `setup-remote.sh`
  installs mosh and fzf, turns the exit-node advertisement off, and adds no ufw
  rule on contabo, whose `ts-input` chain already accepts `tailscale0`.
- **Unit 1, server:** step 3 done 2026-12-09 by the operator. `apply` made 18
  changes (16 `setup-server.sh` drift items, then mosh and fzf installed and
  the exit-node advertisement turned off, no ufw rule); the second
  `apply --check` printed no change for either script.
- **Unit 1, gate:** step 4 (the lid close) not run; it is the operator's.
- **Units 2–7:** not started. Unit 5 is redesigned for Syncthing (section 7):
  options written into `config.xml` before the first start, a three-step
  pairing, a symlink sweep on the Mac (`exchange-sweep`), trash for 30 days,
  `minDiskFree` 10 GB.

## Evidence

- Review rounds on `remote-u1` (ledger `docs/reviews/2026-12-08-remote-u1.md`):
  round 1 found a blocking CI listing gap and control-word bypasses; round 2
  found ssh option spellings ssh accepts and the guard missed; round 3 found
  sftp's command channel, rsync's own options and environment variables. After
  three rounds of one shape the operator ruled "Honest scope + ssh config".
- QA passed at each tip; the last run (guard `6f1d37e`) passed both guard
  suites, 13 refusals and 14 allows through `verdict()`, and the hook end to
  end (exit 2 and exit 0). `redden.py` reddened the guard test and the server
  `test.sh` at their final tips; a planted reversal of the JSON-check fix made
  `test-remote.sh` fail 4 rows.
- `workloop.py integrate` and `land` ran the run's verify on `main`'s tip: the
  guard suite, `test.sh` and `test-remote.sh` passed.
- The full suite (`.agents/suite.sh`) on `99e8190` failed only
  `demo/check-inventory.py` (stale showcase panels); `demo/embed-src.py` fixed
  it at `46839a7`, where the suite printed "all checks passed".
- Pushed on the operator's approval ("merge and push", then "Push all of
  main"): origin `main` moved `4b9e7f1..46839a7`. The leak gate first refused
  five unclassified machine names (new folders under `~/Projects`); four went
  into `~/.config/colloid/satellites.txt` as private names, and one generic
  acronym into `port.json`'s `own` list on the operator's ruling (backups
  `*.pre-new-names-20261209` beside each). Another session's
  `ca8d160` (a build-vs-adopt review ledger) came after the suite run and was
  left for that session to push. CI run 48260112319 checks the pushed commit.

## Decisions

- The spec's rulings 1–16 and lead defaults L1–L8, L10–L13 (spec "Rulings" and
  "Decisions (lead defaults)").
- In `.agents/decisions.md` (ignored by git): `exchange-folder-by-syncthing`
  (replaces `exchange-folder-by-rsync`), `ssh-remote-read-only-allowlist`
  (now names the ssh-call refusals), `conversations-moved-by-hand`,
  `dev-hosts-registry`, `cross-machine-session-list`.
- Debt `ssh-guard-honest-scope` in `.agents/debt-log.md`: environment
  variables ssh and rsync read, and ssh flag letters, stay unmodelled.

## Limitations

- `apply` drops `setup-remote.sh`'s plan without a line when `setup-server.sh`
  reports a problem (breadcrumb "Server setup minor findings"); a `--check`
  with no transport section means it did.
- `apply`, `put` and `move-conversations` write to the live host past the
  guards (breadcrumb).
- `test-guard-publish.py` hangs with the real `HOME`; run it with a scratch
  `HOME` and `GIT_CONFIG_GLOBAL=/dev/null` (breadcrumb).
- Unit 5 depends on Syncthing facts not yet observed: the event API the sweep
  reads, the `syncthing cli` flag names, macOS Local Network privacy for a
  launchd Syncthing, idle memory on the server (spec F21 and section 7; the
  knowledge entry's "Not obtained").

## Remaining gates

1. Unit 1 step 4, the gate (operator): one mosh tab survives a 10-minute lid
   close with a Claude turn running (runbook). A failure goes back to the
   operator before anything else is built on mosh.
2. Unit 1 step 1b's iTerm2 check and unit 0 step 5's grant look (operator).
3. Every later Operate unit's runbook is reviewed by the operator before it
   runs; the tmux 3.8 switchover runs at a moment the operator picks; the
   operator unlinks the Signal device on the phone (unit 7) and signs in the
   server accounts.

## Next action

In a fresh session in the colloid-swarm checkout, once the operator reports
unit 1's gate: state `Workflow: Operate · Stakes: Critical`, load
`workflow-operate`, read the spec's section 3 and units table, and write unit
2's runbook (tmux 3.8 built in a container, the server `tmux.conf`,
`tmux-project-picker`, `tmux-claude-status`, `rem`, the Dev server profile)
into the runbook file for the operator's review. Units 3, 4 and 5 may start in
parallel with unit 2 once the gate passes; unit 5's runbook first probes the
Syncthing facts listed under Limitations.
