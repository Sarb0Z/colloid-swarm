# Lean MCP servers and scanning by installed tools

Reviewer: `reviewer` persona on Opus. Stakes: Standard.

Covers: 6ccba01a..6b7fffcf

## Plan review, round 1

CONFORMANCE: no. Twelve findings, none blocking.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | serious | A satellite with `security-mcp` on conflicts at the sync | Adopted: a documented disable step, covered by `test-export-servers.sh` |
| 2 | serious | The trial missed a planted open redirect | Adopted: `-duf`; Katana dropped equal empty pages |
| 3 | serious | Path matching counted three lost checks as covered | Adopted: all 38 templates carried |
| 4 | serious | The crawl's default scope takes in sibling hosts | Adopted: `-fs fqdn` |
| 5 | serious | State-changing checks, callbacks and volume undisclosed | Adopted: the authorization step |
| 6 | serious | A failed scan looks clean | Adopted: step 7 |
| 7 | serious | The MIT notice would be lost | Adopted: `.agents/licenses/security-mcp-MIT.md` |
| 8 | minor | ZAP rejected for a reason that does not apply | Adopted: recorded as not trialled |
| 9 | minor | Constructor properties also block Node's type stripping | Adopted |
| 10 | minor | The leftover-reference check named too few exceptions | Adopted |
| 11 | minor | The test site was throwaway | Adopted: `scripts/practice-site.py` |
| 12 | minor | Stakes arguable; no fresh-session run | Fresh sessions run. Stakes stay Standard: the server's target policy was not a hook, and the operator ruled that no capability be limited |

## Code review, round 1

CONFORMANCE: no. Seventeen findings; each was reproduced on the practice site
where it could be, then fixed and rerun there.

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | blocking | An OpenAPI run attacks the servers the file names | Reproduced, with the session sent to the sibling. Fixed: a copy whose servers are the target, read back first |
| 2 | serious | `length ?? 0 < 10` always passes | Fixed |
| 3 | serious | `-cs` cannot widen the crawl | Fixed: a host pattern in `-fs` |
| 4 | serious | The scan signs itself out | Reproduced. Fixed: `-cos`, and `/logout` in its own template run without a session |
| 5 | serious | Disclosure understated | Fixed with counted figures |
| 6 | serious | Converted templates stopped following redirects | Reproduced. Fixed: `host-redirects` in each |
| 7 | serious | A custom session header follows a redirect off the host | Reproduced, 18 requests. Fixed: `-fhr` on every signed-in scan; the full default pass also runs without a session |
| 8 | serious | Form bodies never attacked, and not said | Fixed: `-aff` and the crawl file as input; step 9 names what stays untested |
| 9 | minor | `command -v a b c` passes when one exists | Fixed |
| 10 | minor | Class names are not Nuclei tags | Fixed: an Active checks line |
| 11 | minor | The print examples expose a session | Fixed |
| 12 | minor | No anonymous pass in the comparison | Fixed |
| 13 | minor | The Flask check matches "shopping" | Fixed |
| 14 | minor | Two templates skip HTML, undocumented | Fixed: compared with a random address; notice updated |
| 15 | minor | A stale line in `ci.yml` | Fixed |
| 16 | minor | Acceptance evidence gaps | The skill's own code blocks were run as written, in bash and zsh, with a cookie and a custom header; a second fresh session; the suite |
| 17 | minor | `attack-classes.md` over 300 lines | Accepted: it has a contents list |

Found while fixing: Nuclei writes a custom session header into its results,
masking only the standard ones. Fixed with `-rd` in the skill's scan function.

## Code review, round 2

Incomplete. The reviewer confirmed the fixes for findings 2 and 15, then a
safety filter stopped it before it checked `6b7fffcf`, the scanning fixes. That
commit has no independent review. The operator accepted it on 2026-12-22 on the
lead's own evidence: the skill's commands run on the practice site, and a second
fresh session that found every planted problem, stayed signed in and sent no
session to the sibling host.
