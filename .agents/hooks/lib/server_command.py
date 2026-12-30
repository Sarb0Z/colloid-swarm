#!/usr/bin/env python3
"""Whether a shell command line waits on a server or watcher, so that it runs
until someone stops it.

`waits_on_server(command)` reads the line's commands, not its text: a server's
name in a quoted prompt, a search pattern or a log file's name counts for
nothing. The line is split flat at its operators, and groups, loops and `if`s
are not followed, so a server started inside a group that is itself put in the
background counts as waited on. The rules hold what real background commands
used here, and a server that is missing costs one wake-up.

teardown-gate.sh has its own, broader list: it asks what a call may leave
running, not whether the call ends.
"""

from __future__ import annotations

import importlib.util
import re
from pathlib import Path


def _shell_parser():
    path = Path(__file__).with_name("guard-destructive.py")
    spec = importlib.util.spec_from_file_location("guard_destructive", path)
    if spec is None or spec.loader is None:
        raise ImportError(f"{path} cannot be loaded as a module")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


shell = _shell_parser()

GREPS = {"grep", "rg"}
FILTERS = {"awk", "cat", "cut", "jq", "sed", "sort", "tail", "tee", "tr", "uniq", "wc"}

PACKAGE_MANAGERS = {"npm", "pnpm", "yarn", "bun"}
# A package script is judged by the `:`-parts of its name: `service:dev:local` serves, `test:dev` ends.
SCRIPT_SERVES = {"dev", "start", "serve", "preview", "storybook"}
SCRIPT_ENDS = {"build", "check", "lint", "migrate", "seed", "test"}

SERVERS = {"uvicorn", "http.server"}
SERVES_WITH = {"next": "dev", "vercel": "dev", "nest": "start", "expo": "start", "firebase": "emulators:start"}
WATCHERS = {"vitest", "jest", "tsc"}
# `docker compose up` with one of these returns, or ends with a container.
COMPOSE_ENDS = {"-d", "--detach", "--wait", "--abort-on-container-exit", "--exit-code-from"}


def waits_on_server(command: str) -> bool:
    """Whether some part of the line, not put in the background, is a server or watcher."""
    pipeline: list[list[str]] = []
    for segment, operator in shell.split_operators(shell.strip_heredocs(command)):
        if words := _words(segment):
            pipeline.append(words)
        if operator.strip() in ("|", "|&"):
            continue
        in_background = "&" in operator.replace("&&", "")
        if not in_background and _pipeline_waits(pipeline):
            return True
        pipeline = []
    return False


def _words(segment: str) -> list[str]:
    """The command a segment runs, without its redirections, shell keywords, environment and wrappers."""
    try:
        words = shell.lead(shell.tokens(segment)[0])
    except ValueError:  # cut off by the host, or not shell
        return [segment]
    while words and words[0] in shell.CONTROL_KEYWORDS:
        words = shell.lead(words[1:])
    return words


def _pipeline_waits(pipeline: list[list[str]]) -> bool:
    """A pipeline ends when its last command does, but a filter lasts as long as what feeds it."""
    while len(pipeline) > 1 and _reads_to_the_end(pipeline[-1]):
        pipeline = pipeline[:-1]
    if not pipeline:
        return False
    words = pipeline[-1]
    body = shell.shell_body(words[1:]) if shell.base(words[0]) in shell.SHELLS else None
    return waits_on_server(body) if body is not None else _serves(words)


def _reads_to_the_end(words: list[str]) -> bool:
    name, args = shell.base(words[0]), words[1:]
    if name in GREPS:
        letters, longs, _ = shell.parts(args)
        return not letters & {"m", "q"} and not longs & {"--max-count", "--quiet"}
    return name in FILTERS and not (name == "tail" and _follows(args))


def _serves(words: list[str]) -> bool:
    """Whether one command runs until it is stopped."""
    if not words:
        return False
    name, args = shell.base(words[0]), words[1:]
    operands = [arg for arg in args if not arg.startswith("-")]
    if name in ("npx", "bunx"):
        return bool(operands) and _serves(args[args.index(operands[0]):])
    if name in PACKAGE_MANAGERS:
        return _package_manager_serves(args)
    if name.startswith("python"):
        return "-m" in args and _serves(args[args.index("-m") + 1:])
    if name == "concurrently":
        return any(waits_on_server(job) for job in operands)
    if name == "turbo":
        return any(task == "watch" or _script_serves(task) for task in operands)
    if name == "vite":
        return "build" not in operands
    if name == "appium":
        return not {"--version", "-v", "--help"} & set(args)
    if name == "tail" or name == "kubectl" and "logs" in args:
        return _follows(args)
    if name == "adb":
        return "logcat" in args and "-d" not in args
    if name == "emulator":
        return "-avd" in args
    if name == "docker":
        return args[:1] == ["compose"] and "up" in args and not COMPOSE_ENDS & set(args)
    if name in WATCHERS:
        return "--watch" in args or name == "tsc" and "-w" in args
    return name in SERVERS or name in SERVES_WITH and SERVES_WITH[name] in operands[:1]


def _package_manager_serves(args: list[str]) -> bool:
    """`npm run dev`, `npm start` or `npm exec -w web -- next dev`."""
    operands = [arg for index, arg in enumerate(args) if not arg.startswith("-") and args[index - 1:index] != ["-w"]]
    if operands[:1] == ["exec"]:
        return _serves(operands[1:])
    if operands[:1] == ["run"]:
        operands = operands[1:]
    return bool(operands) and _script_serves(operands[0])


def _script_serves(name: str) -> bool:
    parts = set(name.split(":"))
    return bool(parts & SCRIPT_SERVES) and not parts & SCRIPT_ENDS


def _follows(args: list[str]) -> bool:
    """`-f`, `-F`, `-50f` or `--follow`."""
    return any(re.fullmatch(r"-\w*[fF]\w*|--follow(=.*)?", arg) for arg in args)
