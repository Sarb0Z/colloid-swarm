#!/usr/bin/env bash
# Engine-agnostic policy: surface deferred work, and re-state the Discovered
# Subprojects policy after compaction.
#
# Input  (stdin JSON): {"project_dir": "...", "source": "...", "session_id": "..."}
# Output (STDOUT): a single JSON object carrying
#   hookSpecificOutput.additionalContext. SessionStart injects that field
#   regardless of source; plain stdout is NOT injected for source=compact
#   (anthropics/claude-code#15174), so the structured channel is the robust
#   one. Silent (exit 0, no output) when there is nothing to surface. A
#   context policy, never a gate (no exit 2).
#
#   - .agents/breadcrumbs.md: every bullet under "## Open decisions" (each
#     waits on the user), then the other bullets capped at the 5 most recent.
#   - Settled decisions: the `### <id>` headings of .agents/decisions.md, so a
#     declined idea is not re-proposed without opening the entry.
#   - The knowledge index, reduced to `date · kind · subject` per line; the
#     summary after the em dash stays in the file.
#   - Registry MCP servers that are toggled off (name + description), with the
#     mcp.py enable/disable incantation — the model learns they exist and
#     how to switch them on without paying their tool-schema cost upfront.
#   - On Claude Code only: each language with a tracked file whose
#     code-intelligence server cannot start, with its install command
#     (hooks/lib/lsp-missing.py).
#   - Quarantine: each `tests.quarantine` entry that expired and each that
#     matches no line of the suite's check list (hooks/lib/quarantine.py).
#   - Each memory file Claude Code loads into every session that is over 8 KB:
#     the repository's CLAUDE.local.md and the CLAUDE.md files of the folders
#     above it, below the home folder (hooks/lib/memory_size.py).
#   - Compaction (source=compact): the full Discovered Subprojects policy
#     (AGENTS.md carries only a one-line copy) + a checkpoint nudge tailored to the
#     trigger word pre-compact.sh left in .agents/.compaction-pending. The
#     marker is consumed (deleted) here; source=compact is the trigger, not
#     the marker's existence.
#   - In the carrier only: installed copies of the output style (the device
#     policy's appended prompt, the account's output-styles/colloid.md) that
#     differ from .agents/claude/output-style.md (hooks/lib/output_style.py).
#   - The work log (hooks.worklog, off by default): the procedure in
#     .agents/playbooks/worklog.md and today's file, or why the configured
#     folder was refused (hooks/lib/worklog.py).
#   - Worktrees (hooks.teardown_gate): the hourly check of dead sessions'
#     worktrees (ended or killed), what it removed as merged and a `dead
#     session` line for each one holding work, with the operator's three
#     answers; the heal of worktrees idle 24 hours that no record names; each
#     `saved/` branch; and workloop runs with no recorded lead
#     (hooks/lib/worktree_sweep.py).
#   - Workloop runs in flight, and on Claude Code each agent of this checkout
#     waiting on the operator and each dead one, read from Claude Code's own
#     records and the PermissionRequest hook's, run or no run
#     (hooks/lib/workloop-inbox.py, hooks/lib/agent_waits.py,
#     hooks/lib/agent_deaths.py).
#   - Unit readouts: the note of each readout visible to this session, from
#     .agents/.readout/ (hooks/lib/readout.py, which also prunes old session
#     files here). Silent when .agents/.readout/ is missing or no readout
#     has a note; an unreadable readout file is named there.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"

switches="$(python3 "$lib/config.py" "$repo/.agents/config.json" \
  hooks.session_start.enabled=true hooks.teardown_gate.enabled=true)"
session_start_enabled="$(printf '%s\n' "$switches" | sed -n '1p')"
teardown_enabled="$(printf '%s\n' "$switches" | sed -n '2p')"
worklog="$(python3 "$lib/worklog.py" "$repo")" || { echo "session-start: the work-log folder could not be resolved; no work-log context this session" >&2; worklog="off"; }
worklog_status="$(printf '%s\n' "$worklog" | sed -n '1p')"
worklog_detail="$(printf '%s\n' "$worklog" | sed -n '2p')"
worklog_grant="$(printf '%s\n' "$worklog" | sed -n '3p')"
[[ "$session_start_enabled" == "no" && "$worklog_status" == "off" ]] && exit 0

parsed="$(python3 "$lib/payload.py" project_dir source session_id transcript_path host)"
proj="$(printf '%s\n' "$parsed" | sed -n '1p')"
start_source="$(printf '%s\n' "$parsed" | sed -n '2p')"
session_id="$(printf '%s\n' "$parsed" | sed -n '3p')"
transcript="$(printf '%s\n' "$parsed" | sed -n '4p')"
host="$(printf '%s\n' "$parsed" | sed -n '5p')"
[[ -z "$proj" ]] && proj="$PWD"

# Seed session-wrap's baseline with the commit this session STARTS from. Its own
# first write happens at the end of turn 1, by which time a turn that implemented
# and committed has already hidden that work inside the baseline. Only this hook
# runs early enough to see the true starting point.
#
# Write when the file is absent, and on a RESUME. source=compact continues a
# session inside one sitting — re-seeding there would erase a ladder mid-flight —
# but a resume picks up a session whose state can be days old, and commits that
# landed from anywhere in between would otherwise be measured as its own work.
#
# The file format is owned by .agents/hooks/policy/session-wrap.sh — read the
# state-file schema in its header before touching these five lines.
ident="${session_id:-$transcript}"
if [[ "$session_start_enabled" == "yes" && -n "$ident" ]] && git -C "$proj" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  seed="$proj/.agents/.wrap-state-$(printf '%s' "$ident" | cksum | tr -d ' ')"
  if [[ ! -e "$seed" || "$start_source" == "resume" ]]; then
    head_sha="$(git -C "$proj" rev-parse -q --verify HEAD 2>/dev/null || true)"
    commits="$(git -C "$proj" rev-list --count HEAD 2>/dev/null || true)"
    [[ "$commits" =~ ^[0-9]+$ ]] || commits=""
    mkdir -p "$proj/.agents" 2>/dev/null || true
    { printf 'none\n\n%s\n%s\n\n' "$commits" "$head_sha" > "$seed"; } 2>/dev/null || true
  fi
  # edit-record.sh's attribution record. A fresh start owns nothing yet; a
  # resume or a compaction continues the session, whose edits and commits are
  # still its own work.
  if [[ "$start_source" == "startup" ]]; then
    key="${seed##*/.wrap-state-}"
    rm -f "$proj/.agents/.wrap-edits-$key" "$proj/.agents/.wrap-commits-$key" \
          "$proj/.agents/.wrap-head-$key"-* 2>/dev/null || true
  fi
fi

# The parallel-writers gate tracks live writer cells per session. No cell
# survives the process, so a fresh start or a resume begins with none live;
# a compaction continues the same process, where background cells may still
# be running, and leaves the record alone.
if [[ -n "$session_id" && "$start_source" != "compact" ]]; then
  writers_session="$(printf '%s' "$session_id" | tr -cd 'A-Za-z0-9_-')"
  rm -rf "$proj/.agents/.writers-live-$writers_session" "$proj/.agents/.writers-turn-$writers_session" \
         "$proj/.agents/.writers-kinds-$writers_session" \
         "$proj/.agents/.writers-lock-$writers_session" 2>/dev/null || true
fi
# The marker ledger says which of the session's cells only read. A resumed or
# cleared session can message those cells again, so only a fresh start of the
# id drops it; another session's goes with the sweep once that session's
# transcript has not changed in a day (worktree_heal.py stale_ledgers).
if [[ -n "$session_id" && "$start_source" == "startup" ]]; then
  rm -f "$proj/.agents/.cell-markers-$(printf '%s' "$session_id" | tr -cd 'A-Za-z0-9_-')" 2>/dev/null || true
fi
# The gate's live writers are one file per checkout, .agents/.writers-live, a
# line per cell led by its session: a fresh start or a resume drops this
# session's lines (its earlier process ran them), and the lines of any session
# whose transcript has not changed in a day. Another live session's stay.
if [[ -n "$session_id" && "$start_source" != "compact" && -f "$lib/cell_markers.py" && -d "$proj/.agents" ]]; then
  python3 "$lib/cell_markers.py" drop-session "$proj" "$(printf '%s' "$session_id" | tr -cd 'A-Za-z0-9_-')" "${transcript:-}" \
    || echo "session-start: this session's lines in .agents/.writers-live were not dropped; the gate sweeps them when they block" >&2
fi

# Another live session in this checkout: one with a writer cell here, or one
# that committed here in the last 10 minutes (cell_markers.py peers).
peer_notice=""
if [[ -n "$session_id" && -f "$lib/cell_markers.py" ]]; then
  peer_notice="$(python3 "$lib/cell_markers.py" peers "$proj" "$(printf '%s' "$session_id" | tr -cd 'A-Za-z0-9_-')" "${transcript:-}")" \
    || { echo "session-start: could not check for other sessions in this checkout" >&2; peer_notice=""; }
fi

# Worktrees end with the session that made them (worktree_sweep.py). At most
# once an hour, each dead session's worktree — its session ended (/exit,
# /clear) or its process is gone — is removed when its work is merged into its
# source branch, and otherwise flagged with the operator's three answers.
# Worktrees no record names that sat idle 24 hours go only when nothing in
# them would be lost; the rest are named with what their work was about. Every
# source sweeps: a resumed session keeps its own records and only the others'
# are judged; a compaction start removes no unrecorded worktree. A sweep that
# fails keeps the lines it printed, so what it removed before failing is still
# reported.
worktree_digest=""
if [[ "$teardown_enabled" == "yes" && -f "$lib/worktree_sweep.py" ]] && git -C "$proj" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  worktree_digest="$(python3 "$lib/worktree_sweep.py" sweep "$proj" "${session_id:-}" "${start_source:-startup}" "$repo/.agents/workloop.py")" \
    || echo "session-start: the worktree sweep failed; what it did before failing is in the digest, and the rest waits for the next start" >&2
fi

items=""
open=""
crumbs="$proj/.agents/breadcrumbs.md"
if [[ "$session_start_enabled" == "yes" && -f "$crumbs" ]]; then
  # Bullets under "## Open decisions" wait on the user, so every one surfaces;
  # every other bullet is deferred work and takes the cap below.
  open="$(awk '/^## Open decisions/{f=1; next} /^## /{f=0} f && /^[[:space:]]*-[[:space:]]/' "$crumbs" 2>/dev/null || true)"
  items="$(awk '/^## Open decisions/{f=1; next} /^## /{f=0} !f && /^[[:space:]]*-[[:space:]]/' "$crumbs" 2>/dev/null || true)"
fi

decisions=""
decisions_file="$proj/.agents/decisions.md"
if [[ "$session_start_enabled" == "yes" && -f "$decisions_file" ]]; then
  decisions="$(grep -E '^### ' "$decisions_file" 2>/dev/null | sed 's/^### /- /' || true)"
fi

knowledge=""
knowledge_index="$proj/.agents/knowledge/index.md"
if [[ "$session_start_enabled" == "yes" && -f "$knowledge_index" ]]; then
  knowledge="$(grep -E '^- [0-9]{4}-[0-9]{2}-[0-9]{2} ' "$knowledge_index" 2>/dev/null | sed 's/ — .*$//' || true)"
fi

# Surface disabled registry servers so the model can request only what it needs.
mcp_off=""
if [[ "$session_start_enabled" == "yes" ]]; then
  mcp_off="$(python3 "$lib/mcp-off.py" "$proj")" \
    || { echo "session-start: the MCP registry check failed; no switched-off servers are listed this session" >&2; mcp_off=""; }
fi

# Name the languages whose code-intelligence server cannot start here. The
# servers are a Claude Code plugin, so other hosts are not told to install them.
lsp_missing=""
if [[ "$session_start_enabled" == "yes" && "$host" == "claude" ]]; then
  lsp_missing="$(python3 "$lib/lsp-missing.py" "$proj")" \
    || { echo "session-start: the code-intelligence check failed; no language-server notice this session" >&2; lsp_missing=""; }
fi

# Memory files Claude Code loads in full into every session, over the size cap.
memory_big=""
if [[ "$session_start_enabled" == "yes" ]]; then
  memory_big="$(python3 "$lib/memory_size.py" "$proj" "$HOME")" \
    || { echo "session-start: the memory-file size check failed; no size notice this session" >&2; memory_big=""; }
fi

# Quarantine entries that expired, or that name no line of the suite's check list.
quarantine_note=""
if [[ "$session_start_enabled" == "yes" && -f "$proj/.agents/policy.json" ]]; then
  quarantine_note="$(python3 "$lib/quarantine.py" report "$proj")" \
    || { echo "session-start: the quarantine check failed; no quarantine notice this session" >&2; quarantine_note=""; }
fi

# source=compact is the trigger. Always consume the PreCompact marker as
# cleanup, but only trust its trigger word on a genuine post-compaction start
# — a marker left by an aborted compaction must not fire the policy on an
# ordinary startup/resume.
is_compact="false"
[[ "$session_start_enabled" == "yes" && "$start_source" == "compact" ]] && is_compact="true"

marker="$proj/.agents/.compaction-pending"
trigger="auto"
if [[ "$session_start_enabled" == "yes" && -f "$marker" ]]; then
  m="$(head -n1 "$marker" 2>/dev/null || true)"
  rm -f "$marker"
  [[ "$m" =~ ^(auto|manual)$ ]] && trigger="$m"
fi

# A run mid-flight, and an agent that died mid-work, are the first things a
# resumed lead needs to know about; the digest is the same one workloop-inbox.sh
# gives at each prompt. The start source, after the agent id, tells it whether
# this start ended the session's earlier cells (startup, resume) or not (clear,
# compact); the host tells it to read Claude Code's records of dead agents, which
# a Claude Code start reads run or no run.
# The inbox prints its digest on stderr too, for a prompt's terminal, so its
# stderr is read here only when it fails; the failure then reaches the lead's
# context as well, since a start hook's stderr at exit 0 may reach no one.
workloop_digest=""
workloop_failure=""
if [[ -f "$lib/workloop-inbox.py" ]] && [[ -f "$proj/.agents/.workloop-state.json" || "$host" == "claude" ]]; then
  inbox_err="$(mktemp)" || inbox_err=/dev/null
  workloop_digest="$(python3 "$lib/workloop-inbox.py" "$proj/.agents/.workloop-state.json" "$proj/.agents" "${session_id:-start}" SessionStart "" "${start_source:-startup}" "$host" 2>"$inbox_err")" || {
    reason="$(tail -n 1 "$inbox_err")"
    workloop_failure="workloop-inbox.py failed, so no workloop run or dead agent in this checkout is listed${reason:+: $reason}"
    printf 'session-start: %s\n' "$workloop_failure" >&2
    workloop_digest=""
  }
  [[ "$inbox_err" == /dev/null ]] || rm -f "$inbox_err"
fi

# Installed copies of the output style that say something else. The carrier
# alone checks: the device policy is built from its style, and a satellite's
# adapted style differs from it on purpose.
style_drift=""
style_file="$repo/.agents/claude/output-style.md"
carrier="$(python3 "$lib/config.py" "$repo/.agents/config.json.example" stack_packs.carrier=false)"
if [[ "$session_start_enabled" == "yes" && "$carrier" == "yes" && -f "$style_file" ]]; then
  style_drift="$(python3 "$lib/output_style.py" drift "$style_file" \
    "${COLLOID_DEVICE_POLICY:-/Library/Application Support/ClaudeCode/policy.json}" \
    "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/output-styles/colloid.md")" \
    || { echo "session-start: could not compare the installed output-style copies with $style_file" >&2; style_drift=""; }
fi

worklog_body=""
worklog_playbook="$repo/.agents/playbooks/worklog.md"
if [[ "$worklog_status" == "ok" && -f "$worklog_playbook" ]]; then
  worklog_body="$(cat "$worklog_playbook")"
fi

# Readouts the units wrote (hooks/lib/readout.py); old session-scoped ones go first.
readout_note=""
if [[ "$session_start_enabled" == "yes" && -f "$lib/readout.py" && -d "$proj/.agents/.readout" ]]; then
  python3 "$lib/readout.py" prune "$proj" \
    || echo "session-start: pruning old readouts failed; they stay until the next start" >&2
  readout_note="$(python3 "$lib/readout.py" note "$proj" "${session_id:-}")" \
    || { echo "session-start: the readout reader failed; no readout note this session" >&2; readout_note=""; }
fi

# Nothing to surface.
[[ -z "$open" && -z "$items" && -z "$decisions" && -z "$knowledge" && "$is_compact" != "true" && -z "$mcp_off" && -z "$lsp_missing" && -z "$workloop_digest" && -z "$workloop_failure" && "$worklog_status" == "off" && -z "$style_drift" && -z "$worktree_digest" && -z "$readout_note" && -z "$peer_notice" && -z "$memory_big" && -z "$quarantine_note" ]] && exit 0

body="$(
  # One blank line between sections, none before the first.
  printed=false
  section() {
    if [[ "$printed" == true ]]; then echo; fi
    printed=true
  }

  if [[ "$is_compact" == "true" ]]; then
    section
    cat <<EOF
Context was just compacted (trigger: $trigger). If you were mid-pivot on a
discovered subproject, checkpoint the current unit now — update the todo list,
note the file and line — then continue from the summary.

Discovered Subprojects policy, restated in full because a compacted summary may
have dropped it (AGENTS.md keeps a one-line copy for the pre-compaction window):

Mid-session, a new subproject (B) may surface while you work on the current
unit (A). Classify it immediately — never drift into B unscoped.

Blocking — A cannot complete correctly without B. Before pivoting:
1. Checkpoint A: update the todo list and note the current file and line. Do not
   commit an unfinished A as the checkpoint: every commit builds and passes
   its checks, and the repository's commit rule decides when commits land.
2. Scope B as the new unit; re-plan and hostile-review it.
3. Finish B end-to-end.
4. Return to A from the checkpoint.

Non-blocking — B is optimization, cleanup, or future work. Do not explore it,
read files for it, or plan it. File one line and return to A immediately:
deferred *work* → .agents/breadcrumbs.md; a standing trade-off or deferred
*decision* ("naive here, fine until N>10k") → .agents/debt-log.md under a
stable id, referenced from code as \`debt: <id>\` rather than narrated inline.
If B must be investigated before it can even be classified, delegate that to a
cell so it runs in an isolated context.

Trivial exception — a fix of a few lines in a file A already touches may be
done inline. Everything else goes through this gate.
EOF
  fi

  if [[ "$worklog_status" == "ok" ]]; then
    section
    printf '%s\n\n' "$worklog_body"
    echo "Today's work log: $worklog_detail"
    if [[ -n "$worklog_grant" ]]; then
      echo "Writing there needs write access to $worklog_grant alone. Ask the operator to add it; never edit these settings yourself:"
      echo "  - Claude Code: \"permissions\": {\"additionalDirectories\": [\"$worklog_grant\"]} in .claude/settings.local.json"
      echo "  - Codex: sandbox_workspace_write.writable_roots = [\"$worklog_grant\"] in ~/.codex/config.toml (.agents/mcp.py regenerates the project's .codex/config.toml)"
    fi
  elif [[ "$worklog_status" == "refused" ]]; then
    section
    echo "Work log refused: $worklog_detail"
    echo "Tell the operator the log is off until hooks.worklog.dir in .agents/config.json names an existing folder beside this repository — inside the folder that holds it, not in a Git repository, not hidden — or is left empty to keep the log in .agents/worklog/."
  fi

  if [[ -n "$style_drift" ]]; then
    section
    echo "Installed output-style copies are stale, so sessions on this machine run rules other than .agents/claude/output-style.md. Tell the operator at the start of your reply, with the fix:"
    printf '%s\n' "$style_drift" | sed 's/^/  - /'
    # A worktree's file goes when the worktree does, so the link names the
    # main checkout's.
    common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    link_target="$style_file"
    [[ "$common" == */.git ]] && link_target="${common%/.git}/.agents/claude/output-style.md"
    echo "  An account copy is fixed by linking it to the main checkout's file: ln -sf \"$link_target\" <that path>."
    # colloid-only
    echo "  The device policy is rebuilt with \`python3 .agents/claude/device/build.py <staging folder>\` and installed by the operator with admin rights; the machine's setup guide names both."
    # /colloid-only
  fi

  if [[ -n "$workloop_digest" ]]; then
    section
    echo "Workloop runs in flight and dead agents (.agents/.workloop-state.json — lanes, messages, and gates a lead owns; WAITING ON YOU lines for agents stuck on a permission prompt or a blocked background session, hooks/lib/agent_waits.py; AGENT DIED lines from Claude Code's own records, hooks/lib/agent_deaths.py):"
    printf '%s\n' "$workloop_digest"
  fi

  if [[ -n "$peer_notice" ]]; then
    section
    echo "Another session is working in this checkout:"
    printf '%s\n' "$peer_notice" | sed 's/^/  - /'
    echo "Its edits and yours land in one tree. Take a worktree for this session's work (EnterWorktree) before you edit, unless the operator says to share the tree."
  fi

  if [[ -n "$workloop_failure" ]]; then
    section
    echo "Workloop runs and dead agents unknown: $workloop_failure."
  fi

  if [[ -n "$worktree_digest" ]]; then
    section
    echo "Worktrees end with the session that made them (hooks/lib/worktree_sweep.py; \`git worktree lock <path>\` keeps one). Put each \`dead session\` line to the operator through the question tool, with its three answers, and run the one they choose:"
    printf '%s\n' "$worktree_digest"
  fi

  if [[ -n "$readout_note" ]]; then
    section
    readout_session="$(printf '%s' "${session_id:-}" | tr -cd 'A-Za-z0-9_-')"
    readout_show="python3 .agents/hooks/lib/readout.py show"
    [[ -n "$readout_session" ]] && readout_show+=" --session $readout_session"
    echo "Unit readouts (.agents/.readout/; the full view is \`$readout_show\`):"
    printf '%s\n' "$readout_note"
  fi

  if [[ -n "$open" ]]; then
    section
    echo "Open decisions in .agents/breadcrumbs.md (each waits on a ruling from the user; ask when the work touches one):"
    printf '%s\n' "$open"
  fi

  if [[ -n "$items" ]]; then
    section
    count="$(printf '%s\n' "$items" | wc -l | tr -d ' ')"
    echo "Unaddressed breadcrumbs in .agents/breadcrumbs.md (deferred non-blocking work — act on each, or delete the line):"
    if (( count > 5 )); then
      # The newest, not the oldest. Items are appended, so the tail is what
      # recent sessions found and deferred, and it is the most likely to
      # intersect the work in hand. An item that has sat unhandled through many
      # sessions is evidence of low value, not of neglect — those wait for a
      # maintenance pass, which reads the file directly rather than through
      # this cap.
      echo "  (5 most recent of $count — prune the file)"
      printf '%s\n' "$items" | tail -n 5
    else
      printf '%s\n' "$items"
    fi
  fi

  if [[ -n "$decisions" ]]; then
    section
    echo "Settled decisions in .agents/decisions.md (read an entry's reasoning before proposing what it declined):"
    printf '%s\n' "$decisions"
  fi

  if [[ -n "$knowledge" ]]; then
    section
    echo "Knowledge index, .agents/knowledge/index.md (dated observations from outside the repository; read the index line before opening an entry):"
    kcount="$(printf '%s\n' "$knowledge" | wc -l | tr -d ' ')"
    if (( kcount > 12 )); then
      # Newest last in the index, so the tail is the most recent research.
      echo "  (12 most recent of $kcount — read the index)"
      printf '%s\n' "$knowledge" | tail -n 12
    else
      printf '%s\n' "$knowledge"
    fi
  fi

  if [[ -n "$mcp_off" ]]; then
    section
    echo "Registry MCP servers switched off (not connected; the description says why):"
    printf '%s\n' "$mcp_off"
    echo 'If the task needs one: run `python3 .agents/mcp.py enable <name>`, then restart the session. Turn it off with `python3 .agents/mcp.py disable <name>`.'
  fi

  if [[ -n "$memory_big" ]]; then
    section
    echo "Memory files over 8 KB, which Claude Code loads into every session before any work:"
    printf '%s\n' "$memory_big" | awk -F'\t' '{printf "  - %s — %s KB\n", $1, $2}'
    echo "Tell the operator once. Such a file should hold only what every session needs: a dated record (a deploy, a data write, its undo) belongs in a ledger file and a how-to in a runbook file, both read on demand and listed by plain path with the moment to read them in the product folder's CLAUDE.md (an @ import would load them into every session again). Restructure one only when the operator asks and no other session is working in that repository, copying the original aside first: these files have no history."
  fi

  if [[ -n "$quarantine_note" ]]; then
    section
    echo "Quarantine in .agents/policy.json (an expired entry gates the suite again; tell the operator, and the entry's breadcrumb names what it waits on):"
    printf '%s\n' "$quarantine_note" | sed 's/^/  - /'
  fi

  if [[ -n "$lsp_missing" ]]; then
    section
    echo "Code intelligence is off (no LSP tool answers, and edits get no type errors) for:"
    printf '%s\n' "$lsp_missing"
    echo 'Tell the operator the install command; a restart loads the server. Until then, find definitions and references with Grep.'
  fi
)"

[[ -z "$body" ]] && exit 0

printf '%s' "$body" | python3 "$lib/emit-context.py" SessionStart
exit 0
