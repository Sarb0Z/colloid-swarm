# Hostile review: remote development spec (this session's draft)

Artifact: `docs/notes/2026-12-08-remote-dev-spec.md`, sha256
`d2cb875a3a19b9d9b4fea265fbc1ca57173267aebfab94265a65f71a8e983522` (not
committed; `docs/notes/` is ignored).
Reviewer: a fresh `reviewer` cell (Opus), 2026-12-08, under
`.agents/playbooks/hostile-review.md`. A separate read-only cell re-checked the
findings table (two ssh connections).

## Round 1

Verdict: `CONFORMANCE: no` — 1 blocking, 9 serious, 9 minor findings, 2
ambiguities. The blocking finding and one serious finding went to the operator;
the rest are adopted in the merged spec,
`docs/notes/2026-12-08-remote-workflow-spec.md`. The lead checked two findings
directly: `/etc/environment` on the server puts `/usr/local/bin` first
(finding 2), and `.agents/relink-sessions.py` lines 127–146 rewrite every path
occurrence with `errors="ignore"` (finding 5). Finding 3 was reproduced by the
reviewer in-process.

| # | Severity / class | Finding | Disposition |
|---|---|---|---|
| 1 | blocking / contract-authority | A second spec from the same day, already written into `.agents/decisions.md`, conflicts with this one. | Escalated. Operator: "Merge into one new spec". Both specs are superseded by the merged spec. |
| 2 | serious / state | tmux 3.8 in `/usr/local` shadows `/usr/bin/tmux` for the 3.4 server's callers. | Adopted, redesigned: one cutover at a moment the operator picks; no side-by-side servers (merged §3, acceptance 9). |
| 3 | serious / security | With a persistent master, `ssh -O forward` opens a tunnel the guard allows. | Adopted: the guard denies `-O` except `check`, `exit`, `stop`, with a firing test, in the same unit as the master (merged §2, acceptance 18). |
| 4 | serious / data integrity | The server history merge has no union rule, no live-session precondition, no conservation check, and a lossy undo. | Adopted: precondition, hard-link backup with a sha256 manifest, identical/prefix/diverged rule, rename-into-place writes, acceptance 16, undo that keeps the union (merged §8). |
| 5 | serious / data integrity | The prefix rule cannot hold across machines with whole-text path rewriting, and Mac files are replaced without backup. | Adopted: only `cwd` values are rewritten, as bytes; the receiver's raw file is compared with the sender's rewritten file; replaced files are backed up; round-trip acceptance 17 (merged §8). |
| 6 | serious / contract | The session registry has no account field; links make files appear four times; no process tree is collected. | Adopted: account from the process environment, deduplication by real path, `~/.claude` excluded, `ps -eo pid=,ppid=,lstart=` (merged §6). |
| 7 | serious / operability | Restoring several tabs at once trips ufw's `limit` on 22, which also counts tailnet logins. | Adopted: `22/tcp` allowed on `tailscale0` above the `limit` rule; restored tabs wait on one master; acceptance 4 restores six tabs (merged §2). |
| 8 | serious / operability | `apply` would reinstall `et` and fail on port 2022; the `it2` hooks stay. | Adopted from the other spec's review: section 3 and the 2022 check removed, the `$legacy` spelling added (merged §3, §9, acceptance 8, 20). |
| 9 | serious / conformance | The spec declined server-side fetching of Mac files itself instead of asking. | Escalated. Operator: "let's have an Exchange directory that runs on rsync on a cron something like that" (merged §7). |
| 10 | serious / process | Units that run `apply` or write on the live host were marked Standard. | Adopted: units 5 and 6 Critical; server parts Operate · Critical (merged Units). |
| 11 | minor / state | Orphaned mosh-servers keep tmux clients for seven days. | Adopted in part: the timeout is three days. Ending a restored tab's previous mosh-server by pid is left to the build. |
| 12 | minor / operability | The watch loop's values, state, wake and focus behaviour are unstated. | Adopted (merged §6, acceptance 14). |
| 13 | minor / structure | `dev.conf` makes a third tmux config with misfiring lines. | Adopted, moot after finding 2: one server config; the `agent.sock` block goes. |
| 14 | minor / data integrity, security | `put` overwrites names, writes the clipboard before the sync, uses tilde paths; the sync opens a write channel. | Adopted: suffixes, an immediate push before the clipboard, absolute paths, execute bits stripped, the risk stated (merged §7). Mutagen replaced by rsync per the operator. |
| 15 | minor / operability | Undo lists are incomplete; shipped settings are defaults only. | Adopted: undo completed per unit; the two settings are forced. |
| 16 | minor / conformance | The pinned address departs from "by its Tailscale name" without a flag; no exit-node check. | Adopted: an open question to the operator; acceptance 1 and 2. |
| 17 | minor / contract | No profile generator exists in `install.sh`. | Adopted: one hand-written profile until a second host (YAGNI). |
| 18 | minor / structure | `setup-server.sh` (800) and `test.sh` (1,014) are over 300 lines. | Adopted: new server steps go into `setup-remote.sh`. |
| 19 | minor / state | Retirement could precede the alert path. | Adopted: retirement depends on units 2 and 4. |

Ambiguities: both settled — which rulings govern (all of both sessions', by the
merge ruling), and whether backups move or copy (a hard-link copy).

Fact-check corrections folded into the merged findings: the round trip varies
(140–218 ms); the server's work account lives in `~/.claude-work`; `waitingFor`
appears only while waiting; "works one way" and "no server install" were
inferences.
