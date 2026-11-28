# Review: device-policy account cases skip off macOS

Covers: bff0362..aa40d89

CI's "Device policy kit" step failed four account-limit cases on its Linux
runner from run 46020949942 (2026-11-27) on. Root cause:
`.agents/claude/device/policy-helper.sh` reads the signed-in email with
`/usr/bin/plutil`, which exists only on macOS, and the kit installs only on
macOS. Proximate cause: with no `plutil` the email is empty, the helper serves
the shared policy, and the cases expecting an account's payload fail. The lead
reproduced the four failures in a `python:3-slim` container. The operator chose
to skip the cases off macOS; a macOS CI job and a portable helper were declined.

Round 1, by a Sonnet `reviewer` cell with the reviewer contract, which ran the
test on the Mac (31 `ok`) and in the container (22 `ok`, one `skip` line).
Verdict: `CONFORMANCE: yes`, 2 `P2`, no `P0` or `P1`. The skip covers exactly the
nine cases whose result depends on reading the email, negative cases included,
since they would pass without testing anything on Linux.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P2 | The skip keys on `/usr/bin/plutil` being missing, so a Mac with a broken `plutil` would skip instead of failing | adopted: the skip keys on `uname -s` not being `Darwin` |
| 2 | P2 | The final verdict line does not say cases were skipped | adopted: `ALL PASS (9 skipped)` |

After the fixes: the Mac runs 31 cases and exits 0; the container exits 0 with
`ALL PASS (9 skipped)`.
