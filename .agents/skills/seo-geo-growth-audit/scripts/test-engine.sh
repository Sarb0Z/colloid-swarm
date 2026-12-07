#!/usr/bin/env bash
# The vendored engine's offline tests (engine/FORK.md lists them), run from the engine folder as upstream
# runs them. test/offline.mjs refuses any outside connection, DNS lookup or browser start in every test
# process. First, FORK.md's closure table names every file in lib/ and data/. Needs node 22 or later.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../engine"
missing=""
for f in lib/*.mjs data/*; do
  name="$(basename "$f")"
  case "$f" in lib/*) name="${name%.mjs}";; esac
  grep -E '^\| `(lib|data)/` \|' FORK.md | grep -qF "\`$name\`" || missing="$missing $f"
done
[ -z "$missing" ] || { printf 'FAIL: engine/FORK.md closure table leaves out:%s\n' "$missing" >&2; exit 1; }
printf 'ok    engine/FORK.md closure table names every file in lib/ and data/\n'
exec node --import ./test/offline.mjs --test --test-timeout=120000 --test-force-exit test/*.test.mjs
