#!/usr/bin/env bash
# The vendored engine's offline tests (engine/FORK.md lists them), run from the engine folder as upstream
# runs them. test/offline.mjs refuses any outside connection, DNS lookup or browser start in every test
# process. Needs node 22 or later.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../engine"
exec node --import ./test/offline.mjs --test --test-timeout=120000 --test-force-exit test/*.test.mjs
