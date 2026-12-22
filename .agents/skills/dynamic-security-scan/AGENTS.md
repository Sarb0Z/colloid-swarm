---
paths:
  - '.agents/skills/dynamic-security-scan/**'
  - '.claude/skills/dynamic-security-scan/**'
---

# Dynamic-Security-Scan Skill Rules

## Business Invariants
- Require a recorded authorization for the exact target before the first request.
- Never narrow what Nuclei or Katana can do. A default may be careful; the option that widens it stays named beside it, and the operator's scope decides.
- State what a run sends to a target that is not loopback before it is sent.
- Keep the calling agent as the judge. Findings rest on scan evidence and the attack classes.
- Do not place tokens, cookies, authorization headers, or raw credentials in findings, artifacts, logs, or conversation output.
- The scanning tools are installed on the machine that scans, never vendored here. `templates/` holds only Nuclei templates; `references/attack-classes.md` and `templates/` carry the notice `.agents/licenses/security-mcp-MIT.md`.

## Abnormal Cases and Rationale
- A blocked, failed or incomplete coverage class is a result. State the gap and its effect; do not mark it clean. Nuclei exits 0 against a dead target.
- `scripts/practice-site.py` is vulnerable on purpose and binds loopback only. After changing a command in `SKILL.md`, run the commands against it: each problem its docstring lists must be reported, and its sibling must print no session.
- After changing a template, run `nuclei -validate -no-stdin -t templates`.
- Both tools wait on standard input when a shell leaves it open. Every Nuclei command carries `-no-stdin`, and every Katana command `</dev/null`.

## Out of Scope
- Do not add source-only review procedures. The `security-audit` and `pentesting` skills own static analysis.
