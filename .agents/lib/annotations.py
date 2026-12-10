"""GitHub workflow commands and a step summary for one run of run-checks.py.

`run-checks.py --annotations` builds one Note per thing the run page must show
(a failed, timed-out or missing check, a quarantined failure, a quarantine
entry that was not applied, a check's own `::notice` or `::warning` line), then
prints `capped(notes)` and appends `summary(notes)` to `$GITHUB_STEP_SUMMARY`.

GitHub keeps at most PER_KIND annotations of each kind per step and drops the
rest without a word, so a kind with more than PER_KIND notes prints
PER_KIND - 1 of them and one more line counting what was left out; the summary
lists every note. Escaping follows actions/toolkit's command.ts: a message
escapes `%`, CR and LF, a property value also `:` and `,`.
"""
import re
from dataclasses import dataclass
from typing import Iterable, Literal

Kind = Literal["error", "warning", "notice"]
KINDS: tuple[Kind, ...] = ("error", "warning", "notice")
PER_KIND = 10
# A line a check printed that is a workflow command GitHub would have read,
# had the check run as a step of its own.
FORWARDED = re.compile(r"^::(notice|warning)(?: ([^:]*))?::(.*)$")


@dataclass(frozen=True)
class Note:
    kind: Kind
    subject: str  # the check line or quarantine path the note is about, for the summary
    message: str  # unescaped, for the summary
    line: str  # the workflow command as printed


def escape_data(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_property(text: str) -> str:
    return escape_data(text).replace(":", "%3A").replace(",", "%2C")


ESCAPED = re.compile(r"%(25|0D|0A|3A|2C)")
UNESCAPED = {"25": "%", "0D": "\r", "0A": "\n", "3A": ":", "2C": ","}


def unescape(text: str) -> str:
    """A message or property value as its producer wrote it, before escaping."""
    return ESCAPED.sub(lambda match: UNESCAPED[match.group(1)], text)


def command(kind: Kind, message: str, title: str | None) -> str:
    properties = f" title={escape_property(title)}" if title is not None else ""
    return f"::{kind}{properties}::{escape_data(message)}"


def note(kind: Kind, subject: str, message: str, title: str | None) -> Note:
    return Note(kind, subject, message, command(kind, message, title))


def failure(check: str, outcome: str) -> Note:
    """A failed, timed-out or missing check."""
    message = "listed but missing" if outcome == "missing" else outcome
    return note("error", check, message, check)


def quarantined(path: str, until: str) -> Note:
    return note("warning", path, f"failed; quarantined until {until}", f"quarantined {path}")


def quarantine_notice(text: str) -> Note:
    """A `quarantine is not applied`, `quarantine ignored` or `quarantine expired` line."""
    return note("warning", "quarantine", text, None)


def forwarded(check: str, lines: Iterable[str]) -> list[Note]:
    """The notices and warnings a check printed, each printed again as it was written."""
    notes = []
    for line in lines:
        match = FORWARDED.match(line.rstrip("\r\n"))
        if match:
            kind, properties, data = match.groups()
            titles = [part[len("title="):] for part in (properties or "").split(",") if part.startswith("title=")]
            message = unescape(data)
            if titles:
                message = f"{unescape(titles[0])}: {message}"
            notes.append(Note(kind, check, message, match.group(0)))
    return notes


def capped(notes: list[Note]) -> list[str]:
    """The lines to print, errors then warnings then notices, at most PER_KIND of each kind."""
    printed = []
    for kind in KINDS:
        lines = [n.line for n in notes if n.kind == kind]
        if len(lines) > PER_KIND:
            left = len(lines) - (PER_KIND - 1)
            lines = lines[:PER_KIND - 1] + [command(
                kind, f"GitHub shows {PER_KIND} annotations of a kind per step; the step summary lists every one.",
                f"{left} more {kind}s")]
        printed += lines
    return printed


def cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\r", "").replace("\n", "<br>")


def summary(notes: list[Note]) -> str:
    """The step summary's markdown: every note, uncapped."""
    if not notes:
        return "### Checks\n\nNo check failed, was quarantined, or printed a notice.\n"
    rows = [f"| {n.kind} | {cell(n.subject)} | {cell(n.message)} |" for kind in KINDS for n in notes if n.kind == kind]
    return "\n".join(["### Checks", "", "| Kind | Check | Message |", "|---|---|---|", *rows]) + "\n"
