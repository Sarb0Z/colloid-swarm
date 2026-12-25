#!/usr/bin/env python3
"""Decide whether a tool call is an outward mutation that needs user approval.

Input  (stdin JSON): {"tool_name": "...", "tool_input": {...},
                      "permission_mode": "default" | "auto" | ...}
Output: exit 0 always. Stdout carries the Claude Code PreToolUse envelope
{"hookSpecificOutput": {"permissionDecision": "ask" | "deny", ...}} in two
cases: a rule fired, or the guard could not evaluate a call (unreadable
payload, evaluator error) — it fails closed. Silence otherwise.

This is the enforcement half of `AGENTS.md` §External actions: an outward
mutation requires user approval in the current session. "Ask" is the whole
point — a publish is legitimate exactly when the user says yes, so the guard
forces the dialog rather than denying. Contrast guard-destructive, which
denies, because no mid-session answer legitimizes `rm -rf /`.

The dialog only counts when a human answers it. In auto mode the host is
documented to floor a hook's "ask" at a prompt, and on Claude Code 2.1.258 it
did not: ten `git push` calls in one session each drew an "ask" from this guard
and ran unanswered seconds later, and a probe in a foreground auto-mode session
did the same. In bypassPermissions mode nothing prompts by design, and dontAsk
turns a prompt into a denial anyway. So the guard asks only in the modes known
to prompt, denies in every other and says how the user approves — switch the
mode and answer the prompt, or run the command themselves — because a call the
user never saw is not approved. The publish-approval mod adds a third way: an
approval in its dialog, which reaches the user in every mode, leaves a token
that turns this guard's ask or deny into allow for that one call.

A push's prompt names every sanctioned test, or file one depends on, that the
push changes (protected_push.py), and where tests are sanctioned a push
chained to other commands or run inside another one is denied, since no
check before the line runs can see the commits it makes. The dialog's token
holds the reason the user read, and admits the call only when it carries
every protected-test line this guard computes for it. A payload whose `cwd`
came from the session rather than the call (`cwd_source: "session"`, sent by
the mod) gets the directory those lines were computed in named after them.

Scope: Bash publish/push/deploy commands; migration, seed and schema-push
commands whose database is hosted (database-target.py resolves the target);
and every Artifact action that reaches claude.ai — publishing a page, adding or
deleting one of its files, and posting or resolving a comment thread.
Other outward channels (remote MCP writes, cross-session messages)
keep their own native prompts. The threat model is an honest mistake by the
model — a harness bias toward publishing — not an adversary with a shell.
"""

import fnmatch
import glob
import importlib.util
import json
import os
import re
import shlex
import sys
import time
from collections.abc import Collection
from typing import NamedTuple

HERE = os.path.dirname(os.path.abspath(__file__))


def expo_cloud():
    """The Expo cloud rules, loaded only for a command that names one of their
    tools or a package manager (`npm create launch`); a missing module raises,
    and the guard fails closed."""
    if HERE not in sys.path:
        sys.path.insert(0, HERE)
    import expo_cloud as module
    return module


_shell = []


def load_shell_parser():
    """guard-destructive.py's shell parser, loaded once per process."""
    if not _shell:
        spec = importlib.util.spec_from_file_location(
            "guard_destructive", os.path.join(HERE, "guard-destructive.py"))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _shell.append(module)
    return _shell[0]


def push_modules():
    """(push_refs, protected_push), loaded only for a command that pushes."""
    if HERE not in sys.path:
        sys.path.insert(0, HERE)
    import protected_push
    import push_refs
    return push_refs, protected_push


GH_MUTATING_VERBS = {"create", "merge", "close", "reopen", "comment", "edit",
                     "delete", "review", "ready", "lock", "unlock", "transfer",
                     "run", "upload"}
GH_MUTATING_AREAS = {"pr", "issue", "release", "repo", "gist", "label", "workflow"}
# Further writes, as the leading words of the command: `gh secret set` writes a
# repository secret, `gh run rerun` starts a workflow run again. The other
# verbs of these areas read.
GH_WRITE_PHRASES = (
    ("secret", "set"), ("secret", "delete"), ("variable", "set"), ("variable", "delete"),
    ("run", "rerun"), ("run", "cancel"), ("run", "delete"),
    ("ssh-key", "add"), ("repo", "deploy-key", "add"),
    ("repo", "archive"), ("repo", "rename"), ("repo", "sync"), ("repo", "fork"),
    ("cache", "delete"), ("codespace", "delete"), ("label", "clone"), ("project", "item-add"),
)
NPM_PUBLISHERS = {"npm", "pnpm", "yarn", "bun"}
READ_FLAGS_GH_API = {"GET", "HEAD"}
# One deploy vendor per row; the verb set is that CLI's outward-mutating verbs.
# A verb may be two words, matched against the leading positional arguments and
# longest-first, because some CLIs group their verbs under a noun.
# `vercel` is special-cased below because its bare invocation deploys.
DEPLOY_VERBS = {
    "vercel": {"deploy", "promote", "rollback", "alias", "rm", "remove", "redeploy"},
    "netlify": {"deploy"},
    "wrangler": {"deploy", "publish"},
    "firebase": {"deploy"},
    "fly": {"deploy"},
    "flyctl": {"deploy"},
    "railway": {"up", "deploy"},
    "supabase": {"db push", "functions deploy", "secrets set", "secrets unset",
                 "projects create", "projects delete",
                 "branches create", "branches delete", "branches update",
                 "branches pause", "branches unpause",
                 "config push", "functions delete", "sso add", "sso remove", "sso update",
                 "domains create", "domains reverify", "domains activate", "domains delete",
                 "postgres-config update", "postgres-config delete",
                 "network-restrictions update", "vanity-subdomains activate",
                 "vanity-subdomains delete", "ssl-enforcement update", "network-bans remove",
                 "backups restore", "encryption update-root-key", "orgs create",
                 "notebooks push", "bootstrap", "branches disable", "pull",
                 "compute push", "compute deploy", "compute delete", "feedback add",
                 "feedback delete"},
    "terraform": {"apply", "destroy", "import", "refresh", "taint", "untaint", "force-unlock",
                  "state rm", "state mv", "state push", "state replace-provider",
                  "workspace delete"},
}
DEPLOY_VERBS["tofu"] = DEPLOY_VERBS["terraform"]
# What the ask says a deploy verb does, where "deploys or mutates the hosted
# project" would claim more than the verb does or name the wrong target.
DEPLOY_REASONS = {
    "supabase": {
        "feedback add": "sends a message to the Supabase team",
        "feedback delete": "deletes feedback previously submitted to Supabase",
        "bootstrap": "reaches a hosted project",
        "branches disable": "reaches a hosted project",
        "pull": "reaches a hosted project",
        "compute push": "reaches a hosted project",
        "compute deploy": "reaches a hosted project",
        "compute delete": "reaches a hosted project",
    },
}
# `supabase storage` reaches a hosted project unless `--local` keeps it local
# (`stays_local`), and `cp` writes there only when its destination is an
# `ss://` path.
SUPABASE_STORAGE_VALUED = {"--cache-control", "--content-type", "-j", "--jobs", "--project-ref"}
# Verbs that are local by default and reach a hosted project only when a target
# flag says so. Gating them unconditionally would ask on every `supabase db
# reset`, which is how a developer rebuilds the Docker stack several times an
# hour; an ask that fires on routine local work is one people learn to dismiss.
# Supabase CLI 3 names the target with `--remote`: bare for the linked project,
# `--remote=<ref|branch|postgres-url>`, or `--remote <ref|branch|postgres-url>`
# when the command takes no operands. `--linked`, `--db-url` and
# `--project-ref` are 2.x's spellings, which 3.x still reads. `db test` is an
# alias of `test db`.
REMOTE_FLAG_VERBS = {
    "supabase": ({"db reset", "migration up", "migration down", "migration squash",
                  "db query", "test db", "db test", "db dump", "seed buckets"},
                 {"--remote", "--linked", "--db-url", "--project-ref"}),
}
# Flags whose next word is their value in some commands and a positional in
# others. The guard cannot tell which, so it reads the command both ways
# (`verb_readings`) and asks when either names a gated verb.
OPTIONAL_VALUE_FLAGS = {
    "supabase": {"--remote"},
}
# A second spelling the CLI accepts for a verb group, read as the first before
# any table is consulted: `supabase migrations up` is `supabase migration up`.
GROUP_ALIASES = {
    "supabase": {"migrations": "migration"},
}
# Verbs that Supabase CLI 2 runs against the linked project unless `--local` is
# given; 3.x runs them locally unless a target flag is given. One checkout can
# meet both versions, so they ask unless `--local` keeps them local (`stays_local`).
# `supabase storage` follows the same rule through `supabase_storage_reason`.
LOCAL_FLAG_VERBS = {
    "supabase": {"migration repair", "db pull", "db remote commit"},
}
# A target-flag verb with a boolean flag that makes it a read: `supabase db
# query --read-only` runs its SQL in a read-only transaction.
READ_FLAG_VERBS = {
    "supabase": {"db query": "--read-only"},
}
# The words the Supabase CLI's parser reads as the value of a boolean flag,
# after `=` or as the next word: `--local false`, `--read-only=no`.
BOOLEAN_TRUE = {"true", "yes", "on", "1", "y"}
BOOLEAN_FALSE = {"false", "no", "off", "0", "n"}
# The CLIs whose boolean flags take such a next word, so it is not the verb.
# No Supabase verb is spelled as one.
FLAG_LITERALS = {"supabase": BOOLEAN_TRUE | BOOLEAN_FALSE}
# The read set is the allowlist, so an action this guard does not recognize asks:
# a new Artifact action is likelier to mutate than to read. Nothing here keys on
# the payload shape — a comment reply and an asset delete reach the published
# page carrying a url and a thread or asset id, never a file_path.
ARTIFACT_READ_ACTIONS = {"list", "comments", "list_assets", "read_asset"}
ARTIFACT_REASONS = {
    "reply": "Artifact reply posts a comment every viewer of that page can see.",
    "resolve": "Artifact resolve changes a comment thread on the published page.",
    "upload_asset": "Artifact upload_asset adds a file to the published page.",
    "delete_asset": "Artifact delete_asset permanently removes a file from the published page.",
}
RUNNERS = {"npx", "pnpx", "bunx"}
RUNNER_CALL_FLAGS = {"-c", "--call"}      # npx -c "<shell>" runs its value
# `pnpm <word>` and `yarn <word>` run a package binary when the word is not one
# of the manager's own commands (a script of that name runs first, and is
# judged separately through package.json). From `pnpm --help` (10) and
# `yarn --help` (4, plus classic's commands).
PNPM_COMMANDS = {"add", "i", "install", "it", "install-test", "up", "update", "upgrade", "remove",
                 "rm", "un", "uninstall", "link", "ln", "unlink", "import", "rebuild", "rb",
                 "prune", "fetch", "patch", "patch-commit", "patch-remove", "audit", "list", "ls",
                 "ll", "la", "outdated", "why", "licenses", "run", "run-script", "exec", "test",
                 "t", "tst", "start", "stop", "restart", "create", "dlx", "init", "publish",
                 "pack", "deploy", "store", "env", "setup", "config", "c", "get", "set", "root",
                 "bin", "server", "recursive", "multi", "m", "help", "cat-file", "cat-index",
                 "find-hash", "doctor", "self-update", "approve-builds", "ignored-builds", "sbom",
                 "version", "login", "logout", "whoami", "dedupe", "docs", "home", "owner",
                 "search", "view", "info", "show", "unpublish", "dist-tag", "ping", "cache"}
YARN_COMMANDS = {"add", "bin", "cache", "config", "constraints", "dedupe", "dlx", "exec",
                 "explain", "info", "init", "install", "link", "node", "npm", "pack", "patch",
                 "patch-commit", "plugin", "rebuild", "remove", "run", "search", "set", "stage",
                 "unlink", "unplug", "up", "upgrade", "upgrade-interactive", "version", "why",
                 "workspace", "workspaces", "publish", "login", "logout", "test", "start",
                 "global", "list", "outdated", "audit", "autoclean", "check", "create",
                 "generate-lock-entry", "import", "licenses", "owner", "policies", "tag",
                 "team", "help", "sdks", "unpublish"}
# Options the managers read before their command, with a separate value:
# `pnpm --filter api exec ...`, `yarn --cwd api ...`.
# From each manager's help: `pnpm --help` (12), `bun run --help`, `bunx --help`,
# `bun --help` (1.3), `npm exec --help` and `npm run --help` (11), yarn classic (1.22).
MANAGER_VALUED = {"pnpm": {"--filter", "-F", "--filter-prod", "-C", "--dir", "--workspace-dir",
                           "--reporter", "--loglevel", "--test-pattern", "--env-file",
                           "--store-dir", "--state-dir", "--npmrc-auth-file",
                           "--workspace-packages", "--registry", "--https-proxy",
                           "--http-proxy", "--no-proxy", "--changed-files-ignore-pattern"},
                  "yarn": {"--cwd", "--registry", "--modules-folder", "--cache-folder",
                           "--use-yarnrc", "--mutex", "--network-timeout"},
                  "npm": {"--prefix", "-w", "--workspace", "--package", "--registry",
                          "--userconfig", "--globalconfig", "--cache", "--loglevel",
                          "--script-shell"},
                  "bun": {"--cwd", "-F", "--filter", "--elide-lines", "--shell", "--install",
                          "--registry", "--minimum-release-age", "--ca", "--cafile", "-p",
                          "--package", "--watch-kill-signal", "-r", "--preload", "-c",
                          "--config", "--env-file", "--tsconfig-override", "--main-fields",
                          "--conditions"}}
# The runners' own spellings take their manager's options.
RUNNER_MANAGER = {"npx": "npm", "pnpx": "pnpm", "bunx": "bun"}
# Per manager, the options that name the folder a call reads its package.json
# from, and the ones that pick workspace packages by name or path.
CWD_FLAGS = {"npm": {"--prefix"}, "pnpm": {"-C", "--dir"}, "yarn": {"--cwd"}, "bun": {"--cwd"}}
FILTER_FLAGS = {"npm": {"-w", "--workspace"}, "pnpm": {"-F", "--filter", "--filter-prod"},
                "bun": {"-F", "--filter"}, "yarn": set()}
ALL_PACKAGES_FLAGS = {"--workspaces", "-r", "--recursive"}
# `bun <word>` runs a binary or file when the word is not one of bun's own
# commands (`bun --help`, 1.2).
BUN_COMMANDS = {"run", "test", "x", "repl", "exec", "install", "i", "add", "a", "remove", "rm",
                "update", "outdated", "link", "unlink", "publish", "patch", "patch-commit", "pm",
                "info", "init", "create", "c", "upgrade", "build", "audit", "why", "help",
                "completions", "discord", "feedback", "unpublish"}
MANAGER_COMMANDS = {"pnpm": PNPM_COMMANDS, "yarn": YARN_COMMANDS, "bun": BUN_COMMANDS}
# Commands that name the binary to run as their next word.
MANAGER_RUNS = {"pnpm": {"dlx", "exec"}, "yarn": {"dlx", "exec"}, "bun": {"x", "run"}}
# Node options that take a separate value; `--env-file` also names a file the
# process loads, which the database rule reads.
NODE_VALUED = {"-r", "--require", "--import", "--env-file", "--env-file-if-exists", "--loader",
               "--experimental-loader", "-C", "--conditions", "--input-type", "--title"}
ENV_FILE_FLAGS = {"--env-file", "--env-file-if-exists"}
# Interpreters whose `-m <module>` runs a tool by its module name.
MODULE_RUNNERS = re.compile(r"python(?:3(?:\.\d+)?)?")
# Names a command must mention before the shell parser is worth loading.
# gcloud ends a group path of any depth with its verb (`gcloud services
# api-keys delete`), and firebase namespaces verbs with colons
# (`firestore:delete`), so neither fits a prefix table or a host prefix rule.
# The verb decides; the groups below only configure the local CLI.
GCLOUD_LOCAL_GROUPS = {"config", "auth", "components", "info", "help", "version",
                       "topic", "cheat-sheet", "feedback", "init", "emulators"}
GCLOUD_TRACKS = {"alpha", "beta", "preview"}
GCLOUD_WRITES = {"create", "delete", "update", "deploy", "set", "unset", "patch",
                 "import", "enable", "disable", "undelete", "restore", "replace",
                 "rollback", "submit", "execute", "add", "remove", "cancel",
                 "resize", "start", "stop", "reset", "promote", "rm", "mv",
                 "publish", "migrate", "export", "run", "call", "apply",
                 # Approving a pending Cloud Build build starts it, and a
                 # deploy trigger's build is a deploy.
                 "approve"}
# A verb family: `set-traffic`, `add-iam-policy-binding`, `enable-oslogin`.
GCLOUD_WRITE_PREFIXES = ("add-", "remove-", "set-", "update-", "create-", "delete-",
                         "enable-", "disable-")
GCLOUD_READS = {"describe", "list", "get", "read", "tail", "ls", "cat", "du"}
FIREBASE_WRITES = {"delete", "set", "unset", "remove", "update", "push", "import",
                   "disable", "enable", "clone", "create", "install", "uninstall",
                   "destroy", "rollback"}
# Global options whose value is the next word, so that value is not read as
# the verb. firebase-tools declares its globals in src/index.ts: `-P, --project
# <alias_or_project_id>`, `--account <email>`, `--token <token>` and `-c,
# --config <path>` take a value; `--json`, `--debug` and the interactivity
# switches do not. `--flag=value` carries its own value and needs no entry.
#
# wrangler's yargs globals (workers-sdk packages/wrangler/src/index.ts). flyctl,
# a cobra program, and the Supabase CLI's own parser find the verb past any
# flag and its value and let the verb parse it, so a verb's own value flags
# count too: flyctl's from internal/flag/flag.go, Supabase's globals from
# `supabase --help` (2.119; 3.1 adds none that take a value) plus
# `--project-ref` and `--db-url`. Supabase's parser also lets a boolean flag
# take the next word as its value (`FLAG_LITERALS`). railway (clap)
# and netlify (commander) reject an option before the verb, so neither has a row.
VALUE_FLAGS = {
    "firebase": {"-P", "--project", "--account", "--token", "-c", "--config"},
    "gcloud": {"--project", "--account", "--configuration", "--impersonate-service-account",
               "--region", "--zone", "--format", "--verbosity"},
    "wrangler": {"--cwd", "-c", "--config", "-e", "--env", "--env-file", "--profile"},
    "fly": {"-t", "--access-token", "-a", "--app", "-c", "--config", "-e", "--env", "-i", "--image",
            "-s", "--signal", "-o", "--org", "-r", "--region", "-g", "--process-group"},
    "supabase": {"--workdir", "--profile", "-o", "--output", "--output-format", "--network-id",
                 "--dns-resolver", "--agent", "--log-level", "--completions",
                 "--project-ref", "--db-url"},
}
VALUE_FLAGS["flyctl"] = VALUE_FLAGS["fly"]
# AWS CLI v2 global options that take a value (docs.aws.amazon.com/cli/latest/
# reference/index.html); the CLI accepts them before the service too.
AWS_VALUE_FLAGS = {"--region", "--profile", "--output", "--query", "--endpoint-url", "--ca-bundle",
                   "--cli-read-timeout", "--cli-connect-timeout", "--color", "--cli-binary-format",
                   "--cli-error-format"}
# The read operations are the allowlist, so an operation this guard does not
# recognize asks: AWS adds services faster than any write list could follow.
AWS_READ_PREFIXES = ("get-", "list-", "describe-", "head-", "batch-get-", "lookup-", "filter-",
                     "search-", "select-", "simulate-", "validate-", "estimate-")
AWS_READS = {"scan", "query", "wait", "tail", "help"}
# Operations that only read, query, or write local credentials and config:
# Logs Insights queries and live tails, a role session, a kubeconfig entry, a
# login token.
AWS_QUIET = {("logs", "start-query"), ("logs", "stop-query"), ("logs", "start-live-tail"),
             ("eks", "update-kubeconfig"), ("sso", "login"), ("codeartifact", "login")}
# Tools that apply migrations, seeds or schema pushes. Their verbs and the
# database each reaches are database-target.py's; the names live here because
# the gate below must not load that module for every command. A test holds the
# two lists equal.
DATABASE_NAMES = {"prisma", "alembic", "rails", "rake", "typeorm", "typeorm-ts-node-commonjs",
                  "typeorm-ts-node-esm", "drizzle-kit", "knex", "sequelize", "sequelize-cli",
                  "manage.py", "django-admin", "django", "flask", "mongosh", "mongo",
                  "mongorestore", "mongoimport"}
# Expo's tools, whose rules are expo_cloud.py's; the names live here because the
# gate below must not load that module for every command. A test holds the two
# lists equal.
EXPO_NAMES = {"eas", "eas-cli", "testflight", "create-launch", "expo", "agent-cli",
              "expo-agent-cli"}
GATED_NAMES = ({"git", "gh", "docker", "gcloud", "aws"} | NPM_PUBLISHERS | set(DEPLOY_VERBS)
               | set(REMOTE_FLAG_VERBS) | RUNNERS | DATABASE_NAMES | EXPO_NAMES)
# Vercel global options that take a value, and ones that only read.
VERCEL_VALUE_FLAGS = {"--cwd", "-Q", "--global-config", "-A", "--local-config",
                      "-S", "--scope", "-t", "--token"}
VERCEL_BOOL_FLAGS = {"-d", "--debug", "--no-color"}
VERCEL_READ_FLAGS = {"-h", "--help", "-v", "--version"}


def vercel_reason(words):
    """Classify Vercel's flag-before-verb and option-only deploy forms.

    A bare `vercel` deploys, so any flag before the first verb that is not a
    known global option is treated as a deploy flag (`--prod`, `--target`,
    `--yes`): the guard asks rather than guessing what an unknown flag does.
    """
    positionals = []
    index = 0
    while index < len(words):
        word = words[index]
        flag, _, inline_value = word.partition("=")
        if flag in VERCEL_READ_FLAGS:
            return None
        if flag in VERCEL_VALUE_FLAGS:
            index += 1 if inline_value else 2
            continue
        if flag in VERCEL_BOOL_FLAGS or (word.startswith("-") and positionals):
            index += 1            # a flag after the verb: the verb decides
            continue
        if word.startswith("-"):
            return f"vercel {flag} before any verb deploys or mutates the hosted project."
        positionals.append(word)
        index += 1
    if not positionals or positionals[0] in DEPLOY_VERBS["vercel"]:
        return "vercel deploys or mutates the hosted project."
    return None


def positionals(words, value_flags: Collection[str] = frozenset(),
                flag_literals: Collection[str] = frozenset()):
    """The words that are not options or the separate value of one. A word in
    `flag_literals` directly after a flag that carries no `=` and is not in
    `value_flags` is that flag's value: `--yes true`."""
    found, skip, after_flag = [], False, False
    for word in words:
        if skip:
            skip = after_flag = False
        elif word.startswith("-"):
            skip = word in value_flags
            after_flag = not skip and "=" not in word
        elif after_flag and word.lower() in flag_literals:
            after_flag = False
        else:
            found.append(word)
            after_flag = False
    return found


def gcloud_reason(rest):
    """gcloud's verb is the last word of its group path; a flag value
    (`--project p`) is not part of the path.

    The word after the release track is always a group, never a verb, so
    `run` there is Cloud Run and `emulators` there is the local emulator; the
    same words further down are a verb (`scheduler jobs run`) or an operand
    (`run deploy emulators`). The first word that reads or writes is the verb:
    the operands after a read (`describe update-checker`) are names.
    """
    path = positionals(rest, VALUE_FLAGS["gcloud"])
    start = 1 if path[:1] and path[0] in GCLOUD_TRACKS else 0
    if len(path) <= start or path[start] in GCLOUD_LOCAL_GROUPS:
        return None
    # A read, but it prints a secret's value, such as a deploy's root SSH key.
    if path[start:start + 3] == ["secrets", "versions", "access"]:
        return "gcloud secrets versions access prints a secret's value into the session."
    for index in range(start + 1, len(path)):
        word = path[index]
        if word in GCLOUD_READS or word.startswith(("get-", "list-", "describe-")):
            return None
        if word in GCLOUD_WRITES or word.startswith(GCLOUD_WRITE_PREFIXES):
            return f"gcloud {' '.join(path[:index + 1])} mutates the hosted project."
        # A copy or sync writes only when a bucket is the destination.
        if word in ("cp", "rsync") and path[-1].startswith("gs://"):
            return f"gcloud storage {word} uploads to a hosted bucket."
    return None


def runner_width(words, shell):
    """How many words name a package runner at the start: `npx` is one;
    `npm exec`, `bun x` and `python -m` are two; `pnpm` and `yarn` count their
    own options too, then `dlx`, `exec` or a binary that is not one of their
    commands (`pnpm --filter api exec`, `yarn workspace api prisma`); anything
    else none."""
    name = shell.base(words[0]) if words else ""
    following = words[1] if len(words) > 1 else ""
    if name in RUNNERS:
        return 1
    if name == "npm":
        # `npm --prefix apps/mobile exec eas submit`: npm's own options come first.
        index = 1
        while index < len(words) and words[index].startswith("-"):
            index += 2 if words[index] in MANAGER_VALUED["npm"] else 1
        return index + 1 if words[index:index + 1] and words[index] in ("exec", "x") else 0
    if MODULE_RUNNERS.fullmatch(name) and following == "-m":
        return 2
    if name not in MANAGER_COMMANDS:
        return 0
    index = 1
    while index < len(words) and words[index].startswith("-"):
        index += 2 if words[index] in MANAGER_VALUED[name] else 1
    # `yarn workspace <name> <command>` runs the command in that workspace.
    if name == "yarn" and words[index:index + 1] == ["workspace"] and index + 2 < len(words):
        index += 2
    command = words[index] if index < len(words) else ""
    if command in MANAGER_RUNS[name]:
        return index + 1
    return index if command and command not in MANAGER_COMMANDS[name] else 0


def env_files(words, stripped):
    """Record each `--env-file` a runner or node is given, as a file the
    command loads."""
    for index, word in enumerate(words):
        flag, _, value = word.partition("=")
        if flag in ENV_FILE_FLAGS:
            value = value or (words[index + 1] if index + 1 < len(words) else "")
            if value:
                stripped.append(("env-file", [value]))


def node_tool(words, shell, stripped):
    """`node [options] node_modules/.bin/<tool> ...` runs that tool, and so does
    Prisma's own entry point; the words as the tool's, else None."""
    if not words or shell.base(words[0]) != "node":
        return None
    index = 1
    while index < len(words) and words[index].startswith("-"):
        index += 2 if words[index] in NODE_VALUED else 1
    if index >= len(words):
        return None
    path = words[index]
    if "/.bin/" in path:
        tool = os.path.basename(path)
    elif path.endswith("prisma/build/index.js"):
        tool = "prisma"
    else:
        return None
    env_files(words[1:index], stripped)
    return [tool] + words[index + 1:]


def unversioned(spec):
    """A package spec without its version: `eas-cli@16` is `eas-cli`, and
    `@scope/pkg@1` is `@scope/pkg`; the scope's own `@` is not a version."""
    at = spec.find("@", 1)
    return spec[:at] if at > 0 else spec


def flag_on(words, flag):
    """Whether the boolean `flag` ends up on. The last occurrence decides: a
    bare one is on unless the next word is a false literal, and one with `=`
    is on only for a true value. A bare `--` ends the flags: what follows it
    is an operand."""
    state = False
    for index, word in enumerate(words):
        if word == "--":
            break
        name, equals, value = word.partition("=")
        if name != flag:
            continue
        if equals:
            state = value in BOOLEAN_TRUE
        else:
            state = not (index + 1 < len(words) and words[index + 1].lower() in BOOLEAN_FALSE)
    return state


def stays_local(name, rest):
    """Whether `--local` keeps the command on the local stack: it is on, and
    no target flag beside it sends the command to a hosted project."""
    _, targets = REMOTE_FLAG_VERBS[name]
    return flag_on(rest, "--local") and not any(word.split("=")[0] in targets for word in rest)


def verb_readings(name, rest, value_flags):
    """The positional words of `rest`, once for each way the CLI may read
    them: with each of the CLI's `OPTIONAL_VALUE_FLAGS` standing alone, and
    with it taking the next word. A group alias is replaced by its group."""
    literals = FLAG_LITERALS.get(name, frozenset())
    aliases = GROUP_ALIASES.get(name, {})
    readings = []
    for valued in (set(value_flags), set(value_flags) | OPTIONAL_VALUE_FLAGS.get(name, set())):
        found = positionals(rest, valued, literals)
        found[:1] = [aliases.get(word, word) for word in found[:1]]
        if found not in readings:
            readings.append(found)
    return readings


def supabase_storage_reason(rest):
    if stays_local("supabase", rest):
        return None
    for path in verb_readings("supabase", rest, SUPABASE_STORAGE_VALUED | VALUE_FLAGS["supabase"]):
        verb = path[1] if len(path) > 1 else None
        if path[0:1] == ["storage"] and (
                verb in ("rm", "mv") or (verb == "cp" and path[-1].startswith("ss:"))):
            return f"supabase storage {verb} writes to a hosted project's storage."
    return None


def table_reason(name, rest, positional):
    """The ask for a deploy CLI whose positional words are `positional`, read
    from the verb tables; None when no table names its verb."""
    # Longest phrase first, so a longer verb is not shadowed by its noun.
    phrases = [" ".join(positional[:width]) for width in (3, 2, 1) if len(positional) >= width]
    for phrase in phrases:
        if phrase in DEPLOY_VERBS.get(name, set()):
            does = DEPLOY_REASONS.get(name, {}).get(phrase, "deploys or mutates the hosted project")
            return f"{name} {phrase} {does}."
    for phrase in phrases:
        if phrase in LOCAL_FLAG_VERBS.get(name, set()) and not stays_local(name, rest):
            return f"{name} {phrase} reaches a hosted project unless --local keeps it local."
    verbs, flags = REMOTE_FLAG_VERBS.get(name, (set(), set()))
    reads = READ_FLAG_VERBS.get(name, {})
    for phrase in phrases:
        if phrase in reads and flag_on(rest, reads[phrase]):
            continue
        if phrase in verbs and any(word.split("=")[0] in flags for word in rest):
            return f"{name} {phrase} with a target flag reaches a hosted project."
    return None


def aws_reason(rest):
    path = positionals(rest, AWS_VALUE_FLAGS)
    if len(path) < 2 or path[0] in ("configure", "help"):
        return None
    service, operation = path[0], path[1]
    if service == "s3":
        buckets = [word for word in path[2:] if word.startswith("s3://")]
        # cp and sync write only toward a bucket; a bucket as the sole source is a download.
        toward = bool(buckets) and not (operation in ("cp", "sync") and buckets == path[2:3])
        if operation in ("rm", "rb", "mb", "website") or (operation in ("cp", "sync", "mv") and toward):
            return f"aws s3 {operation} writes to a hosted bucket."
        return None
    if (operation in AWS_READS or operation.startswith(AWS_READ_PREFIXES)
            or (service, operation) in AWS_QUIET
            or (service == "sts" and operation.startswith("assume-role"))):
        return None
    return f"aws {service} {operation} mutates the hosted account."


# Runners that start a command inside a hosting platform's environment, or
# with secrets a manager injects: its database is the platform's, whatever
# this checkout's env files say. `fly ssh console` takes its command as the
# value of `-C`; the others take it as their trailing words.
PLATFORM_RUNNERS = {"heroku": "run", "railway": "run", "doppler": "run", "infisical": "run",
                    "op": "run", "aws-vault": "exec", "kubectl": "exec", "fly": "ssh", "flyctl": "ssh"}
PLATFORM_KEYS = {(name, (verb,)) for name, verb in PLATFORM_RUNNERS.items()}


def platform_reason(name, rest, shell, place):
    """The ask for a migration a platform runner starts, or None when what it
    runs is not one. The runner's own options are not modelled: every suffix
    of its words is tried as the command, and only a migration verb counts."""
    label = f"{name} {rest[0]}"
    if name in ("fly", "flyctl"):
        bodies = [value for value in (positional_value(rest, ("-C", "--command")),) if value]
        commands = [command.words for body in bodies for command in shell.normalize(body)]
        label += " console -C"
    else:
        after = rest[1:]
        commands = [after[after.index("--") + 1:]] if "--" in after else \
            [after[index:] for index in range(len(after))]
    target = None
    for words in commands:
        stripped = []
        inner, _ = unwrap(words, shell, stripped, place)
        if not inner:
            continue
        target = target or database_target()
        reason = target.verdict(shell.base(inner[0]), inner[1:], stripped, [], "", "", "",
                                shell.base, platform=label)
        if reason:
            return reason
    return None


def positional_value(words, flags):
    """The value of the first of `flags`, given apart or after `=`."""
    for index, word in enumerate(words):
        if word in flags and index + 1 < len(words):
            return words[index + 1]
        flag, _, value = word.partition("=")
        if flag in flags and value:
            return value
    return None


def unwrap(words, shell, stripped, place):
    """(the words of the tool that runs, a reason) past every wrapper and
    runner, recording the stripped prefix in `stripped`.

    `npx <tool> ...` runs the tool; drop the runner and its own options so the
    tool's rule sees the tool's arguments untouched, then any wrapper the
    runner itself runs (`npx dotenv -e f -- prisma`). `npx -c "<shell>"` runs
    its value as a command, so that string is judged on its own."""
    words = shell.lead(words, stripped)
    while True:
        while words and words[0] in shell.CONTROL_KEYWORDS:
            words = shell.lead(words[1:], stripped)
        width = runner_width(words, shell)
        if width:
            env_files(words[1:width], stripped)
            # The manager's own options may follow its verb: `bun run --cwd apps/mobile eas`.
            name = shell.base(words[0])
            valued = shell.RUNNER_VALUED | MANAGER_VALUED.get(RUNNER_MANAGER.get(name, name), set())
            words = words[width:]
            while words and words[0].startswith("-"):
                if words[0] in RUNNER_CALL_FLAGS:
                    reason = first_reason(shell.normalize(words[1] if len(words) > 1 else ""), shell, place)
                    if reason:
                        return [], reason
                    words = words[2:]
                else:
                    env_files(words[:2], stripped)
                    words = words[2:] if words[0] in valued else words[1:]
            words = [unversioned(words[0])] + words[1:] if words else words
            words = shell.lead(words, stripped)
            continue
        tool = node_tool(words, shell, stripped)
        if tool:
            words = shell.lead(tool, stripped)
            continue
        return words, None


def first_reason(commands, shell, place):
    """The first reason of the commands a wrapper runs (`npx -c`, `eval`,
    `xargs`), after judging every one, so each push among them is recorded
    and a later command whose rule raises fails the whole call."""
    inner = {**place, "nested": True}
    reasons = [rule_bash(command, shell, inner) for command in commands]
    return next((reason for reason in reasons if reason), None)


def review_state(here):
    """The push prompt's line on critical-path files the push carries without a
    covering review record, empty when none. It informs only: a failure to
    compute it is named in the line and never changes the guard's decision."""
    try:
        spec = importlib.util.spec_from_file_location("owed", os.path.join(HERE, "owed.py"))
        owed = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(owed)
        return owed.push_line(here or os.getcwd())
    except Exception as error:
        return f"The review state of the pushed commits could not be computed ({type(error).__name__}: {error})."


PUSH_REASON = "git push publishes commits to the remote."


def push_call(words, shell, here):
    """(git globals, push arguments) when the git words run a push, through
    git's aliases; None otherwise, and for a shell (`!`) alias."""
    verb, after = shell.git_verb(words)
    if verb is None:
        return None
    globals = words[1:len(words) - len(after) - 1]
    if verb != "push":
        expanded = push_modules()[0].expand(globals, verb, after, here)
        if expanded is None or expanded[0] != "push":
            return None
        after = expanded[1]
    return globals, after


def rule_push(words, shell, place):
    """The push's reason, recording the push in `place["pushes"]`; None for
    a dry run or a git verb that does not push."""
    call = push_call(words, shell, place["here"])
    if call is None or push_modules()[0].dry_run(call[1]):
        return None
    place["pushes"].append({"dir": place["here"], "remote": place["remote"], "globals": call[0],
                            "args": call[1], "nested": place["nested"]})
    line = review_state(place["here"]) if place["review"] else ""
    return PUSH_REASON + (f" {line}" if line else "")


def rule_bash(command, shell, place=None):
    """The reason to ask for one command. `place` locates it for the rules
    that read files: {"here", "repo", "remote", "earlier", "lost", "nested",
    "pushes", "review"}, where `earlier` holds the word lists of the command
    line's segments before this one, `lost` marks a `cd` the guard could not
    follow, `nested` a command below the line's top level, `pushes` collects
    each push and `review` asks for the push's review-state line."""
    place = place or {"here": "", "repo": "", "remote": "", "earlier": [], "lost": False,
                      "nested": False, "pushes": [], "review": True}
    stripped = []
    words, reason = unwrap(command.words, shell, stripped, place)
    if reason or not words:
        return reason
    name, rest = shell.base(words[0]), words[1:]
    # `eval '<literal>'` runs its literal as a command line; an eval of a
    # computed string is the database rule's concern for what follows it.
    if name == "eval" and rest and not any("$" in word or "`" in word for word in rest):
        return first_reason(shell.normalize(" ".join(rest)), shell, place)

    if name == "xargs":
        # `xargs` runs its command with the piped words appended, so the command
        # is judged as written: `echo 1 | xargs gh pr merge`.
        index = 0
        while index < len(rest) and rest[index].startswith("-"):
            index += 2 if rest[index] in shell.XARGS_VALUED else 1
        return first_reason(shell.normalize(" ".join(shlex.quote(word) for word in rest[index:])),
                            shell, place)
    if name == "git":
        return rule_push(words, shell, place)
    if name in EXPO_NAMES | NPM_PUBLISHERS and (reason := expo_cloud().reason(name, rest, positionals)):
        return reason
    if name == "gh":
        # `-R/--repo <owner/repo>` may come before the area: `gh -R o/r pr merge 1`.
        area = rest
        while area and area[0].startswith(("-R", "--repo")):
            area = area[1:] if area[0] not in ("-R", "--repo") else area[2:]
        if len(area) >= 2 and area[0] in GH_MUTATING_AREAS and area[1] in GH_MUTATING_VERBS:
            return f"gh {area[0]} {area[1]} mutates GitHub state."
        for phrase in GH_WRITE_PHRASES:
            if tuple(area[:len(phrase)]) == phrase:
                return f"gh {' '.join(phrase)} mutates GitHub state."
        if area and area[0] == "api":
            method = None
            for index, word in enumerate(rest):
                if word in ("-X", "--method") and index + 1 < len(rest):
                    method = rest[index + 1].upper()
            writes = any(word in ("-f", "-F", "--field", "--raw-field", "--input")
                         for word in rest)
            if (method and method not in READ_FLAGS_GH_API) or (method is None and writes):
                return "gh api with a write method mutates GitHub state."
    if name in NPM_PUBLISHERS and rest and rest[0] in ("publish", "unpublish"):
        return f"{name} {rest[0]} pushes to the package registry."
    if name == "yarn" and rest[:1] == ["npm"] and rest[1:2] and rest[1] in ("publish", "unpublish"):
        return "yarn npm publish pushes to the package registry."
    if name == "docker" and rest and rest[0] == "push":
        return "docker push publishes the image to the registry."
    if name == "vercel":
        return vercel_reason(rest)
    if name == "gcloud":
        return gcloud_reason(rest)
    if name == "aws":
        return aws_reason(rest)
    if name == "firebase":
        positional = positionals(rest, VALUE_FLAGS["firebase"])
        if positional and positional[0].split(":")[-1] in FIREBASE_WRITES:
            return f"firebase {positional[0]} writes to the hosted project."
    if name == "supabase" and (reason := supabase_storage_reason(rest)):
        return reason
    if name in DATABASE_NAMES or (name.startswith("python") and rest[:1]
                                  and shell.base(rest[0]) == "manage.py"):
        reason = database_target().verdict(name, rest, stripped, place["earlier"], place["here"],
                                           place["repo"], place["remote"], shell.base,
                                           lost=place.get("lost", False))
        if reason:
            return reason
    if (name, tuple(rest[:1])) in PLATFORM_KEYS and (reason := platform_reason(name, rest, shell, place)):
        return reason
    if name in DEPLOY_VERBS or name in REMOTE_FLAG_VERBS:
        for positional in verb_readings(name, rest, VALUE_FLAGS.get(name, ())):
            if reason := table_reason(name, rest, positional):
                return reason
    return None


def verdict(tool_name, tool_input, outward=(), rehearsals=(), cwd=None, repo=""):
    """The reason to ask, or None. `outward` is the repository's script list;
    `rehearsals` names the entries whose --dry-run really rehearses; `cwd` is
    the directory the command starts in, when the host names it; `repo` the
    repository root, outside which no env file is read."""
    return evaluate(tool_name, tool_input, context(outward, rehearsals, repo, True), cwd)[0]


def evaluate(tool_name, tool_input, ctx, cwd):
    """(the reason to ask or None, the pushes the command runs), judged with
    `ctx` from directory `cwd`. `ctx.top` receives the line's segments."""
    if tool_name in ("Bash", "PowerShell", "Monitor"):
        text = tool_input.get("command")
        if not isinstance(text, str) or not text.strip():
            return None, []
        # Only a command naming a gated tool is worth the parser; a parser
        # fault must not turn every `ls` into a permission prompt.
        gated = GATED_NAMES | {os.path.basename(entry) for entry in ctx.outward}
        if gated.isdisjoint(re.findall(r"[A-Za-z0-9_.-]+", text)):
            return None, []
        return judge(text, ctx._replace(shell=load_shell_parser()), cwd or ""), ctx.pushes
    if tool_name == "Artifact":
        action = tool_input.get("action")
        if action in ARTIFACT_READ_ACTIONS:
            return None, []
        if action in ARTIFACT_REASONS:
            return ARTIFACT_REASONS[action], []
        if action is None or action == "publish":
            return "Artifact publish puts this page on a claude.ai URL.", []
        # The prompt is the whole decision surface, so an unrecognized action
        # must name itself rather than borrow the publish wording.
        return (f"Artifact {action} is not a known read-only action and may "
                "change the published page."), []
    return None, []


SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}


class Context(NamedTuple):
    """What judging a command line carries into the lines it runs: the
    repository's outward scripts and rehearsals, the shell parser, the
    repository root, the nesting depth, the remote host a line runs on (False
    for this machine, whose package.json scripts and env files are readable)
    and the segments that ran before it, as a package.json script inherits
    what its caller exported. `pushes` collects every push the line runs and
    `top` the line's own segments as (words, directory, followed cd), for the
    push pass; `review` asks for each push's review-state line."""
    outward: tuple
    shell: object
    rehearsals: tuple
    repo: str
    depth: int
    remote: object
    earlier: tuple
    pushes: list
    top: list
    review: bool


def context(outward, rehearsals, repo, review):
    """A top-level Context; the shell parser is loaded once a command needs it."""
    return Context(tuple(outward), None, tuple(rehearsals), repo or "", 0, False, (), [], [], review)


def followed_cd(words, scoped):
    """True for a `cd` or `pushd` to a literal path the guard can follow: not
    inside a subshell or `sh -c` body (`scoped`), with no option, variable or
    glob."""
    return (words[:1] in (["cd"], ["pushd"]) and len(words) > 1 and not scoped
            and not words[1].startswith("-") and not any(c in words[1] for c in "$`*?["))


def judge(text, ctx, here):
    """The reason to ask for a command line run from directory `here` (empty
    when unknown), following its `cd`s, the package.json scripts it runs, and
    the command it runs over ssh. Every segment is judged and the first reason
    kept, so a later segment's rule runs even after an earlier one asked."""
    shell, earlier, lost, first = ctx.shell, list(ctx.earlier), False, None
    commands = shell.normalize(text)
    # A `cd` inside `( … )` or a nested `sh -c` body ends with it, but the
    # segments arrive flat, so on such a line no `cd` can be followed.
    scoped = "(" in text or any(len(c.words) > 1 and os.path.basename(c.words[0]) in SHELLS
                                and c.words[1].startswith("-") and "c" in c.words[1] for c in commands)
    for command in commands:
        place = {"here": here, "repo": ctx.repo, "remote": ctx.remote, "earlier": earlier, "lost": lost,
                 "nested": ctx.depth > 0, "pushes": ctx.pushes, "review": ctx.review}
        reasons = [rule_bash(command, shell, place)]
        words = shell.lead(command.words)
        while words and words[0] in shell.CONTROL_KEYWORDS:
            words = shell.lead(words[1:])
        if not ctx.remote and os.path.isabs(here) and ctx.depth < 3:
            reasons.append(rule_script(words, ctx._replace(earlier=earlier), here))
        earlier.append(command.words)
        far = shell.ssh_remote(command.words)
        followed = not far and followed_cd(words, scoped)
        if ctx.depth == 0:
            ctx.top.append((command.words, here, followed and command.words == words))
        if far and ctx.depth < 2:
            # The far host's working directory is its own; nothing here locates it.
            host = shell.ssh_target(command.words) or "the remote host"
            reasons.append(judge(far, ctx._replace(depth=ctx.depth + 1, remote=host, earlier=()), ""))
        elif followed:
            here = os.path.normpath(os.path.join(here, os.path.expanduser(words[1])))
        elif words[:1] in (["cd"], ["pushd"], ["popd"]):
            # `cd $DIR`, `cd -`, `cd -P x`, a glob, a bare `cd`, `popd` and a
            # `cd` in a subshell go where the guard cannot follow, so no env
            # file it would read there is known.
            lost = True
        elif ctx.outward:
            reasons.append(rule_outward(words, ctx.outward, shell, ctx.rehearsals, place))
        first = first or next((reason for reason in reasons if reason), None)
    return first


SCRIPT_RUN_VERBS = {"run", "run-script", "rum", "urn"}
# npm runs these scripts by their own name; the other managers run any script
# named in place of a subcommand.
NPM_SCRIPT_VERBS = {"start", "test", "stop", "restart"}


def manager_options(rest, index, manager, where):
    """The index past the manager's leading options, each folder or workspace
    option recorded in `where` as (option, value); a separate value is skipped
    so it is not read as the script."""
    valued = MANAGER_VALUED[manager]
    while index < len(rest) and rest[index].startswith("-") and rest[index] != "--":
        flag, equals, value = rest[index].partition("=")
        if flag in valued:
            if not equals:
                value = rest[index + 1] if index + 1 < len(rest) else ""
                index += 1
            where.append((flag, value))
        elif flag in ALL_PACKAGES_FLAGS:
            where.append((flag, ""))
        index += 1
    return index


def script_call(words, shell):
    """(manager, script name, arguments, options) when the words run a
    package.json script, else None. The arguments are what the manager appends
    to it; the options are the folder and workspace ones, as (option, value),
    given before or after the verb."""
    manager = shell.base(words[0]) if words else ""
    if manager not in NPM_PUBLISHERS:
        return None
    where = []
    index = manager_options(words, 1, manager, where)
    # `yarn workspace <name> <script>` runs the script in that package.
    if manager == "yarn" and words[index:index + 1] == ["workspace"] and index + 2 < len(words):
        where.append(("workspace", words[index + 1]))
        index += 2
    elif words[index:index + 1] and words[index] in SCRIPT_RUN_VERBS:
        index = manager_options(words, index + 1, manager, where)
    elif index >= len(words) or (manager == "npm" and words[index] not in NPM_SCRIPT_VERBS):
        return None
    if index >= len(words):
        return None
    args = words[index + 1:]
    return manager, words[index], args[1:] if args[:1] == ["--"] else args, where


def workspace_packages(here):
    """(name, directory) of each package of the workspace that holds `here`,
    from the `workspaces` of the nearest package.json that has them or the
    `packages` of a pnpm-workspace.yaml; empty without one."""
    directory = here
    while True:
        patterns = None
        path = os.path.join(directory, "package.json")
        if os.path.isfile(path):
            with open(path, encoding="utf-8-sig") as handle:
                document = json.load(handle)
            found = document.get("workspaces") if isinstance(document, dict) else None
            patterns = found.get("packages") if isinstance(found, dict) else found
        path = os.path.join(directory, "pnpm-workspace.yaml")
        if patterns is None and os.path.isfile(path):
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            block = re.search(r"^packages:\s*\n((?:[ \t]+-.*\n?)+)", text, re.MULTILINE)
            patterns = re.findall(r"-\s*['\"]?([^'\"#\s]+)", block.group(1)) if block else None
        if isinstance(patterns, list):
            packages = []
            for pattern in patterns:
                if isinstance(pattern, str) and not pattern.startswith("!"):
                    for folder in sorted(glob.glob(os.path.join(directory, pattern))):
                        manifest = os.path.join(folder, "package.json")
                        if os.path.isfile(manifest):
                            with open(manifest, encoding="utf-8-sig") as handle:
                                package = json.load(handle)
                            name = package.get("name") if isinstance(package, dict) else None
                            packages.append((name if isinstance(name, str) else "", folder))
            return packages, directory
        parent = os.path.dirname(directory)
        if parent == directory:
            return [], None
        directory = parent


def script_folders(manager, where, here):
    """The folders whose package.json a script call reads: the one a folder
    option names, narrowed by a workspace option to the packages it matches by
    name or path. A selector that matches no package, or an option that picks
    every package, reads every package of the workspace, so a script one of
    them defines is never skipped for a name the guard could not resolve."""
    base = here
    for flag, value in where:
        if flag in CWD_FLAGS[manager]:
            base = os.path.normpath(os.path.join(base, os.path.expanduser(value)))
    selectors = [value for flag, value in where if flag in FILTER_FLAGS[manager] or flag == "workspace"]
    if not selectors and not any(flag in ALL_PACKAGES_FLAGS for flag, _ in where):
        return [base]
    packages, root = workspace_packages(base)
    if not packages:
        return [base]
    matched = []
    for selector in selectors:
        wanted = selector.strip("[]").removeprefix("...").removesuffix("...")
        for name, folder in packages:
            relative = os.path.relpath(folder, root)
            if (fnmatch.fnmatchcase(name, wanted) or os.path.normpath(wanted) == relative
                    or fnmatch.fnmatchcase(relative, os.path.normpath(wanted))) and folder not in matched:
                matched.append(folder)
    return matched or [folder for _, folder in packages]


def package_scripts(here):
    """(directory, scripts) of the nearest package.json at or above `here`,
    the one a package manager reads; (None, {}) when there is none."""
    directory = here
    while True:
        path = os.path.join(directory, "package.json")
        if os.path.isfile(path):
            with open(path, encoding="utf-8-sig") as handle:
                document = json.load(handle)
            scripts = document.get("scripts") if isinstance(document, dict) else None
            return directory, scripts if isinstance(scripts, dict) else {}
        parent = os.path.dirname(directory)
        if parent == directory:
            return None, {}
        directory = parent


def rule_script(words, ctx, here):
    """Judge the command a package.json script runs, with the arguments typed
    after its name appended as the manager appends them, and its pre- and
    post- hooks. Whether a manager runs those depends on its version and
    settings, which this guard cannot see, so they are read for every one.
    All three are judged; the first reason is kept."""
    call = script_call(words, ctx.shell)
    if not call:
        return None
    manager, name, args, where = call
    # The repository's declaration that this alias rehearses covers its body.
    if name in ctx.rehearsals and rehearsal(args):
        return None
    first = None
    for folder in script_folders(manager, where, here):
        root, scripts = package_scripts(folder)
        for script in (name, f"pre{name}", f"post{name}"):
            body = scripts.get(script)
            if not isinstance(body, str):
                continue
            line = body + "".join(" " + shlex.quote(arg) for arg in args) if script == name else body
            reason = judge(line, ctx._replace(depth=ctx.depth + 1), root)
            if reason and not first:
                first = f"The package.json script {script} runs `{body}`: {reason}"
    return first


_config = []


def config_module():
    """config.py, loaded once per process so each file it reads is parsed and
    reported once; None when it is not beside this file — the toggle and the
    script list must never be the reason the guard cannot answer."""
    if not _config:
        path = os.path.join(HERE, "config.py")
        module = None
        if os.path.exists(path):
            spec = importlib.util.spec_from_file_location("colloid_config", path)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
        _config.append(module)
    return _config[0]


def read_setting(repo, key, default):
    """A layered policy.json/config.json value, or the default without config.py."""
    module = config_module()
    if module is None:
        return default
    return module.read(module.load(os.path.join(repo, ".agents", "config.json")), key, default)


def unparsed(repo):
    """The repository-relative policy and config files that do not parse."""
    module = config_module()
    if module is None:
        return []
    return [os.path.relpath(path, repo)
            for path in module.unparsed(os.path.join(repo, ".agents", "config.json"))]


def enabled(repo):
    return read_setting(repo, "hooks.guard_publish.enabled", True)


def outward_commands(repo):
    """Scripts this repository names as writing to a hosted system.

    `hooks.guard_publish.outward_commands` in the tracked `.agents/policy.json`
    (or the operator's `config.json`): repository-relative paths such as
    `scripts/deploy.sh`. A deploy that goes through a script never shows the
    guard a `vercel` or `gh` word, so the repository has to say which scripts
    those are. Matched by path suffix, so `./scripts/deploy.sh`,
    `bash scripts/deploy.sh`, and an absolute path all count.
    """
    # The two files are read separately and joined: the tracked list is a
    # floor an operator's config.json may extend and never shrink. Through the
    # ordinary layering a config.json naming one local script would replace
    # the repository's whole list, and every deploy it named would run silent.
    agents = os.path.join(repo, ".agents")
    module = config_module()
    if module is None:
        return []
    listed = []
    for name in ("policy.json", "config.json"):
        document = module.read_json(os.path.join(agents, name))
        entries = module.read(document, "hooks.guard_publish.outward_commands", [])
        if isinstance(entries, list):
            listed.extend(entries)
    return cleaned_entries(listed)


def dry_run_commands(repo):
    """Listed scripts whose `--dry-run` rehearses instead of writing.

    `hooks.guard_publish.dry_run_commands`, read from the tracked
    `.agents/policy.json` alone: a script that ignores its arguments deploys
    with the flag appended, so the exemption is a claim about the script that
    the repository makes once, in review. An operator's config.json may add
    gates, never this exemption.
    """
    module = config_module()
    if module is None:
        return []
    document = module.read_json(os.path.join(repo, ".agents", "policy.json"))
    entries = module.read(document, "hooks.guard_publish.dry_run_commands", [])
    return cleaned_entries(entries if isinstance(entries, list) else [])


def cleaned_entries(listed):
    seen = []
    for entry in listed:
        if isinstance(entry, str) and entry.strip():
            cleaned = entry.strip().lstrip("./")
            if cleaned not in seen:
                seen.append(cleaned)
    return seen


# A script run through one of these is named by the first operand, not the
# command word. Interpreters with major-version suffixes (python3.12) match by
# prefix below.
#
# The JavaScript package managers belong here for two distinct reasons, and a
# list carrying only `node` misses both: they run a file directly
# (`bun x.mjs`), and they run it behind a manifest alias (`npm run deploy`).
# The alias never resolves to a path, so a repository whose scripts are the
# documented way in must also list the alias itself in `outward_commands`.
INTERPRETERS = {
    "bash", "sh", "zsh", "dash", "source", ".", "python", "python3", "node", "uv",
    "bun", "bunx", "npm", "npx", "pnpm", "pnpx", "yarn", "deno",
    "tsx", "ts-node", "ts-node-transpile-only",
}


def outward_targets(words, shell):
    """Everything a command might be running: its command word, or an
    interpreter's operands.

    A runner does not hold the script in a fixed position -- `bun x.mjs` puts it
    first, `npx tsx x.mjs` puts a tool there instead, and `npm run deploy` names
    a manifest alias that is not a path at all. Returning every operand lets the
    caller match against the listed entries rather than guess the position;
    naming each intermediate tool instead would need a list that grows forever.

    A non-runner yields only its command word, which is what keeps `cat` and
    `grep` quiet: their operands are never inspected.
    """
    if not words:
        return []
    name = shell.base(words[0])
    if words[0] in INTERPRETERS or name in INTERPRETERS or name.startswith("python3."):
        targets = [w for w in words[1:] if not w.startswith("-") and w != "run"]
        if runner_width(words, shell):
            targets += [unversioned(t) for t in targets if unversioned(t) != t]
        return targets
    return [words[0]]


SCRIPT_FILE = re.compile(r"\.(?:py|mjs|cjs|js|mts|cts|ts|sh|bash|zsh|rb)$")


def repository_script(word, repo):
    """True when a word names a script file in the repository: a relative path
    or a script file name, or an absolute path inside the repository."""
    path = os.path.expanduser(word)
    if os.path.isabs(path):
        return path.startswith(repo.rstrip("/") + "/")
    return "/" in path or bool(SCRIPT_FILE.search(path))


def could_run_outward(text, shell, repo):
    """True when a command line could run a script the repository lists as
    outward, with no list to check it against: a package-manager script run, an
    interpreter running a repository script, or a repository script run by path."""
    for command in shell.normalize(text):
        words = shell.lead(command.words)
        while words and words[0] in shell.CONTROL_KEYWORDS:
            words = shell.lead(words[1:])
        if not words:
            continue
        if script_call(words, shell):
            return True
        name = shell.base(words[0])
        if words[0] in INTERPRETERS or name in INTERPRETERS or name.startswith("python3."):
            if any(repository_script(target, repo) for target in outward_targets(words, shell)):
                return True
        elif "/" in words[0] and repository_script(words[0], repo):
            return True
    return False


# The boolean vocabulary a dry-run flag's value is read in. A value outside
# both sets after `=` may mean off to the script, so it is a live run.
SWITCHED_ON = {"true", "t", "1", "yes", "y", "on"}
SWITCHED_OFF = {"false", "f", "0", "no", "n", "off", "", "disabled"}


def rehearsal(args):
    """True when the arguments ask for a dry run and every occurrence is on.

    A script reads the last occurrence, so any one that is not on may win.
    `--dry-run=<v>` is on only for a value in SWITCHED_ON. A separate word
    after a bare `--dry-run` is its value only when it is in the boolean
    vocabulary; any other word (`--dry-run production`) is an operand, so the
    flag was bare and on. A script that takes such a word as the flag's value
    is one the repository must not declare in dry_run_commands.
    """
    values = []
    for index, word in enumerate(args):
        if word == "--dry-run":
            following = args[index + 1].strip().lower() if index + 1 < len(args) else None
            values.append(following not in SWITCHED_OFF)
        elif word.startswith("--dry-run="):
            values.append(word.split("=", 1)[1].strip().lower() in SWITCHED_ON)
    return bool(values) and all(values)


def rule_outward(words, outward, shell, rehearsals, place):
    """`place["here"]` is the directory the command runs in, as far as the
    command's own `cd`s and the session's working directory say; empty when
    unknown. `place["lost"]` marks a `cd` the guard could not follow, after
    which `here` is stale."""
    here, lost = place["here"], place["lost"]
    for target in outward_targets(words, shell):
        normalized = target.lstrip("./")
        located = os.path.normpath(os.path.join(here, target)) if here else ""
        # A relative path typed after a lost `cd` may sit under any folder, so
        # it matches a listed path ending in it; leading `.` and `..` parts say
        # nothing about which. An absolute path needs no folder.
        tail = "" if not lost or os.path.isabs(target) else \
            "/".join(part for part in target.split("/") if part not in (".", ".."))
        # The listed path, or any path ending in it, as typed or as located
        # from `here`: a script that writes to production is worth an ask
        # under whatever path it was reached by. A bare file name alone
        # proves nothing — `.agents/provision.sh` is not `deploy/provision.sh`.
        # Reads never get here — the command word is `cat` or `grep`.
        matched = [entry for entry in outward
                   if any(path == entry or path.endswith("/" + entry) for path in (normalized, located))
                   or (tail and (entry == tail or entry.endswith("/" + tail)))]
        if not matched:
            continue
        # Only --dry-run on a script declared to honour it rehearses, and only
        # when every listed script the target could be is declared.
        # `-n` is git's convention, not these scripts'.
        live = [entry for entry in matched if entry not in rehearsals]
        if not live and rehearsal(words[1:]):
            continue
        return f"{(live or matched)[0]} is listed by this repository as writing to a hosted system."
    return None


# Modes in which the host shows a permission prompt to a human. Anything else
# denies: a mode this guard does not know, or a payload without one, fails loud
# rather than running a push nobody saw.
PROMPTING_MODES = {"default", "acceptEdits", "plan"}

APPROVAL = (" AGENTS.md §External actions: outward mutations need in-session "
            "user approval.")
UNPROMPTED = (
    " This session's permission mode ({mode}) shows the user no approval "
    "prompt, so the call is denied instead of asked. Do not retry "
    "or work around it. Report what you want to run and why, then stop: the "
    "user approves either by switching to default mode (Shift+Tab) and "
    "answering the prompt when you rerun the command, or by running it "
    "themselves with the ! prefix.")


QUOTE = " Quote the protected-test line above to the operator word for word."


def emit(reason, mode, lines=()):
    """Ask where a human answers the prompt, else deny; a denial carrying
    protected-test `lines` tells the agent to pass them on verbatim."""
    if mode in PROMPTING_MODES:
        decision, tail = "ask", APPROVAL
    else:
        decision, tail = "deny", APPROVAL + UNPROMPTED.format(mode=mode or "unnamed")
        tail += QUOTE if lines else ""
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": decision,
        "permissionDecisionReason": reason + tail,
    }}))


# The publish-approval mod (.agents/claude/mods/publish-approval) asks the user
# in a dialog that reaches them in every mode, then writes this token for the
# one call they approved. The window bounds a token whose call some other hook
# denied before this guard read it. The token is a plain file: a process the
# model started earlier can read a pending call's id from the transcript and
# write one, which is within this guard's threat model (an honest mistake, not
# an adversary with a shell) and recorded as debt `publish-token-forgeable`.
APPROVAL_TOKEN = ".publish-approved-"
APPROVAL_WINDOW_SECONDS = 120
TOOL_USE_ID = re.compile(r"[A-Za-z0-9_-]{1,128}")


def approved_in_dialog(repo, tool_use_id, now, lines):
    """Consume the dialog's token for this call: true once, while it is fresh
    and its text, the reason the dialog showed, holds every protected-test
    line in `lines`. A token that is not UTF-8 approves nothing. Expired
    tokens of other calls are removed on the way."""
    directory = os.path.join(repo, ".agents")
    try:
        names = [name for name in os.listdir(directory) if name.startswith(APPROVAL_TOKEN)]
    except FileNotFoundError:
        return False
    wanted = (APPROVAL_TOKEN + tool_use_id
              if isinstance(tool_use_id, str) and TOOL_USE_ID.fullmatch(tool_use_id) else None)
    approved = False
    for name in names:
        path = os.path.join(directory, name)
        try:
            fresh = now - os.path.getmtime(path) <= APPROVAL_WINDOW_SECONDS
            if name != wanted and fresh:
                continue
            shown = token_text(path) if name == wanted and fresh else None
            os.remove(path)
        except FileNotFoundError:
            continue                   # another hook consumed or pruned it first
        except OSError as error:
            print(f"guard-publish: cannot read or remove {path} ({error}); it approves nothing",
                  file=sys.stderr)
            continue
        approved = approved or (shown is not None and all(line in shown for line in lines))
    return approved


def token_text(path):
    """The token's text, or None when it is not UTF-8."""
    with open(path, "rb") as handle:
        data = handle.read()
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        print(f"guard-publish: {path} is not UTF-8; it approves nothing", file=sys.stderr)
        return None


def allow(reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "allow",
        "permissionDecisionReason": reason,
    }}))


def refuse(reason):
    """Deny whatever the mode: the remedy is the agent's, not the user's."""
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": reason,
    }}))


def database_target():
    """database-target.py, loaded only for a command naming a migration tool."""
    spec = importlib.util.spec_from_file_location("database_target", os.path.join(HERE, "database-target.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def hosted_script(tool_name, tool_input, project, cwd, repo, rehearsals=()):
    """hosted-scripts.py's verdict for a shell command, or None. A committed
    script rehearses on the same terms as a listed one: declared in
    `rehearsals`, relative to `repo`, and run with a dry run switched on."""
    command = tool_input.get("command")
    if tool_name not in ("Bash", "PowerShell", "Monitor") or not isinstance(command, str):
        return None
    # Only a command naming a script file or an API host needs the parser.
    if not re.search(r"\.(?:py|mjs|cjs|js|mts|ts|sh|bash|zsh|rb)\b|\bapi\.|/auth/v1/adm[i]n", command):
        return None
    spec = importlib.util.spec_from_file_location("hosted_scripts", os.path.join(HERE, "hosted-scripts.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    declared = {os.path.realpath(os.path.join(repo, entry)) for entry in rehearsals}
    return module.verdict(command, project, load_shell_parser(), cwd,
                          lambda path, args: path in declared and rehearsal(args))


def judged(payload, repo, review):
    """(kind, reason, Context) before the push pass, or None: a hosted-script
    deny as it is, else the hosted ask or the rules' reason. The rules judge
    the command even behind a hosted ask, so every push it runs is recorded."""
    tool_name, tool_input = payload["tool_name"], payload["tool_input"]
    project = payload.get("project_dir")
    cwd = payload.get("cwd")
    rehearsals = dry_run_commands(repo)
    hosted = hosted_script(tool_name, tool_input, project if isinstance(project, str) and project else repo,
                           cwd if isinstance(cwd, str) and cwd else None, repo, rehearsals)
    ctx = context(outward_commands(repo), rehearsals, repo, review)
    if hosted and hosted[0] == "deny":
        return "deny", hosted[1], ctx
    start = cwd if isinstance(cwd, str) and cwd else project if isinstance(project, str) and project else repo
    reason, _ = evaluate(tool_name, tool_input, ctx, start)
    reason = with_broken_config(hosted[1] if hosted else reason, tool_name, tool_input.get("command"), repo)
    return ("ask", reason, ctx) if reason else None


def with_broken_config(reason, tool_name, command, repo):
    """The reason, naming the policy or config file that does not parse; such
    a file hides the outward-script list, so any command that could run a
    listed script asks."""
    broken = unparsed(repo)
    if not broken or tool_name not in ("Bash", "PowerShell", "Monitor") or not isinstance(command, str):
        return reason
    if not reason and could_run_outward(command, load_shell_parser(), repo):
        reason = "This command could run a script the repository lists as outward."
    if reason:
        names = " and ".join(broken)
        reason += (f" {names} does not parse, so the guard cannot read which scripts "
                   f"are outward and asks on every command that could run one. "
                   f"Fix the JSON in {names} to restore the list.")
    return reason


def judgment(payload, repo):
    """The publish decision for one tool call, whatever the toggle says:
    ("deny", reason, []) for a write to a hosted management API, or for a push
    that does not run alone where tests are sanctioned, which no approval
    admits; ("ask", reason, lines) for an outward call the user must approve,
    where `lines` are the protected-test lines the reason carries; None for a
    call the guard does not act on. `payload` carries a string `tool_name` and
    a dict `tool_input`, and may name `project_dir`, `cwd` and `cwd_source`."""
    first = judged(payload, repo, True)
    if first is None:
        return None
    kind, reason, ctx = first
    if kind == "deny":
        return kind, reason, []
    return push_pass(reason, ctx, payload)


def push_pass(reason, ctx, payload):
    """The judgment once the command's pushes are computed: the push-alone
    deny, or the reason with the protected-test lines after the push
    sentence (in front of any other reason) and `Computed in` when the
    directory came from the session rather than the call."""
    if not ctx.pushes:
        return "ask", reason, []
    _, protected = push_modules()
    assessment = protected.assess(ctx.pushes, ctx.top, load_shell_parser())
    if assessment.deny:
        return "deny", protected.ALONE, []
    if not assessment.lines:
        return "ask", reason, []
    text = " ".join(assessment.lines)
    if payload.get("cwd_source") == "session" or not payload.get("cwd"):
        text += " " + protected.COMPUTED.format(assessment.dir)
    if reason.startswith(PUSH_REASON):
        return "ask", f"{PUSH_REASON} {text}{reason[len(PUSH_REASON):]}", assessment.lines
    return "ask", f"{text} {reason}", assessment.lines


def decide(payload, repo):
    """judgment()'s (kind, reason), or None."""
    decision = judgment(payload, repo)
    return decision[:2] if decision else None


def outward(payload, repo):
    """Whether the call is outward: judgment()'s checks without the push pass
    and without the review-state line, for the workflow guard, which only
    needs to know and never shows a prompt."""
    return judged(payload, repo, False) is not None


def main():
    # --force asks for the verdict whatever the toggle says, for a caller that
    # runs the command with no hook in front of it: the workloop controller
    # screening a --verify command it will later execute unattended. See the
    # same flag on guard-destructive.py.
    argv = [arg for arg in sys.argv[1:] if arg != "--force"]
    force = len(argv) != len(sys.argv) - 1
    repo = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
    if not force and not enabled(repo):
        return 0
    # A payload the guard cannot read carries no mode, and the visible signal
    # for a broken guard is the prompt, so these two paths ask.
    try:
        payload = json.loads(sys.stdin.read() or "{}")
    except json.JSONDecodeError:
        emit("The publish guard could not parse the hook payload.", "default")
        return 0
    if not isinstance(payload, dict):
        emit("The publish guard received an invalid hook payload.", "default")
        return 0
    mode = payload.get("permission_mode")
    mode = mode if isinstance(mode, str) else ""
    tool_input = payload.get("tool_input")
    tool_name = payload.get("tool_name")
    if not isinstance(tool_name, str) or not tool_name or not isinstance(tool_input, dict):
        emit("The publish guard received an incomplete hook payload.", mode)
        return 0
    try:
        decision = judgment(payload, repo)
    except Exception:
        emit("The publish guard could not evaluate this tool call.", mode)
        return 0
    if not decision:
        return 0
    kind, reason, lines = decision
    if kind == "deny":
        refuse(reason)
        return 0
    # Only a rule's ask is answerable in the dialog. The hosted-write refusal,
    # the push-alone refusal and the could-not-evaluate paths never read a token.
    # debt: publish-token-forgeable -- with the mod switched off, no token is read.
    if (read_setting(repo, "hooks.publish_approval.enabled", True)
            and approved_in_dialog(repo, payload.get("tool_use_id"), time.time(), lines)):
        allow(reason + " The user approved this call in the publish-approval dialog.")
        return 0
    emit(reason, mode, lines)
    return 0


if __name__ == "__main__":
    sys.exit(main())
