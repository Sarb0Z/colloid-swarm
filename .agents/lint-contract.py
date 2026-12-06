#!/usr/bin/env python3
"""Report the root contract's size, and fail when a pinned phrase is lost.

Usage: python3 .agents/lint-contract.py

Size. Every session of every host loads the root AGENTS.md verbatim, so each
byte is paid on every turn. Codex reads instruction files only up to 32 KiB,
counted from the root down to its working folder, and agy cuts each file at
24,000 bytes; both drop the rest without a word. The size is printed on every
run against the budget, `contract.budget` in `.agents/policy.json` (default
24,000). The budget is read from `policy.json` only, as `owed.py` reads
`owed.critical_paths`: it is the repository's decision, beyond one operator's
`config.json`. Growth past it is a decision the warning puts in front of the
author, never a failure (decision `contract-size-warns-not-fails`); under
GitHub Actions the warning is an annotation on the run, where a green step's
log would hide it.

Pins. `.agents/contract-pins.txt`, which the kit owns, and the satellite's own
`.agents/overrides.txt`, when it exists, hold one `<file><TAB><phrase>` line
each, the file named from the repository root. The phrase must be in that
file. A line whose file starts `!` names text the satellite deleted, which must
stay out of it. Blank lines and lines starting `#` are skipped, and CRLF line
ends are read as LF. A phrase matches across a line wrap: runs of whitespace,
in the phrase and in the file alike, compare as one space.

Exit 1 naming each pinned phrase that is missing, each deleted phrase that has
returned, each malformed line, and a missing `contract-pins.txt`; exit 0
otherwise, whatever the size.
"""

import os
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / ".agents" / "hooks" / "lib"))
import config  # noqa: E402

DEFAULT_BUDGET = 24_000
CODEX_LIMIT = 32 * 1024
ROOT = "AGENTS.md"
PINS = ".agents/contract-pins.txt"
OVERRIDES = ".agents/overrides.txt"
WHITESPACE = re.compile(r"\s+")


def flat(text):
    return WHITESPACE.sub(" ", text).strip()


def budget():
    """`contract.budget` from policy.json, or the default when absent or not a
    positive whole number; config.json is never read."""
    document = config.read_json(str(REPO / ".agents" / "policy.json"))
    contract = document.get("contract") if isinstance(document, dict) else None
    value = contract.get("budget") if isinstance(contract, dict) else None
    if value is None:
        return DEFAULT_BUDGET
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        print(f"lint-contract: policy.json contract.budget is {value!r}, not a positive whole "
              f"number; using {DEFAULT_BUDGET}", file=sys.stderr)
        return DEFAULT_BUDGET
    return value


def report_size(text_bytes):
    limit = budget()
    size = len(text_bytes)
    print(f"lint-contract: {ROOT} {size}/{limit} bytes")
    if size > limit:
        message = (
            f"{ROOT} is {size} bytes, over the {limit}-byte budget. "
            f"Codex stops reading instruction files at {CODEX_LIMIT} bytes, counted from the root "
            "down to its working folder, and agy cuts each file at 24,000 bytes; both drop the "
            "rest silently. Move situational detail into a skill the root routes to."
        )
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::warning file={ROOT}::{message}")
        print(f"lint-contract: warning: {message}", file=sys.stderr)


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


def check_pins(errors):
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
    return len(pins)


def main():
    errors = []
    root = REPO / ROOT
    if root.is_file():
        report_size(root.read_bytes())
    else:
        errors.append(f"{ROOT} is missing")
    checked = check_pins(errors)
    for error in errors:
        print(f"lint-contract: FAIL: {error}", file=sys.stderr)
    if errors:
        return 1
    print(f"lint-contract: {checked} pinned phrases hold")
    return 0


if __name__ == "__main__":
    sys.exit(main())
