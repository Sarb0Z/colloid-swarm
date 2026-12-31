#!/usr/bin/env python3
"""Parse and validate YAML frontmatter for `.agents/rules/*.md`.

Shared by `lint-contract.py` and `test-rule-frontmatter.py` so one parser owns
how always-on and path-scoped rules are recognized across Claude Code and `agy`.
"""

from pathlib import Path

_BLOCK_SCALARS = ("|", ">")


class FrontmatterError(ValueError):
    """Raised when a rule file cannot be read or carries malformed YAML frontmatter."""


def parse(path: Path) -> tuple[bool, dict[str, str], dict[str, list[str]]]:
    try:
        text = path.read_text(encoding="utf-8").replace("\r\n", "\n")
    except (OSError, UnicodeDecodeError) as error:
        raise FrontmatterError(f"{path}: unreadable ({error})") from error
    lines = text.split("\n")
    if lines[0] != "---":
        return False, {}, {}
    close = next((i for i in range(1, len(lines)) if lines[i] == "---"), None)
    if close is None:
        raise FrontmatterError(f"{path}: unclosed YAML frontmatter")
    scalars: dict[str, str] = {}
    lists: dict[str, list[str]] = {}
    current_list: str | None = None
    for idx, line in enumerate(lines[1:close], 2):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("- "):
            if current_list is None:
                raise FrontmatterError(f"{path}:{idx}: list item outside a list key")
            lists[current_list].append(stripped[2:].strip().strip("'\""))
            continue
        current_list = None
        key, sep, val = line.partition(":")
        if not sep or not key.strip():
            raise FrontmatterError(f"{path}:{idx}: malformed frontmatter line {line!r}")
        key, val = key.strip(), val.strip()
        if not val:
            lists[key] = []
            current_list = key
        else:
            if val[0] in _BLOCK_SCALARS or " #" in val:
                raise FrontmatterError(f"{path}:{idx}: unsupported YAML scalar form {val!r}")
            scalars[key] = val.strip("'\"")
    return True, scalars, lists


def is_always_on(path: Path) -> bool:
    """True when Claude Code or `agy` loads this rule file unconditionally."""
    has_fm, scalars, lists = parse(path)
    if not has_fm:
        return True
    if scalars.get("trigger") == "always_on":
        return True
    return "paths" not in scalars and "paths" not in lists


def validate(path: Path) -> tuple[bool, str]:
    try:
        has_fm, scalars, lists = parse(path)
    except FrontmatterError as error:
        return False, str(error)
    if not has_fm:
        return False, "missing YAML frontmatter (required by agy)"
    trigger = scalars.get("trigger", "")
    if trigger == "always_on":
        return _validate_always_on(scalars, lists)
    if trigger == "glob":
        return _validate_glob(scalars, lists)
    if trigger == "model_decision":
        return (
            False,
            "trigger: model_decision is not allowed in .agents/rules/ "
            "(Claude Code loads .claude/rules/*.md without paths: unconditionally); "
            "use .agents/skills/*/SKILL.md for task-triggered progressive disclosure",
        )
    return False, f"unsupported trigger {trigger!r}; expected 'glob' or 'always_on'"


def _validate_always_on(scalars: dict[str, str], lists: dict[str, list[str]]) -> tuple[bool, str]:
    if not scalars.get("description", "").strip():
        return False, "trigger: always_on requires a non-empty description:"
    forbidden = [k for k in ("paths", "globs", "glob") if k in scalars or k in lists]
    if forbidden:
        return False, f"trigger: always_on must not declare {', '.join(forbidden)}"
    return True, ""


def _validate_glob(scalars: dict[str, str], lists: dict[str, list[str]]) -> tuple[bool, str]:
    globs = [item.strip() for item in scalars.get("globs", "").split(",") if item.strip()]
    paths = lists.get("paths", [])
    if not globs:
        return False, "trigger: glob requires non-empty globs:"
    bad_globs = [g for g in globs if not g.startswith("**/") or "{" in g or "}" in g]
    if bad_globs:
        return False, f"globs must start with **/ and avoid braces: {bad_globs!r}"
    if not paths:
        return False, "trigger: glob requires a paths: list for Claude Code"
    uncovered = [p for p in paths if p not in globs and f"**/{p}" not in globs]
    if uncovered:
        return False, f"paths not covered by globs: {uncovered!r}"
    return True, ""
