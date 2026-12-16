#!/usr/bin/env python3
"""List disabled project MCP servers in compact progressive-disclosure form.

Usage: mcp-off.py <project-dir>

Prints one `- <name>: <short purpose>` line per off server (trimmed to its
first sentence and capped for compact startup context), so the session learns
what exists without paying full description or tool-schema cost upfront.
"""

import json
from pathlib import Path
import sys

MAX_DESC = 58


def short_purpose(raw):
    if not isinstance(raw, str):
        return ""
    text = " ".join(raw.split())
    if ". " in text:
        text = text.split(". ", 1)[0]
    text = text.rstrip(".")
    if len(text) > MAX_DESC and ", " in text:
        head = text.split(", ", 1)[0]
        if len(head) >= 15:
            text = head
    if len(text) > MAX_DESC:
        cut = text[: MAX_DESC - 1].rsplit(" ", 1)[0] or text[: MAX_DESC - 1]
        text = cut.rstrip(",;:") + "…"
    return text


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    path = root / ".agents/mcp.json"
    try:
        registry = json.loads(path.read_text(encoding="utf-8")).get("mcpServers", {})
    except (OSError, json.JSONDecodeError):
        return 0
    if not isinstance(registry, dict):
        return 0
    for name, server in sorted(registry.items()):
        if not isinstance(server, dict) or server.get("enabled") is not False:
            continue
        purpose = short_purpose(server.get("description", ""))
        print(f"- {name}" + (f": {purpose}" if purpose else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
