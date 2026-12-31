#!/usr/bin/env python3
"""Report always-on contract sizes, and fail when a pinned phrase or override breaks.

Usage: python3 .agents/lint-contract.py

Size. Every session loads root `AGENTS.md`, `.agents/AGENTS.md`, any always-on
`.agents/rules/*.md` (`trigger: always_on`, or frontmatterless files which
Claude Code loads unconditionally), and `.agents/claude/output-style.md`'s body.
`agy` silently cuts any single rule file at 24,000 bytes and demotes always-on
rules when the aggregate passes its 20,000-token budget. Each always-on file is
checked against `contract.budget` (default 24,000 bytes) and their combined size
against `contract.aggregate_budget` (default 56,000 bytes), both read from
`.agents/policy.json` only (never `config.json`). Growth past either budget
warns and never fails (`contract-size-warns-not-fails`); under GitHub Actions
warnings emit annotations. Malformed frontmatter in `.agents/rules/*.md` exits 1.

Pins. `.agents/contract-pins.txt` (kit-owned) and `.agents/overrides.txt`
(satellite-owned, when present) hold `<file><TAB><phrase>` lines, with a
leading `!` for text a satellite deleted. A `!AGENTS.md` deletion is also
checked against always-on `.agents/rules/*.md` files so a sync that splits a
section out of `AGENTS.md` cannot silently resurrect a deleted rule.
"""

import os
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / ".agents" / "hooks" / "lib"))
import config  # noqa: E402
import rule_frontmatter  # noqa: E402

DEFAULT_BUDGET = 24_000
DEFAULT_AGGREGATE_BUDGET = 56_000
ROOT = "AGENTS.md"
SCAFFOLD_ROOT = ".agents/AGENTS.md"
RULES_DIR = ".agents/rules"
STYLE = ".agents/claude/output-style.md"
PINS = ".agents/contract-pins.txt"
OVERRIDES = ".agents/overrides.txt"
WHITESPACE = re.compile(r"\s+")


def flat(text):
    return WHITESPACE.sub(" ", text).strip()


def _policy_int(key, default):
    """Read a positive integer `contract.<key>` from policy.json only."""
    document = config.read_json(str(REPO / ".agents" / "policy.json"))
    contract = document.get("contract") if isinstance(document, dict) else None
    value = contract.get(key) if isinstance(contract, dict) else None
    if value is None:
        return default
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        print(f"lint-contract: policy.json contract.{key} is {value!r}, not a positive whole "
              f"number; using {default}", file=sys.stderr)
        return default
    return value


def _warn(file_rel, message):
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print(f"::warning file={file_rel}::{message}")
    print(f"lint-contract: warning: {message}", file=sys.stderr)


def style_body_bytes(path):
    text = path.read_text(encoding="utf-8").replace("\r\n", "\n")
    if text.startswith("---\n") and "\n---\n" in text[4:]:
        text = text.split("\n---\n", 1)[1]
    return len(text.strip().encode("utf-8"))


def always_on_rule_files(errors):
    """Return sorted repo-relative paths of always-on (or frontmatterless) rules."""
    found = []
    for path in sorted((REPO / RULES_DIR).glob("*.md")):
        rel = path.relative_to(REPO).as_posix()
        try:
            if rule_frontmatter.is_always_on(path):
                found.append(rel)
        except rule_frontmatter.FrontmatterError as error:
            errors.append(f"{rel}: invalid rule frontmatter ({error})")
    return found


def report_sizes(always_on_rules):
    per_file = _policy_int("budget", DEFAULT_BUDGET)
    agg_limit = _policy_int("aggregate_budget", DEFAULT_AGGREGATE_BUDGET)
    items = []
    root = REPO / ROOT
    if root.is_file():
        root_size = len(root.read_bytes())
        items.append((ROOT, root_size))
        print(f"lint-contract: {ROOT} {root_size}/{per_file} bytes")
        if root_size > per_file:
            _warn(
                ROOT,
                f"{ROOT} is {root_size} bytes, over the {per_file}-byte budget. "
                "agy cuts each instruction file at 24,000 bytes and drops the "
                "rest silently. Move sections into `.agents/rules/*.md` (`trigger: always_on`) or a skill.",
            )
    scaffold = REPO / SCAFFOLD_ROOT
    if scaffold.is_file():
        items.append((SCAFFOLD_ROOT, len(scaffold.read_bytes())))
    for rel in always_on_rules:
        items.append((rel, len((REPO / rel).read_bytes())))
    style = REPO / STYLE
    if style.is_file():
        items.append((STYLE, style_body_bytes(style)))

    for rel, size in items[1:]:
        if size > per_file:
            _warn(
                rel,
                f"{rel} is {size} bytes, over the {per_file}-byte per-file budget. "
                "agy cuts each instruction file at 24,000 bytes and drops the rest silently.",
            )
    if len(items) > 1:
        total = sum(size for _, size in items)
        print(f"lint-contract: always-on total {total}/{agg_limit} bytes ({len(items)} files)")
        if total > agg_limit:
            _warn(
                ROOT,
                f"always-on rules total {total} bytes across {len(items)} files, over the "
                f"{agg_limit}-byte aggregate budget (leaving headroom below agy's 20,000-token "
                "aggregate demotion limit).",
            )


def entries(relative, errors):
    """(where, file, phrase, absent) for each pin line of one list."""
    found = []
    text = (REPO / relative).read_text(encoding="utf-8")
    for number, line in enumerate(text.splitlines(), 1):
        line = line.rstrip("\r")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        where = f"{relative}:{number}"
        target, _, phrase = line.partition("\t")
        absent = target.startswith("!")
        target = target.removeprefix("!")
        phrase = flat(phrase)
        path = Path(target)
        if not target or not phrase:
            errors.append(f"{where}: not a <file><TAB><phrase> line: {line!r}")
        elif path.is_absolute() or ".." in path.parts:
            errors.append(f"{where}: {target!r} is not a path inside the repository")
        else:
            found.append((where, target, phrase, absent))
    return found


def pinned_text(path, errors):
    """The file's text with whitespace runs flattened, or None when it is absent."""
    if not path.is_file():
        return None
    try:
        return flat(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError) as error:
        errors.append(f"{path.relative_to(REPO)} is unreadable ({error})")
        return ""


def check_pins(errors, always_on_rules):
    if not (REPO / PINS).is_file():
        errors.append(f"{PINS} is missing: no pinned phrase is checked without it")
        return 0
    pins = entries(PINS, errors)
    if (REPO / OVERRIDES).is_file():
        pins += entries(OVERRIDES, errors)
    texts = {}
    for where, target, phrase, absent in pins:
        if target not in texts:
            texts[target] = pinned_text(REPO / target, errors)
        text = texts[target]
        if absent and text is not None and phrase in text:
            errors.append(f"{target} holds deleted text that {where} keeps out: {phrase!r}")
        elif not absent and text is None:
            errors.append(f"{target} is missing, so it lacks the phrase {where} pins: {phrase!r}")
        elif not absent and phrase not in text:
            errors.append(f"{target} lacks the phrase {where} pins: {phrase!r}")
        if absent and target == ROOT:
            for rule_rel in always_on_rules:
                if rule_rel not in texts:
                    texts[rule_rel] = pinned_text(REPO / rule_rel, errors)
                rule_text = texts[rule_rel]
                if rule_text is not None and phrase in rule_text:
                    errors.append(
                        f"{rule_rel} holds deleted text that {where} keeps out of {ROOT}: {phrase!r}"
                    )
    return len(pins)


def main():
    errors = []
    if not (REPO / ROOT).is_file():
        errors.append(f"{ROOT} is missing")
    always_on_rules = always_on_rule_files(errors)
    report_sizes(always_on_rules)
    checked = check_pins(errors, always_on_rules)
    for error in errors:
        print(f"lint-contract: FAIL: {error}", file=sys.stderr)
    if errors:
        return 1
    print(f"lint-contract: {checked} pinned phrases hold")
    return 0


if __name__ == "__main__":
    sys.exit(main())
