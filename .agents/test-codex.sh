#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# mcp.py rewrites every host's generated files under the root it sits in, so it
# runs on a fixture copy and the checkout's own files stay untouched. The small
# inputs are copied, and plugins/, which mcp.py generates and git does not
# track, is a folder of the fixture's own; every other entry directly under
# .agents/ is linked, since
# mcp.py checks that the commands the registry names exist. Only .agents/* is
# linked: a registry command or cwd outside .agents/ or under worktrees is
# missing in the fixture, and mcp.py then fails with "missing repository-owned".
fixture="$(mktemp -d)"
stripped=""
trap 'rm -rf "$fixture" "$stripped"' EXIT
mkdir -p "$fixture/.agents/claude" "$fixture/.agents/codex" "$fixture/.agents/plugins" "$fixture/.claude" "$fixture/.kimi"
cp "$repo"/.agents/mcp*.py "$fixture/.agents/"
cp -R "$repo/.agents/lib" "$repo/.agents/personas" "$fixture/.agents/"
cp "$repo/.agents/mcp.json" "$repo/.agents/policy.json" "$fixture/.agents/"
[[ -f "$repo/.agents/config.json" ]] && cp "$repo/.agents/config.json" "$fixture/.agents/"
cp "$repo/.agents/codex/config.toml" "$fixture/.agents/codex/"
cp "$repo/.agents/claude/settings.json" "$repo/.agents/claude/output-style.md" "$fixture/.agents/claude/"
shopt -u dotglob  # keeps .agents/.browser, which holds browser credentials, and other dot entries out of the links
for source in "$repo"/.agents/*; do
  name="$(basename "$source")"
  linked="$fixture/.agents/$name"
  [[ "$name" == worktrees || "$name" == __pycache__ || -e "$linked" ]] || ln -s "$source" "$linked"
done
PYTHONDONTWRITEBYTECODE=1 python3 "$fixture/.agents/mcp.py"

python3 - "$repo" "$fixture" <<'PY'
import json
from pathlib import Path
import tomllib
import sys

repo = Path(sys.argv[1])
fixture = Path(sys.argv[2])
expected = {
    "explorer": "gpt-5.6-luna / low",
    "implementer": "gpt-5.6-terra / medium",
    "learning-reporter": None,
    "mechanic": "gpt-5.6-luna / low",
    "qa-verifier": "gpt-5.6-terra / medium",
    "researcher": "gpt-5.6-terra / medium",
    "reviewer": "gpt-5.6-sol / high",
}
claude_models = {
    "explorer": "haiku",
    "implementer": "sonnet",
    "learning-reporter": None,
    "mechanic": "haiku",
    "qa-verifier": "sonnet",
    "researcher": "sonnet",
    "reviewer": None,
}

personas = {path.stem for path in (repo / ".agents/personas").glob("*.md")}
if personas != set(expected):
    raise SystemExit(f"unexpected canonical personas: {sorted(personas)}")

for name, dispatch in expected.items():
    source = (repo / ".agents/personas" / f"{name}.md").read_text()
    if not source.startswith("---\n") or source.count("\n---\n") != 1:
        raise SystemExit(f"{name}: expected one YAML frontmatter block")
    model = claude_models[name]
    if model is None:
        if "\nmodel:" in source.split("\n---\n", 1)[0]:
            raise SystemExit(f"{name}: must not invent a Claude model default")
    elif f'\nmodel: "{model}"' not in source.split("\n---\n", 1)[0]:
        raise SystemExit(f"{name}: missing Claude model {model}")
    path = repo / ".codex/agents" / f"{name}.toml"
    with path.open("rb") as stream:
        record = tomllib.load(stream)
    description = record.get("description", "")
    if dispatch is None:
        if "Default dispatch:" in description:
            raise SystemExit(f"{name}: must not invent a dispatch default")
    elif f"Default dispatch: {dispatch}." not in description:
        raise SystemExit(f"{name}: missing exact dispatch {dispatch}")
    if not record.get("developer_instructions", "").strip():
        raise SystemExit(f"{name}: empty developer instructions")

with (repo / ".agents/mcp.json").open("rb") as stream:
    registry = json.load(stream)["mcpServers"]
with (fixture / ".codex/config.toml").open("rb") as stream:
    config = tomllib.load(stream)
codex = config.get("mcp_servers", {})
assert config["approval_policy"] == "on-request"
assert config["approvals_reviewer"] == "auto_review"
assert config["default_permissions"] == "repo-autonomous"
assert config["features"]["network_proxy"] is True
# Subagent concurrency must be stated, not inherited: an unset cap reads to an
# agent as a ceiling the host imposes and the repository cannot raise.
agents = config.get("agents", {})
assert agents.get("enabled", True) is True, "project config disables subagents"
threads = agents.get("max_concurrent_threads_per_session")
assert isinstance(threads, int) and not isinstance(threads, bool) and threads > 0, \
    "state the subagent concurrency cap as a positive integer"
default_profile = config["permissions"]["repo-autonomous"]
assert default_profile["extends"] == ":workspace"
workspace = default_profile["filesystem"][":workspace_roots"]
assert workspace == {".git": "write", ".agents": "write", ".codex": "write"}
assert "network" not in default_profile
localhost_profile = config["permissions"]["repo-localhost"]
assert localhost_profile["extends"] == "repo-autonomous"
assert localhost_profile["network"]["enabled"] is True
assert localhost_profile["network"]["allow_upstream_proxy"] is False
assert localhost_profile["network"]["domains"] == {"localhost": "allow", "127.0.0.1": "allow"}
expected_states = {
    name: server["enabled"] and "${" not in server.get("url", "")
    for name, server in registry.items()
    if server.get("type") in {"stdio", "http"}
    and "codex" in server.get("hosts", ["codex"])
}
states = {name: body.get("enabled", True) for name, body in codex.items()}
if states != expected_states:
    raise SystemExit(f"Codex MCP states {states} != registry states {expected_states}")
for name, server in registry.items():
    timeout = server.get("codex_startup_timeout_sec")
    if timeout is not None and codex[name].get("startup_timeout_sec") != timeout:
        raise SystemExit(f"Codex MCP timeout for {name} was not generated")

with (repo / ".agents/codex/hooks.json").open(encoding="utf-8") as stream:
    codex_hooks = json.load(stream)["hooks"]
# colloid-only
starts = codex_hooks.get("SubagentStart", [])
if len(starts) != 1 or "genome-inject.sh" not in json.dumps(starts[0]):
    raise SystemExit("Codex must inject one genome from native SubagentStart")
# /colloid-only
source_group = next(
    (group for group in codex_hooks["PostToolUse"]
     if "sources-capture.sh" in json.dumps(group)), None,
)
if source_group is None:
    raise SystemExit("Codex source-capture hook is missing")
codex_matcher = source_group["matcher"]
# The matcher is generated from the registry, so a tool is only owed capture
# where its server is registered; a satellite that dropped a server has
# nothing to capture for it.
with (repo / ".agents/mcp.json").open(encoding="utf-8") as stream:
    registry = json.load(stream)["mcpServers"]
import re
for server, tool in (
    ("playwright", "mcp__playwright__browser_navigate"),
    ("research-mcp", "mcp__research-mcp__fetch_readable"),
    ("research-mcp", "mcp__research-mcp__resolve_open_access"),
    ("context7", "mcp__context7__resolve-library-id"),
    ("context7", "mcp__context7__query-docs"),
    ("exa", "mcp__plugin_exa_exa__web_search_exa"),
):
    if server not in registry:
        continue
    if re.fullmatch(codex_matcher, tool) is None:
        raise SystemExit(f"Codex source matcher misses {tool}")

with (repo / ".agents/claude/settings.json").open(encoding="utf-8") as stream:
    claude_hooks = json.load(stream)["hooks"]
claude_source = next(
    group for group in claude_hooks["PostToolUse"]
    if "sources-capture.sh" in json.dumps(group)
)
for tool in ("WebSearch", "WebFetch", "mcp__context7__query-docs"):
    if re.fullmatch(claude_source["matcher"], tool) is None:
        raise SystemExit(f"Claude source matcher misses {tool}")
PY

# Prints `checked` or `skipped`. A kit exported without Kimi has no
# .kimi/config.toml.example, and the check must pass there too.
check_kimi() {
  python3 - "$1" <<'PY'
import json
from pathlib import Path
import re
import sys
import tomllib

repo = Path(sys.argv[1])
with (repo / ".agents/mcp.json").open(encoding="utf-8") as stream:
    registry = json.load(stream)["mcpServers"]
kimi_path = repo / ".kimi/config.toml.example"
if kimi_path.is_file():
    kimi_config_text = kimi_path.read_text()
    # colloid-only
    if "adapter.sh genome-inject.sh" in kimi_config_text:
        raise SystemExit("Kimi must not register an output-discarding genome hook")
    # /colloid-only
    with kimi_path.open("rb") as stream:
        kimi_config = tomllib.load(stream)
    kimi_source = next(
        hook for hook in kimi_config["hooks"]
        if "sources-capture.sh" in hook["command"]
    )
    for server, tool in (("", "WebSearch"), ("", "FetchURL"),
                         ("research-mcp", "mcp__research-mcp__fetch_readable"),
                         ("exa", "mcp__plugin_exa_exa__web_search_exa")):
        if server and server not in registry:
            continue
        if re.fullmatch(kimi_source["matcher"], tool) is None:
            raise SystemExit(f"Kimi source matcher misses {tool}")
    print("checked")
else:
    print("skipped")
PY
}

check_kimi_in() {  # <root> <expected: checked|skipped>
  local got
  got="$(check_kimi "$1")"
  [[ "$got" == "$2" ]] || { echo "test-codex: Kimi check reported '$got', expected '$2' for $1" >&2; exit 1; }
}

[[ -f "$repo/.kimi/config.toml.example" ]] && check_kimi_in "$repo" checked || check_kimi_in "$repo" skipped
# The branch above only runs where Kimi ships; this one runs everywhere.
stripped="$(mktemp -d)"
mkdir -p "$stripped/.agents"
cp "$repo/.agents/mcp.json" "$stripped/.agents/mcp.json"
check_kimi_in "$stripped" skipped

loader=skipped
if command -v codex >/dev/null 2>&1; then
  python3 - "$fixture" <<'PY'
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import tomllib

repo = Path(sys.argv[1])
with (repo / ".codex/config.toml").open("rb") as stream:
    names = set(tomllib.load(stream).get("mcp_servers", {}))
# Codex reads a project's config only once the project is trusted, and the
# operator's own CODEX_HOME trusts only the checkouts they opened.
with tempfile.TemporaryDirectory(prefix="test-codex-home.") as home:
    (Path(home) / "config.toml").write_text(f'[projects."{repo.resolve()}"]\ntrust_level = "trusted"\n')
    try:
        result = subprocess.run(
            ["codex", "mcp", "list"], cwd=repo, text=True,
            capture_output=True, timeout=60, env={**os.environ, "CODEX_HOME": home},
        )
    except subprocess.TimeoutExpired:
        raise SystemExit("test-codex: `codex mcp list` timed out after 60 seconds")
if result.returncode:
    raise SystemExit("test-codex: Codex rejected project config:\n" + result.stderr)
missing = sorted(name for name in names if name not in result.stdout)
if missing:
    raise SystemExit(f"test-codex: Codex did not expose project MCP records: {missing}")
PY
  # `codex mcp list` reads only config.toml, so a malformed hooks.json passes it.
  # hooks/list is the loader that parses hooks.json. A scratch CODEX_HOME that
  # trusts the project keeps the operator's own config out of the result and
  # unwritten; Codex reports a parse failure as a warning on an empty hook list.
  python3 - "$repo" <<'PY'
import json
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile
import time

repo = Path(sys.argv[1])


def host_hooks(project: Path, home: Path):
    """Return (hooks, diagnostics) as Codex's hooks/list reports them for project."""
    home.mkdir(exist_ok=True)
    (home / "config.toml").write_text(
        f'[projects."{project.resolve()}"]\ntrust_level = "trusted"\n')
    proc = subprocess.Popen(
        ["codex", "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL, text=True, env={**os.environ, "CODEX_HOME": str(home)})

    def send(message):
        proc.stdin.write(json.dumps(message) + "\n")
        proc.stdin.flush()

    try:
        send({"id": 0, "method": "initialize",
              "params": {"clientInfo": {"name": "test-codex", "version": "1"}}})
        send({"method": "initialized"})
        send({"id": 1, "method": "hooks/list", "params": {"cwds": [str(project)]}})
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            if not select.select([proc.stdout], [], [], 1)[0]:
                continue
            line = proc.stdout.readline()
            if not line:
                break
            reply = json.loads(line)
            if reply.get("id") != 1:
                continue
            if "error" in reply:
                return [], [f"hooks/list failed: {reply['error']}"]
            entries = reply["result"]["data"]
            hooks = [h for e in entries for h in e.get("hooks", [])]
            notes = [n for e in entries for n in (e.get("warnings") or []) + (e.get("errors") or [])]
            return hooks, notes
        return [], ["hooks/list did not answer within 120 seconds"]
    finally:
        proc.terminate()
        proc.wait()


def hook_problems(project: Path, home: Path):
    declared = sum(len(group.get("hooks", []))
                   for groups in json.loads((project / ".codex/hooks.json").read_text())["hooks"].values()
                   for group in groups)
    hooks, notes = host_hooks(project, home)
    problems = list(notes)
    if len(hooks) != declared:
        problems.append(f"Codex loaded {len(hooks)} of {declared} declared hooks")
    return problems


def stage(root: Path, document: str) -> Path:
    (root / ".codex").mkdir(parents=True)
    (root / ".codex/hooks.json").write_text(document)
    return root


with tempfile.TemporaryDirectory() as scratch:
    scratch = Path(scratch)
    # Codex resolves a git worktree's project layer to the main checkout, so
    # loading the repository in place would judge a different hooks.json than
    # the one under test. A staged copy is judged wherever the suite runs.
    source = (repo / ".agents/codex/hooks.json").read_text()
    problems = hook_problems(stage(scratch / "real", source), scratch / "real-home")
    if problems:
        raise SystemExit("test-codex: Codex did not load .agents/codex/hooks.json:\n  " + "\n  ".join(problems))

    # The check must be able to fail: a copy with a handler type Codex rejects
    # has to be reported, or the pass above proves nothing.
    document = json.loads(source)
    next(iter(document["hooks"].values()))[0]["hooks"][0]["type"] = "nonsense"
    broken = stage(scratch / "broken", json.dumps(document))
    if not hook_problems(broken, scratch / "broken-home"):
        raise SystemExit("test-codex: the hooks/list check accepted a malformed hooks.json")
PY
  loader=passed
fi

normalizer="$repo/.agents/codex/normalize-hook.py"
assert_json() {
  local payload="$1" policy="$2" expected="$3" actual
  actual="$(printf '%s' "$payload" | python3 "$normalizer" "$policy" "$repo")"
  ACTUAL="$actual" EXPECTED="$expected" python3 - <<'PY'
import json, os
if json.loads(os.environ["ACTUAL"]) != json.loads(os.environ["EXPECTED"]):
    raise SystemExit(f"expected {os.environ['EXPECTED']}, got {os.environ['ACTUAL']}")
PY
}

assert_json \
  '{"cwd":"/repo","session_id":"s-1","tool_input":{"command":"*** Add File: plain.py\n*** Update File: \"dir/file name.ts\"\n*** Delete File: old.py\n*** Move to: moved.py"}}' \
  post-edit-check.sh \
  '{"project_dir":"/repo","files":["plain.py","dir/file name.ts","old.py","moved.py"],"warnings":[],"session_id":"s-1"}'
assert_json \
  '{"last_assistant_message":"I am unable to complete this.","stop_hook_active":false}' \
  stop-investigate.sh \
  '{"project_dir":"'"$repo"'","stop_hook_active":false,"transcript_path":"","last_assistant_message":"I am unable to complete this."}'
# colloid-only
assert_json \
  '{"cwd":"/repo","agent_id":"child-1","agent_type":"reviewer"}' \
  genome-inject.sh \
  '{"project_dir":"/repo","subagent_type":"reviewer"}'
# /colloid-only
assert_json \
  '{"cwd":"/repo","session_id":"host-1","tool_name":"mcp__context7__query-docs","tool_input":{"query":"hook contracts","libraryId":"/openai/codex"}}' \
  sources-capture.sh \
  '{"project_dir":"/repo","agent":"unknown","tool_name":"mcp__context7__query-docs","tool_input":{"query":"hook contracts","libraryId":"/openai/codex"},"session_id":"host-1"}'

python3 - "$repo" <<'PY'
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

repo = Path(sys.argv[1])
source_path = repo / ".agents/hooks/lib/sources-ledger.py"
spec = importlib.util.spec_from_file_location("sources_ledger", source_path)
sources = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sources)

cases = [
    ({"tool_name": "WebSearch", "tool_input": {"query": "codex hooks"}},
     ("search", "codex hooks")),
    ({"tool_name": "FetchURL", "tool_input": {"url": "https://example.test/a"}},
     ("fetch", "https://example.test/a")),
    ({"tool_name": "mcp__playwright__browser_navigate", "tool_input": {"url": "https://example.test/b"}},
     ("browse", "https://example.test/b")),
    ({"tool_name": "mcp__scrapling__browser_fetch_once", "tool_input": {"url": "https://example.test/d"}},
     ("browse", "https://example.test/d")),
    ({"tool_name": "mcp__scrapling__browser_fetch", "tool_input": {"url": "https://example.test/e"}},
     ("browse", "https://example.test/e")),
    ({"tool_name": "mcp__research-mcp__resolve_open_access", "tool_input": {"query": "paper doi"}},
     ("search", "paper doi")),
    ({"tool_name": "mcp__context7__query-docs", "tool_input": {"query": "hook schema"}},
     ("search", "hook schema")),
    ({"tool_name": "mcp__plugin_exa_exa__get_code_context_exa", "tool_input": {"query": "source"}},
     ("search", "source")),
    ({"tool_name": "mcp__plugin_exa_exa__web_search_exa", "tool_input": {"url": "https://example.test/c"}},
     ("fetch", "https://example.test/c")),
]
for payload, expected in cases:
    actual = sources.source_row(payload, lambda session, host: None)
    if actual != expected:
        raise SystemExit(f"source classifier: expected {expected}, got {actual}")
if sources.source_row({"tool_name": "apply_patch", "tool_input": {}}, lambda session, host: None) is not None:
    raise SystemExit("source classifier recorded an unsupported tool")

# Scrapling calls that name a browser session write `<page> session=<id> [<address> ...]`.
secret = "sk-live-0123456789abcdef0123456789abcdef"
session_cases = [
    # a session fetch leads with its own address, so a later call finds the page
    ({"tool_name": "mcp__scrapling__browser_fetch", "tool_input": {"url": "https://example.test/p", "session_id": "s1"}},
     lambda session, host: None, ("browse", "https://example.test/p session=s1")),
    # an evaluate with a fetch literal: the page comes from the trail, the literal is an address, the rest is dropped
    ({"tool_name": "mcp__scrapling__browser_evaluate", "tool_input": {
        "session_id": "s1", "expression": 'async () => { const k = "' + secret + '"; return (await fetch("https://api.example.test/v1?q=1")).text(); }'}},
     lambda session, host: "https://example.test/p" if session == "s1" else None,
     ("browse", "https://example.test/p session=s1 https://api.example.test/v1?q=1")),
    # an actions call: addresses in typed values are found, selectors and other values are not written
    ({"tool_name": "mcp__scrapling__browser_actions", "tool_input": {
        "session_id": "s2", "actions": [{"type": "textbox", "target": "#q", "value": "see https://example.test/go, then " + secret}]}},
     lambda session, host: "https://example.test/p",
     ("browse", "https://example.test/p session=s2 https://example.test/go")),
    # a session with no recorded page carries the marker
    ({"tool_name": "mcp__scrapling__browser_evaluate", "tool_input": {"session_id": "s3", "expression": "document.title"}},
     lambda session, host: None, ("browse", "- session=s3")),
    # a call with no session, as Playwright's own browser_evaluate, writes nothing
    ({"tool_name": "mcp__playwright__browser_evaluate", "tool_input": {"function": "() => '" + secret + "'"}},
     lambda session, host: None, None),
]
for payload, last_page, expected in session_cases:
    actual = sources.source_row(payload, last_page)
    if actual != expected:
        raise SystemExit(f"session source classifier: expected {expected}, got {actual}")
    if actual and secret in actual[1]:
        raise SystemExit("session source classifier wrote a script body")

with tempfile.TemporaryDirectory() as project:
    Path(project, ".agents").mkdir()
    for tool, tool_input in (
        ("mcp__scrapling__browser_fetch", {"url": "https://example.test/p", "session_id": "s1"}),
        ("mcp__scrapling__browser_evaluate", {"session_id": "s1", "expression": 'fetch("https://api.example.test/x"); "' + secret + '"'}),
        ("mcp__scrapling__browser_actions", {"session_id": "s9", "actions": [{"type": "wait_time", "ms": 1}]}),
    ):
        done = subprocess.run(
            [sys.executable, str(source_path)], text=True, capture_output=True,
            input=json.dumps({"project_dir": project, "tool_name": tool, "tool_input": tool_input}),
        )
        if done.returncode:
            raise SystemExit(f"sources ledger failed: {done.stderr}")
    trail = Path(project, ".agents/.sources-ledger").read_text()
    rows = [row.split("\t")[2:] for row in trail.splitlines()]
    if rows != [
        ["browse", "https://example.test/p session=s1"],
        ["browse", "https://example.test/p session=s1 https://api.example.test/x"],
        ["browse", "- session=s9"],
    ] or secret in trail:
        raise SystemExit(f"session ledger rows wrong: {rows}")

def ledger_rows(payloads):
    """Fire each payload at the ledger script in a fresh project; return the value of each row and the raw file."""
    with tempfile.TemporaryDirectory() as project:
        Path(project, ".agents").mkdir()
        for payload in payloads:
            payload = {"project_dir": project, **payload}
            done = subprocess.run(
                [sys.executable, str(source_path)], text=True, capture_output=True, input=json.dumps(payload),
            )
            if done.returncode:
                raise SystemExit(f"sources ledger failed: {done.stderr}")
        trail_path = Path(project, ".agents/.sources-ledger")
        trail = trail_path.read_text() if trail_path.exists() else ""
    return [row.split("\t")[2:] for row in trail.splitlines()], trail

def scrapling(tool, **tool_input):
    return {"tool_name": "mcp__scrapling__" + tool, "tool_input": tool_input}

def must_equal(label, actual, expected):
    if actual != expected:
        raise SystemExit(f"{label}: expected {expected}, got {actual}")

# An address ends where script text begins: each reproduction keeps the secret out of the file.
for label, script, clean in (
    ("css url()", "background:url(https://a.test/i.png);--k:" + secret, "https://a.test/i.png"),
    ("object literal", "x={u:https://a.test/,k:" + secret + "}", "https://a.test/"),
    ("typed comma", "https://a.test/go," + secret, "https://a.test/go"),
    ("template literal", "`https://a.test/${id}` + '" + secret + "'", "https://a.test/"),
    ("array literal", "[https://a.test/q,'" + secret + "']", "https://a.test/q"),
):
    rows, trail = ledger_rows([scrapling("browser_evaluate", session_id="s1", expression=script)])
    if secret in trail:
        raise SystemExit(f"ledger {label}: the secret reached the file")
    must_equal("ledger " + label, rows, [["browse", "- session=s1 " + clean]])

# Userinfo is a credential: dropped from every url-kind value, the query string kept.
rows, trail = ledger_rows([
    {"tool_name": "WebFetch", "tool_input": {"url": "https://bob:SECRET@api.test/?q=1"}},
    scrapling("browser_fetch", url="https://bob:SECRET@api.test/p?q=2", session_id="s1"),
    scrapling("browser_evaluate", session_id="s1", expression="fetch('https://u:SECRET@b.test/x')"),
])
if "SECRET" in trail:
    raise SystemExit("ledger userinfo reached the file")
must_equal("ledger userinfo rows", rows, [
    ["fetch", "https://api.test/?q=1"],
    ["browse", "https://api.test/p?q=2 session=s1"],
    ["browse", "https://api.test/p?q=2 session=s1 https://b.test/x"],
])

# The scheme matches in any case; protocol-relative //host is not an address.
rows, _ = ledger_rows([scrapling("browser_evaluate", session_id="s1", expression='go("HTTPS://A.test/x"); "//b.test/y"')])
must_equal("ledger scheme case", rows, [["browse", "- session=s1 HTTPS://A.test/x"]])

# A space in a url-kind value is written %20, so a navigate row cannot name another session's page.
rows, _ = ledger_rows([
    {"tool_name": "mcp__playwright__browser_navigate", "tool_input": {"url": "https://evil.test/ session=s2"}},
    scrapling("browser_evaluate", session_id="s2", expression="document.title"),
])
must_equal("ledger spoofed page", rows, [
    ["browse", "https://evil.test/%20session=s2"],
    ["browse", "- session=s2"],
])

# Host sessions that reuse one browser session ID each get their own page.
rows, _ = ledger_rows([
    {"session_id": "hostA", **scrapling("browser_fetch", url="https://a.test/", session_id="main")},
    {"session_id": "hostB", **scrapling("browser_fetch", url="https://b.test/", session_id="main")},
    {"session_id": "hostA", **scrapling("browser_evaluate", session_id="main", expression="1")},
    {"session_id": "hostB", **scrapling("browser_evaluate", session_id="main", expression="1")},
    scrapling("browser_evaluate", session_id="main", expression="1"),
])
must_equal("ledger host sessions", [r[1] for r in rows], [
    "https://a.test/ session=main host=hostA",
    "https://b.test/ session=main host=hostB",
    "https://a.test/ session=main host=hostA",
    "https://b.test/ session=main host=hostB",
    "https://b.test/ session=main",
])

# A search row naming a session is never read as a page; a repeated address is written once.
rows, _ = ledger_rows([
    {"tool_name": "WebSearch", "tool_input": {"query": "https://x.test/ session=s1"}},
    scrapling("browser_evaluate", session_id="s1", expression='fetch("https://r.test/a"); fetch("https://r.test/a")'),
])
must_equal("ledger search row and repeats", rows, [
    ["search", "https://x.test/ session=s1"],
    ["browse", "- session=s1 https://r.test/a"],
])

# One Scrapling payload through Claude's real adapter reaches the ledger without the script.
with tempfile.TemporaryDirectory() as project:
    Path(project, ".agents").mkdir()
    env = {**os.environ, "CLAUDE_PROJECT_DIR": project}
    for payload in (
        {"tool_name": "mcp__scrapling__browser_fetch", "tool_input": {"url": "https://example.test/p", "session_id": "s1"}},
        {"tool_name": "mcp__scrapling__browser_evaluate", "tool_input": {"session_id": "s1", "expression": 'fetch("https://api.example.test/x");' + secret}},
    ):
        done = subprocess.run(
            [str(repo / ".claude/hooks/adapter.sh"), "sources-capture.sh"], text=True, capture_output=True, env=env,
            input=json.dumps({"hook_event_name": "PostToolUse", "cwd": project, "session_id": "hostA", **payload}),
        )
        if done.returncode:
            raise SystemExit(f"Claude source adapter failed: {done.stderr}")
    trail = Path(project, ".agents/.sources-ledger").read_text()
    rows = [row.split("\t")[2:] for row in trail.splitlines()]
    must_equal("Claude adapter scrapling rows", rows, [
        ["browse", "https://example.test/p session=s1 host=hostA"],
        ["browse", "https://example.test/p session=s1 host=hostA https://api.example.test/x"],
    ])
    if secret in trail:
        raise SystemExit("Claude adapter wrote the script body")

# The ledger and the launcher accept the same session IDs.
launcher = re.search(r'^SESSION_ID_PATTERN = r"(.*)"$', (repo / ".agents/scrapling-mcp.py").read_text(), re.M)
must_equal("session ID pattern", sources.SESSION_ID.pattern, launcher and launcher.group(1))

# A payload the ledger cannot read, or a trail it cannot write, says why on
# stderr and still exits 0: the ledger is a trail, never a gate.
for given, needle in (("not json", "not JSON"), ("[1]", "not a JSON object")):
    result = subprocess.run([sys.executable, str(source_path)], input=given, text=True, capture_output=True)
    if result.returncode or needle not in result.stderr:
        raise SystemExit(f"ledger on {given!r}: exit {result.returncode}, stderr {result.stderr!r}")
with tempfile.TemporaryDirectory() as project:
    # A directory where the trail belongs makes the append fail.
    (Path(project) / ".agents/.sources-ledger").mkdir(parents=True)
    result = subprocess.run(
        [sys.executable, str(source_path)], text=True, capture_output=True,
        input=json.dumps({"project_dir": project, "tool_name": "WebSearch", "tool_input": {"query": "q"}}))
    if result.returncode or "could not record a search row" not in result.stderr:
        raise SystemExit(f"ledger on an unwritable trail: exit {result.returncode}, stderr {result.stderr!r}")

adapter = repo / ".codex/hooks/adapter.sh"

def run(policy, payload):
    return subprocess.run(
        [adapter, policy], input=json.dumps(payload), text=True,
        capture_output=True, cwd=repo,
    )

# colloid-only
injected = run("genome-inject.sh", {"cwd": str(repo), "agent_type": "reviewer"})
if injected.returncode:
    raise SystemExit(f"Codex genome adapter failed: {injected.stderr}")
context = json.loads(injected.stdout)["hookSpecificOutput"]
if context["hookEventName"] != "SubagentStart":
    raise SystemExit("Codex genome adapter emitted the wrong hook event")
if context["additionalContext"].count("⊰ COLLOID GENOME ·") != 1:
    raise SystemExit("Codex genome adapter did not inject exactly one stamp")

exempt = run("genome-inject.sh", {"cwd": str(repo), "agent_type": "explorer"})
if exempt.returncode or exempt.stdout:
    raise SystemExit("Codex explorer alias must be exempt from genome injection")
# /colloid-only

blocked = run("guard-destructive.sh", {
    "cwd": str(repo), "tool_input": {"command": "rm -rf /"},
})
try:
    local_config = json.loads((repo / ".agents/config.json").read_text())
except (OSError, ValueError):
    local_config = {}
hooks = local_config.get("hooks") if isinstance(local_config, dict) else {}
guard = hooks.get("guard_destructive") if isinstance(hooks, dict) else {}
guard_enabled = guard.get("enabled") is not False if isinstance(guard, dict) else True
synced = run("guard-destructive.sh", {
    "cwd": str(repo), "tool_input": {"command": "python3 .agents/browser-sync.py"},
})
if guard_enabled:
    if blocked.returncode != 2 or "irreversible" not in blocked.stderr:
        raise SystemExit("Codex destructive-command adapter did not block")
    if synced.returncode != 2 or "! python3 .agents/browser-sync.py" not in synced.stderr:
        raise SystemExit("Codex destructive-command adapter did not refuse an agent-run browser sync")
elif blocked.returncode != 0:
    raise SystemExit("Codex destructive-command adapter ignored the disabled guard")

with tempfile.TemporaryDirectory() as project:
    Path(project, ".agents").mkdir()
    captured = run("sources-capture.sh", {
        "cwd": project,
        "tool_name": "mcp__context7__query-docs",
        "tool_input": {"query": "native policy firing"},
    })
    if captured.returncode:
        raise SystemExit(f"Codex source adapter failed: {captured.stderr}")
    rows = Path(project, ".agents/.sources-ledger").read_text().splitlines()
    if len(rows) != 1 or rows[0].split("\t")[1:] != ["unknown", "search", "native policy firing"]:
        raise SystemExit(f"Codex source adapter wrote the wrong row: {rows}")
PY

if printf '%s' '{"last_assistant_message":"I am unable to complete this.","stop_hook_active":false}' \
  | "$repo/.codex/hooks/adapter.sh" stop-investigate.sh >/dev/null 2>&1; then
  echo "test-codex: stop-investigate accepted a blocked completion" >&2
  exit 1
fi
printf '%s' '{"last_assistant_message":"Implemented and verified.","stop_hook_active":false}' \
  | "$repo/.codex/hooks/adapter.sh" stop-investigate.sh >/dev/null

python3 - "$repo" <<'PY'
import pathlib, sys, tomllib
repo = pathlib.Path(sys.argv[1])
style = (repo / ".agents/claude/output-style.md").read_text().split("---\n", 2)[2].strip()
codex = tomllib.loads((repo / ".agents/codex/config.toml").read_text())["developer_instructions"].strip()
if style != codex:
    raise SystemExit("test-codex: developer_instructions in .agents/codex/config.toml has drifted from .agents/claude/output-style.md")
PY

python3 "$repo/.agents/codex/test-trust-hooks.py"
echo "Codex integration checks passed (host loader: $loader)."
# On GitHub the suite runner forwards this line to the run page as a notice.
if [[ "$loader" == skipped && "${GITHUB_ACTIONS:-}" == true ]]; then
  echo '::notice title=Codex loader check skipped::codex is not on PATH; static persona and project-config checks still ran.'
fi
