#!/usr/bin/env bash
# Drive the Antigravity (`agy`) renderer, scoped rules, and plugin validator.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$repo" <<'PY'
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

source = Path(sys.argv[1])
sys.path.insert(0, str(source / ".agents"))
import mcp_agy

fails = 0


def check(label, ok, detail=""):
    global fails
    if ok:
        print(f"ok    {label}")
    else:
        print(f"FAIL  {label}" + (f": {detail}" if detail else ""))
        fails += 1


def parse_rule_frontmatter(path):
    text = path.read_text(encoding="utf-8")
    assert text.startswith("---\n"), path
    end = text.find("\n---\n", 4)
    assert end > 0, path
    scalars, lists, current_list = {}, {}, None
    for line in text[4:end].splitlines():
        stripped = line.strip()
        if stripped.startswith("- ") and current_list is not None:
            lists[current_list].append(stripped[2:].strip().strip("'\""))
            continue
        current_list = None
        key, sep, val = line.partition(":")
        if not sep:
            continue
        key, val = key.strip(), val.strip()
        if not val:
            lists[key] = []
            current_list = key
        else:
            scalars[key] = val.strip("'\"")
    return scalars, lists


def validate_plugin(directory, label):
    if shutil.which("agy") is None:
        return None
    result = subprocess.run(
        ["agy", "plugin", "validate", "--strict", "--json", str(directory)],
        capture_output=True, text=True,
    )
    ok = result.returncode == 0
    check(label, ok, (result.stdout or result.stderr).strip())
    try:
        return json.loads(result.stdout) if result.stdout.strip() else {}
    except ValueError:
        return {}


# --- 1. Fixture rendering and error gates -----------------------------------

# The plugin is named after the repository folder, and agy refuses MCP tool
# names over 64 characters, so the fixture folder gets a short fixed name.
scratch = Path(tempfile.mkdtemp(prefix="agy-test-"))
work = scratch / "fx"
try:
    (work / ".agents/claude").mkdir(parents=True)
    (work / ".agents/personas").mkdir()
    (work / ".agents/claude/settings.json").write_text(json.dumps({
        "permissions": {"deny": [
            "mcp__fx-stdio__danger_tool",
            "mcp__fx-stdio__wildcard*",
            "Bash(rm -rf:*)",
        ]}
    }))
    (work / ".agents/claude/output-style.md").write_text(
        "---\nname: fixture\ndescription: Fixture style\n---\n\nStyle body.\n"
    )
    (work / ".agents/personas/explorer.md").write_text(
        '---\nname: explorer\ndescription: Reads only.\n'
        'tools: ["Read", "Glob", "Grep", "LSP"]\nmodel: "haiku"\n---\n\nExplore.\n'
    )
    (work / ".agents/personas/qa-verifier.md").write_text(
        '---\nname: qa-verifier\ndescription: Verifies behavior.\n'
        'tools: ["Read", "Write", "Bash", "TaskStop", "mcp__fx-stdio__*"]\n'
        'disallowedTools: ["Write", "mcp__fx-stdio__danger_tool"]\n'
        'model: "sonnet"\neffort: "medium"\nmcpServers: ["fx-stdio"]\n---\n\nVerify.\n'
    )
    (work / ".agents/personas/reviewer.md").write_text(
        '---\nname: reviewer\ndescription: Reviews diffs.\n'
        'tools: ["Read", "Bash"]\neffort: "high"\n---\n\nReview.\n'
    )

    servers = {
        "fx-stdio": {
            "enabled": True, "type": "stdio", "command": "npx", "args": ["-y", "fx"],
            "cwd": "/tmp", "env": {"KEEP": "val", "PASS": "${PASS}", "PASS2": "$PASS2"},
        },
        "fx-http": {"enabled": True, "type": "http", "url": "https://fixture.invalid/mcp"},
        "fx-keyed-hdr": {
            "enabled": True, "type": "http", "url": "https://fixture.invalid/keyed",
            "headers": {"Authorization": "Bearer ${FX_API_KEY}"},
        },
        "fx-keyed-url": {
            "enabled": True, "type": "http", "url": "https://fixture.invalid/mcp?k=${FX_URL_KEY}",
        },
        "fx-sse": {"enabled": True, "type": "sse", "url": "https://fixture.invalid/sse"},
        "fx-off": {"enabled": False, "type": "stdio", "command": "npx", "args": ["-y", "off"]},
        "fx-noagy": {
            "enabled": True, "hosts": ["claude"], "type": "stdio",
            "command": "npx", "args": ["-y", "noagy"],
        },
    }

    # agy refuses tool names over 64 characters, and the plugin name is part of
    # every tool name, so a long folder name is shortened to its initials plus
    # four characters of its hash, which keep two repositories apart.
    long_slug = mcp_agy._plugin_slug(Path("/x/copper-river"))
    check("a long folder name gives a short plugin id",
          re.fullmatch(r"cr-[0-9a-f]{4}", long_slug) is not None, long_slug)
    check("two folders with the same initials get different ids",
          long_slug != mcp_agy._plugin_slug(Path("/x/cedar-ridge")),
          (long_slug, mcp_agy._plugin_slug(Path("/x/cedar-ridge"))))
    check("a short folder name stays as it is",
          mcp_agy._plugin_slug(Path("/x/Fx")) == "fx", mcp_agy._plugin_slug(Path("/x/Fx")))

    rendered = mcp_agy.payload(work, servers)
    main_mcp = rendered["main"]["mcp"]["mcpServers"]
    keyed_mcp = rendered["keyed"]["mcp"]["mcpServers"]

    check("non-keyed stdio and http servers land in main plugin",
          set(main_mcp) == {"fx-stdio", "fx-http"}, main_mcp)
    check("stdio drops passthrough env vars, keeps literals, applies exact disabledTools",
          main_mcp["fx-stdio"] == {
              "command": "npx", "args": ["-y", "fx"], "cwd": "/tmp",
              "env": {"KEEP": "val"}, "disabledTools": ["danger_tool"],
          }, main_mcp["fx-stdio"])
    check("SSE, disabled, and host-excluded servers are omitted",
          not ({"fx-sse", "fx-off", "fx-noagy"} & (set(main_mcp) | set(keyed_mcp))))
    check("keyed servers route to companion plugin with native variables",
          set(keyed_mcp) == {"fx-keyed-hdr", "fx-keyed-url"}
          and keyed_mcp["fx-keyed-hdr"]["variables"][0]["name"] == "FX_API_KEY"
          and keyed_mcp["fx-keyed-url"]["variables"][0]["name"] == "FX_URL_KEY", keyed_mcp)
    check("plugin manifests derive distinct names from repo folder",
          rendered["main"]["manifest"]["name"].endswith("-agy")
          and rendered["keyed"]["manifest"]["name"].endswith("-agy-keyed"))
    check("style frontmatter is stripped", rendered["main"]["rules"] == "Style body.\n")

    qa_md = rendered["main"]["agents"]["qa-verifier"]
    check("qa-verifier maps core tools, subtracts disallowed Write, sets inheritMcp, drops Claude-only keys",
          'model: "flash"' in qa_md
          and "inheritMcp: true" in qa_md
          and 'tools: ["read_file", "run_command", "manage_task"]' in qa_md
          and "mcp__fx-stdio__*" not in qa_md
          and "disallowedTools:" not in qa_md
          and "effort:" not in qa_md
          and "mcpServers:" not in qa_md, qa_md)
    check("explorer maps haiku to flash_lite, deduplicates read_file, sets inheritMcp false",
          'model: "flash_lite"' in rendered["main"]["agents"]["explorer"]
          and "inheritMcp: false" in rendered["main"]["agents"]["explorer"]
          and 'tools: ["read_file"]' in rendered["main"]["agents"]["explorer"])
    check("reviewer defaults model to inherit and sets inheritMcp false",
          'model: "inherit"' in rendered["main"]["agents"]["reviewer"]
          and "inheritMcp: false" in rendered["main"]["agents"]["reviewer"]
          and "effort:" not in rendered["main"]["agents"]["reviewer"])

    # Stale agent, zero-main-server mcp_config.json, and keyed plugin pruning
    mcp_agy.write_plugins(work, rendered)
    stale = work / mcp_agy.PLUGIN_DIR / "agents/stale.md"
    stale.write_text("stale")
    no_servers = mcp_agy.payload(work, {})
    mcp_agy.write_plugins(work, no_servers)
    check("write_plugins prunes stale agents, empty mcp_config.json, and empty keyed plugin",
          not stale.exists()
          and not (work / mcp_agy.PLUGIN_DIR / "mcp_config.json").exists()
          and not (work / mcp_agy.KEYED_PLUGIN_DIR).exists())

    # Restore keyed plugin for live validator check
    mcp_agy.write_plugins(work, rendered)
    if shutil.which("agy") is not None:
        main_report = validate_plugin(work / mcp_agy.PLUGIN_DIR,
                                      "agy plugin validate --strict accepts fixture main plugin")
        check("fixture main plugin reports 3 agents, 2 mcpServers, 1 rule",
              main_report.get("components", {}).get("agents") == 3
              and main_report.get("components", {}).get("mcpServers") == 2
              and main_report.get("components", {}).get("rules") == 1, main_report)
        keyed_report = validate_plugin(work / mcp_agy.KEYED_PLUGIN_DIR,
                                       "agy plugin validate --strict accepts fixture keyed plugin")
        check("fixture keyed plugin reports 2 mcpServers",
              keyed_report.get("components", {}).get("mcpServers") == 2, keyed_report)
    else:
        print("host validator: skipped (agy not on PATH)")

    # Refusal gates: unknown tool, unknown disallowed tool, unknown model, built-in collision, empty tools
    bad_cases = [
        ("unknown tool", '---\nname: x\ndescription: d\ntools: ["NoSuchTool"]\n---\nBody.\n',
         "no agy equivalent"),
        ("unknown disallowed tool", '---\nname: x\ndescription: d\ntools: ["Read"]\ndisallowedTools: ["Bogus"]\n---\nBody.\n',
         "disallowed tool 'Bogus' has no agy equivalent"),
        ("unknown model", '---\nname: x\ndescription: d\ntools: ["Read"]\nmodel: "mystery"\n---\nBody.\n',
         "no agy tier mapping"),
        ("built-in agent collision", '---\nname: research\ndescription: d\ntools: ["Read"]\n---\nBody.\n',
         "collides with a built-in agy agent"),
        ("empty tools", '---\nname: x\ndescription: d\ntools: []\n---\nBody.\n',
         "grants no tools"),
    ]
    for label, text, needle in bad_cases:
        bad = Path(tempfile.mkdtemp(prefix="agy-bad-"))
        try:
            (bad / ".agents/personas").mkdir(parents=True)
            (bad / ".agents/personas/bad.md").write_text(text)
            try:
                mcp_agy.agents(bad)
            except SystemExit as error:
                check(f"refuses {label}", needle in str(error), str(error))
            else:
                check(f"refuses {label}", False, "no error raised")
        finally:
            shutil.rmtree(bad)
finally:
    shutil.rmtree(scratch)

# --- 2. Scoped rules frontmatter check --------------------------------------

rule_files = sorted((source / ".agents/rules").glob("*.md"))
check("rules directory has rule files", len(rule_files) > 0)
for rule in rule_files:
    scalars, lists = parse_rule_frontmatter(rule)
    globs = [item.strip() for item in scalars.get("globs", "").split(",") if item.strip()]
    paths = lists.get("paths", [])
    covered = bool(paths) and all((p in globs or f"**/{p}" in globs) for p in paths)
    ok = (
        scalars.get("trigger") == "glob"
        and bool(globs)
        and all(g.startswith("**/") and "{" not in g and "}" not in g for g in globs)
        and covered
    )
    check(f"rule {rule.name} has valid agy trigger: glob and globs:", ok,
          f"trigger={scalars.get('trigger')!r} paths={len(paths)} globs={globs!r}")

# --- 3. Carrier sources and live generated parity ---------------------------

raw_registry = (source / ".agents/mcp.json").read_text().replace("${REPO_ROOT}", str(source.resolve()))
registry = json.loads(raw_registry)["mcpServers"]
carrier = mcp_agy.payload(source, registry)
check("carrier renders all personas",
      len(carrier["main"]["agents"]) == len(list((source / mcp_agy.PERSONAS).glob("*.md"))))
check("carrier renders style", bool(carrier["main"]["rules"].strip()))
# A repository may keep playwright off, so the deny is proved on an in-memory
# copy of the registry with it on: it reaches agy wherever the server is enabled.
playwright_on = mcp_agy.payload(
    source, {**registry, "playwright": {**registry["playwright"], "enabled": True}})
check("carrier playwright disables browser_run_code_unsafe",
      "browser_run_code_unsafe" in playwright_on["main"]["mcp"]["mcpServers"]["playwright"].get(
          "disabledTools", []))

# colloid-only
scratch = {"scrapling": {**registry["scrapling"], "enabled": True}}
check("Scrapling enabled renders no agy server",
      mcp_agy.payload(source, scratch)["main"]["mcp"] is None
      and mcp_agy.payload(source, scratch)["keyed"] is None)
# /colloid-only

generated = source / mcp_agy.PLUGIN_DIR
if generated.exists():
    cur_manifest = json.loads((generated / "plugin.json").read_text())
    check("generated agy manifest matches fresh render",
          cur_manifest == carrier["main"]["manifest"], "run `python3 .agents/mcp.py sync`")
    check("generated agy style matches fresh render",
          (generated / "rules/AGENTS.md").read_text() == carrier["main"]["rules"],
          "run `python3 .agents/mcp.py sync`")
    gen_agents = {p.stem: p.read_text() for p in (generated / "agents").glob("*.md")}
    check("generated agy agents match fresh render",
          gen_agents == carrier["main"]["agents"], "run `python3 .agents/mcp.py sync`")
    gen_mcp_path = generated / "mcp_config.json"
    if carrier["main"]["mcp"] is not None:
        gen_mcp = json.loads(gen_mcp_path.read_text())["mcpServers"]
        fresh_mcp = carrier["main"]["mcp"]["mcpServers"]
        check("generated agy mcp_config servers and disabledTools match fresh render",
              set(gen_mcp) == set(fresh_mcp)
              and all(gen_mcp[name].get("disabledTools") == fresh_mcp[name].get("disabledTools")
                      for name in fresh_mcp),
              "run `python3 .agents/mcp.py sync`")
    else:
        check("generated agy mcp_config absent when no main servers", not gen_mcp_path.exists())
    gen_keyed = source / mcp_agy.KEYED_PLUGIN_DIR
    check("generated agy-keyed presence matches fresh render",
          gen_keyed.exists() == (carrier["keyed"] is not None), "run `python3 .agents/mcp.py sync`")
    if shutil.which("agy") is not None:
        validate_plugin(generated, "agy plugin validate --strict accepts repo .agents/plugins/agy")
        if gen_keyed.exists():
            validate_plugin(gen_keyed, "agy plugin validate --strict accepts repo .agents/plugins/agy-keyed")
else:
    print(f"skip  {mcp_agy.PLUGIN_DIR} is absent; run `python3 .agents/mcp.py sync`")

print()
if fails:
    print(f"{fails} FAILURE(S)")
    sys.exit(1)
print("ALL PASS")
# On GitHub the suite runner forwards this line to the run page as a notice.
if shutil.which("agy") is None and os.environ.get("GITHUB_ACTIONS") == "true":
    print("::notice title=Antigravity validator skipped::agy is not on PATH; static renderer and rule checks still ran.")
PY
