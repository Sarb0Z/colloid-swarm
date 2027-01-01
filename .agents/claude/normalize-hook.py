#!/usr/bin/env python3
"""Normalize a Claude Code hook payload into the shared policy contract.

Usage: normalize-hook.py <policy.sh> <repo> [--agent <selector>]
       # Claude payload on stdin

Prints the JSON the named policy expects. Exits 3 when the agent selector does
not match, which the adapter reads as "this policy does not run here"; every
other failure leaves the policy to run, because a broken gate must never
silently disable a safety policy.

The selector reads `agent_id`, the one field a spawned subagent carries and a
`claude --agent <name>` main session does not:

    main      -> the main agent, `--agent` launch included (no agent_id)
    subagent  -> any spawned subagent (agent_id present)
    <Type>    -> spawned subagents of the named type(s), '|'-separated
"""

import difflib
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "hooks", "lib"))
import write_targets

SKIP = 3


def gate(payload, selector):
    """True when the policy runs for this invocation."""
    kind = (payload.get("agent_type") or "").strip()
    spawned = bool((payload.get("agent_id") or "").strip())
    if selector == "main":
        return not spawned
    if selector == "subagent":
        return spawned
    return spawned and kind in selector.split("|")


def response_text(response):
    """A tool's output as text: Bash reports stdout and stderr, others vary."""
    if isinstance(response, str):
        return response
    if isinstance(response, dict):
        parts = [response.get(key) for key in ("stdout", "stderr", "output")]
        return "\n".join(part for part in parts if isinstance(part, str))
    return ""


def normalize(payload, policy, repo):
    tool_input = payload.get("tool_input") or {}
    if not isinstance(tool_input, dict):
        tool_input = {}
    out = {"project_dir": os.environ.get("CLAUDE_PROJECT_DIR") or payload.get("cwd") or repo}

    if policy == "guard-destructive.sh":
        out["command"] = tool_input.get("command", "")
        out["agent_id"] = payload.get("agent_id", "")
    elif policy == "workloop-authority.sh":
        out["command"] = tool_input.get("command", "")
        out["agent_id"] = payload.get("agent_id", "")
    elif policy == "keychain-notice.sh":
        out["command"] = tool_input.get("command", "")
        out["cwd"] = payload.get("cwd") or ""
    elif policy == "denied-tool.sh":
        out["tool_name"] = payload.get("tool_name") or ""
    elif policy == "wait-gate.sh":
        out["command"] = tool_input.get("command", "")
        out["run_in_background"] = bool(tool_input.get("run_in_background"))
        # Bash's own time limit in ms; the gate reads it against a polling loop.
        out["timeout"] = tool_input.get("timeout")
    elif policy == "guard-publish.sh":
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        # The mode decides whether an "ask" can reach a human at all.
        out["permission_mode"] = payload.get("permission_mode") or ""
        # The shell's directory, which a relative script operand resolves against.
        out["cwd"] = payload.get("cwd") or ""
        # The call the publish-approval dialog's token is named for.
        out["tool_use_id"] = payload.get("tool_use_id") or ""
    elif policy == "workflow-guard.sh":
        # What the session stated and loaded is in its transcript, cached under
        # its session id; without the path the guard allows every call. It asks
        # the publish guard about the same call, so it carries that guard's
        # fields too. A cell's agent_id exempts it.
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        out["transcript_path"] = payload.get("transcript_path") or ""
        out["session_id"] = payload.get("session_id") or ""
        out["cwd"] = payload.get("cwd") or ""
        out["permission_mode"] = payload.get("permission_mode") or ""
        out["agent_id"] = payload.get("agent_id") or ""
        out["tool_use_id"] = payload.get("tool_use_id") or ""
    # colloid-only
    elif policy == "genome-inject.sh":
        # SubagentStart fires inside the spawned cell, which names its own type
        # at the top level rather than in a tool input.
        out["subagent_type"] = payload.get("agent_type", "")
    # /colloid-only
    elif policy == "workloop-inbox.sh":
        out["event"] = payload.get("hook_event_name", "")
        out["session_id"] = payload.get("session_id", "")
        out["agent_id"] = payload.get("agent_id", "")
        # The session's main transcript: a subagent's own is beside it, under
        # <session>/subagents/, and names the cell's brief.
        out["transcript_path"] = payload.get("transcript_path") or ""
        # PostToolBatch carries every call of the batch with its response, which
        # can be large; the hook needs only the last call's name and input.
        calls = payload.get("tool_calls")
        last = calls[-1] if isinstance(calls, list) and calls and isinstance(calls[-1], dict) else {}
        out["tool_name"] = last.get("tool_name") or ""
        out["tool_input"] = last.get("tool_input") if isinstance(last.get("tool_input"), dict) else {}
        prompt = payload.get("prompt")
        out["prompt"] = prompt if isinstance(prompt, str) else ""
    elif policy == "agent-rates.sh":
        out["event"] = payload.get("hook_event_name", "")
        out["session_id"] = payload.get("session_id", "")
        out["agent_id"] = payload.get("agent_id", "")
        out["transcript_path"] = payload.get("transcript_path") or ""
    elif policy == "parallel-writers-gate.sh":
        out["event"] = payload.get("hook_event_name", "")
        out["tool_name"] = payload.get("tool_name") or ""
        out["session_id"] = payload.get("session_id", "")
        out["prompt_id"] = payload.get("prompt_id", "")
        out["tool_input"] = tool_input
        out["agent_id"] = payload.get("agent_id", "")
        out["agent_type"] = payload.get("agent_type", "")
        # A dispatch's id and the main transcript's path link a started cell
        # to the marker its prompt carried; cwd resolves a relative target.
        out["tool_use_id"] = payload.get("tool_use_id") or ""
        out["transcript_path"] = payload.get("transcript_path") or ""
        out["cwd"] = payload.get("cwd") or ""
        # An Agent call's result says whether its cell is back (`completed`) or
        # only launched in the background (`async_launched`); the rest of it,
        # the cell's whole reply, stays out of the payload.
        response = payload.get("tool_response")
        out["agent_status"] = response.get("status", "") if isinstance(response, dict) else ""
    elif policy == "qa-fingerprint.sh":
        # A QA dispatch's prompt and `tool_use_id` (PreToolUse), its status
        # (PostToolUse), a stopped cell's `task_id` (in tool_input), a dead
        # cell's `agent_id` (StopFailure), and a task notification's prompt
        # (UserPromptSubmit) with the transcript path that locates each cell's
        # `subagents/agent-<id>.meta.json`.
        out["event"] = payload.get("hook_event_name", "")
        out["session_id"] = payload.get("session_id", "")
        out["agent_id"] = payload.get("agent_id") or ""
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        out["tool_use_id"] = payload.get("tool_use_id") or ""
        out["transcript_path"] = payload.get("transcript_path") or ""
        out["cwd"] = payload.get("cwd") or ""
        prompt = payload.get("prompt")
        out["prompt"] = prompt if isinstance(prompt, str) else ""
        response = payload.get("tool_response")
        out["agent_status"] = response.get("status", "") if isinstance(response, dict) else ""
        # The launch response names the background cell, which a stop event
        # later names back.
        started = response.get("agentId") if isinstance(response, dict) else ""
        out["agent_started"] = started if isinstance(started, str) else ""
    elif policy == "product-folder.sh":
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        out["permission_mode"] = payload.get("permission_mode") or ""
        out["cwd"] = payload.get("cwd") or ""
    elif policy == "worktree-provision.sh":
        # SubagentStart's cwd is the spawned cell's working directory — the
        # worktree root for an isolated cell, the checkout otherwise.
        out["cwd"] = payload.get("cwd", "")
        out["agent_type"] = payload.get("agent_type", "")
    elif policy == "worktree-sessions.sh":
        # cwd is where the session now runs: inside the worktree after
        # EnterWorktree and at a `claude --worktree` start.
        out["event"] = payload.get("hook_event_name", "")
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        out["cwd"] = payload.get("cwd", "")
    elif policy == "sources-capture.sh":
        agent = payload.get("agent_type")
        out["agent"] = (agent if isinstance(agent, str) else "main").strip() or "main"
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        # Keys a browser session to the host session that opened it.
        out["session_id"] = payload.get("session_id", "")
    elif policy == "post-edit-check.sh":
        out["files"] = write_targets.named(tool_input)
        out["session_id"] = payload.get("session_id", "")
        added = {}
        fp = tool_input.get("file_path")
        if isinstance(tool_input.get("edits"), list):
            for edit in tool_input["edits"]:
                if not isinstance(edit, dict):
                    continue
                efp = edit.get("file_path") or fp
                if isinstance(efp, str) and efp and isinstance(edit.get("new_string"), str):
                    old_lines = (edit.get("old_string") or "").splitlines()
                    new_lines = edit["new_string"].splitlines()
                    added.setdefault(efp, []).extend(
                        ln[2:] for ln in difflib.ndiff(old_lines, new_lines) if ln.startswith("+ ")
                    )
        elif isinstance(fp, str) and fp:
            if isinstance(tool_input.get("new_string"), str):
                old_lines = (tool_input.get("old_string") or "").splitlines()
                new_lines = tool_input["new_string"].splitlines()
                added[fp] = [ln[2:] for ln in difflib.ndiff(old_lines, new_lines) if ln.startswith("+ ")]
            elif isinstance(tool_input.get("content"), str):
                added[fp] = tool_input["content"].splitlines()
        if added:
            out["added_text"] = added
    elif policy == "edit-record.sh":
        # Identity keys the record session-wrap.sh reads. The event and call id
        # pair a shell call's HEAD snapshot with its result; the tool output
        # carries workloop integrate's PASS line.
        out["event"] = payload.get("hook_event_name", "")
        out["tool_use_id"] = payload.get("tool_use_id") or ""
        out["session_id"] = payload.get("session_id", "")
        out["transcript_path"] = payload.get("transcript_path", "")
        out["tool_name"] = payload.get("tool_name") or ""
        out["files"] = write_targets.named(tool_input)
        out["command"] = tool_input.get("command", "") if isinstance(tool_input.get("command"), str) else ""
        out["tool_response"] = response_text(payload.get("tool_response"))
    elif policy == "task-readouts.sh":
        # A test run's outcome (PostToolUse or PostToolUseFailure), the files
        # an edit wrote, and the Stop that settles `callers`. A call that moved
        # to the background carries `backgroundTaskId` in its response, and one
        # that was stopped carries `interrupted` there or `is_interrupt` on the
        # failure. The response's own text is never passed.
        out["event"] = payload.get("hook_event_name", "")
        out["session_id"] = payload.get("session_id", "")
        out["agent_id"] = payload.get("agent_id") or ""
        out["tool_name"] = payload.get("tool_name") or ""
        out["command"] = tool_input.get("command", "") if isinstance(tool_input.get("command"), str) else ""
        out["run_in_background"] = bool(tool_input.get("run_in_background"))
        out["files"] = write_targets.named(tool_input)
        response = payload.get("tool_response")
        task_id = response.get("backgroundTaskId") if isinstance(response, dict) else ""
        out["background_task_id"] = task_id if isinstance(task_id, str) else ""
        out["interrupted"] = isinstance(response, dict) and response.get("interrupted") is True
        out["is_interrupt"] = payload.get("is_interrupt") is True
        error = payload.get("error")
        out["error"] = error if isinstance(error, str) else ""
    elif policy == "session-wrap.sh":
        out["stop_hook_active"] = bool(payload.get("stop_hook_active", False))
        out["transcript_path"] = payload.get("transcript_path", "")
        out["session_id"] = payload.get("session_id", "")
        out["host"] = "claude"
    elif policy == "provenance-gate.sh":
        out["transcript_path"] = payload.get("transcript_path", "")
        out["session_id"] = payload.get("session_id", "")
    elif policy == "stop-investigate.sh" and payload.get("tool_name") == "SubagentHandback":
        # A cell hands its report back through this call, not as assistant text,
        # so the report is judged here, before the lead receives it; a refusal
        # returns to the cell, which resends the report in the form.
        tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
        message = tool_input.get("message")
        out["cell"] = True
        out["handback"] = True
        agent_id = payload.get("agent_id")
        out["agent_id"] = agent_id if isinstance(agent_id, str) else ""
        agent_type = payload.get("agent_type")
        out["agent_type"] = agent_type if isinstance(agent_type, str) else ""
        out["stop_hook_active"] = False
        out["transcript_path"] = ""
        out["last_assistant_message"] = message if isinstance(message, str) else ""
    elif policy == "stop-investigate.sh":
        out["stop_hook_active"] = bool(payload.get("stop_hook_active", False))
        # A cell's SubagentStop names the lead's session in `transcript_path`
        # and its own in `agent_transcript_path`; the cell is judged on its own.
        out["cell"] = bool((payload.get("agent_id") or "").strip())
        agent_type = payload.get("agent_type")
        out["agent_type"] = agent_type if isinstance(agent_type, str) else ""
        out["transcript_path"] = (payload.get("agent_transcript_path") if out["cell"] else None) \
            or payload.get("transcript_path", "")
        message = payload.get("last_assistant_message")
        out["last_assistant_message"] = message if isinstance(message, str) else ""
    elif policy == "session-start.sh":
        out["source"] = payload.get("source", "")
        # Identity, for seeding session-wrap's baseline before turn 1 runs.
        out["session_id"] = payload.get("session_id", "")
        out["transcript_path"] = payload.get("transcript_path", "")
        # The code-intelligence notice concerns a Claude Code plugin only.
        out["host"] = "claude"
    elif policy == "protected-warn.sh":
        # The files an editor tool wrote, or the shell command and the folder
        # it ran in; the policy judges them against the tree they live in.
        out["tool_name"] = payload.get("tool_name") or ""
        out["files"] = write_targets.named(tool_input)
        out["command"] = tool_input.get("command", "") if isinstance(tool_input.get("command"), str) else ""
        out["cwd"] = payload.get("cwd") or ""
    elif policy == "ui-gate.sh":
        out["event"] = payload.get("hook_event_name", "")
        out["session_id"] = payload.get("session_id", "")
        out["tool_name"] = payload.get("tool_name") or ""
        out["files"] = write_targets.named(tool_input)
        out["stop_hook_active"] = bool(payload.get("stop_hook_active", False))
    elif policy == "teardown-gate.sh":
        # SubagentStop is a Stop for this policy: a cell that opened a browser
        # must close it before it hands results back, not after the parent ends.
        event = payload.get("hook_event_name", "")
        out["event"] = "Stop" if event == "SubagentStop" else event
        out["session_id"] = payload.get("session_id", "")
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
        out["stop_hook_active"] = bool(payload.get("stop_hook_active", False))
        # A worktree a call made is found from where it ran, and only by
        # comparing with the snapshot its PreToolUse took under the call's id.
        # A cell's stop carries its agent_id and leaves the lead's worktrees.
        out["cwd"] = payload.get("cwd") or ""
        out["tool_use_id"] = payload.get("tool_use_id") or ""
        out["agent_id"] = payload.get("agent_id") or ""
    elif policy == "agent-waits.sh":
        # PermissionRequest names the agent that waits on the prompt, and the
        # session transcript its own sits beside; it carries no tool_use_id.
        out["agent_id"] = payload.get("agent_id") or ""
        out["agent_type"] = payload.get("agent_type") or ""
        out["session_id"] = payload.get("session_id") or ""
        out["transcript_path"] = payload.get("transcript_path") or ""
        out["tool_name"] = payload.get("tool_name") or ""
        out["tool_input"] = tool_input
    elif policy == "iterm-attention.sh":
        # The event that ended the turn, the session the tab's record must name,
        # and where its gate text is: the Stop message, or the transcript, which
        # also dates the turn, at idle_prompt.
        out["event"] = payload.get("hook_event_name", "")
        out["notification_type"] = payload.get("notification_type") or ""
        out["session_id"] = payload.get("session_id") or ""
        out["transcript_path"] = payload.get("transcript_path") or ""
        message = payload.get("last_assistant_message")
        out["last_assistant_message"] = message if isinstance(message, str) else ""
    elif policy == "session-end.sh":
        # The reason separates an answered exit prompt from a closed terminal.
        out["session_id"] = payload.get("session_id", "")
        out["reason"] = payload.get("reason", "")
        out["cwd"] = payload.get("cwd") or ""
    elif policy == "untrusted-content.sh":
        out["event"] = payload.get("hook_event_name", "")
        url = tool_input.get("url")
        if not isinstance(url, str) or not url:
            url = tool_input.get("uri")
        out["url"] = url if isinstance(url, str) else ""
    elif policy == "stall-watch.sh":
        # What still runs as the turn ends, and the turn's last message, which
        # the transcript may receive only after the hook has started.
        out["event"] = payload.get("hook_event_name") or ""
        out["session_id"] = payload.get("session_id") or ""
        out["transcript_path"] = payload.get("transcript_path") or ""
        message = payload.get("last_assistant_message")
        out["last_assistant_message"] = message if isinstance(message, str) else ""
        tasks = payload.get("background_tasks")
        out["background_tasks"] = tasks if isinstance(tasks, list) else []
    elif policy == "command-time.sh":
        # A command still running in the background, launched there or moved
        # there at its timeout, has a duration that is not its length.
        out["event"] = payload.get("hook_event_name", "")
        out["duration_ms"] = payload.get("duration_ms")
        response = payload.get("tool_response")
        out["background"] = bool(tool_input.get("run_in_background")) \
            or bool(isinstance(response, dict) and response.get("backgroundTaskId"))
    elif policy in ("proxy-file-guard.sh", "audit-keys-guard.sh", "heldout-data-guard.sh"):
        out["tool_name"] = payload.get("tool_name") or ""
        out["cwd"] = payload.get("cwd") if isinstance(payload.get("cwd"), str) else ""
        for key in ("file_path", "path", "pattern", "command", "output_mode"):
            out[key] = tool_input.get(key) if isinstance(tool_input.get(key), str) else ""
    elif policy == "pre-compact.sh":
        out["trigger"] = payload.get("trigger", "")
    return out


def main():
    if len(sys.argv) < 3:
        raise SystemExit("normalize-hook.py: usage: normalize-hook.py <policy.sh> <repo> [--agent <selector>]")
    policy, repo = sys.argv[1], sys.argv[2]
    selector = sys.argv[4] if len(sys.argv) > 4 and sys.argv[3] == "--agent" else ""

    try:
        payload = json.loads(sys.stdin.read() or "{}")
    except ValueError:
        payload = {}                           # unreadable payload -> run the policy
    if not isinstance(payload, dict):
        payload = {}

    if selector and not gate(payload, selector):
        return SKIP
    sys.stdout.write(json.dumps(normalize(payload, policy, repo)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
