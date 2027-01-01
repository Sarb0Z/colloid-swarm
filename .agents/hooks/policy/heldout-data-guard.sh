#!/usr/bin/env bash
# Engine-agnostic policy: a session never reads the operator's model-unreadable
# vault (`/var/colloid-vault`) or repo-declared `tests.heldout_paths` in
# `.agents/policy.json`.
#
# Input  (stdin JSON): {"tool_name", "cwd", "file_path", "path", "command", "output_mode"}
# Output: exit 2 + stderr reason on block; exit 0 otherwise.
#
# The fast path stays cheap: if the payload does not mention `colloid-vault` and
# `.agents/policy.json` does not declare `heldout_paths`, exit 0 before Python.
# Full decision logic and documented misses live in ../lib/heldout-data-guard.py.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
policy="$repo/.agents/policy.json"
decide="$repo/.agents/hooks/lib/heldout-data-guard.py"

payload="$(cat)"
if [[ "$payload" != *colloid-vault* ]]; then
  [[ -f "$policy" ]] && grep -q '"heldout_paths"' "$policy" || exit 0
fi

if [[ ! -f "$decide" ]]; then
  echo "heldout-data-guard: $decide is missing; the guard cannot run." >&2
  exit 0
fi

printf '%s' "$payload" | python3 "$decide" "$repo"
