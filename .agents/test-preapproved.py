#!/usr/bin/env python3
"""Hold test-permissions.sh to its refusals.

test-permissions.sh reads this repository's own settings and registry, where no
server lists `preapproved` and every deny rule is well formed, so these
refusals never run there. This test runs the shipped script on a scratch copy
of the scaffold (symlinks to every file but the registry and the settings) with
a fixture outward server: one valid pair must pass, and each mutation of it must
fail with its own message.

Misses: a write tool that is in no list passes by design, so the author takes
the ask rules from the server's live tool list (`.agents/README.md`).
"""

import json
import pathlib
import subprocess
import sys
import tempfile

source = pathlib.Path(__file__).resolve().parent.parent
fails = 0


def check(name, ok, detail=""):
    global fails
    print(f"{'ok   ' if ok else 'FAIL '} {name}")
    if not ok:
        fails += 1
        print(f"  {detail}")


def scaffold(scratch, settings, registry):
    """A scratch repository whose files are the carrier's, but for the two it is given."""
    agents = scratch / ".agents"
    (agents / "claude").mkdir(parents=True)
    for entry in (source / ".agents").iterdir():
        if entry.name not in ("claude", "mcp.json"):
            (agents / entry.name).symlink_to(entry)
    for entry in (source / ".agents/claude").iterdir():
        if entry.name != "settings.json":
            (agents / "claude" / entry.name).symlink_to(entry)
    (scratch / ".claude").symlink_to(source / ".claude")
    (agents / "mcp.json").write_text(json.dumps(registry))
    (agents / "claude/settings.json").write_text(json.dumps(settings))


def valid():
    """(settings, registry) with a server `fx` that pre-approves two tools."""
    settings = json.loads((source / ".agents/claude/settings.json").read_text())
    registry = json.loads((source / ".agents/mcp.json").read_text())
    registry["mcpServers"]["fx"] = {
        "description": "Fixture outward server.", "enabled": False, "outward": True,
        "preapproved": ["add_comment", "move_*"], "type": "http", "url": "https://fixture.invalid/mcp"}
    permissions = settings["permissions"]
    permissions["allow"] = [*permissions.get("allow", []), "mcp__fx__add_comment", "mcp__fx__move_*"]
    permissions["ask"] = [*permissions["ask"], "mcp__fx__create_card"]
    permissions["deny"] = [*permissions["deny"], *(f"mcp__fx__{verb}*" for verb in
                                                   ("delete", "remove", "destroy", "archive"))]
    return settings, registry


def drop(rules, rule):
    rules.remove(rule)


def run(name, mutate, message):
    settings, registry = valid()
    mutate(settings["permissions"], registry["mcpServers"]["fx"])
    with tempfile.TemporaryDirectory() as tmp:
        scratch = pathlib.Path(tmp)
        scaffold(scratch, settings, registry)
        ran = subprocess.run(["bash", str(scratch / ".agents/test-permissions.sh")], capture_output=True,
                             text=True, cwd=scratch)
    output = ran.stdout + ran.stderr
    if message is None:
        check(name, ran.returncode == 0 and "permission rules passed" in output, output)
    else:
        check(name, ran.returncode != 0 and message in output, f"exit {ran.returncode}: {output}")


run("a valid pre-approved server passes", lambda permissions, server: None, None)
run("a blanket ask rule is refused",
    lambda permissions, server: permissions["ask"].append("mcp__fx"), "blanket ask rule")
run("a missing allow rule is refused",
    lambda permissions, server: drop(permissions["allow"], "mcp__fx__add_comment"), "missing")
run("an extra allow rule is refused",
    lambda permissions, server: permissions["allow"].append("mcp__fx__create_card"), "extra")
run("a server with no ask rule for its other tools is refused",
    lambda permissions, server: drop(permissions["ask"], "mcp__fx__create_card"), "asks none of the others")
run("a specific ask rule under a pre-approved glob is refused",
    lambda permissions, server: permissions["ask"].append("mcp__fx__move_card"), "overrides")
run("an ask glob over a pre-approved tool is refused",
    lambda permissions, server: permissions["ask"].append("mcp__fx__add*"), "overrides")
run("a deny rule over a pre-approved tool is refused",
    lambda permissions, server: permissions["deny"].append("mcp__fx__move_card"), "overrides")
run("a missing archive deny is refused",
    lambda permissions, server: drop(permissions["deny"], "mcp__fx__archive*"), "archive*")
run("an unused built-in may be denied",
    lambda permissions, server: permissions["deny"].append("ReportFindings"), None)
run("a deny of a built-in that sessions need is refused",
    lambda permissions, server: permissions["deny"].append("Read"), "unknown deny rule: 'Read'")
run("a malformed MCP deny rule is refused",
    lambda permissions, server: permissions["deny"].append("mcp_fx__delete*"), "unknown deny rule: 'mcp_fx__delete*'")

sys.exit(1 if fails else 0)
