#!/usr/bin/env python3
"""Which Bash commands are test runs, and which files are code.

A test run is a command whose exit status is that of the `&&` chain ending in
a runner in command position: the chain's status reaches the end through `&&`
alone, so `cd missing && pytest` reads as a failure although no test ran. A runner
piped into another command (`pytest | tail`), sent to the background (`&`), or
followed by more after `;`, `||` or a newline leaves the status to something
else, and so does a runner word anywhere else (`uv pip install pytest`,
`rg jest`), in a comment, or a command whose quote never closes.

The runner pattern is from ponytail (MIT, hooks/band/metrics.ts;
.agents/licenses/ponytail-MIT.md records it).

Usage: test_runs.py <command>      # exit 0 when the command is a test run
"""
import re
import sys

# A runner, as the words that start a simple command once its launchers are gone.
RUNNER = re.compile(
    r"^(?:pytest|jest|vitest|rspec|phpunit"
    r"|(?:npm|pnpm)(?: run)? test(?:[:.-][\w:.-]*)?"
    r"|yarn test(?:[:.-][\w:.-]*)?"
    r"|bun test|go test|cargo test|mvn test|gradle test|dotnet test|node --test|deno test|make test"
    r"|claude plugin test"
    r"|(?:bash |sh )?(?:\S*/)?\.agents/(?:suite|check-all|test-[\w.-]+)\.sh"
    r"|python3? (?:\S*/)?\.agents/test-[\w.-]+\.py)(?: |\Z)",
    re.ASCII,
)

# uv run options that take the next word as their value.
UV_VALUE = frozenset((
    "--with", "--with-requirements", "--with-editable", "--python", "-p", "--project",
    "--directory", "--extra", "--group", "--package", "--env-file", "--index",
    "--default-index", "--script",
))

CODE = re.compile(r"\.(py|[cm]?[jt]sx?|go|rs|rb)\Z")
ASSIGNMENT = re.compile(r"[A-Za-z_]\w*=", re.ASCII)
NICE_LEVEL = re.compile(r"-\d+\Z")


def launched(words):
    """The simple command's words with what runs it dropped: assignments,
    `time`, `nice`, `command`, `env`, `timeout <n>`, `uv run [options]`, `npx`,
    `pnpm exec` and `python -m`. `command -v` and its kin run nothing: no words."""
    w = list(words)
    while True:
        first = w[0] if w else ""
        second = w[1] if len(w) > 1 else ""
        if ASSIGNMENT.match(first):
            w = w[1:]
        elif first == "time":
            w = w[2 if second == "-p" else 1:]
        elif first == "nice":
            w = w[3 if second == "-n" else 2 if NICE_LEVEL.match(second) else 1:]
        elif first == "command":
            if second.startswith("-") and second != "-p":
                return []
            w = w[2 if second == "-p" else 1:]
        elif first == "env":
            w = w[1:]
            while w and w[0].startswith("-"):
                w = w[2 if w[0] == "-u" else 1:]
        elif first == "timeout":
            w = w[1:]
            while w and w[0].startswith("-"):
                w = w[2 if w[0] in ("-s", "-k") else 1:]
            w = w[1:]
        elif first == "uv" and second == "run":
            w = w[2:]
            while w and w[0].startswith("-"):
                w = w[2 if "=" not in w[0] and w[0] in UV_VALUE else 1:]
        elif first == "npx":
            w = w[1:]
            while w and w[0].startswith("-"):
                w = w[2 if w[0] in ("-p", "--package") else 1:]
        elif first == "pnpm" and second == "exec":
            w = w[2:]
        elif first in ("python", "python3") and second == "-m":
            w = w[2:]
        else:
            return w


def starts_runner(words):
    return RUNNER.match(" ".join(launched(words))) is not None


def pieces(command):
    """The command cut into simple commands at its operators outside quotes,
    each as (words, operator after it) with quotes removed; a `#` that starts a
    word outside quotes comments out the rest of its line. The second value is
    true when a quote is still open at the end."""
    cut = []
    words = []
    word = None
    quote = ""

    def end_word():
        nonlocal word
        if word is not None:
            words.append(word)
        word = None

    i = 0
    n = len(command)
    while i < n:
        char = command[i]
        nxt = command[i + 1] if i + 1 < n else ""
        if quote:
            if char == quote:
                quote = ""
            elif char == "\\" and quote == '"':
                word = (word or "") + nxt
                i += 1
            else:
                word = (word or "") + char
            i += 1
            continue
        if char in ('"', "'"):
            quote = char
            word = word or ""
            i += 1
            continue
        if char == "\\":
            # A backslash before a newline continues the line: neither is a character.
            if nxt == "\n":
                i += 2
                continue
            word = (word or "") + nxt
            i += 2
            continue
        if char == "#" and word is None:
            while i + 1 < n and command[i + 1] != "\n":
                i += 1
            i += 1
            continue
        if char in (" ", "\t"):
            end_word()
            i += 1
            continue
        # `2>&1`, `&>file` and `>|file` are redirections, not operators.
        before = command[i - 1] if i > 0 else ""
        redirect = (char == "&" and (before in (">", "<") or nxt == ">")) or (char == "|" and before == ">")
        two = command[i:i + 2]
        if redirect:
            op = ""
        elif two in ("&&", "||", "|&"):
            op = two
        elif char in (";", "|", "&", "\n"):
            op = char
        else:
            op = ""
        if op == "":
            word = (word or "") + char
            i += 1
            continue
        end_word()
        cut.append((words, op))
        words = []
        i += len(op)
    end_word()
    cut.append((words, ""))
    # A trailing `;` or newline ends the command; it hands the status to nothing.
    while len(cut) > 1 and not cut[-1][0]:
        cut.pop()
    last_words, last_after = cut[-1]
    if last_after in (";", "\n"):
        cut[-1] = (last_words, "")
    return cut, quote != ""


def unwrapped(command):
    """The command inside one `( … )` that encloses it whole."""
    trimmed = re.sub(r"[;\s]+\Z", "", command.strip())
    return trimmed[1:-1] if trimmed.startswith("(") and trimmed.endswith(")") else trimmed


def is_test_run(command):
    """Whether the command's exit status is a test runner's."""
    cut, is_open = pieces(unwrapped(command))
    if is_open:
        return False
    at = max((index for index, (words, _) in enumerate(cut) if starts_runner(words)), default=-1)
    if at < 0:
        return False
    return all(after in ("&&", "") for _, after in cut[at:])


def is_code(file):
    """Whether an edit to this file makes a passing test run stale."""
    return CODE.search(file) is not None


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("test_runs.py: usage: test_runs.py <command>")
    sys.exit(0 if is_test_run(sys.argv[1]) else 1)
