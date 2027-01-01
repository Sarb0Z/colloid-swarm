#!/usr/bin/env bash
# Claude-scoped policy: refuse a main session's first file write, and its first
# outward or destructive command, until the skill of the workflow it stated and
# every skill that skill requires are loaded.
#
# Input  (stdin JSON): {"project_dir", "tool_name", "tool_input",
#          "transcript_path", "session_id", "cwd", "permission_mode",
#          "agent_id", "tool_use_id"}
# Output: exit 0 always. Stdout carries Claude's PreToolUse envelope with
# permissionDecision "deny" on a refused call, a systemMessage the first time
# in a session that the guard itself fails, and silence otherwise.
#
# This enforces the root `AGENTS.md` routing load rule. Registered for the main
# agent only (`--agent main`): cells are exempt. The decision lives in
# ../lib/workflow_guard.py, which reads what the session stated and loaded from
# its transcript. A guard that cannot run allows the call and says so on
# stderr: it is a reminder to load the workflow's instructions, not a safety
# gate, and guard-publish and guard-destructive stay the gates beside it.
#
# Scope: wired for Claude Code only (debt: workflow-guard-claude-only).

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
decide="$repo/.agents/hooks/lib/workflow_guard.py"

if [[ ! -f "$decide" ]]; then
  msg="workflow-guard: $decide is missing; the guard cannot run, and the call is allowed."
  echo "$msg" >&2
  python3 -c '
import json, os, re, sys
repo, msg = sys.argv[1], sys.argv[2]
try:
    p = json.loads(sys.stdin.read() or "{}")
except ValueError:
    p = {}
sid = re.sub(r"[^A-Za-z0-9_-]", "", str(p.get("session_id") or "")) or "unknown"
folder = os.path.join(repo, ".agents", ".workflow-guard")
try:
    os.makedirs(folder, exist_ok=True)
    marker = os.path.join(folder, f"{sid}.missing.told")
    fd = os.open(marker, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
    os.close(fd)
    print(json.dumps({"systemMessage": msg}))
except FileExistsError:
    pass
except OSError as error:
    print(f"workflow-guard: could not record missing-library notice ({error})", file=sys.stderr)
' "$repo" "$msg"
  exit 0
fi

exec python3 "$decide" "$repo"
