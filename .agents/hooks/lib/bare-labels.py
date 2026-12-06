#!/usr/bin/env python3
"""List the bare labels in a session reply: coded names that say nothing.

Usage: bare-labels.py [--prompt-file <path>] < reply

The reply arrives on stdin; the operator's recent prompt text, when given,
exempts any label the operator wrote themselves. Prints one label per line in
order of first use, nothing when the reply is clean. Always exits 0.

A label is flagged when it is
  - a work noun (slice, lane, cell, unit, item, finding, phase, wave, ruling,
    round, row) followed by a number, a number with letters ("2A-9") or a
    single capital letter ("lane H");
  - a number with one trailing letter ("5a", "2A", "2A-9"), unit suffixes such
    as "30s", "5x" or "4K" aside;
  - a single capital with one or two digits ("F7", "R9", "P1").

It is not flagged when it
  - sits in brackets after plain words ("the approval gate (5b)") or is
    followed by a bracketed gloss ("5b (the approval gate)");
  - opens a line as a definition ("H: the hooks lane", "- 5b. the gate");
  - appears in the operator's prompt;
  - is on the allow list of names that are not work labels: H1-H6, S3, P95,
    P99, M1-M4.

Fenced code, URLs, file paths and inline code are not prose and are dropped,
except that inline code which is itself a bare label counts ("`5a` merged").
Lines opening with `Workflow:` or `needs_confirmation:` are fixed formats and
are skipped. "Decision N of M" and "question N of M" show a place in a series
and are not labels.
"""

import re
import sys

ALLOWED = {"H1", "H2", "H3", "H4", "H5", "H6", "S3", "P95", "P99", "M1", "M2", "M3", "M4"}
NOUNS = "slice|lane|cell|unit|item|finding|phase|wave|ruling|round|row"
TAIL = r"(?:-\d+[A-Za-z]?)*"
NOUN_LABEL = re.compile(
    rf"\b(?i:{NOUNS})s?\s+(\d+[A-Za-z]?{TAIL}|[A-HJ-Z]{TAIL})(?![\w])")
NUMBER_LETTER = re.compile(
    rf"(?<![\w.#$/:-])\d+(?![KMGTsmhkxg](?!\w))[A-Za-z]{TAIL}(?!\w)")
CAPITAL_DIGITS = re.compile(r"(?<![\w.#$/:-])[A-Z]\d{1,2}(?![\w])")
PATTERNS = (NOUN_LABEL, NUMBER_LETTER, CAPITAL_DIGITS)

FENCE = re.compile(r"```.*?(?:```|\Z)", re.S)
INLINE = re.compile(r"`([^`\n]+)`")
URL = re.compile(r"https?://\S+")
PATH = re.compile(
    r"(?<![\w/])(?:[~.]{0,2}/[\w.@-]+(?:/[\w.@-]+)*/?|[\w@-]+(?:/[\w.@-]+)*/[\w@-]*\.\w+"
    r"|[\w@.-]+/[\w@.-]+/[\w@./-]*)")
FILENAME = re.compile(
    r"(?<![\w/])[\w@-]+(?:\.[\w-]+)*\.(?:py|sh|md|json|ts|tsx|js|jsx|mjs|toml|ya?ml|txt|example|lock|html|css)\b")
SERIES = re.compile(r"\b(?i:decision|question)s?\s+\d+\s+of\s+\d+")
FIXED_LINE = re.compile(r"^[\s>*_#-]*(?:Workflow|needs_confirmation):")


def spans_of(text):
    """Return (start, end, label) for each flagged label, in order, without overlap."""
    found = []
    taken = []
    for pattern in PATTERNS:
        for match in pattern.finditer(text):
            start, end = match.span()
            if any(start < b and a < end for a, b in taken):
                continue
            taken.append((start, end))
            found.append((start, end, match.group(0)))
    return sorted(found)


def prose_of(reply):
    text = FENCE.sub(" ", reply)

    def inline(match):
        content = match.group(1).strip()
        spans = spans_of(content)
        if len(spans) == 1 and spans[0][0] == 0 and spans[0][1] == len(content):
            return " " + content + " "
        return " "

    text = INLINE.sub(inline, text)
    text = URL.sub(" ", text)
    text = PATH.sub(" ", text)
    text = FILENAME.sub(" ", text)
    text = SERIES.sub(" ", text)
    return "\n".join(line for line in text.split("\n") if not FIXED_LINE.match(line))


def bracketed(text, start, end):
    before = text[:start]
    after = text[end:]
    return bool(re.search(r"[A-Za-z]\s*[(\[]\s*$", before) and re.match(r"\s*[)\]]", after)
                or re.match(r"[ \t]*[(\[]", after))


def defined(text, start, label):
    line_start = text.rfind("\n", 0, start) + 1
    head = text[line_start:start]
    if not re.fullmatch(r"\s*(?:[-*>]\s+|\d+[.)]\s+)?[*_]*", head):
        return False
    return bool(re.match(re.escape(label) + r"[*_]*\s*[:.)—–-]\s*\S", text[start:]))


def mentioned(prompt, label):
    return bool(re.search(r"(?<!\w)" + re.escape(label) + r"(?!\w)", prompt))


def bare_labels(reply, prompt):
    text = prose_of(reply)
    labels = []
    for start, end, label in spans_of(text):
        token = NOUN_LABEL.match(label)
        token = token.group(1) if token else label
        if token in ALLOWED or bracketed(text, start, end) or defined(text, start, label):
            continue
        if mentioned(prompt, label) or mentioned(prompt, token):
            continue
        if label not in labels:
            labels.append(label)
    return labels


def main():
    args = sys.argv[1:]
    prompt = ""
    if args[:1] == ["--prompt-file"] and len(args) == 2:
        try:
            with open(args[1], encoding="utf-8", errors="replace") as handle:
                prompt = handle.read()
        except OSError as error:
            print(f"bare-labels.py: {error}", file=sys.stderr)
    elif args:
        raise SystemExit("bare-labels.py: usage: bare-labels.py [--prompt-file <path>] < reply")
    for label in bare_labels(sys.stdin.read(), prompt):
        print(label)
    return 0


if __name__ == "__main__":
    sys.exit(main())
