#!/usr/bin/env bash
# Engine-agnostic policy: deny direct agent writes to `.agents/config.json` and
# grant promptless edits inside the product folder when enabled.
#
# PreToolUse on Edit, Write, MultiEdit and NotebookEdit, for every agent.
# Regardless of switch state, any write targeting `.agents/config.json` is
# denied so agents cannot enable `hooks.product_folder.enabled` or toggle hooks
# directly. Otherwise, when the repository's ignored config.json sets
# hooks.product_folder.enabled and every target lies in the product folder
# (hooks/lib/product_folder.py defines it), the decision is "allow". Anything
# else gets no decision, so Claude Code's own prompt, a user-level deny rule,
# and the parallel-writers gate's denial all stay in force: a hook's "allow"
# skips only the prompt. Plan mode is never granted.
#
# Input (stdin JSON): {"project_dir", "cwd", "tool_name", "tool_input": {...},
#   "permission_mode"}
# Output: a deny or allow envelope on stdout when applicable, silence otherwise.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
exec python3 "$repo/.agents/hooks/lib/product_folder.py" grant "$repo"
