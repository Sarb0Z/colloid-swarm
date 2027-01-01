#!/usr/bin/env python3
"""Drive the workflow guard against synthetic session transcripts.

Each case is a transcript, written in Claude Code's row shapes, and one tool
call. Every case runs twice: cold, on the whole transcript with no state file;
and warm, with the transcript written one row at a time and the guard called
after each row, so the cached offset and the pending Skill and Read calls carry
across calls. Each denial has an allowed twin that adds only the load it lacks,
so a guard that inverted or dropped the check fails one of the pair.

The fixture repository holds a root AGENTS.md whose workflow table lists the
kit's eleven workflows and a satellite's own, Triage, which has no skill, and
the twelve skills with their `requires`. Its config.json switches the publish
and destructive guards off: the workflow guard asks both whatever their
toggles say, so every case also shows that.
"""

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

here = pathlib.Path(__file__).resolve().parent
library = here / "hooks" / "lib" / "workflow_guard.py"
spec = importlib.util.spec_from_file_location("workflow_guard", library)
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)

fails = 0


def check(name, ok, detail=""):
    global fails
    if ok:
        print(f"ok    {name}")
    else:
        fails += 1
        print(f"FAIL  {name}{(chr(10) + '  ' + detail) if detail else ''}")


KIT = ["Answer", "Ship", "Operate", "Build", "Fix", "Write", "Research", "Spec", "Scaffold", "Verify", "Merge"]
# workflow-research requires a skill the repository does not carry.
REQUIRES = {"workflow-build": "implement-and-test", "workflow-fix": "workflow-build",
            "workflow-scaffold": "workflow-build", "workflow-research": "workflow-gone"}
ROOT = """# Agent Instructions

## Routing

| Stakes | Criterion |
|---|---|
| Disposable | Nothing is kept. |
| Standard | Kept and shipped. |

| Workflow | Covers | Skill |
|---|---|---|
{rows}
| Triage | The satellite's own intake | — |

Load the workflow's skill before its first step.
"""


def make_repository(root):
    rows = "\n".join(f"| {name} | Work of kind {name} | `workflow-{name.lower()}` |" for name in KIT)
    (root / "AGENTS.md").write_text(ROOT.format(rows=rows), encoding="utf-8")
    skills = [f"workflow-{name.lower()}" for name in KIT] + ["implement-and-test"]
    for skill in skills:
        folder = root / ".agents" / "skills" / skill
        folder.mkdir(parents=True)
        metadata = f"metadata:\n  requires: {REQUIRES[skill]}\n" if skill in REQUIRES else ""
        (folder / "SKILL.md").write_text(
            f"---\nname: {skill}\ndescription: The {skill} procedure. Load before its first step.\n"
            f"{metadata}---\n\n## When\n\nWhen the work is {skill}.\n", encoding="utf-8")
    (root / ".agents" / "config.json").write_text(json.dumps({"hooks": {
        "guard_publish": {"enabled": False}, "guard_destructive": {"enabled": False}}}), encoding="utf-8")


# --- transcript rows, in the shapes Claude Code writes -----------------------

serial = [0]


def next_id(prefix):
    serial[0] += 1
    return f"{prefix}{serial[0]:06d}"


def row(kind, message=None, **fields):
    record = {"parentUuid": None, "isSidechain": False, "type": kind}
    if message is not None:
        record["message"] = message
    record.update(fields)
    record.update(uuid=next_id("uuid-"), timestamp="2026-12-06T10:00:00.000Z", sessionId="fixture")
    return record


def said(text):
    """Assistant text."""
    return [row("assistant", {"role": "assistant", "content": [{"type": "text", "text": text}]})]


def typed(text):
    """A prompt the operator typed."""
    return [row("user", {"role": "user", "content": text}, origin={"kind": "human"})]


def queued(prompt, origin="human", mode="prompt"):
    """A message that arrived while the session was busy: a prompt the operator
    typed (origin human), a peer session's message, or a cell's report."""
    return [row("attachment", attachment={"type": "queued_command", "prompt": prompt, "commandMode": mode,
                                          "origin": {"kind": origin}, "humanTurn": origin == "human"})]


def call(name, tool_input, result, error=False):
    """A tool call and the host's answer to it."""
    tool_id = next_id("toolu_")
    answer = {"type": "tool_result", "tool_use_id": tool_id, "content": result}
    if error:
        answer["is_error"] = True
    return [row("assistant", {"role": "assistant", "content": [
                {"type": "tool_use", "id": tool_id, "name": name, "input": tool_input}]}),
            row("user", {"role": "user", "content": [answer]}, sourceToolAssistantUUID="uuid")]


def skill(name, body="Base directory for this skill."):
    """A Skill invocation, its result, and the skill body the host loads."""
    rows = call("Skill", {"skill": name}, f"Launching skill: {name}")
    tool_id = rows[0]["message"]["content"][0]["id"]
    return rows + [row("user", {"role": "user", "content": [{"type": "text", "text": body}]},
                       isMeta=True, sourceToolUseID=tool_id)]


def read(path):
    return call("Read", {"file_path": path}, "1\t---\n2\tname: skill\n")


def slash(name):
    """A slash command the operator typed, and the skill body it loads."""
    return [row("user", {"role": "user", "content":
                         f"<command-message>{name}</command-message>\n<command-name>/{name}</command-name>"},
                origin={"kind": "human"}),
            row("user", {"role": "user", "content": [{"type": "text", "text": "Base directory for this skill."}]},
                isMeta=True)]


def boundary():
    return [row("system", subtype="compact_boundary", content="Conversation compacted", level="info",
                compactMetadata={"trigger": "manual", "preTokens": 1000}),
            row("user", {"role": "user", "content": "This session is being continued. Summary follows."},
                isCompactSummary=True, isVisibleInTranscriptOnly=True)]


def noise():
    """Rows every real transcript carries that never state or load anything."""
    return [{"type": "permission-mode", "permissionMode": "default", "sessionId": "fixture"},
            {"type": "api-request-blob", "message": {"role": "assistant", "content": [
                {"type": "text", "text": "Workflow: Build"},
                {"type": "tool_use", "id": "toolu_blob", "name": "Skill", "input": {"skill": "workflow-ship"}}]}},
            row("attachment", attachment={"type": "output_style", "content": "style"})]


BUILD = "Workflow: Build · Stakes: Standard"
BUILD_LOADED = skill("workflow-build") + skill("implement-and-test")
WORKTREE = "/srv/checkout/.agents/worktrees/lane"

WRITE = ("Write", {"file_path": "/srv/checkout/src/app.py", "content": "print(1)\n"})
PUSH = ("Bash", {"command": "git push origin main"})
ARTIFACT = ("Artifact", {"action": "publish", "path": "/srv/checkout/page.html"})
# A tracked folder outside the project: the destructive guard classifies a
# recursive rm of it as broad (a path inside the project it leaves alone).
RM = ("Bash", {"command": "rm -rf /srv/app/src"})
CAT = ("Bash", {"command": "cat README.md"})
STATUS = ("Bash", {"command": "git status"})

WORKFLOW_BUILD_PATH = ".agents/skills/workflow-build/SKILL.md"
IMPLEMENT_PATH = ".agents/skills/implement-and-test/SKILL.md"

# (name, rows, tool call, expected reason: None to allow, else substrings it holds)
CASES = [
    # Denials
    ("a write after Workflow: Build with no load names the skill's path",
     said(BUILD), WRITE, ["`workflow-build`", WORKFLOW_BUILD_PATH, IMPLEMENT_PATH]),
    ("a Build write with workflow-build loaded but implement-and-test not",
     said(BUILD) + skill("workflow-build"), WRITE, ["`implement-and-test`", IMPLEMENT_PATH]),
    ("git push after Workflow: Ship, unloaded, says the dialog approval may be spent",
     said("Workflow: Ship · Stakes: Standard"), PUSH,
     ["`workflow-ship`", ".agents/skills/workflow-ship/SKILL.md", "publish-approval dialog"]),
    ("an Artifact publish after Workflow: Ship, unloaded",
     said("Workflow: Ship · Stakes: Standard"), ARTIFACT, ["`workflow-ship`"]),
    ("a write with no Workflow: line",
     said("Reading the code first."), WRITE, [guard.NO_LINE]),
    ("a write after an unlisted name (Workflow: Bulid)",
     said("Workflow: Bulid · Stakes: Standard"), WRITE, [guard.NO_LINE]),
    ("a Fix write with workflow-fix loaded but workflow-build not",
     said("Workflow: Fix · Stakes: Standard") + skill("workflow-fix"), WRITE,
     ["`workflow-build`", "`implement-and-test`"]),
    ("a Read load before a compact boundary, not repeated after it",
     said(BUILD) + read(f"/srv/checkout/{WORKFLOW_BUILD_PATH}") + read(f"/srv/checkout/{IMPLEMENT_PATH}")
     + boundary(), WRITE, ["`workflow-build`", "`implement-and-test`"]),
    ("Build loaded, then Workflow: Ship stated, then a push",
     said(BUILD) + BUILD_LOADED + said("Workflow: Ship · Stakes: Standard"), PUSH, ["`workflow-ship`"]),
    ("with the destructive guard toggled off, rm -rf of a tracked folder after Workflow: Build, unloaded",
     said(BUILD), RM, ["`workflow-build`"]),
    ("a Skill call the host answered with an error loads nothing",
     said(BUILD) + call("Skill", {"skill": "workflow-build"}, "<tool_use_error>Unknown skill</tool_use_error>",
                        error=True) + skill("implement-and-test"), WRITE, ["`workflow-build`"]),
    ("a Workflow: line in an api-request blob, which repeats old turns, is not a statement",
     noise(), WRITE, [guard.NO_LINE]),
    ("an unlisted name leaves the earlier listed line standing",
     said("Workflow: Ship · Stakes: Standard") + said("Workflow: Bulid · Stakes: Standard"), WRITE,
     ["`workflow-ship`"]),
    ("a prompt typed while the session was busy restates the workflow",
     said("Workflow: Answer · Stakes: Standard") + skill("workflow-answer")
     + queued([{"type": "text", "text": "[Image #1]\nWorkflow: Build · Stakes: Standard"},
               {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": "iVBORw0"}}]),
     WRITE, ["`workflow-build`"]),
    ("a queued prompt whose row leads with its type is still read",
     said("Workflow: Answer · Stakes: Standard") + skill("workflow-answer")
     + [{"type": record["type"], **record} for record in queued("Workflow: Build · Stakes: Standard")],
     WRITE, ["`workflow-build`"]),
    # Allowed
    ("the Build write after Skill(workflow-build) and its requirement",
     said(BUILD) + BUILD_LOADED, WRITE, None),
    ("the Build write after a Read of .claude/skills/workflow-build/SKILL.md from a worktree",
     said(BUILD) + read(f"{WORKTREE}/.claude/skills/workflow-build/SKILL.md")
     + read(f"{WORKTREE}/.claude/skills/implement-and-test/SKILL.md"), WRITE, None),
    ("the Build write after /workflow-build",
     said(BUILD) + slash("workflow-build") + skill("implement-and-test"), WRITE, None),
    ("/workflow-build typed by the operator before the session states Workflow: Build",
     slash("workflow-build") + skill("implement-and-test") + said(BUILD), WRITE, None),
    ("cat with no load and no Workflow: line",
     said("Looking around."), CAT, None),
    ("git status with no load after Workflow: Build",
     said(BUILD), STATUS, None),
    ("a Skill invocation before the boundary",
     said(BUILD) + BUILD_LOADED + boundary(), WRITE, None),
    ("Workflow: Verify. from an operator prompt is parsed",
     typed("Workflow: Verify. Check the deployed page.") + skill("workflow-verify"), WRITE, None),
    ("**Workflow:** Build is parsed",
     said("**Workflow:** Build · **Stakes:** Standard") + BUILD_LOADED, WRITE, None),
    ("a backticked Workflow: line is parsed",
     said("`Workflow: Build · Stakes: Standard`") + BUILD_LOADED, WRITE, None),
    ("a subagent's write is exempt",
     said(BUILD), WRITE + ({"agent_id": "a1b2c3", "agent_type": "implementer"},), None),
    ("a satellite-only workflow listed in its root table, with no skill",
     said("Workflow: Triage · Stakes: Standard"), WRITE, None),
    ("the routine rows of a real transcript change nothing once Build is loaded",
     noise() + said(BUILD) + BUILD_LOADED + noise(), WRITE, None),
    # The parser skips rows whose leading key names another type unread; a
    # conversation row written with `type` first must still be read.
    ("a conversation row whose first key is type is still read",
     [{"type": record["type"], **record} for record in said(BUILD) + BUILD_LOADED], WRITE, None),
    ("a required skill with no SKILL.md is not required",
     said("Workflow: Research · Stakes: Standard") + skill("workflow-research"), WRITE, None),
    # A row cut off mid-write, which also states Ship: it is skipped, and the
    # loads after it still count.
    ("a row that is not JSON is skipped and the rows after it are read",
     said(BUILD) + ['{"parentUuid":null,"type":"assistant","message":{"content":[{"type":"text",'
                    '"text":"Workflow: Ship'] + BUILD_LOADED, WRITE, None),
]

# A departure the guard takes on its own is reported on stderr, so these cases
# also need their report.
REPORTED = {
    "a required skill with no SKILL.md is not required": "does not exist; it is not required",
    "a row that is not JSON is skipped and the rows after it are read": "is not JSON; it is skipped",
}

# A Workflow: Build line in each of these is ignored: the session stated
# Answer and loaded its skill, so the write is allowed only while the line is
# not taken as the session's own.
ANSWER = said("Workflow: Answer · Stakes: Standard") + skill("workflow-answer")
IGNORED = [
    ("a tool result", call("Bash", {"command": "cat AGENTS.md"}, "Workflow: Build · Stakes: Critical")),
    ("a cell report", [row("user", {"role": "user", "content":
                                    "<task-notification>\nWorkflow: Build · Stakes: Critical\n</task-notification>"},
                           origin={"kind": "task-notification", "producer": "session-task"})]),
    ("a loaded skill body", skill("workflow-answer", body="Base directory.\nWorkflow: Build")),
    ("a compaction summary", [row("user", {"role": "user", "content": "Summary.\nWorkflow: Build · Stakes: Critical"},
                                  isCompactSummary=True, isVisibleInTranscriptOnly=True)]),
    ("a sidechain row", [row("assistant", {"role": "assistant", "content": [
        {"type": "text", "text": "Workflow: Build"}]}, isSidechain=True)]),
    ("a system reminder", [row("user", {"role": "user", "content": "<system-reminder>\nWorkflow: Build\n</system-reminder>"},
                               isMeta=True)]),
    ("an attachment", [row("attachment", attachment={"type": "hook_additional_context",
                                                     "content": ["Workflow: Build"]})]),
    ("a peer session's message", [row("user", {"role": "user", "content": "Workflow: Build"},
                                      isMeta=True, origin={"kind": "peer", "from": "uds:/tmp/peer"})]),
    ("the output of a ! command", [row("user", {"role": "user", "content":
                                                "<bash-stdout>## Routing\nWorkflow: Build · Stakes: Critical\n"
                                                "</bash-stdout><bash-stderr></bash-stderr>"})]),
    ("a peer session's queued message", queued("Workflow: Build · Stakes: Critical", origin="peer")),
    ("a cell's queued report", queued("<task-notification>\nWorkflow: Build\n</task-notification>",
                                      origin="task-notification", mode="task-notification")),
]
for where, rows in IGNORED:
    CASES.append((f"a Workflow: line inside {where} is ignored", ANSWER + rows, WRITE, None))
# The twin that shows the line would have mattered: stated by the assistant, it denies.
CASES.append(("the same Workflow: Build line, said by the assistant, is the session's",
              ANSWER + said("Workflow: Build · Stakes: Critical"), WRITE, ["`workflow-build`"]))


# --- running a case ------------------------------------------------------------


def lines(rows):
    """One transcript line per row; a row given as a string is written as it stands."""
    return "".join((record if isinstance(record, str) else json.dumps(record, separators=(",", ":"))) + "\n"
                   for record in rows)


def payload(transcript, session, tool, cwd):
    name, tool_input = tool[0], tool[1]
    document = {"session_id": session, "transcript_path": str(transcript), "cwd": cwd,
                "permission_mode": "default", "hook_event_name": "PreToolUse",
                "tool_name": name, "tool_input": tool_input, "tool_use_id": next_id("toolu_")}
    if len(tool) > 2:
        document.update(tool[2])
    return document


def state_folder(repo):
    return repo / ".agents" / ".workflow-guard"


def clear_state(repo):
    for entry in state_folder(repo).glob("*"):
        entry.unlink()


def judge(name, reason, expected):
    if expected is None:
        return reason is None, f"denied: {reason}"
    if reason is None:
        return False, "allowed"
    missing = [part for part in expected if part not in reason]
    return not missing, f"reason lacks {missing}: {reason}"


def judged(name, verdict, expected, notes):
    """judge(), plus the stderr report REPORTED names for the case."""
    ok, detail = judge(name, verdict.reason, expected)
    report = REPORTED.get(name)
    if ok and report and report not in notes.getvalue():
        return False, f"stderr lacks {report!r}"
    return ok, detail


def evaluate_quietly(document, repo, notes):
    """The verdict, with the guard's stderr notes kept for a failure's detail."""
    with contextlib.redirect_stderr(notes):
        return guard.evaluate(document, str(repo), time.time())


def run_case(repo, scratch, index, name, rows, tool, expected):
    cwd = str(repo)
    transcript = scratch / f"case-{index}.jsonl"
    # Cold: the whole transcript, no state.
    clear_state(repo)
    transcript.write_text(lines(rows), encoding="utf-8")
    notes = io.StringIO()
    verdict = evaluate_quietly(payload(transcript, f"cold-{index}", tool, cwd), repo, notes)
    ok, detail = judged(name, verdict, expected, notes)
    check(f"{name} (cold)", ok, f"{detail}\n  stderr: {notes.getvalue()!r}")
    # Warm: one row at a time, a call after each.
    clear_state(repo)
    transcript.write_text("", encoding="utf-8")
    verdict, notes = None, io.StringIO()
    for record in rows:
        with transcript.open("a", encoding="utf-8") as handle:
            handle.write(lines([record]))
        verdict = evaluate_quietly(payload(transcript, f"warm-{index}", tool, cwd), repo, notes)
    ok, detail = judged(name, verdict, expected, notes)
    check(f"{name} (warm)", ok, f"{detail}\n  stderr: {notes.getvalue()!r}")


def run_main(repo, document):
    return subprocess.run([sys.executable, str(library), str(repo)], input=json.dumps(document),
                          capture_output=True, text=True, timeout=60)


# --- the registered hook, end to end -------------------------------------------
# Seam: the command .agents/claude/settings.json registers, run as Claude Code
# runs it, through the adapter, normalize-hook.py and the policy. It catches a
# registration that is missing or matches the wrong tools, a normalizer branch
# that drops the transcript (the guard then allows every call), and a policy
# that does not run. It misses whether Claude Code fires the hook at all, which
# the fresh sessions show.

GUARDED_TOOLS = ["Edit", "Write", "MultiEdit", "NotebookEdit", "Bash", "PowerShell", "Monitor", "Artifact"]


def registered_hook():
    """The PreToolUse matcher and command that run workflow-guard.sh."""
    settings = json.loads((here / "claude" / "settings.json").read_text(encoding="utf-8"))
    found = [(group.get("matcher", ""), hook["command"]) for group in settings["hooks"]["PreToolUse"]
             for hook in group["hooks"] if "workflow-guard.sh" in hook.get("command", "")]
    return found


def hook_repository(root):
    """A fixture repository carrying copies of the adapter, the normalizer and
    the hook policies and libraries, linked as a checkout links them."""
    make_repository(root)
    shutil.copytree(here / "hooks", root / ".agents" / "hooks", ignore=shutil.ignore_patterns("__pycache__"))
    (root / ".agents" / "claude").mkdir()
    for name in ("adapter.sh", "normalize-hook.py"):
        shutil.copy2(here / "claude" / name, root / ".agents" / "claude" / name)
    (root / ".claude" / "hooks").mkdir(parents=True)
    (root / ".claude" / "hooks" / "adapter.sh").symlink_to("../../.agents/claude/adapter.sh")


def fire(command, root, document):
    environment = {key: value for key, value in os.environ.items() if key != "COLLOID_HOOK_LAUNCH"}
    environment["CLAUDE_PROJECT_DIR"] = str(root)
    return subprocess.run(["bash", "-c", command], input=json.dumps(document), cwd=root, env=environment,
                          capture_output=True, text=True, timeout=60)


def denied(result):
    try:
        envelope = json.loads(result.stdout)["hookSpecificOutput"]
    except (ValueError, KeyError, TypeError):
        return ""
    return envelope.get("permissionDecisionReason", "") if envelope.get("permissionDecision") == "deny" else ""


def fire_registered_hook(tmp):
    found = registered_hook()
    check("settings.json registers workflow-guard.sh once, for the main agent",
          len(found) == 1 and found[0][1].endswith('adapter.sh" --agent main workflow-guard.sh'), f"found={found}")
    if len(found) != 1:
        return
    matcher, command = found[0]
    check("its matcher covers the write tools and the shell and publish tools, and no read-only tool",
          all(re.fullmatch(matcher, tool) for tool in GUARDED_TOOLS)
          and not any(re.fullmatch(matcher, tool) for tool in ("Read", "Grep", "Skill", "Agent")),
          f"matcher={matcher!r}")

    root = tmp / "hooked"
    root.mkdir()
    hook_repository(root)
    transcript = tmp / "hooked.jsonl"
    transcript.write_text(lines(said(BUILD)), encoding="utf-8")

    result = fire(command, root, payload(transcript, "hooked", WRITE, str(root)))
    reason = denied(result)
    check("through the adapter, a Build write with nothing loaded is denied, naming both skills",
          result.returncode == 0 and WORKFLOW_BUILD_PATH in reason and IMPLEMENT_PATH in reason,
          f"exit={result.returncode}, stdout={result.stdout!r}, stderr={result.stderr!r}")

    result = fire(command, root, payload(transcript, "hooked", WRITE, str(root)) | {
        "agent_id": "a1b2c3d4e5f6a7b8c", "agent_type": "implementer"})
    check("through the adapter, a subagent's write in the same session is allowed",
          result.returncode == 0 and result.stdout == "",
          f"exit={result.returncode}, stdout={result.stdout!r}, stderr={result.stderr!r}")

    with transcript.open("a", encoding="utf-8") as handle:
        handle.write(lines(BUILD_LOADED))
    result = fire(command, root, payload(transcript, "hooked", WRITE, str(root)))
    check("through the adapter, the same write is allowed once both skills are loaded",
          result.returncode == 0 and result.stdout == "",
          f"exit={result.returncode}, stdout={result.stdout!r}, stderr={result.stderr!r}")


def main():
    with tempfile.TemporaryDirectory() as tmp:
        repo = pathlib.Path(tmp) / "repo"
        scratch = pathlib.Path(tmp) / "transcripts"
        repo.mkdir()
        scratch.mkdir()
        make_repository(repo)

        unknown = set(REPORTED) - {case[0] for case in CASES}
        check("every REPORTED key names a case", not unknown, f"no case named {sorted(unknown)}")
        for index, (name, rows, tool, expected) in enumerate(CASES):
            run_case(repo, scratch, index, name, rows, tool, expected)

        # This guard only asks whether a call is outward, so a push is
        # classified without the publish guard's push pass or review line: a
        # `git` first on PATH that leaves a marker must never run.
        shims = scratch / "shims"
        shims.mkdir()
        marker = scratch / "git-ran"
        (shims / "git").write_text(f"#!/bin/sh\ntouch '{marker}'\nexit 1\n", encoding="utf-8")
        (shims / "git").chmod(0o755)
        saved = os.environ["PATH"]
        os.environ["PATH"] = f"{shims}{os.pathsep}{saved}"
        try:
            kind = guard.scope({"tool_name": "Bash", "tool_input": {"command": "git push origin main"},
                                "cwd": str(repo)}, str(repo))
        finally:
            os.environ["PATH"] = saved
        check("a push is classified as publish without running git",
              kind == "publish" and not marker.exists(), f"{kind}, git ran: {marker.exists()}")

        # A row the host is still writing waits for its newline: the load in
        # it counts from the call after the row is whole.
        clear_state(repo)
        transcript = scratch / "partial.jsonl"
        rows = said(BUILD) + skill("workflow-build") + skill("implement-and-test")
        whole = lines(rows)
        cut = whole.rstrip("\n").rfind("\n") + 1 - 40
        transcript.write_text(whole[:cut], encoding="utf-8")
        first = guard.evaluate(payload(transcript, "partial", WRITE, str(repo)), str(repo), time.time())
        transcript.write_text(whole, encoding="utf-8")
        second = guard.evaluate(payload(transcript, "partial", WRITE, str(repo)), str(repo), time.time())
        check("a row still being written waits for its newline, then counts",
              first.reason is not None and second.reason is None and first.parsed < cut,
              f"first={first}, second={second}, cut={cut}")

        # A second call with no new rows parses zero bytes, cold or warm.
        for label in ("cold", "warm"):
            clear_state(repo)
            transcript = scratch / f"idle-{label}.jsonl"
            transcript.write_text(lines(said(BUILD) + BUILD_LOADED), encoding="utf-8")
            if label == "warm":
                guard.evaluate(payload(transcript, f"idle-{label}", CAT, str(repo)), str(repo), time.time())
                with transcript.open("a", encoding="utf-8") as handle:
                    handle.write(lines(said("Writing the file now.")))
            first = guard.evaluate(payload(transcript, f"idle-{label}", WRITE, str(repo)), str(repo), time.time())
            second = guard.evaluate(payload(transcript, f"idle-{label}", WRITE, str(repo)), str(repo), time.time())
            check(f"a second call with no new rows parses zero bytes ({label})",
                  first.parsed > 0 and second.parsed == 0 and second.reason is None,
                  f"first={first}, second={second}")

        # A state whose offset exceeds the transcript is parsed again from zero:
        # the cached Build loads must not outlive the transcript they came from.
        for label in ("cold", "warm"):
            clear_state(repo)
            transcript = scratch / f"shrunk-{label}.jsonl"
            transcript.write_text(lines(said(BUILD) + BUILD_LOADED + said("Done.") * 20), encoding="utf-8")
            guard.evaluate(payload(transcript, f"shrunk-{label}", WRITE, str(repo)), str(repo), time.time())
            if label == "warm":
                guard.evaluate(payload(transcript, f"shrunk-{label}", CAT, str(repo)), str(repo), time.time())
            transcript.write_text(lines(said("Workflow: Ship · Stakes: Standard")), encoding="utf-8")
            verdict = guard.evaluate(payload(transcript, f"shrunk-{label}", PUSH, str(repo)), str(repo), time.time())
            check(f"a state whose offset exceeds the transcript is reparsed from zero ({label})",
                  verdict.reason is not None and "`workflow-ship`" in verdict.reason, f"verdict={verdict}")

        # Each run deletes state files no call has written for seven days.
        clear_state(repo)
        folder = state_folder(repo)
        folder.mkdir(parents=True, exist_ok=True)
        now = time.time()
        stale, fresh = folder / "stale.json", folder / "fresh.json"
        for path, age_days in ((stale, 7.1), (fresh, 6.9)):
            path.write_text("{}", encoding="utf-8")
            os.utime(path, (now - age_days * 86400, now - age_days * 86400))
        transcript = scratch / "sweep.jsonl"
        transcript.write_text(lines(said(BUILD)), encoding="utf-8")
        guard.evaluate(payload(transcript, "sweep", CAT, str(repo)), str(repo), now)
        check("a run deletes state files older than seven days and keeps younger ones",
              not stale.exists() and fresh.exists(), f"stale exists={stale.exists()}, fresh exists={fresh.exists()}")

        # A root with no workflow table fails the call open, and the sweep still
        # deletes an old told marker, so a broken root cannot pile them up.
        root = repo / "AGENTS.md"
        table = root.read_text(encoding="utf-8")
        root.write_text("# Agent Instructions\n\nNo routing table here.\n", encoding="utf-8")
        marker = folder / "old-session.told"
        marker.write_text("", encoding="utf-8")
        os.utime(marker, (now - 7.1 * 86400, now - 7.1 * 86400))
        result = run_main(repo, payload(transcript, "broken-root", WRITE, str(repo)))
        root.write_text(table, encoding="utf-8")
        check("a root with no workflow table allows the call and still sweeps an old told marker",
              result.returncode == 0 and '"deny"' not in result.stdout and not marker.exists(),
              f"exit={result.returncode} stdout={result.stdout!r} marker exists={marker.exists()}")

        # Two parallel calls leave one valid state file, and no temporary file.
        transcript = scratch / "parallel.jsonl"
        transcript.write_text(lines(said(BUILD) + BUILD_LOADED + said("Done.") * 200), encoding="utf-8")
        size = transcript.stat().st_size
        for label in ("cold", "warm"):
            clear_state(repo)
            document = payload(transcript, "parallel", WRITE, str(repo))
            if label == "warm":
                run_main(repo, document)
                with transcript.open("a", encoding="utf-8") as handle:
                    handle.write(lines(said("More.") * 200))
                size = transcript.stat().st_size
            started = [subprocess.Popen([sys.executable, str(library), str(repo)], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                       for _ in range(2)]
            outputs = [process.communicate(json.dumps(document), timeout=60) for process in started]
            files = sorted(path.name for path in state_folder(repo).iterdir())
            try:
                saved = json.loads((state_folder(repo) / "parallel.json").read_text(encoding="utf-8"))
            except (OSError, ValueError) as error:
                saved = {"error": str(error)}
            check(f"two parallel calls leave one valid state file ({label})",
                  files == ["parallel.json"] and saved.get("offset") == size
                  and saved.get("stated") == "Build" and all(not out and not err for out, err in outputs),
                  f"files={files}, saved offset={saved.get('offset')} of {size}, outputs={outputs}")

        # An unreadable transcript allows the call and says so on stderr. The
        # session's first such failure also reaches the operator as the hook's
        # systemMessage, and a later one does not.
        failed = "workflow-guard: cannot read the transcript"
        for label in ("cold", "warm"):
            clear_state(repo)
            transcript = scratch / f"gone-{label}.jsonl"
            document = payload(transcript, f"gone-{label}", WRITE, str(repo))
            if label == "warm":
                transcript.write_text(lines(said(BUILD)), encoding="utf-8")
                run_main(repo, document)
            transcript.unlink(missing_ok=True)
            first, second = run_main(repo, document), run_main(repo, document)
            try:
                shown = json.loads(first.stdout)
            except ValueError:
                shown = {}
            check(f"an unreadable transcript allows the call, telling the operator once and stderr each time ({label})",
                  first.returncode == 0 and list(shown) == ["systemMessage"] and failed in shown["systemMessage"]
                  and failed in first.stderr and second.returncode == 0 and second.stdout == ""
                  and failed in second.stderr,
                  f"first: exit={first.returncode}, stdout={first.stdout!r}, stderr={first.stderr!r}; "
                  f"second: exit={second.returncode}, stdout={second.stdout!r}, stderr={second.stderr!r}")

        # Parallel calls failing at once show the operator the failure once.
        clear_state(repo)
        document = payload(scratch / "gone-parallel.jsonl", "gone-parallel", WRITE, str(repo))
        started = [subprocess.Popen([sys.executable, str(library), str(repo)], stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                   for _ in range(4)]
        outputs = [process.communicate(json.dumps(document), timeout=60) for process in started]
        shown = [out for out, _ in outputs if "systemMessage" in out]
        check("of four parallel calls failing at once, one tells the operator",
              len(shown) == 1 and all(failed in err for _, err in outputs), f"outputs={outputs}")

        # The hook's own output: a deny envelope on stdout, nothing on stderr.
        clear_state(repo)
        transcript = scratch / "envelope.jsonl"
        transcript.write_text(lines(said(BUILD)), encoding="utf-8")
        result = run_main(repo, payload(transcript, "envelope", WRITE, str(repo)))
        try:
            envelope = json.loads(result.stdout)["hookSpecificOutput"]
        except (ValueError, KeyError, TypeError):
            envelope = {}
        check("main() prints the PreToolUse deny envelope",
              result.returncode == 0 and envelope.get("permissionDecision") == "deny"
              and envelope.get("hookEventName") == "PreToolUse"
              and WORKFLOW_BUILD_PATH in envelope.get("permissionDecisionReason", ""),
              f"exit={result.returncode}, stdout={result.stdout!r}, stderr={result.stderr!r}")

        # Case-insensitive workflow lines (`Workflow: build` and `workflow: build`)
        # both pass the byte pre-filter and map to canonical Build.
        for label, line_text in (("Workflow: build", "Workflow: build · Stakes: Standard"),
                                 ("workflow: build", "workflow: build · Stakes: Standard")):
            clear_state(repo)
            transcript = scratch / f"lc-{label.split(':')[0]}.jsonl"
            transcript.write_text(lines(said(line_text)), encoding="utf-8")
            result = run_main(repo, payload(transcript, f"lc-{label.split(':')[0]}", WRITE, str(repo)))
            env_lc = json.loads(result.stdout).get("hookSpecificOutput", {}) if result.stdout.strip() else {}
            check(f"case-insensitive `{label}` is recognized and names workflow-build",
                  result.returncode == 0 and env_lc.get("permissionDecision") == "deny"
                  and "`workflow-build`" in env_lc.get("permissionDecisionReason", ""),
                  f"stdout={result.stdout!r}")

        # Missing library in workflow-guard.sh emits systemMessage once per session
        # and stderr on every call.
        missing_dir = pathlib.Path(tmp) / "missing-lib"
        (missing_dir / ".agents" / "hooks" / "policy").mkdir(parents=True)
        shutil.copy2(here / "hooks" / "policy" / "workflow-guard.sh",
                     missing_dir / ".agents" / "hooks" / "policy" / "workflow-guard.sh")
        miss_in = json.dumps({"session_id": "miss-sess"})
        miss1 = subprocess.run(["bash", str(missing_dir / ".agents" / "hooks" / "policy" / "workflow-guard.sh")],
                               input=miss_in, text=True, capture_output=True)
        miss2 = subprocess.run(["bash", str(missing_dir / ".agents" / "hooks" / "policy" / "workflow-guard.sh")],
                               input=miss_in, text=True, capture_output=True)
        m1_json = json.loads(miss1.stdout) if miss1.stdout.strip() else {}
        check("workflow-guard.sh emits systemMessage once per session when workflow_guard.py is missing",
              miss1.returncode == 0 and "systemMessage" in m1_json and "missing" in m1_json["systemMessage"]
              and "missing" in miss1.stderr and miss2.returncode == 0 and miss2.stdout == ""
              and "missing" in miss2.stderr,
              f"first=({miss1.returncode},{miss1.stdout!r},{miss1.stderr!r}) second=({miss2.returncode},{miss2.stdout!r},{miss2.stderr!r})")

        fire_registered_hook(pathlib.Path(tmp))

    print()
    print("ALL PASS" if not fails else f"{fails} FAILED")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
