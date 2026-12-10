#!/usr/bin/env python3
"""Which refs a `git push` moves, asked of git itself, offline.

git, not this module, resolves refspecs, `push.default`, `--all`, `--mirror`,
`--follow-tags` and the rest: the agent's push runs as `git push --dry-run
--porcelain` against a shadow of each network remote, a bare repository in a
temporary folder whose branches are the remote-tracking refs and whose objects
are the repository's own (`objects/info/alternates`). Every network transport
is refused (`protocol.allow=never`), so a push git would send anywhere the
guard cannot read offline fails instead of connecting; no hook runs, and no
program the agent's command names runs (`--exec-path`, `--receive-pack` and
`--exec` make the push uncomputable instead).

A local-path remote is read directly: a dry run changes nothing there.

`read()` is the one place a git failure is classified: None for something
that is not there (a missing ref, a branch with no upstream, a path absent
from a commit), `GitError` for any other failure.
"""

import os
import shlex
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from typing import NamedTuple

TIMEOUT_SECONDS = 30
# git's own messages for a ref, upstream, path or repository that is not there.
NOT_THERE = ("no upstream configured", "does not point to a branch", "does not exist in",
             "exists on disk, but not in", "invalid object name", "Needed a single revision",
             "unknown revision", "must be run in a work tree", "not a git repository",
             "ignoring dangling symref", "no such branch")
EMPTY_TREES = {"sha1": "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
               "sha256": "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321"}
# The agent's git globals the dry run carries; any other one makes the push
# uncomputable, since the guard's own run would otherwise carry it.
CARRIED = ("-C", "--git-dir", "--work-tree")
GUARD_OPTIONS = ["--no-quiet", "--dry-run", "--porcelain"]
# Push options that name a program for the far side to run.
PROGRAM_OPTIONS = ("--receive-pack", "--exec")
ALIAS_HOPS = 5
READERS = 8                     # git reads run side by side for a push of many refs


class Uncomputable(Exception):
    """The push's refs cannot be computed offline; the message says why."""


class GitError(Exception):
    """A git read failed for a reason other than something not being there."""


class Pair(NamedTuple):
    """One ref a push moves: the remote's name (None for a URL or path typed
    directly), the ref it writes there, and its value before and after. A side
    with no commit is the empty tree."""
    remote: object
    ref: str
    old: str
    new: str


class Where(NamedTuple):
    """The push's repository: its absolute git directory and its working tree
    (None for a bare repository)."""
    git_dir: str
    top: object


def run(args, here, stdin=""):
    """(exit code, stdout, stderr) of git run in `here`, without the guard's
    own GIT_* variables and in the C locale, so its messages read the same."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(LC_ALL="C", LANGUAGE="C")
    try:
        done = subprocess.run(["git", "--literal-pathspecs", "-C", here or os.getcwd(), "--no-lazy-fetch",
                               *args], input=stdin, capture_output=True, text=True, env=env,
                              timeout=TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        raise GitError(f"git {args[0]} took over {TIMEOUT_SECONDS} s") from None
    return done.returncode, done.stdout, done.stderr


def read(args, here, stdin=""):
    """git's output; None when what it was asked for is not there; GitError
    for any other failure."""
    code, out, err = run(args, here, stdin)
    if code == 0:
        return out
    if (code == 1 and not err.strip()) or any(text in err for text in NOT_THERE):
        return None
    raise GitError(f"git {' '.join(args[:3])}: {err.strip() or f'exit {code}'}")


def config_key(word):
    """The key of a `-c key[=value]` word: section and variable name in lower
    case, the subsection as written."""
    key = word.split("=", 1)[0]
    head, _, var = key.rpartition(".")
    section, dot, sub = head.partition(".")
    return section.lower() + dot + sub + "." + var.lower() if head else key.lower()


def chooses_refs(key):
    """A `-c` key that only chooses which refs move."""
    parts = key.split(".")
    if parts[0] in ("push", "branch"):
        return True
    return parts[0] == "remote" and (key == "remote.pushdefault"
                                     or (len(parts) > 2 and parts[-1] in ("push", "mirror")))


def carried(globals):
    """The agent's globals the dry run carries, in order; `alias.*` keys are
    dropped (they only resolve the verb). Raises Uncomputable for any other."""
    out, index = [], 0
    while index < len(globals):
        word = globals[index]
        name, equals, _ = word.partition("=")
        if word in CARRIED + ("-c",) and index + 1 < len(globals):
            pair, index = [word, globals[index + 1]], index + 2
        elif name in ("--git-dir", "--work-tree") and equals:
            pair, index = [word], index + 1
        else:
            raise Uncomputable(f"the guard does not run git's {name} option")
        if pair[0] == "-c":
            key = config_key(pair[1])
            if key.startswith("alias."):
                continue
            if not chooses_refs(key):
                raise Uncomputable(f"the guard does not run git with -c {pair[1].split('=', 1)[0]}")
        out += pair
    return out


def alias_globals(globals):
    """The globals that locate the repository and its `-c alias.*` keys, for
    reading an alias as git would."""
    out, index = [], 0
    while index < len(globals):
        word = globals[index]
        value = globals[index + 1] if index + 1 < len(globals) else ""
        if word in CARRIED or (word == "-c" and config_key(value).startswith("alias.")):
            out += [word, value]
            index += 2
        else:
            index += 2 if word in ("-c", "--config-env", "--exec-path", "--namespace") else 1
    return out


_builtins = []


def expand(globals, verb, rest, here):
    """(verb, arguments) after git's alias expansion, followed up to
    ALIAS_HOPS times; None for a shell (`!`) alias, which stays a generic
    command. git ignores an alias that names a built-in. A directory that
    does not exist yet (a `cd` into a folder the line creates) is read as the
    current one."""
    here = here if here and os.path.isdir(here) else os.getcwd()
    if not _builtins:
        _builtins.append(set((read(["--list-cmds=builtins"], here) or "").split()))
    base = alias_globals(globals)
    for _ in range(ALIAS_HOPS):
        if not verb or verb in _builtins[0] or not verb.replace("-", "").isalnum():
            break
        value = read([*base, "config", "--get", f"alias.{verb}"], here)
        if value is None or not value.strip():
            break
        if value.strip().startswith("!"):
            return None
        try:
            words = shlex.split(value)
        except ValueError:
            break
        verb, rest = words[0], words[1:] + list(rest)
    return verb, list(rest)


def where(globals, here):
    """The push's repository, or None outside one."""
    base = carried(globals)
    git_dir = read([*base, "rev-parse", "--absolute-git-dir"], here)
    if git_dir is None:
        return None
    top = read([*base, "rev-parse", "--show-toplevel"], here)
    return Where(git_dir.strip(), top.strip() if top else None)


def remotes(base, here):
    """{name: {"url": [...], "pushurl": [...], "fetch": [...]}} as configured."""
    found = {}
    out = read([*base, "config", "-z", "--get-regexp", r"^remote\..*\.(url|pushurl|fetch)$"], here) or ""
    for record in filter(None, out.split("\0")):
        key, _, value = record.partition("\n")
        name, _, var = key[len("remote."):].rpartition(".")
        found.setdefault(name, {"url": [], "pushurl": [], "fetch": []})[var].append(value)
    return found


def network(url):
    """True for a URL git reaches over a transport, false for a local path."""
    if "://" in url:
        return not url.startswith("file://")
    colon = url.find(":")
    return colon > 0 and "/" not in url[:colon]


def build_shadow(base, here, path, name):
    """A bare repository at `path` whose branches are `refs/remotes/<name>/*`
    and whose tags are the local ones merged into `<name>/HEAD`, sharing the
    repository's objects."""
    common, fmt = read([*base, "rev-parse", "--path-format=absolute", "--git-common-dir",
                        "--show-object-format"], here).split()
    read(["init", "-q", "--bare", f"--object-format={fmt}", path], here)
    with open(os.path.join(path, "objects", "info", "alternates"), "w", encoding="utf-8") as handle:
        handle.write(os.path.join(common, "objects") + "\n")
    prefix = f"refs/remotes/{name}/"
    branches = read([*base, "for-each-ref", "--format=%(objectname) %(refname)", prefix], here) or ""
    updates = [f"create refs/heads/{ref[len(prefix):]} {sha}" for sha, ref in
               (line.split(" ", 1) for line in branches.splitlines()) if ref != prefix + "HEAD"]
    if read([*base, "rev-parse", "-q", "--verify", f"{prefix}HEAD"], here) is not None:
        tags = read([*base, "for-each-ref", "--format=%(objectname) %(refname)",
                     f"--merged={prefix}HEAD", "refs/tags/"], here) or ""
        updates += [f"create {ref} {sha}" for sha, ref in (line.split(" ", 1) for line in tags.splitlines())]
    read(["update-ref", "--stdin"], path, "\n".join(updates) + "\n")
    read(["config", "receive.advertisePushOptions", "true"], path)


def mappings(base, here, scratch):
    """(the `-c` words that send each remote's URLs to its shadow, or to a
    missing path for a network remote whose fetch refspec is not git's
    default, {shadow path or local URL: remote name})."""
    words, targets = [], {}
    for index, (name, conf) in enumerate(remotes(base, here).items()):
        words += ["-c", f"remote.{name}.receivepack=git-receive-pack"]
        urls = conf["url"] + conf["pushurl"]
        if not any(network(url) for url in urls):
            targets.update({url.removeprefix("file://"): name for url in urls})
            continue
        if conf["fetch"] == [f"+refs/heads/*:refs/remotes/{name}/*"]:
            target = os.path.join(scratch, f"shadow-{index}")
            build_shadow(base, here, target, name)
        else:
            target = os.path.join(scratch, "unknown", str(index))
        targets[target] = name
        for url in urls:
            words += ["-c", f"url.{target}.insteadOf={url}", "-c", f"url.{target}.pushInsteadOf={url}"]
    return words, targets


def push_arguments(args):
    """The agent's push arguments with the guard's options before any `--`.
    Raises Uncomputable for an option that names a program to run."""
    for word in args:
        if word == "--":
            break
        name = word.split("=", 1)[0]
        if len(name) > 2 and any(option.startswith(name) for option in PROGRAM_OPTIONS):
            raise Uncomputable("it names its own receive-pack program")
    cut = args.index("--") if "--" in args else len(args)
    return list(args[:cut]) + GUARD_OPTIONS + list(args[cut:])


def failure(err, scratch):
    """The fixed reason for a dry run git refused; never a shadow path."""
    if os.path.join(scratch, "unknown") in err:
        return "the remote's fetch refspec is not git's default, so its branches are unknown"
    if "transport '" in err and "not allowed" in err:
        return "it goes to a URL the guard cannot read offline"
    if "refspec" in err or "unable to delete" in err:
        return "git cannot resolve its refspec"
    return "git's dry run failed"


def pairs(globals, args, here):
    """Every ref the push `git <globals> push <args>` run in `here` would move,
    as git's dry run reports it. Raises Uncomputable."""
    base = carried(globals)
    arguments = push_arguments(args)
    with tempfile.TemporaryDirectory(prefix="push-refs-") as scratch:
        try:
            words, targets = mappings(base, here, scratch)
            hooks = os.path.join(scratch, "hooks")
            os.mkdir(hooks)
            code, out, err = run([*base, "-c", "protocol.allow=never", "-c", "protocol.file.allow=always",
                                  "-c", f"core.hooksPath={hooks}", "-c", "core.abbrev=no", *words,
                                  "push", *arguments], here)
            if code not in (0, 1) or "Done" not in out.splitlines():
                raise Uncomputable(failure(err, scratch))
            return list(dict.fromkeys(resolve(ref_lines(out, targets), base, here)))
        except GitError:
            raise Uncomputable("git could not read this repository") from None


class Line(NamedTuple):
    """One porcelain ref line and the target it went to."""
    flag: str
    source: str
    ref: str
    summary: str
    target: str
    remote: object


def ref_lines(out, targets):
    """The dry run's ref lines; `=` (up to date) and `!` (rejected) lines
    move nothing, and every other line (`Would set upstream …`) is ignored."""
    target, lines = "", []
    for text in out.splitlines():
        if text.startswith("To "):
            target = text[3:]
            continue
        fields = text.split("\t")
        if len(fields) == 3 and fields[0] not in ("=", "!"):
            source, _, ref = fields[1].partition(":")
            lines.append(Line(fields[0], source, ref, fields[2], target, targets.get(target)))
    return lines


def resolve(lines, base, here):
    """The lines as Pairs. A new ref's tips are read in one call and its
    merge-bases with `<remote>/HEAD` side by side."""
    empty = EMPTY_TREES[read([*base, "rev-parse", "--show-object-format"], here).strip()]
    news = [line for line in lines if line.flag == "*"]
    # The sources are git's own ref names and object names, never an option.
    tips = dict(zip(news, read([*base, "rev-parse", *(line.source for line in news)],
                               here).split())) if news else {}
    heads = {remote: read([*base, "rev-parse", "-q", "--verify", f"refs/remotes/{remote}/HEAD"], here)
             for remote in {line.remote for line in news if line.remote}}
    with ThreadPoolExecutor(max_workers=READERS) as pool:
        forks = dict(zip(news, pool.map(
            lambda line: read([*base, "merge-base", tips[line], heads[line.remote].strip()], here)
            if heads.get(line.remote) else None, news)))
    return [pair(line, tips, forks, (base, here, empty)) for line in lines]


def pair(line, tips, forks, at):
    """One ref line as a Pair: an update reads `<old>..<new>`, a new ref is
    compared with its merge-base with `<remote>/HEAD` (else the empty tree),
    a deletion with what the target holds."""
    base, here, empty = at
    if line.flag == "-":
        old = read(["--git-dir", line.target.removeprefix("file://"), "rev-parse", "-q", "--verify",
                    line.ref], here)
        if old is None:
            raise Uncomputable("the remote-tracking refs do not show this branch")
        return Pair(line.remote, line.ref, old.strip(), empty)
    if line.flag == "*":
        fork = forks[line]
        return Pair(line.remote, line.ref, fork.strip() if fork else empty, tips[line])
    old, _, new = line.summary.split()[0].replace("...", "..").partition("..")
    return Pair(line.remote, line.ref, old, new)
