# Hostile plan and runbook review: Unit 5 (Exchange via Syncthing)

Artifacts: `docs/notes/2026-12-14-remote-u5-plan.md` and Unit 5 section of `docs/notes/2026-12-08-remote-workflow-runbook.md`.
Date: 2026-12-14. Stakes: Critical.
Reviewer: `reviewer` cell (hostile-review contract verbatim).

CONFORMANCE (initial draft): no — 3 blocking, 5 serious, 5 minor. All 13 findings adopted and folded into the plan and runbook.

## Dispositions

1. **[blocking / contract] Unverified Syncthing v2.2.0 trashcan size-cap schema** — **adopt**: verified v2.2.0 schema (`versioning: {"type": "trashcan", "params": {"cleanoutDays": "30", "maxSize": "2147483648"}}` — bytes, string-valued map); recorded in plan F7, Design, and Runbook with mandatory REST readback assertion.
2. **[blocking / security] Silent apt downgrade to Ubuntu noble's Syncthing 1.27.2 on partial rerun** — **adopt**: gate `apt-get update` and `install_held` on `apt-cache policy syncthing` showing a `2.*` candidate from `apt.syncthing.net`.
3. **[blocking / security] `exchange-sweep` directory-symlink traversal, stale `since` on restart, and unbounded log/walks** — **adopt**: specify `O_NOFOLLOW` + `dir_fd` (`os.scandir` + `os.unlink(..., dir_fd=fd)`) for both file and directory symlinks including `.stversions`, `since=0` + `X-Api-Key` reload on reconnect/restart, one sweep per poll batch, 256 KB log cap, and explicit loop bounds.
4. **[serious / contract] `.agents/lint-suite.py` forbids duplicating `check-all.sh` entries in `.github/workflows/ci.yml` and requires `.agents/check-schedule.json`** — **adopt**: wire `test-exchange.sh` into `.agents/check-all.sh` (`# colloid-only`) and `.agents/check-schedule.json`, leaving `ci.yml` untouched.
5. **[serious / state] Daemon stopped-vs-running config reconciliation, `restart-required`, and `announceLANAddresses=false`** — **adopt**: defined full state machine (patch `config.xml` when stopped, `PATCH /rest/config/options` when running, restart once if `requiresRestart: true`, always read back) and added `announceLANAddresses=false`.
6. **[serious / contract] `apply` Tailscale binary path, test overrides, host selection, and non-`source` `exchange.env` parsing** — **adopt**: use `/Applications/Tailscale.app/Contents/MacOS/Tailscale` + `APPLY_*` overrides, check `$syncthing_home/cert.pem`, strict regex validation + non-`source` key=value parsing in `setup-exchange.sh`, and chain inside `{ ...; }`.
7. **[serious / authority] `put`/`get` TOCTOU symlink race, suffix placement, peer device lookup, and missing `exchange-host`** — **adopt**: atomic `O_CREAT|O_EXCL|O_NOFOLLOW`, suffix before last `.` (`a-2.txt`), peer lookup via `GET /rest/config/folders/exchange-<host>`, and loud failure on missing `~/.config/exchange-host`.
8. **[serious / contract] Incomplete Spec Acceptance 15 coverage in Plan Acceptance and Runbook Step 5** — **adopt**: added all Spec Acceptance 15 checks (UDP absence, discovery empty, `.sync-conflict-`, FIFO skip, `.DS_Store`, `put` symlink refusal/disconnected warning, `get` round-trip, lid-close/logout/24h `MemoryPeak`).
9. **[minor / authority] Systemd drop-in `UMask=0027` relaxed upstream `UMask=7027` and omitted `[Unit]`/`[Service]` headers** — **adopt**: kept `UMask=7027` and separated `[Unit]` and `[Service]`.
10. **[minor / operability] Step 1 and Step 2 Undo blocks incomplete** — **adopt**: aligned both Undo blocks with Spec Undo.
11. **[minor / contract] `tests/run.sh:200-201` exact `~/.local/bin` list update omitted** — **adopt**: added to Plan Mac lane item 5.
12. **[minor / contract] Undocumented departure: `brew install syncthing` in Runbook Step 1 vs. inside `exchange-setup`** — **adopt**: documented intentional departure in `Build vs. adopt` and Runbook Step 1.
13. **[minor / contract] Inaccurate line citation in F4 (`setup-remote.sh:74-87` → `122-128`)** — **adopt**: corrected F4.
