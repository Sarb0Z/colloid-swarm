# Code review: workloop run `foldback-1211` (one lane)

Contract: `.agents/playbooks/hostile-review.md`. Plan: a local, ignored plan
note of 2026-12-11 (lane 0): fold a satellite's general post-edit fixes into
the carrier, and make the device policy ask before `ArtifactData`.

## Round 1 (2026-12-11)

Covers: 2d44288..6ad54fe (foldback)

Reviewer: one Claude `reviewer` cell on opus reading the lane and its
boundaries (every reader of `permissions.ask`, every caller of the changed
hook paths). Conformance: yes. Effects: none. No blocking, five serious, five
minor. The findings are condensed by the lead.

`redden.py 2d44288`: `reddened` for `test-device-policy.sh`,
`test-opencode.sh` and `test-post-edit-check.sh`; `still passes (changed
file)` for `test-hook-lookup.sh`; `inconclusive` for `test-guard-publish.py`
(timed out after 300 s).

Disprove pass: finding 2 was checked by the lead directly: the installed
Claude Code 2.1.341 binary names `ArtifactComments` as a tool ("Comments and
watches are in ArtifactComments"), and neither `permissions.ask` nor the
installed policy names it. Findings 4 and 5 are confirmed by the firing rows
their fixes add, each shown to fail on the unfixed hook.

### Findings and dispositions

1. [serious] The device-policy builder, its installer and its test ship in the
   kit, but the machine-wide policy is built from this repository alone
   (decision `host-defaults-ruled`). A repository whose ask list
   pre-approves `Artifact` fails `build.py`'s `REQUIRED_ASK` and the two
   asserting tests, and its own installer would replace the machine policy
   with one that does not gate `Artifact`. Disposition: escalated; the
   operator ruled "Stop exporting it". The device builder, its installer and
   its test leave the export, and every exported line naming them is fenced
   as carrier-only.
2. [serious] `ArtifactComments` reads, replies to and resolves comment
   threads on a published page, and nothing asks before it. Disposition:
   escalated; the operator ruled "no just turn it off". The device policy
   denies `ArtifactComments` machine-wide.
3. [serious] The installed machine policy still lacks `ArtifactData` until
   the operator runs `.agents/claude/install-device-policy.sh`.
   Disposition: adopted as an open gate in the lead's report.
4. [serious] `post-edit-check.sh:507`: a crash of `tool-errors.py pyright`
   after a final `&&` ends the hook under `set -e`, dropping every issue
   collected so far; the gate reads as a pass. Disposition: adopted. One
   wrapper captures each parser's exit status and stderr, used by both
   `tool-errors.py` calls, with a firing row for the pyright path. Finding 7
   (parser stderr read as an ESLint error) folds into the same wrapper.
5. [serious] `post-edit-check.sh:432`: ESLint exiting non-zero with a report
   the parser cannot read yields no issue, so an edit with lint errors
   passes. Disposition: adopted. A non-zero ESLint exit whose report names no
   error is itself reported, with a firing row.
6. [minor] `test-guard-publish.py`'s `ArtifactData` assert has no execution
   proof that it fails on the old settings. Disposition: adopted; QA runs it
   against `2d44288`'s `settings.json`.
7. [minor] Parser stderr merges into the ESLint issue text. Disposition:
   adopted with finding 4.
8. [minor] `test-opencode.sh:67-68` cannot fail on a renderer change; it
   reddens only because the old renderer exits first. Disposition: adopted;
   the row asserts `permission_rules` returns no rule for `ArtifactData`.
9. [minor] `test-hook-lookup.sh:262-264` skips the Kimi file silently when
   `.kimi/` exists but its example file is gone. Disposition: adopted; the
   optional entry is keyed on the `.kimi` directory.
10. [minor] `post-edit-check.sh` (686 lines) and its test (874 lines) are
    over the size threshold. Disposition: deferred; breadcrumb.

Added from a satellite sync's verification the same day: `test-audit-keys-guard.sh`
copies `.kimi/hooks/adapter.sh` unconditionally, so it fails in every
repository that dropped Kimi. Disposition: adopted; the Kimi copy and probes
run only where `.kimi/` exists, as `test-hook-lookup.sh` now does.

### Fixes folded in, read again

Covers: 6ad54fe..0561d58 (foldback)

Reviewer: a second Claude `reviewer` cell on opus over the fix commits and
the two ruled changes, with `redden.py 6ad54fe`. Conformance: yes; every
adopted disposition above is carried out. No blocking or serious finding; ten
minor. `export/merge-kit.py` deletes a satellite's unedited copy of a file the
new kit dropped and reports a conflict for an edited one (`decide()`), so the
device-kit removal reaches each satellite at its next merge.

QA beside it (recorded on the run): a `qa-verifier` on a fresh clone of
`1cf5dcc` passed all six A13 items, including `test-guard-publish.py` failing
on `2d44288`'s `settings.json` ("permissions.ask gates the Artifact and
ArtifactData tools").

1. [minor] The `deny` assert ran only in the account-limit cases, which skip
   off macOS. Adopted in `0561d58`: the shared payload check asserts it; with
   `DEVICE_DENY` emptied it prints "the payload does not deny
   ArtifactComments".
2. [minor] `redden.py` cannot redden `test-export.sh`, which exports from a
   clone of the committed tree. Adopted: the new `test-export.sh`, committed
   onto `6ad54fe` in a throwaway worktree, fails with "export retained
   .agents/claude/device".
3. [minor] Neither ruling had a decision entry; the README's device section
   did not name the deny. Adopted: two local decision entries, and `0561d58`
   adds the README sentence.
4. [minor] Round 1's finding 10 breadcrumb was missing. Adopted: filed.
5. [minor] An exported README sentence lost its antecedent. Adopted in
   `0561d58`.
6. [minor] `test-export.sh` parses the check list a third way. Deferred:
   breadcrumb.
7. [minor] The fixer comment headed the parser wrapper. Adopted in `0561d58`.
8. [minor] A failed `mktemp` in `parse_report` ends the hook silently.
   Deferred: breadcrumb.
9. [minor] The ESLint no-error note pastes ESLint's whole first line.
   Deferred: breadcrumb.
10. [minor] Touched files over 300 lines. Deferred with round 1's finding 10.
