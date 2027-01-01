#!/usr/bin/env bash
# Engine-agnostic policy: a session never reads the operator's model-unreadable
# vault (`/var/colloid-vault`) or repo-declared `tests.heldout_paths` in
# `.agents/policy.json`.
#
# Input  (stdin JSON): {"tool_name", "cwd", "file_path", "path", "pattern", "command", "output_mode"}
# Output: exit 2 + stderr reason on block; exit 0 otherwise.
#
# The fast path stays cheap: if the payload does not mention `colloid-vault` and
# neither the checkout nor launch worktree's `.agents/policy.json` declares
# `heldout_paths`, exit 0 before Python. Full logic and misses live in
# ../lib/heldout-data-guard.py.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
policy="$repo/.agents/policy.json"
launch_policy="${COLLOID_HOOK_LAUNCH:-}/.agents/policy.json"
decide="$repo/.agents/hooks/lib/heldout-data-guard.py"

payload="$(cat)"
if [[ "$payload" != *colloid-vault* ]]; then
  has_cfg=0
  [[ -f "$policy" ]] && grep -q '"heldout_paths"' "$policy" && has_cfg=1
  [[ $has_cfg -eq 0 && -n "${COLLOID_HOOK_LAUNCH:-}" && -f "$launch_policy" ]] && grep -q '"heldout_paths"' "$launch_policy" && has_cfg=1
  [[ $has_cfg -eq 1 ]] || exit 0
fi

if [[ ! -f "$decide" ]]; then
  echo "heldout-data-guard: $decide is missing; the guard cannot run." >&2
  exit 0
fi

printf '%s' "$payload" | python3 "$decide" "$repo"
