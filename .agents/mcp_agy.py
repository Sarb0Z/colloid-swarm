"""Antigravity (`agy`) host rendering: workspace plugins for MCP, personas, and style.

Renders `.agents/plugins/agy/` from `.agents/mcp.json`, `.agents/personas/*.md`,
`.agents/claude/settings.json`, and `.agents/claude/output-style.md`. Servers
carrying `${VAR}` placeholders go into an on-demand `.agents/plugins/agy-keyed/`
plugin with native `variables` metadata so the main plugin stays active by default.
"""

import hashlib
import json
import re
import shutil
import tempfile
from pathlib import Path

import mcp_hosts

PLUGIN_DIR = ".agents/plugins/agy"
KEYED_PLUGIN_DIR = ".agents/plugins/agy-keyed"
PERSONAS = ".agents/personas"

_STYLE = ".agents/claude/output-style.md"
_SETTINGS = ".agents/claude/settings.json"
_BUILTIN_AGENTS = frozenset({"self", "browser", "research", "deepagent", "review-agent"})
_BUILTIN_VARS = frozenset({"PLUGIN_ROOT", "PLUGIN_DATA"})
_MODELS = {"haiku": "flash_lite", "sonnet": "flash", "opus": "inherit", "fable": "pro"}
_TOOLS = {
    "Read": ("read_file",), "Glob": ("read_file",), "Grep": ("read_file",), "LSP": ("read_file",),
    "Edit": ("edit_file",), "MultiEdit": ("edit_file",), "NotebookEdit": ("edit_file",),
    "Write": ("write_file",), "Bash": ("run_command", "manage_task"), "TaskStop": ("manage_task",),
    "WebSearch": ("search_web",), "WebFetch": ("search_web",),
    "Task": ("invoke_subagent",), "Agent": ("invoke_subagent",), "Skill": (),
}
_ENV_REF = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}")
_AGENT_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]*")
_MCP_EXACT = re.compile(r"^mcp__([^_*]+)__([^*]+)$")
_BLOCK_SCALAR = (">", "|")


def _fail(message):
    raise SystemExit(f"mcp: {message}")


def _frontmatter(path, text):
    if not text.startswith("---\n"):
        return {}, text.strip()
    end = text.find("\n---\n", 4)
    if end < 0:
        return {}, text.strip()
    fields = {}
    for line in text[4:end].splitlines():
        key, separator, value = line.partition(":")
        if not separator:
            continue
        key, value = key.strip(), value.strip()
        if value[:1] in _BLOCK_SCALAR or " #" in value:
            _fail(f"{path} uses a YAML form this adapter does not parse: {key}: {value}")
        fields[key] = value.strip("\"'")
    return fields, text[end + 5:].strip()


def _string_list(fields, key, path):
    raw = fields.get(key)
    if raw is None:
        return []
    try:
        value = json.loads(raw)
    except ValueError:
        _fail(f"{path}: {key} is not a JSON list")
    if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
        _fail(f"{path}: {key} must be a list of strings")
    return value


_SLUG_MAX = 8


def _plugin_slug(repo):
    """The plugin id's repository part. agy prefixes every MCP tool name with
    `mcp_<plugin>_<server>_` and refuses names over 64 characters, so a folder
    name longer than `_SLUG_MAX` becomes its words' initials plus four hex
    characters of its hash: short, and still distinct between two repositories
    whose initials match, since plugin names share one global namespace."""
    slug = re.sub(r"[^a-z0-9-]+", "-", repo.name.lower()).strip("-") or "workspace"
    if len(slug) <= _SLUG_MAX:
        return slug
    initials = "".join(word[0] for word in slug.split("-") if word)
    return f"{initials}-{hashlib.sha1(slug.encode()).hexdigest()[:4]}"


def _var_title(name):
    return " ".join(part.capitalize() for part in name.split("_") if part) or name


def _collect_vars(value, found):
    if isinstance(value, str):
        found.update(m for m in _ENV_REF.findall(value) if m not in _BUILTIN_VARS)
    elif isinstance(value, list):
        for item in value:
            _collect_vars(item, found)
    elif isinstance(value, dict):
        for item in value.values():
            _collect_vars(item, found)


def _disabled_mcp_tools(repo):
    path = repo / _SETTINGS
    if not path.is_file():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except ValueError as error:
        _fail(f"{_SETTINGS}: invalid JSON ({error})")
    disabled = {}
    for entry in data.get("permissions", {}).get("deny", []):
        match = _MCP_EXACT.fullmatch(entry) if isinstance(entry, str) else None
        if match:
            disabled.setdefault(match.group(1), set()).add(match.group(2))
    return {server: sorted(tools) for server, tools in disabled.items()}


def server_config(name, server, disabled_tools=()):
    """Return `(record, has_variables)` for one registry entry, or `(None, False)`."""
    server_type = server.get("type")
    if server_type == "stdio":
        record = {"command": server["command"]}
        if server.get("args"):
            record["args"] = list(server["args"])
        if "cwd" in server:
            record["cwd"] = server["cwd"]
        env = {
            key: value for key, value in server.get("env", {}).items()
            if value not in (f"${{{key}}}", f"${key}")
        }
        if env:
            record["env"] = env
    elif server_type == "http":
        record = {"url": server["url"]}
        if server.get("headers"):
            record["headers"] = dict(server["headers"])
    else:
        return None, False

    if disabled_tools:
        record["disabledTools"] = sorted(set(disabled_tools))
    refs = set()
    _collect_vars(record, refs)
    if refs:
        record["variables"] = [
            {"name": var, "title": _var_title(var),
             "description": f"Credential or setting for the {name} MCP server."}
            for var in sorted(refs)
        ]
    return record, bool(refs)


def _map_tools(tools, label):
    mapped, wants_mcp = [], False
    for name in tools:
        if name.startswith("mcp__"):
            wants_mcp = True
            continue
        targets = _TOOLS.get(name)
        if targets is None:
            _fail(f"{label}: tool {name!r} has no agy equivalent")
        for target in targets:
            if target not in mapped:
                mapped.append(target)
    if not mapped:
        _fail(f"{label} grants no agy tools")
    return mapped, wants_mcp


def _subtract_disallowed(tools, disallowed, label):
    blocked = set()
    for name in disallowed:
        if name.startswith("mcp__"):
            continue
        targets = _TOOLS.get(name)
        if targets is None:
            _fail(f"{label}: disallowed tool {name!r} has no agy equivalent")
        blocked.update(targets)
    remaining = [tool for tool in tools if tool not in blocked]
    if not remaining:
        _fail(f"{label} leaves no agy tools after disallowedTools")
    return remaining


def _render_agent(path, text):
    label = f"{PERSONAS}/{path.name}"
    fields, body = _frontmatter(path, text)
    name, description = fields.get("name", path.stem), fields.get("description")
    if not name or not description or not body:
        _fail(f"{label} needs a name, a description, and a body")
    if not _AGENT_NAME.fullmatch(name):
        _fail(f"{label}: invalid agent name {name!r}")
    if name in _BUILTIN_AGENTS:
        _fail(f"{label}: agent name {name!r} collides with a built-in agy agent")
    raw_tools = _string_list(fields, "tools", label)
    if not raw_tools:
        _fail(f"{label} grants no tools")
    tools, wants_mcp = _map_tools(raw_tools, label)
    tools = _subtract_disallowed(tools, _string_list(fields, "disallowedTools", label), label)
    raw_model = fields.get("model")
    model = "inherit" if raw_model is None else _MODELS.get(raw_model)
    if model is None:
        _fail(f"{label}: model {raw_model!r} has no agy tier mapping")
    lines = [
        "---", f"name: {json.dumps(name)}", f"description: {json.dumps(description)}",
        "subagent: true", "mainAgent: false", f"model: {json.dumps(model)}",
        f"inheritMcp: {'true' if wants_mcp else 'false'}", f"tools: {json.dumps(tools)}",
        "---", "", body, "",
    ]
    return name, "\n".join(lines)


def agents(repo):
    """Render `.agents/personas/*.md` as Antigravity plugin agent files."""
    rendered = {}
    for path in sorted((repo / PERSONAS).glob("*.md")):
        name, content = _render_agent(path, path.read_text(encoding="utf-8"))
        if name in rendered:
            _fail(f"{PERSONAS}/{path.name}: duplicate agent name {name!r}")
        rendered[name] = content
    if not rendered:
        _fail(f"{PERSONAS} holds no persona")
    return rendered


def style(repo):
    """Strip frontmatter from `.agents/claude/output-style.md` for `rules/AGENTS.md`."""
    _, body = _frontmatter(_STYLE, (repo / _STYLE).read_text(encoding="utf-8"))
    if not body:
        _fail(f"{_STYLE} has no body")
    return body + "\n"


def _manifest(name, display, description):
    return {"name": name, "displayName": display, "version": "1.0.0", "description": description}


def payload(repo, servers):
    """Build the main and optional keyed Antigravity workspace plugins."""
    slug, disabled = _plugin_slug(repo), _disabled_mcp_tools(repo)
    main_servers, keyed_servers = {}, {}
    for name, server in servers.items():
        if not (server["enabled"] and mcp_hosts.renders(server, "agy")):
            continue
        record, keyed = server_config(name, server, disabled.get(name, ()))
        if record is not None:
            (keyed_servers if keyed else main_servers)[name] = record
    return {
        "main": {
            "manifest": _manifest(f"{slug}-agy", f"{repo.name} (agy)",
                                  "MCP servers, personas, and output style rendered from .agents/."),
            "mcp": {"mcpServers": main_servers} if main_servers else None,
            "agents": agents(repo),
            "rules": style(repo),
        },
        "keyed": (
            {"manifest": _manifest(f"{slug}-agy-keyed", f"{repo.name} (agy keyed MCP)",
                                   "Keyed remote MCP servers rendered from .agents/mcp.json."),
             "mcp": {"mcpServers": keyed_servers}}
            if keyed_servers else None
        ),
    }


def _atomic_write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = None
    try:
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False, encoding="utf-8") as out:
            temp = Path(out.name)
            out.write(content)
        temp.chmod(0o644)
        temp.replace(path)
    except BaseException:
        if temp is not None and temp.exists():
            temp.unlink()
        raise


def write_plugins(repo, data):
    """Write `.agents/plugins/agy/` and write or prune `.agents/plugins/agy-keyed/`."""
    main_dir, main = repo / PLUGIN_DIR, data["main"]
    _atomic_write(main_dir / "plugin.json", json.dumps(main["manifest"], indent=2) + "\n")
    _atomic_write(main_dir / "rules/AGENTS.md", main["rules"])
    mcp_path = main_dir / "mcp_config.json"
    if main["mcp"] is not None:
        _atomic_write(mcp_path, json.dumps(main["mcp"], indent=2) + "\n")
    elif mcp_path.exists():
        mcp_path.unlink()

    agents_dir = main_dir / "agents"
    agents_dir.mkdir(parents=True, exist_ok=True)
    wanted = {f"{name}.md" for name in main["agents"]}
    for stale in agents_dir.glob("*.md"):
        if stale.name not in wanted:
            stale.unlink()
    for name, content in main["agents"].items():
        _atomic_write(agents_dir / f"{name}.md", content)

    keyed_dir, keyed = repo / KEYED_PLUGIN_DIR, data["keyed"]
    if keyed is not None:
        _atomic_write(keyed_dir / "plugin.json", json.dumps(keyed["manifest"], indent=2) + "\n")
        _atomic_write(keyed_dir / "mcp_config.json", json.dumps(keyed["mcp"], indent=2) + "\n")
    elif keyed_dir.exists():
        shutil.rmtree(keyed_dir)
