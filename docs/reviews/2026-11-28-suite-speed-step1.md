# Review: test-suite speed plan, step 1 (two standalone test fixes)

Plan: `docs/notes/2026-11-25-test-suite-speed-spec.md` (local), Design step 1.
Lane `suite-fixes/fixes`.

## Fixes round 1

On `3b83652` and `a15bd01`, by a Sonnet `reviewer` cell with the reviewer
contract, which ran both tests, the old proxy test twice, and an inode and
mtime check of every generated host file, once with `.codex/config.toml` moved
aside. Verdict: `CONFORMANCE: no`, 1 `P1` and 3 `P2`. Result: reopen.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | P1 | On macOS a bound port that does not listen drops connections instead of refusing them, so the proxy test went from about 25 s to about 95 s and its "refused" comment is false; a second bind does fail, so the hold works | adopted: the spare socket listens and a thread accepts and resets each connection (`SO_LINGER` 0), so the browser fails fast and the port stays held |
| 2 | P2 | The fixture links `.agents/__pycache__`, so `mcp.py`'s bytecode lands in the real checkout | adopted: `__pycache__` is not linked, and the `mcp.py` call runs with `PYTHONDONTWRITEBYTECODE=1` |
| 3 | P2 | Only bash's default `dotglob` keeps `.agents/.browser`, which holds browser credentials, out of the links | adopted: `shopt -u dotglob` before the loop, with a comment naming why |
| 4 | P2 | The loop comment says every repository-owned file is linked; it links `.agents/*` only | adopted: the comment says so and names the failure a registry path outside `.agents/` would give |

Every generated host file kept its inode and mtime, or stayed absent; with
`.codex/config.toml` moved aside the run did not recreate it.
