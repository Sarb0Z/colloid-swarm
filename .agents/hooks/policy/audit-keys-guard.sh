#!/usr/bin/env bash
# Engine-agnostic policy: a session never reads an audit's keys file,
# `seo-audit/.env`, into its transcript. The audit's collect.py reads the file
# and passes the keys only to the processes it starts.
#
# Input  (stdin JSON): {"tool_name", "file_path", "path", "command", "output_mode"}
# Output: exit 2 + stderr reason on block; exit 0 otherwise.
#
# The decision and what it misses are in ../lib/audit-keys-guard.py. The cheap
# path: a call whose inputs never mention the folder exits here, before Python.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
decide="$repo/.agents/hooks/lib/audit-keys-guard.py"

payload="$(cat)"
[[ "$payload" == *seo-audit* ]] || exit 0

if [[ ! -f "$decide" ]]; then
  echo "audit-keys-guard: $decide is missing; the guard cannot run." >&2
  exit 0
fi

printf '%s' "$payload" | python3 "$decide" "$repo"
