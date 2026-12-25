"""Expo's cloud commands, judged for guard-publish.py.

A command on a list below is silent; every other command of `eas` and
`@expo/agent-cli` asks, so a verb Expo adds later asks too. Names are exact:
no wildcards. The lists come from `eas --help` and its topic help (eas-cli
28.5) and from `@expo/agent-cli help` with its subcommand help.

`reason(name, rest, positionals)` takes the command's basename, the words after
it and the guard's `positionals` helper, and returns the reason to ask or None.
The guard calls it for these tools and for the package managers, whose
`create launch` runs the create-launch package.
"""

NAMES = {"eas", "eas-cli", "testflight", "create-launch", "expo", "agent-cli",
         "expo-agent-cli"}
# `npm create launch` and `npm init launch` run the create-launch package.
MANAGERS = {"npm", "pnpm", "yarn", "bun"}
# Aliases of `create` and `init`: bun's `c` and npm's `innit` (npm's `c` is `config`).
CREATE_VERBS = {"create", "init", "c", "innit"}
CREATE_PACKAGES = {"launch", "create-launch"}

# Reads only. `build:inspect` is silent only up to its archive stage and
# `config` only with `--eas-json-only`; every `env:*` asks because its reads
# print values.
EAS_SILENT = {
    "whoami", "status", "diagnostics", "help", "autocomplete",
    "account:view", "account:usage",
    "build:list", "build:view", "build:download", "build:inspect",
    "branch:list", "branch:view",
    "channel:list", "channel:view", "channel:insights",
    "device:list", "device:view",
    "project:info", "project:status",
    "submit:list", "submit:view", "submit:status",
    "update:list", "update:view", "update:insights",
    "webhook:list", "webhook:view",
    "workflow:runs", "workflow:status", "workflow:view", "workflow:logs",
    "workflow:insights", "workflow:validate",
    "metadata:lint",
    "testflight:crashes", "testflight:feedback",
}
EAS_INSPECT_STAGE = "archive"
EAS_STAGE_FLAGS = ("--stage", "-s")

AGENT_SILENT = {
    "status", "install", "add", "config", "prebuild", "export", "run:ios", "run:android",
    "dev", "dev:run", "dev:logs", "start", "smoke", "navigate",
    "runtime:eval", "runtime:errors", "runtime:tree", "runtime:tap", "runtime:type",
    "runtime:reload", "runtime:stop",
    "typecheck", "lint", "doctor", "doctor:check", "patch",
    "inspect:build-log", "inspect:config-plugins",
    "docs:sync", "docs:search",
    "skills", "skills:sync", "skills:list", "skills:show", "skills:clean",
    "help", "whoami",
}
# They end a billed session, so `--eas` on them stays silent.
AGENT_ENDS_SESSION = {"dev:stop", "stop"}
# Options that take a separate value, from the help of the silent commands, so
# a value is not read as the verb or as a group's action.
AGENT_VALUE_FLAGS = {
    "--agent", "--app-id", "--assert", "--attach-timeout", "--build", "--context",
    "--dev-server-url", "--device", "--device-timeout", "--duration", "--file", "--index",
    "--limit", "--max-nodes", "--method", "--platform", "-p", "--port", "--repro", "--route",
    "--scheme", "--screenshot", "--sdk", "--signal", "--skip-dependency-update", "--tail",
    "--template", "--testID", "--timeout", "--upload-root", "--window",
}

CLOUD = "reaches Expo's cloud: it can build, submit, publish an update or change an account setting"
DEVICE = ("onto a real iPhone lets Xcode change signing assets and register the phone with Apple")


def groups(verbs):
    """The words that head a colon verb: `skills` of `skills:list`."""
    return {verb.split(":")[0] for verb in verbs if ":" in verb}


def command_of(words, positional, heads):
    """The command the positional words name. A space counts as a colon after a
    group word, so `skills list` is `skills:list`. The action must follow the
    group directly: in `eas build -e list` the `list` is a profile name."""
    group = positional[0]
    at = words.index(group) + 1
    if group in heads and at < len(words) and positional[1:2] == [words[at]]:
        return f"{group}:{words[at]}"
    return group


def before_dashes(words):
    """The words before a bare `--`; what follows is an operand of the tool."""
    return words[:words.index("--")] if "--" in words else words


def stage_values(words):
    """The values given to `--stage` and `-s`, in order."""
    values, index = [], 0
    while index < len(words):
        flag, equals, value = words[index].partition("=")
        if flag in EAS_STAGE_FLAGS:
            if equals:
                values.append(value)
            elif index + 1 < len(words):
                values.append(words[index + 1])
                index += 1
        elif flag.startswith("-s") and not flag.startswith("--"):
            values.append(flag[2:])
        index += 1
    return values


def prints_help(words):
    """Help, the version, or no command at all: the tool prints and exits."""
    return (bool({"--help", "-h"} & set(words)) or words[:1] in (["--version"], ["-v"])
            or not any(not word.startswith("-") for word in words))


def eas_reason(rest, positionals):
    words = before_dashes(rest)
    if prints_help(words):
        return None
    positional = positionals(words)
    # eas names a group's action with a colon only: `eas build list` is a build.
    command = command_of(words, positional, set())
    if command == "config":
        # Its output holds the evaluated environment values; only the eas.json half is safe.
        if "--eas-json-only" in words:
            return None
        return "eas config prints the evaluated app config and its environment values."
    if command == "build:inspect":
        values = stage_values(words)
        if values and all(value == EAS_INSPECT_STAGE for value in values):
            return None
        return ("eas build:inspect past its archive stage starts a local build that can write "
                "signing credentials to Expo.")
    if command in EAS_SILENT:
        return None
    if command.split(":")[0] == "build":
        return (f"eas {command} starts a build on Expo's cloud, and a --local build can write "
                "signing credentials to Expo.")
    return f"eas {command} {CLOUD}."


def device_reason(label, words):
    """`-d`, `-d<x>`, `--device` and `--device=<x>` build onto a device."""
    if any(word.partition("=")[0] == "--device" or (word.startswith("-d") and not word.startswith("--"))
           for word in words):
        return f"{label} with a device {DEVICE}."
    return None


def agent_reason(rest, positionals):
    words = before_dashes(rest)
    if prints_help(words):
        return None
    positional = positionals(words, AGENT_VALUE_FLAGS)
    if not positional:
        return None
    command = command_of(words, positional, groups(AGENT_SILENT | AGENT_ENDS_SESSION))
    cloud_session = any(word.partition("=")[0] == "--eas" for word in words)
    if command in AGENT_ENDS_SESSION:
        return None
    if command not in AGENT_SILENT:
        return f"@expo/agent-cli {command} is not a command known to stay local, and it {CLOUD}."
    if cloud_session:
        return (f"@expo/agent-cli {command} --eas builds on Expo's cloud and starts a simulator "
                "session that bills until stopped.")
    return device_reason("@expo/agent-cli run:ios", words) if command == "run:ios" else None


def expo_reason(rest, positionals):
    positional = positionals(rest)
    if positional and command_of(rest, positional, {"run"}) == "run:ios":
        return device_reason("expo run:ios", rest)
    return None


def creates_launch(rest):
    """Whether a package manager's `create` or `init` runs the create-launch package."""
    words = [word.split("@")[0] for word in before_dashes(rest) if not word.startswith("-")]
    return any(first in CREATE_VERBS and second in CREATE_PACKAGES
               for first, second in zip(words, words[1:]))


def reason(name, rest, positionals):
    """The reason to ask for `name rest`, or None when the command is neither
    one of these tools nor a package manager running create-launch, or it
    stays on this machine."""
    if name in ("eas", "eas-cli"):
        return eas_reason(rest, positionals)
    if name in ("agent-cli", "expo-agent-cli"):
        return agent_reason(rest, positionals)
    if name == "expo":
        return expo_reason(rest, positionals)
    if name in ("testflight", "create-launch") or (name in MANAGERS and creates_launch(rest)):
        if "--help" in before_dashes(rest):
            return None
        label = name if name in NAMES else "create-launch"
        return f"{label} builds, submits or launches the app through Expo's cloud."
    return None
