#!/usr/bin/env bash
# The scaffold's whole check list, run from the repository root. `suite.sh`
# runs this as the repository's `owed.suite`. To run one surface, copy its line
# out of the list.
#
# The list is the heaviest check first, by the 2026-11-28 timing table. The
# export strips every `# colloid-only` block, so the colloid-only checks sit in
# blocks placed by weight among the rest. run-checks.py reads the list below,
# starts the checks in that order several at a time, and keeps going after a
# failure, so a single run names every failure; a check whose script this
# repository does not carry is skipped and named. `-j N` sets how many run at
# once; `.agents/check-schedule.json` names the checks that run alone.
# `--annotations`, which only CI's check step passes, ends the run with GitHub
# annotations and a step summary.
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR
cd "$(dirname "${BASH_SOURCE[0]}")/.."

checks() {
  cat <<'LIST'
python3 .agents/test-guard-publish.py
python3 .agents/test-push-check.py
.agents/test-workloop.sh
.agents/test-session-end.sh
# colloid-only
.agents/iterm/server/test.sh
.agents/iterm/server/test-remote.sh
.agents/iterm/server/test-exchange.sh
.agents/iterm/server/test-tmux-tools.sh
.agents/iterm/server/test-merge-history.sh
.agents/iterm/tests/run.sh
.agents/iterm/tests/test-shortcuts.sh
# /colloid-only
.agents/test-session-start.sh
.agents/test-scrapling-launcher.sh
.agents/test-parallel-writers.sh
.agents/test-session-wrap.sh
.agents/test-post-edit-check.sh
.agents/test-provision.sh
.agents/test-teardown-gate.sh
.agents/test-task-readouts.sh
.agents/test-qa-fingerprint.sh
.agents/test-suite-runner.sh
.agents/skills/seo-geo-growth-audit/scripts/test-quick-audit.sh
.agents/skills/seo-geo-growth-audit/scripts/test-collect.sh
.agents/skills/seo-geo-growth-audit/scripts/test-engine.sh
.agents/test-workloop-inbox.sh
# colloid-only
.agents/test-export.sh
python3 scripts/paper-fetch/test-papers.py
.agents/test-leak-gate.sh
.agents/test-stack-packs.sh
.agents/test-export-servers.sh
.agents/test-showcase.sh
python3 .agents/eval/test-cell-time.py
python3 .agents/eval/test-time-in-tests.py
python3 .agents/lint-suite.py
python3 demo/check-inventory.py
# /colloid-only
python3 .agents/test-workflow-guard.py
python3 .agents/test-lint-contract.py
python3 .agents/lint-contract.py
.agents/test-scrapling-proxy.sh
.agents/test-owed.sh
.agents/test-worktree-sessions.sh
.agents/test-hook-lookup.sh
.agents/test-iterm-attention.sh
.agents/test-access.sh
.agents/test-keychain-notice.sh
.agents/test-mods.sh
.agents/test-stop-investigate.sh
.agents/test-provenance-gate.sh
.agents/test-proxy-file-guard.sh
.agents/test-audit-keys-guard.sh
.agents/test-heldout-data-guard.sh
.agents/test-worktree-provision.sh
.agents/test-product-folder.sh
.agents/test-statusline.sh
.agents/test-sources-ledger.sh
.agents/test-agent-deaths.sh
.agents/test-mcp.sh
.agents/test-commit-nudge.sh
.agents/test-fanout-record.sh
.agents/test-agent-rates.sh
.agents/test-readout.sh
.agents/test-revert-check.sh
python3 .agents/test-hosted-scripts.py
.agents/test-ui-gate.sh
# colloid-only
.agents/test-device-policy.sh
# /colloid-only
.agents/test-workloop-authority.sh
.agents/test-agent-waits.sh
python3 .agents/test-lsp.py
python3 .agents/test-guard-destructive.py
python3 .agents/test-save-reply.py
.agents/test-protected-warn.sh
.agents/test-quarantine.sh
python3 .agents/test-run-annotations.py
python3 .agents/test-tests-policy.py
python3 .agents/test-browser-sync.py
.agents/test-style-inject.sh
.agents/test-permissions.sh
python3 .agents/test-preapproved.py
python3 .agents/test-redden.py
python3 .agents/test-wait-gate.py
.agents/test-untrusted-content.sh
.agents/test-command-time.sh
.agents/test-stall-watch.sh
.agents/test-python-floor.sh
.agents/test-review-contract.sh
python3 .agents/skills/research-claims/scripts/test-claims.py
.agents/test-lint-skills.sh
.agents/lint-skills.sh
.agents/test-agy.sh
python3 .agents/test-rule-frontmatter.py
python3 .agents/test-sources-matcher.py
python3 .agents/test-relink-sessions.py
python3 .agents/test-proxy-names.py
.agents/skills/seo-geo-growth-audit/scripts/test-site-tools.sh
.agents/skills/seo-geo-growth-audit/scripts/test-probes.sh
.agents/skills/seo-geo-growth-audit/scripts/test-gsc.sh
.agents/skills/seo-geo-growth-audit/scripts/test-coverage.sh
.agents/skills/app-store-audit/scripts/test-store-listing.sh
.agents/skills/acquisition-audit/scripts/test-surfaces.sh
.agents/skills/acquisition-audit/scripts/test-segments.sh
python3 .agents/check-test-isolation.py
python3 .agents/check-layout.py
python3 .agents/lint-breadcrumbs.py
python3 .agents/lint-decisions.py
LIST
}

exec python3 "$PWD/.agents/run-checks.py" "$PWD/.agents/check-all.sh" "$@"
