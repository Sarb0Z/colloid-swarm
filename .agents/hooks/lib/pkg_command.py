"""Read one npm, pnpm, yarn or bun command line (or npx, pnpx, bunx) once.

`parse(words)` returns what every rule of guard-publish.py needs from such a
line: the manager's verb, the script or tool it names with that name's
arguments, the folder and workspace options that say where it runs, and the
options that name a file or a shell string. The option tables come from each
manager's help: `npm exec --help` and `npm run --help` (11), `pnpm --help`
(12), `bun run --help`, `bunx --help` and `bun --help` (1.3), yarn classic
(1.22) and yarn berry's `workspaces foreach`.

An option the tables do not list is read as a flag with no value. When it takes
one, that value is read as the verb or the name and hides the command behind
it, so a new option of a manager belongs in its table.
"""

import os
from typing import NamedTuple

RUNNER_MANAGER = {"npx": "npm", "pnpx": "pnpm", "bunx": "bun"}
RUN_VERBS = {"run", "run-script", "rum", "urn"}
EXEC_VERBS = {"npm": {"exec", "x"}, "pnpm": {"exec", "dlx"}, "yarn": {"exec", "dlx"}, "bun": {"x"}}
PUBLISH_VERBS = {"publish", "unpublish"}
# npm runs these scripts by their own name; its other words are npm commands.
NPM_SCRIPT_VERBS = {"start", "test", "stop", "restart"}
# `pnpm <word>`, `yarn <word>` and `bun <word>` run a script or a package binary
# when the word is not one of the manager's own commands.
COMMANDS = {
    "pnpm": {"add", "i", "install", "it", "install-test", "up", "update", "upgrade", "remove",
             "rm", "un", "uninstall", "link", "ln", "unlink", "import", "rebuild", "rb",
             "prune", "fetch", "patch", "patch-commit", "patch-remove", "audit", "list", "ls",
             "ll", "la", "outdated", "why", "licenses", "test", "t", "tst", "start", "stop",
             "restart", "create", "init", "pack", "deploy", "store", "env", "setup", "config",
             "c", "get", "set", "root", "bin", "server", "recursive", "multi", "m", "help",
             "cat-file", "cat-index", "find-hash", "doctor", "self-update", "approve-builds",
             "ignored-builds", "sbom", "version", "login", "logout", "whoami", "dedupe", "docs",
             "home", "owner", "search", "view", "info", "show", "dist-tag", "ping", "cache"},
    "yarn": {"add", "bin", "cache", "config", "constraints", "dedupe", "explain", "info", "init",
             "install", "link", "node", "pack", "patch", "patch-commit", "plugin", "rebuild",
             "remove", "search", "set", "stage", "unlink", "unplug", "up", "upgrade",
             "upgrade-interactive", "version", "why", "login", "logout", "test", "start",
             "global", "list", "outdated", "audit", "autoclean", "check", "create",
             "generate-lock-entry", "import", "licenses", "owner", "policies", "tag", "team",
             "help", "sdks"},
    "bun": {"test", "repl", "exec", "install", "i", "add", "a", "remove", "rm", "update",
            "outdated", "link", "unlink", "patch", "patch-commit", "pm", "info", "init",
            "create", "c", "upgrade", "build", "audit", "why", "help", "completions", "discord",
            "feedback"},
}
# Options that take a separate value (`--flag=value` always carries its own).
VALUED = {
    "npm": {"--prefix", "-C", "-w", "--workspace", "--package", "-c", "--call", "--registry",
            "--userconfig", "--globalconfig", "--cache", "--loglevel", "--script-shell",
            "--access", "--tag", "--otp", "--scope", "--auth-type"},
    "pnpm": {"-F", "--filter", "--filter-prod", "-C", "--dir", "--workspace-dir", "--reporter",
             "--loglevel", "--test-pattern", "--env-file", "--store-dir", "--state-dir",
             "--npmrc-auth-file", "--workspace-packages", "--registry", "--https-proxy",
             "--http-proxy", "--no-proxy", "--changed-files-ignore-pattern", "--access",
             "--tag", "--otp", "--publish-branch"},
    "yarn": {"--cwd", "--registry", "--modules-folder", "--cache-folder", "--use-yarnrc",
             "--mutex", "--network-timeout", "--access", "--tag", "--otp", "--include",
             "--exclude", "-j", "--jobs", "--from"},
    "bun": {"--cwd", "-F", "--filter", "--elide-lines", "--shell", "--install", "--registry",
            "--minimum-release-age", "--ca", "--cafile", "-p", "--package",
            "--watch-kill-signal", "-r", "--preload", "-c", "--config", "--env-file",
            "--tsconfig-override", "--main-fields", "--conditions", "--access", "--tag",
            "--otp", "--auth-type"},
}
# What `dlx` and `exec` read besides: `yarn dlx -p vercel vercel --prod`. Before
# them, yarn's `-p` is the bare `--parallel` of `workspaces foreach`.
EXEC_VALUED = {"yarn": {"-p", "--package"}, "pnpm": {"--package"}}
# The option that moves a command to another folder, and the ones that pick
# workspace packages. bun's `-r` is `--preload`, and pnpm's `-w` only `--workspace-root`.
FOLDER = {"npm": {"--prefix", "-C"}, "pnpm": {"-C", "--dir"}, "yarn": {"--cwd"}, "bun": {"--cwd"}}
SELECT = {"npm": {"-w", "--workspace"}, "pnpm": {"-F", "--filter", "--filter-prod"},
          "yarn": {"--include"}, "bun": {"-F", "--filter"}}
EVERY = {"npm": {"--workspaces", "-ws"}, "pnpm": {"-r", "--recursive"}, "yarn": set(),
         "bun": {"--workspaces"}}
INCLUDE_ROOT = "--include-workspace-root"


class Call(NamedTuple):
    manager: str          # npm, pnpm, yarn or bun, even when run as npx, pnpx or bunx
    verb: str             # run, exec, publish or other
    name: str             # the script or tool, the publish verb, or the manager's command
    args: list            # what follows the name, a bare `--` before them dropped
    script: bool          # the name may be a package.json script
    tool: bool            # the name may be a binary the call runs
    folder: str           # the last folder option's value, or ""
    selectors: list       # workspace selectors, in the order given
    every: bool           # an option runs it in every workspace package
    include_root: bool    # and in the workspace root
    options: list         # (option, value) of each valued option before the name
    shell: object         # the string npx -c or npm exec -c runs, else None
    label: str            # `publish`, or `npm publish` for yarn


def parse(words, runner_valued=frozenset()):
    """The Call a command line makes, or None when it is not a package manager
    or runner. `runner_valued` adds the options a runner's own wrappers read."""
    if not words:
        return None
    program = os.path.basename(words[0])
    manager = RUNNER_MANAGER.get(program, program)
    if manager not in VALUED:
        return None
    runner = program in RUNNER_MANAGER
    valued = VALUED[manager] | (runner_valued if runner else set())
    # Past the name, npm reads its own options still (`npm run deploy -w x`);
    # every other manager and every runner hands the rest to the script or tool.
    reads_on = manager == "npm" and not runner
    folder, selectors, args, options = "", [], [], []
    every = include_root = False
    shell = None
    label = ""
    verb = "exec" if runner else None
    name = None
    at = 1
    while at < len(words):
        word = words[at]
        if word == "--":
            if name is not None:
                args += words[at:]      # the tool's own `--` stays, for it to read
                break
            at += 1                     # `npm -- run release`, `npm exec -- tool`
            continue
        if word.startswith("-") and word != "-":
            flag, equals, value = word.partition("=")
            known = flag in valued or flag in EVERY[manager] or flag == INCLUDE_ROOT
            if name is not None and not (known and reads_on):
                if reads_on:
                    args.append(word)       # an unlisted option of the script
                    at += 1
                    continue
                args += words[at:]
                break
            if flag in valued:
                if not equals:
                    value = words[at + 1] if at + 1 < len(words) else ""
                    at += 1
                options.append((flag, value))
                if flag in FOLDER[manager]:
                    folder = value
                elif flag in SELECT[manager]:
                    selectors.append(value)
                elif flag in ("-c", "--call") and manager == "npm":
                    shell = value
            elif flag in EVERY[manager]:
                every = True
            elif flag == INCLUDE_ROOT:
                include_root = True
            at += 1
            continue
        if name is not None:
            if not reads_on:
                args += words[at:]
                break
            args.append(word)
            at += 1
            continue
        at += 1
        if verb is not None:
            name = word                 # the word after run or exec
        elif manager == "yarn" and word == "workspace" and at < len(words):
            selectors.append(words[at])
            at += 1
        elif manager == "yarn" and word == "workspaces":
            every = True
            at += 1 if words[at:at + 1] == ["foreach"] else 0
        elif manager == "yarn" and word == "npm" and words[at:at + 1] and words[at] in PUBLISH_VERBS:
            verb, name, label = "publish", words[at], f"npm {words[at]}"
            at += 1
        elif word in RUN_VERBS:
            verb = "run"
        elif word in EXEC_VERBS[manager]:
            verb = "exec"
            valued = valued | EXEC_VALUED.get(manager, set())
        elif word in PUBLISH_VERBS:
            verb, name, label = "publish", word, word
        elif manager == "npm":
            verb, name = ("run", word) if word in NPM_SCRIPT_VERBS else ("other", word)
        else:
            verb, name = ("other" if word in COMMANDS[manager] else "run"), word
    verb = verb or "other"
    name = name or ""
    # npm runs scripts only, and `exec` runs a binary only; `pnpm`, `yarn` and
    # `bun` read the word after run, or no verb at all, as either.
    script = bool(name) and (verb == "run" or (verb == "other" and manager != "npm"))
    tool = (verb == "exec" and (bool(name) or shell is not None)) or (
        verb == "run" and manager != "npm" and bool(name))
    return Call(manager, verb, name, args, script, tool, folder, selectors, every,
                include_root, options, shell, label)
