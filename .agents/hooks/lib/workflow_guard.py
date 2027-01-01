#!/usr/bin/env python3
"""Refuse a session's first file write, and its first outward or destructive
command, until the skill of the workflow it stated is loaded.

Usage: workflow_guard.py [<repo>]        # PreToolUse payload on stdin

Input  (stdin JSON): a Claude Code PreToolUse payload: tool_name, tool_input,
transcript_path, session_id, cwd, permission_mode, and agent_id, which only a
spawned subagent carries; project_dir when an adapter adds it. <repo> is the
main checkout, whose root `AGENTS.md` lists the workflows and whose
`.agents/skills/` holds their skills.
Output: exit 0 always. Stdout carries the PreToolUse envelope with
permissionDecision "deny" when the guard refuses; nothing when it allows, except
a `systemMessage` the first time in a session that the guard itself fails.

The root's routing load rule says to load `workflow-<name>` before the
workflow's first step. A pointer to a playbook was skipped in most sessions, so
this checks the load where it matters: at the first call that writes a file,
publishes, or destroys. A read-only call never needs the skill.

What a session stated and loaded is read from its transcript:

- the stated workflow is the latest `Workflow: <Name>` line, in assistant text
  or a prompt the operator typed, whose name the first column of the root's
  workflow table lists; a prompt typed while the session is busy is stored
  only as a `queued_command` attachment whose origin is `human`, and counts as
  typed; tool results, cell reports, loaded skill bodies, compaction summaries
  and rows the host writes are not statements;
- a skill is invoked by a `Skill` call the host answered without an error, or
  by a `/<skill>` command row, and stays invoked across a compaction, since
  Claude Code re-attaches invoked skills;
- a skill is read by a `Read` of `.agents/skills/<skill>/SKILL.md` or
  `.claude/skills/<skill>/SKILL.md`, answered without an error, and the
  compaction boundary forgets it.

Transcripts reach hundreds of megabytes, and the hook runs on every write and
shell call, so the state above is cached per session in
`.agents/.workflow-guard/<session>.json` with the byte offset parsed so far,
and only the rows past it are read. Parallel tool calls run the hook at once:
each writes its state to a temporary file and renames it, so the file is
always one whole state.

Its own failure (a payload it cannot read, a transcript it cannot open, a
root with no workflow table) allows the call and says so on stderr: the guard
is a reminder to load instructions, not a safety gate. The publish and
destructive guards stay the gates, and run beside it. The first failure in a
session also reaches the operator as the hook's `systemMessage`, since a guard
that fails open on every call would otherwise look the same as one that
passes them; `<session>.told` beside the state file records it, created
exclusively so that parallel calls failing at once show it once.
"""

import importlib.util
import json
import os
import re
import sys
import tempfile
import time
from collections import namedtuple

HERE = os.path.dirname(os.path.abspath(__file__))

WRITE_TOOLS = frozenset({"Edit", "Write", "MultiEdit", "NotebookEdit"})
SHELL_TOOLS = frozenset({"Bash", "PowerShell", "Monitor"})
STATED = re.compile(r"^[*`]*Workflow:[*`]*\s+([A-Za-z]+)", re.MULTILINE | re.IGNORECASE)
WORKFLOW_NAME = re.compile(r"[A-Z][a-z]+")
SKILL_READ = re.compile(r"(?:^|/)(?:\.agents|\.claude)/skills/([^/]+)/SKILL\.md$")
SLASH_COMMAND = re.compile(r"<command-name>/([^<\s]+)</command-name>")
# User-role rows the host writes on its own, outside isMeta: a background
# task's report, a reminder, the output of a `!` command or a local slash
# command (`/model`, `/context`).
HOST_WRITTEN = ("<task-notification>", "<system-reminder>", "<bash-stdout>", "<local-command-stdout>")
# A row the parser needs holds one of these. Every other row is skipped
# unparsed, and so is a row whose leading key names a type that is not user,
# assistant, system or attachment (api-request blobs, queue operations,
# titles; an attachment carries a prompt typed while the session is busy): together
# they keep a cold parse of a 390 MB transcript to a scan for these bytes.
MARKERS = (b"orkflow:", b"ORKFLOW:", b'"Skill"', b"SKILL.md", b"compact_boundary", b"<command-name>")
TYPED_LEAD = b'{"type":"'
KEPT_TYPES = (b'{"type":"user"', b'{"type":"assistant"', b'{"type":"system"', b'{"type":"attachment"')

STATE_FOLDER = os.path.join(".agents", ".workflow-guard")
STATE_MAX_AGE_SECONDS = 7 * 86400

NO_LINE = "State `Workflow: <name> · Stakes: <level>`, then load its skill."
SPENT_APPROVAL = (" If the operator approved this call in the publish-approval dialog, that approval "
                  "may be spent on this denied call, so the retry asks again.")

Verdict = namedtuple("Verdict", "reason parsed")


class GuardError(Exception):
    """A condition under which the guard cannot judge the call, so it allows it."""


class State:
    """What one session stated and loaded, and how far its transcript is read."""

    def __init__(self, transcript):
        self.transcript = transcript
        self.reset()

    def reset(self):
        self.offset = 0
        self.stated = None
        self.invoked = set()
        self.read = set()
        # tool_use id -> ("skill" | "read", skill name), until its result arrives
        self.pending = {}

    def loaded(self):
        return self.invoked | self.read

    def dump(self):
        return {"transcript": self.transcript, "offset": self.offset, "stated": self.stated,
                "invoked": sorted(self.invoked), "read": sorted(self.read),
                "pending": {key: list(value) for key, value in sorted(self.pending.items())}}

    @classmethod
    def from_document(cls, document, transcript):
        """The state a file holds, or a fresh one when it describes another
        transcript or a transcript that has since shrunk below its offset."""
        state = cls(transcript)
        if document.get("transcript") != transcript:
            return state
        offset = document.get("offset")
        stated = document.get("stated")
        invoked, read, pending = document.get("invoked"), document.get("read"), document.get("pending")
        if (not isinstance(offset, int) or offset < 0 or not (stated is None or isinstance(stated, str))
                or not isinstance(invoked, list) or not isinstance(read, list) or not isinstance(pending, dict)):
            raise ValueError("its fields do not have the state's shape")
        state.offset, state.stated = offset, stated
        state.invoked = {name for name in invoked if isinstance(name, str)}
        state.read = {name for name in read if isinstance(name, str)}
        state.pending = {key: (value[0], value[1]) for key, value in pending.items()
                         if isinstance(value, list) and len(value) == 2
                         and value[0] in ("skill", "read") and isinstance(value[1], str)}
        return state


# --- the workflow table and the skills -------------------------------------


def table_cells(line):
    """The stripped cells of a Markdown table row, or None for any other line."""
    line = line.strip()
    if not line.startswith("|"):
        return None
    return [cell.strip().strip("*`").strip() for cell in line.strip("|").split("|")]


def workflow_names(repo):
    """The names the first column of the root's workflow table lists: the
    first table whose first header cell is `Workflow`."""
    path = os.path.join(repo, "AGENTS.md")
    try:
        with open(path, encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except OSError as error:
        raise GuardError(f"cannot read {path} ({error.strerror or error})") from error
    for index, line in enumerate(lines):
        cells = table_cells(line)
        if not cells or cells[0] != "Workflow":
            continue
        names = set()
        for row in lines[index + 1:]:
            cells = table_cells(row)
            if cells is None:
                break
            if WORKFLOW_NAME.fullmatch(cells[0]):
                names.add(cells[0])
        if names:
            return names
    raise GuardError(f"{path} has no workflow table (a table whose first column is headed Workflow)")


def skill_path(name):
    return os.path.join(".agents", "skills", name, "SKILL.md")


def requirements(path):
    """The skills a SKILL.md requires: frontmatter `metadata:` → `requires:`,
    a space-separated string, as Agent Skills keeps metadata string to string."""
    with open(path, encoding="utf-8") as handle:
        lines = handle.read().splitlines()
    if not lines or lines[0].strip() != "---":
        return []
    inside = False
    for line in lines[1:]:
        if line.strip() == "---":
            break
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if line[:1] not in (" ", "\t"):
            inside = line.split("#", 1)[0].rstrip() == "metadata:"
            continue
        key, colon, value = line.strip().partition(":")
        if inside and colon and key == "requires":
            return value.strip().strip("'\"").split()
    return []


def required_skills(repo, skill):
    """The skill and every skill it requires, transitively, in the order a
    reader loads them. A required skill with no SKILL.md in the repository
    cannot be loaded, so it is reported and not required."""
    order, index = [skill], 0
    while index < len(order):
        name = order[index]
        index += 1
        for needed in requirements(os.path.join(repo, skill_path(name))):
            if needed in order:
                continue
            if os.path.isfile(os.path.join(repo, skill_path(needed))):
                order.append(needed)
            else:
                print(f"workflow-guard: {name} requires {needed}, but {skill_path(needed)} does not exist; "
                      "it is not required.", file=sys.stderr)
    return order


# --- reading the transcript ------------------------------------------------


def stated_in(text, names):
    """The last listed workflow a text states (case-insensitive, mapped to its
    canonical Title-Case name), or None."""
    by_lower = {name.lower(): name for name in names}
    found = None
    for match in STATED.finditer(text):
        canonical = by_lower.get(match.group(1).lower())
        if canonical is not None:
            found = canonical
    return found


def text_of(content):
    """A message's text: the string itself, or its text blocks joined."""
    if isinstance(content, str):
        return content
    return "\n".join(block["text"] for block in content if isinstance(block, dict)
                     and block.get("type") == "text" and isinstance(block.get("text"), str)) \
        if isinstance(content, list) else ""


def apply(row, state, names):
    """Fold one transcript row into the state."""
    kind = row.get("type")
    if row.get("isSidechain"):
        return
    if kind == "system":
        if row.get("subtype") == "compact_boundary":
            state.read.clear()
        return
    if kind == "attachment":
        # Every other attachment is the host's or a peer's: hook context, a
        # cell's report, another session's message.
        attachment = row.get("attachment")
        if (isinstance(attachment, dict) and attachment.get("type") == "queued_command"
                and isinstance(attachment.get("origin"), dict) and attachment["origin"].get("kind") == "human"):
            state.stated = stated_in(text_of(attachment.get("prompt")), names) or state.stated
        return
    message = row.get("message")
    if kind not in ("user", "assistant") or not isinstance(message, dict):
        return
    content = message.get("content")
    if kind == "assistant":
        for block in content if isinstance(content, list) else ():
            if not isinstance(block, dict):
                continue
            if block.get("type") == "text" and isinstance(block.get("text"), str):
                state.stated = stated_in(block["text"], names) or state.stated
            elif block.get("type") == "tool_use" and isinstance(block.get("id"), str):
                tool_input = block.get("input") if isinstance(block.get("input"), dict) else {}
                if block.get("name") == "Skill" and isinstance(tool_input.get("skill"), str):
                    state.pending[block["id"]] = ("skill", tool_input["skill"].strip().lstrip("/"))
                elif block.get("name") == "Read" and isinstance(tool_input.get("file_path"), str):
                    match = SKILL_READ.search(tool_input["file_path"])
                    if match:
                        state.pending[block["id"]] = ("read", match.group(1))
        return
    blocks = content if isinstance(content, list) else []
    results = [block for block in blocks if isinstance(block, dict) and block.get("type") == "tool_result"]
    for block in results:
        tool_use_id = block.get("tool_use_id")
        how, name = state.pending.pop(tool_use_id, (None, None)) if isinstance(tool_use_id, str) else (None, None)
        if how and block.get("is_error") is not True:
            (state.invoked if how == "skill" else state.read).add(name)
    # isMeta marks what the host injects under the user role: skill bodies,
    # reminders, peer sessions' messages.
    if results or row.get("isMeta") or row.get("isCompactSummary"):
        return
    text = text_of(content)
    if text.lstrip().startswith(HOST_WRITTEN):
        return
    state.invoked.update(SLASH_COMMAND.findall(text))
    state.stated = stated_in(text, names) or state.stated


def relevant(line, pending):
    if line.startswith(TYPED_LEAD) and not line.startswith(KEPT_TYPES):
        return False
    if any(marker in line for marker in MARKERS):
        return True
    return bool(pending) and any(key.encode() in line for key in pending)


def advance(state, names):
    """Fold the transcript's complete rows past the cached offset into the
    state, and return the bytes parsed. A row still being written, with no
    newline yet, waits for the next call."""
    path = state.transcript
    if state.offset > os.path.getsize(path):
        state.reset()
    parsed = 0
    with open(path, "rb") as handle:
        handle.seek(state.offset)
        for line in handle:
            if not line.endswith(b"\n"):
                break
            start = state.offset + parsed
            parsed += len(line)
            if not relevant(line, state.pending):
                continue
            try:
                row = json.loads(line)
            except ValueError:
                print(f"workflow-guard: the row at byte {start} of {path} is not JSON; it is skipped.",
                      file=sys.stderr)
                continue
            if isinstance(row, dict):
                apply(row, state, names)
    state.offset += parsed
    return parsed


# --- the state file ----------------------------------------------------------


def state_file(folder, session_id, transcript):
    """The session's state file, named by its session id, or by the
    transcript's file name when the payload carries none."""
    session = session_id if isinstance(session_id, str) and session_id else \
        os.path.splitext(os.path.basename(transcript))[0]
    session = re.sub(r"[^A-Za-z0-9_-]", "", session)
    if not session:
        raise GuardError("the payload names no session and the transcript's file name gives none")
    return os.path.join(folder, session + ".json")


def load_state(path, transcript):
    try:
        with open(path, encoding="utf-8") as handle:
            document = json.load(handle)
        if not isinstance(document, dict):
            raise ValueError("it is not a JSON object")
        return State.from_document(document, transcript)
    except FileNotFoundError:
        return State(transcript)
    except (OSError, ValueError) as error:
        print(f"workflow-guard: {path} is unreadable ({error}); the transcript is parsed from the start.",
              file=sys.stderr)
        return State(transcript)


def save_state(path, state):
    """Write the state whole: to a temporary file beside it, then a rename."""
    folder = os.path.dirname(path)
    temporary = None
    try:
        os.makedirs(folder, exist_ok=True)
        descriptor, temporary = tempfile.mkstemp(dir=folder, prefix="." + os.path.basename(path), suffix=".tmp")
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(state.dump(), handle)
        os.replace(temporary, path)
    except OSError as error:
        print(f"workflow-guard: cannot save {path} ({error}); the next call parses again.", file=sys.stderr)
        if temporary and os.path.exists(temporary):
            os.remove(temporary)


def sweep(folder, now):
    """Delete the state files, the told markers, and any temporary file a dead
    hook left, that no call has written for STATE_MAX_AGE_SECONDS."""
    try:
        entries = list(os.scandir(folder))
    except FileNotFoundError:
        return
    for entry in entries:
        try:
            if entry.is_file() and now - entry.stat().st_mtime > STATE_MAX_AGE_SECONDS:
                os.remove(entry.path)
        except FileNotFoundError:
            continue                    # a parallel call removed it first
        except OSError as error:
            print(f"workflow-guard: cannot remove the stale {entry.path} ({error}).", file=sys.stderr)


# --- the other guards ----------------------------------------------------------

_guards = {}


def guard(file_name):
    """A sibling guard, loaded by path once per process, as guard-publish.py
    loads guard-destructive.py."""
    if file_name not in _guards:
        spec = importlib.util.spec_from_file_location(
            file_name.removesuffix(".py").replace("-", "_"), os.path.join(HERE, file_name))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _guards[file_name] = module
    return _guards[file_name]


def scope(payload, repo):
    """What brings the call under this guard: "write", "publish",
    "destructive", or None for a call it never refuses. The publish and
    destructive guards are asked whatever their own toggles say: switching
    one off ends its refusals, not this guard's reach."""
    # debt: workflow-guard-shell-writes
    tool_name, tool_input = payload["tool_name"], payload["tool_input"]
    if tool_name in WRITE_TOOLS:
        return "write"
    if tool_name not in SHELL_TOOLS and tool_name != "Artifact":
        return None
    if guard("guard-publish.py").outward(payload, repo):
        return "publish"
    command = tool_input.get("command")
    if tool_name in SHELL_TOOLS and isinstance(command, str) and command.strip():
        project = payload.get("project_dir")
        if guard("guard-destructive.py").verdict(command, project if isinstance(project, str) and project else repo):
            return "destructive"
    return None


# --- the decision ----------------------------------------------------------------


def missing_reason(stated, missing):
    named = ", ".join(f"`{name}` ({skill_path(name)})" for name in missing)
    return (f"This session stated `Workflow: {stated}`, and this call needs its skills loaded first. "
            f"Not loaded: {named}. Invoke each with the Skill tool, or read its SKILL.md, then retry.")


def evaluate(payload, repo, now):
    """The verdict on one PreToolUse payload: a denial reason or None, and the
    transcript bytes this call parsed. In order:

    1. a subagent's call is allowed: cells are exempt;
    2. the transcript past the cached offset is parsed into the session's state;
    3. the stated workflow's skill and every skill it requires are loaded: allow,
       before any command is classified;
    4. the call is not a write, nor a command the publish or destructive guard
       acts on: allow;
    5. no listed `Workflow:` line: deny, asking for one;
    6. the stated workflow is listed but has no skill (a satellite's own): allow;
    7. otherwise deny, naming each skill not loaded and its path.
    """
    if not isinstance(payload, dict):
        raise GuardError("the hook payload is not a JSON object")
    if isinstance(payload.get("agent_id"), str) and payload["agent_id"].strip():
        return Verdict(None, 0)
    transcript = payload.get("transcript_path")
    if not isinstance(payload.get("tool_name"), str) or not isinstance(payload.get("tool_input"), dict):
        raise GuardError("the hook payload names no tool call")
    if not isinstance(transcript, str) or not transcript:
        raise GuardError("the hook payload names no transcript")
    # Swept before the root is read, so a checkout whose table cannot be read
    # still ages out the told markers its failures leave.
    folder = os.path.join(repo, STATE_FOLDER)
    sweep(folder, now)
    names = workflow_names(repo)
    path = state_file(folder, payload.get("session_id"), transcript)
    state = load_state(path, transcript)
    try:
        parsed = advance(state, names)
    except OSError as error:
        raise GuardError(f"cannot read the transcript {transcript} ({error.strerror or error})") from error
    if parsed:
        save_state(path, state)
    missing = None
    if state.stated:
        skill = f"workflow-{state.stated.lower()}"
        if os.path.isfile(os.path.join(repo, skill_path(skill))):
            missing = [name for name in required_skills(repo, skill) if name not in state.loaded()]
            if not missing:
                return Verdict(None, parsed)
    reach = scope(payload, repo)
    if reach is None:
        return Verdict(None, parsed)
    note = SPENT_APPROVAL if reach == "publish" else ""
    if not state.stated:
        return Verdict(NO_LINE + note, parsed)
    if missing is None:
        return Verdict(None, parsed)
    return Verdict(missing_reason(state.stated, missing) + note, parsed)


def enabled(repo):
    """`hooks.workflow_guard.enabled`, layered from policy.json and config.json; on by default."""
    config = guard("config.py")
    return config.read(config.load(os.path.join(repo, ".agents", "config.json")),
                       "hooks.workflow_guard.enabled", True)


def tell_once(repo, raw, problem):
    """Report the guard's own failure: on stderr every time, and as the hook's
    `systemMessage` the first time in a session. The marker beside the state
    file is created exclusively, so of several calls failing at once only one
    shows it. A payload that names no session cannot be marked, so its failures
    stay on stderr."""
    line = f"workflow-guard: {problem}; the call is allowed."
    print(line, file=sys.stderr)
    try:
        payload = json.loads(raw or "{}")
    except ValueError:
        return
    if not isinstance(payload, dict):
        return
    folder = os.path.join(repo, STATE_FOLDER)
    transcript = payload.get("transcript_path")
    try:
        path = state_file(folder, payload.get("session_id"), transcript if isinstance(transcript, str) else "")
    except GuardError:
        return
    marker = os.path.splitext(path)[0] + ".told"
    try:
        os.makedirs(folder, exist_ok=True)
        os.close(os.open(marker, os.O_CREAT | os.O_EXCL | os.O_WRONLY))
    except FileExistsError:
        return
    except OSError as error:
        print(f"workflow-guard: cannot create {marker} ({error}), so the operator is not shown this failure.",
              file=sys.stderr)
        return
    print(json.dumps({"systemMessage": line + " It allows every call it cannot judge; "
                                              "later failures in this session go to stderr only."}))


def main():
    repo = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
    raw = sys.stdin.read()
    try:
        if not enabled(repo):
            return 0
        verdict = evaluate(json.loads(raw or "{}"), repo, time.time())
    except GuardError as error:
        tell_once(repo, raw, str(error))
        return 0
    except Exception as error:      # a reminder, not a gate: its own defect allows the call
        tell_once(repo, raw, f"{type(error).__name__}: {error}")
        return 0
    if verdict.reason:
        print(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": verdict.reason,
        }}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
