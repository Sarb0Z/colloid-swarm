# Review: iTerm and server tests skip off macOS

Covers: 612c0f3..99c00fa

CI's "Scaffold suites" job had never passed; each failing step hid the next.
With device policy fixed, "iTerm2 panes" failed. A helper reproduced every
remaining failure in an `ubuntu:latest` container (uutils coreutils, as on the
runner): pane-run's suites stand in for a session with a link to `/bin/sleep`
named `claude`, which uutils refuses; pane-run's tab path and prompt-catalog
need macOS's `defaults`; one phone-link case gets a connection reset where
macOS gives end of file; `apply-proxy` packs with macOS tar's
`--no-mac-metadata`; and `lego.sh` names its put-aside folder by the second.
The operator chose to skip these off macOS with named lines and no product
change; portable fixes and test-only fixes were declined.

Round 1, on `7257f60`, by a Sonnet `reviewer` cell with the reviewer contract,
which ran the suites on the Mac, in `ubuntu:latest` and in `debian:stable`.
Verdict: `CONFORMANCE: no`, 2 `P1` and 3 `P2`, no `P0`.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | The phone-link skip prints nothing: `test-phone-hooks.sh` shows one line of unittest's summary and drops `OK (skipped=1)` | adopted: the skipped count is printed as a `skip` line |
| 2 | P1 | `test-pane-run-server.sh` tests pane-run's Linux path and passes on GNU coreutils, yet skipped on every Linux with a reason that is false for it | adopted: it skips only where a probe shows a link to `/bin/sleep` named `claude` fails to run, with a line naming that cause |
| 3 | P2 | The 50 h certificate row is skipped though it never reaches the colliding `mkdir` | adopted: only the switch's three rows skip |
| 4 | P2 | The per-second collision is timing, not platform: a fast Mac can still hit it | accepted as the operator's choice; recorded as debt `lego-aside-per-second` |
| 5 | P2 | The new blocks' bodies are not indented | adopted for the switch block |

After the fixes: the Mac runs every suite with no skip; `ubuntu:latest` passes
with seven named skip lines, and `server/test.sh` passes there; `debian:stable`
passes and runs `test-pane-run-server.sh`.
