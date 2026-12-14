"""GitHub workflow commands and a step summary for one run of run-checks.py.

`run-checks.py --annotations` builds one Note per thing the run page must show
(a failed, timed-out or missing check, a quarantined failure, a policy.json
setting not applied as written, a check's own `::notice` or `::warning` line), then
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
_KINDS: tuple[Kind, ...] = ("error", "warning", "notice")
PER_KIND = 10
# A `::notice` or `::warning` line a check printed, forwarded only when the `::`
# starts at column 0. GitHub's runner trims leading whitespace before it looks
# for `::`, so an indented line would also have been a command; the forwarding
# keeps to column 0 so output a check quotes or indents stays in its log.
_FORWARDED = re.compile(r"^::(notice|warning)(?: ([^:]*))?::(.*)$")
_ESCAPED = re.compile(r"%(25|0D|0A|3A|2C)")
_UNESCAPED = {"25": "%", "0D": "\r", "0A": "\n", "3A": ":", "2C": ","}


@dataclass(frozen=True)
class Note:
    kind: Kind
    subject: str  # the check line, quarantine path, or "policy", for the summary
    message: str  # unescaped, for the summary
    line: str  # the workflow command as printed


def escape_data(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_property(text: str) -> str:
    return escape_data(text).replace(":", "%3A").replace(",", "%2C")


def _unescape(text: str) -> str:
    """A message or property value as its producer wrote it, before escaping."""
    return _ESCAPED.sub(lambda match: _UNESCAPED[match.group(1)], text)


def _command(kind: Kind, message: str, title: str | None) -> str:
    properties = f" title={escape_property(title)}" if title is not None else ""
    return f"::{kind}{properties}::{escape_data(message)}"


def _note(kind: Kind, subject: str, message: str, title: str | None) -> Note:
    return Note(kind, subject, message, _command(kind, message, title))


def failure(check: str, outcome: str) -> Note:
    """A failed, timed-out or missing check."""
    message = "listed but missing" if outcome == "missing" else outcome
    return _note("error", check, message, check)


def quarantined(path: str, until: str) -> Note:
    return _note("warning", path, f"failed; quarantined until {until}", f"quarantined {path}")


def policy_notice(text: str) -> Note:
    """A policy.json setting the run could not apply as written: `quarantine is not applied`,
    `quarantine ignored`, `quarantine expired`, or `CPU-time gate uses its built-in limits`."""
    return _note("warning", "policy", text, None)


def forwarded(check: str, lines: Iterable[str]) -> list[Note]:
    """The notices and warnings a check printed at column 0, each printed again as it was written."""
    notes: list[Note] = []
    for line in lines:
        match = _FORWARDED.match(line.rstrip("\r\n"))
        if match:
            properties, data = match.group(2), match.group(3)
            kind: Kind = "notice" if match.group(1) == "notice" else "warning"
            titles = [part[len("title="):] for part in (properties or "").split(",") if part.startswith("title=")]
            message = _unescape(data)
            if titles:
                message = f"{_unescape(titles[0])}: {message}"
            notes.append(Note(kind, check, message, match.group(0)))
    return notes


def capped(notes: list[Note]) -> list[str]:
    """The lines to print, errors then warnings then notices, at most PER_KIND of each kind."""
    printed: list[str] = []
    for kind in _KINDS:
        lines = [n.line for n in notes if n.kind == kind]
        if len(lines) > PER_KIND:
            left = len(lines) - (PER_KIND - 1)
            lines = lines[:PER_KIND - 1] + [_command(
                kind, f"GitHub shows {PER_KIND} annotations of a kind per step; the step summary lists every one.",
                f"{left} more {kind}s")]
        printed += lines
    return printed


def _cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\r", "").replace("\n", "<br>")


def summary(notes: list[Note]) -> str:
    """The step summary's markdown: every note, uncapped."""
    if not notes:
        return "### Checks\n\nNo check failed, was quarantined, or printed a notice.\n"
    rows = [f"| {n.kind} | {_cell(n.subject)} | {_cell(n.message)} |" for kind in _KINDS for n in notes if n.kind == kind]
    return "\n".join(["### Checks", "", "| Kind | Check | Message |", "|---|---|---|", *rows]) + "\n"
