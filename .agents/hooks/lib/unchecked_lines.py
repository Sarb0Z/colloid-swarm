#!/usr/bin/env python3
"""Print the lines of a message that report something unchecked without saying what was tried.

Usage: unchecked_lines.py [--cell]   # the message on stdin

Prints each offending line, at most three, and nothing when the message is
clean; always exits 0. A line offends when its prose says something was not
checked, verified, measured, run, tested or obtained, or is unverified,
unchecked or unknown, and the line has no `tried` followed by a code span
naming the command or tool. With `--cell` (a subagent report), bare "not run"
and "not tested" are omitted because narrow-slice cells routinely name the
broader suites left to the lead or integration lane. The root contract's form is
``not obtained: <what> — tried `<command>` → <its result> — needs <thing>``.

Prose is the line with code spans, fenced blocks and double-quoted phrases
removed, so a command, a quoted error or a sentence quoting a rule is not read
as a claim, and "do not run" or "must not run" is an instruction, not a report.
Three report shapes that other contracts fix are exempt: a disprove label
(`confirmed`, `refuted`, `unverified`) that opens its line or follows a colon,
on a line that carries its command in a code span; the hostile-review
`HANDOFF:` line; and the lines under a cell's `COVERAGE GAPS`, `OBSTACLES MET`,
`GAPS`, or `BOUNDARY` heading, up to the next all-capitals heading.
"""
from __future__ import annotations

import re
import sys

_UNCHECKED_TAIL = (
    r"|\bun(?:verified|tested|measured)\b"
    r"|\b(?:is|are|was|were|be|been|being|still|remains?|remained|left|stays?|stayed|marked|currently|go(?:es|ing)?|went|sits?)\s+(?:still\s+)?unchecked\b"
    r"|\bunchecked\s*(?:$|[.,;:!?)\]])"
    r"|\bunchecked\s+(?:endpoints?|routes?|paths?|cases?|edge cases?|tests?|checks?|migrations?|handlers?|queries?|flows?|builds?|deploys?|behaviors?|behaviours?)\b"
    r"|\bcould(?:n['’]?t| not) (?:check|verify|confirm|measure|reach|test)\b"
    r"|\bunable to (?:check|verify|confirm|measure|test)\b"
    r"|\bunknown whether\b"
)
_NOT_PREFIX = r"(?<!\bdo )(?<!\bdoes )(?<!\bmust )(?<!\bshould )(?<!\bnever )(?<!\bwill )"
UNCHECKED = re.compile(
    # "do not run" and "must not run" are instructions, not reports.
    _NOT_PREFIX + r"\bnot (?:checked|verified|measured|run|tested|obtained)\b" + _UNCHECKED_TAIL,
    re.IGNORECASE,
)
UNCHECKED_CELL = re.compile(
    _NOT_PREFIX + r"\bnot (?:checked|verified|measured|obtained)\b" + _UNCHECKED_TAIL,
    re.IGNORECASE,
)
TRIED = re.compile(r"\btried\b.*`[^`\n]+`", re.IGNORECASE)
SPAN = re.compile(r"``.+?``|`[^`\n]*`")
QUOTED = re.compile(r'"[^"\n]*"|“[^”\n]*”')
# A disprove label opens its line (after a bullet, a number or a finding ID) or follows a colon.
LABEL = re.compile(
    r"^\s*(?:[-*]|\d+[.)])?\s*(?:\*\*)?(?:[A-Z]+-?\d+[a-z]?\s*[:.]?\s*)?(?:\*\*)?(?:confirmed|refuted|unverified)\b"
    r"|:\s*(?:\*\*)?(?:confirmed|refuted|unverified)\b",
    re.IGNORECASE,
)
# The hostile-review contract's handoff line names missing evidence for the lead to route.
HANDOFF = re.compile(r"^\s*HANDOFF:")
FENCE = re.compile(r"^\s*(?:```|~~~)")
GAPS_HEAD = re.compile(r"^\s*(?:#+\s*)?(?:COVERAGE GAPS|OBSTACLES MET|GAPS|BOUNDARY)\b")
ANY_HEAD = re.compile(r"^\s*(?:#+\s*)?[A-Z][A-Z ]{3,}(?::|\s*$)")
LIMIT = 3


def offending(message: str, cell: bool = False) -> list[str]:
    pattern = UNCHECKED_CELL if cell else UNCHECKED
    found: list[str] = []
    in_fence = in_gaps = False
    for line in message.splitlines():
        if FENCE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        if GAPS_HEAD.match(line):
            in_gaps = True
            continue
        if in_gaps and not ANY_HEAD.match(line):
            continue
        in_gaps = False
        if HANDOFF.match(line):
            continue
        without_code = SPAN.sub("", line)
        hits = {m.group(0).lower() for m in pattern.finditer(QUOTED.sub("", without_code))}
        if not hits or TRIED.search(line):
            continue
        if hits == {"unverified"} and SPAN.search(line) and LABEL.search(without_code):
            continue
        found.append(line.strip())
        if len(found) == LIMIT:
            break
    return found


def main() -> None:
    cell = "--cell" in sys.argv[1:]
    for line in offending(sys.stdin.read(), cell=cell):
        print(line)


if __name__ == "__main__":
    main()
