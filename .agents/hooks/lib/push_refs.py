#!/usr/bin/env python3
"""Which refs a `git push` moves, asked of git itself, offline.

git, not this module, resolves refspecs, `push.default`, `--all`, `--mirror`,
`--follow-tags` and the rest: the agent's push runs as `git push --dry-run
--porcelain` against a shadow of each remote, a bare repository in a
temporary folder whose branches are the remote-tracking refs and whose objects
are the repository's own (`objects/info/alternates`). Every remote URL maps to
its shadow, and every other URL or path to a folder that does not exist, so
the dry run reads no repository but a shadow: no network transport, no other
repository's configuration (such as a `core.alternateRefsCommand`), no hook,
and no program the agent's command names (`--exec-path`, `--receive-pack`
and `--exec` make the push uncomputable instead) runs.

`read()` is the one place a git failure is classified: None for something
that is not there (a missing ref, a branch with no upstream, a path absent
from a commit), `GitError` for any other failure.
"""

import os
import re
import shlex
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from typing import NamedTuple

_TIMEOUT_SECONDS = 30
# git's own messages for a ref, upstream, path or repository that is not there.
_NOT_THERE = ("no upstream configured", "does not point to a branch", "does not exist in",
              "exists on disk, but not in", "invalid object name", "Needed a single revision",
              "unknown revision", "must be run in a work tree", "not a git repository",
              "ignoring dangling symref", "no such branch")
_EMPTY_TREES = {"sha1": "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
                "sha256": "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321"}
# The agent's git globals the dry run carries; any other one makes the push
# uncomputable, since the guard's own run would otherwise carry it.
_CARRIED = ("-C", "--git-dir", "--work-tree")
# Push options never change which refs move, and a dry run that carries them
# ends with a flush written after the shadow's receive-pack may have exited,
# so git dies of SIGPIPE on a busy machine. `--no-push-option` drops the
# command line's, and an empty `push.pushOption` in `pairs` drops the
# configured ones; the fresh shadow does not advertise them, so one that
# reached it would fail every dry run.
_GUARD_OPTIONS = ["--no-quiet", "--dry-run", "--porcelain", "--no-push-option"]
# git push's long options (git 2.56), each also negatable, then the ones that
# are not; git's parser takes any unambiguous prefix of them.
_NEGATABLE = ("verbose", "quiet", "repo", "all", "branches", "mirror", "delete", "tags", "dry-run",
              "porcelain", "force", "force-with-lease", "force-if-includes", "recurse-submodules",
              "thin", "receive-pack", "exec", "set-upstream", "progress", "prune", "follow-tags",
              "signed", "atomic", "push-option")
_LONG_OPTIONS = _NEGATABLE + tuple(f"no-{name}" for name in _NEGATABLE) + ("no-verify", "verify",
                                                                          "ipv4", "ipv6")
# Long options whose value may be the next word, and those naming a program.
_VALUED = ("repo", "push-option", "receive-pack", "exec", "recurse-submodules")
_PROGRAMS = ("receive-pack", "exec")
# git push's short switches, none taking a value; `-o` takes one.
_SHORT = "fuqvdn46"
_OPTIONS_END = ("--", "--end-of-options")
_REFUSED = "it carries a git option the guard does not run"
_ELSEWHERE = "it goes to a local repository with no remote-tracking refs"
_OFFLINE = "it goes to a URL the guard cannot read offline"
_ALIAS_HOPS = 5
_READERS = 8                    # git reads run side by side for a push of many refs


class Uncomputable(Exception):
    """The push's refs cannot be computed offline; the message says why."""


class Rejected(Uncomputable):
    """git would reject part of the push; `pairs` holds the refs it accepts."""

    def __init__(self, pairs):
        super().__init__("git would reject this push against the remote-tracking refs, which may be stale")
        self.pairs = pairs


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
    # debt: git-env-scrub-copies -- owed.git drops stdout on exit 1, which a partly rejected dry run needs.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(LC_ALL="C", LANGUAGE="C")
    try:
        done = subprocess.run(["git", "--literal-pathspecs", "-C", here or os.getcwd(), "--no-lazy-fetch",
                               *args], input=stdin, capture_output=True, text=True, env=env,
                              timeout=_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        raise GitError(f"git {args[0]} took over {_TIMEOUT_SECONDS} s") from None
    return done.returncode, done.stdout, done.stderr


def read(args, here, stdin=""):
    """git's output; None when what it was asked for is not there; GitError
    for any other failure."""
    code, out, err = run(args, here, stdin)
    if code == 0:
        return out
    if (code == 1 and not err.strip()) or any(text in err for text in _NOT_THERE):
        return None
    raise GitError(f"git {' '.join(args[:3])}: {err.strip() or f'exit {code}'}")


def _long_option(word):
    """The push option a `--name[=value]` word names, as git's parser reads
    an unambiguous prefix; None for no option or several."""
    name = word[2:].split("=", 1)[0]
    if name in _LONG_OPTIONS:
        return name
    found = [option for option in _LONG_OPTIONS if option.startswith(name)]
    return found[0] if name and len(found) == 1 else None


def _read_options(args):
    """(the push arguments git reads before its operands, without the values
    options take from the next word; the index where only operands follow).
    Options end at the first `--` or `--end-of-options` that is not an
    option's value, and a short cluster's `o` takes the rest of its word or
    the next word."""
    words, index = [], 0
    while index < len(args) and args[index] not in _OPTIONS_END:
        word, index = args[index], index + 1
        words.append(word)
        if word.startswith("--"):
            index += _long_option(word) in _VALUED and "=" not in word
        elif word.startswith("-"):
            index += word[1:].lstrip(_SHORT) == "o"
    return words, index


def dry_run(args):
    """True when the push `git push <args>` is a dry run: the last of `-n`,
    `--dry-run` and `--no-dry-run` among the words git reads as options
    decides, a long option read by any unambiguous prefix. A cluster's `n`
    counts only after other short switches; anything unrecognised leaves the
    push real."""
    state = False
    for word in _read_options(args)[0]:
        option = _long_option(word) if word.startswith("--") else None
        if option in ("dry-run", "no-dry-run"):
            state = option == "dry-run"
        elif word.startswith("-") and not word.startswith("--"):
            for letter in word[1:]:
                if letter == "n":
                    state = True
                elif letter not in _SHORT:
                    break
    return state


def _config_key(word):
    """The key of a `-c key[=value]` word: section and variable name in lower
    case, the subsection as written."""
    key = word.split("=", 1)[0]
    head, _, var = key.rpartition(".")
    section, dot, sub = head.partition(".")
    return section.lower() + dot + sub + "." + var.lower() if head else key.lower()


def _chooses_refs(key):
    """A `-c` key that only chooses which refs move."""
    parts = key.split(".")
    if parts[0] in ("push", "branch"):
        return True
    return parts[0] == "remote" and (key == "remote.pushdefault"
                                     or (len(parts) > 2 and parts[-1] in ("push", "mirror")))


def _carried(globals):
    """The agent's globals the dry run carries, in order; `alias.*` keys are
    dropped (they only resolve the verb). Raises Uncomputable for any other."""
    out, index = [], 0
    while index < len(globals):
        word = globals[index]
        name, equals, _ = word.partition("=")
        if word in _CARRIED + ("-c",) and index + 1 < len(globals):
            pair, index = [word, globals[index + 1]], index + 2
        elif name in ("--git-dir", "--work-tree") and equals:
            pair, index = [word], index + 1
        else:
            raise Uncomputable(_REFUSED)
        if pair[0] == "-c":
            key = _config_key(pair[1])
            if key.startswith("alias."):
                continue
            if not _chooses_refs(key):
                raise Uncomputable(_REFUSED)
        out += pair
    return out


def _alias_globals(globals, here):
    """The globals that locate the repository and its `-c alias.*` keys, for
    reading an alias as git would. A `-C` folder that does not exist yet is
    dropped, as `here` is."""
    out, index, folder = [], 0, here
    while index < len(globals):
        word = globals[index]
        value = globals[index + 1] if index + 1 < len(globals) else ""
        if word == "-C" and os.path.isdir(os.path.join(folder, value)):
            folder = os.path.join(folder, value)
            out += [word, value]
        elif word in _CARRIED[1:] or (word == "-c" and _config_key(value).startswith("alias.")):
            out += [word, value]
        index += 2 if word in ("-C", "-c", "--git-dir", "--work-tree", "--config-env", "--exec-path",
                               "--namespace") else 1
    return out


_builtins = []


def expand(globals, verb, rest, here):
    """(verb, arguments) after git's alias expansion, followed up to
    _ALIAS_HOPS times; None for a shell (`!`) alias, which stays a generic
    command. git ignores an alias that names a built-in. A directory that
    does not exist yet (a `cd` into a folder the line creates) is read as the
    current one."""
    here = here if here and os.path.isdir(here) else os.getcwd()
    if not _builtins:
        _builtins.append(set((read(["--list-cmds=builtins"], here) or "").split()))
    base = _alias_globals(globals, here)
    for _ in range(_ALIAS_HOPS):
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
    base = _carried(globals)
    git_dir = read([*base, "rev-parse", "--absolute-git-dir"], here)
    if git_dir is None:
        return None
    top = read([*base, "rev-parse", "--show-toplevel"], here)
    return Where(git_dir.strip(), top.strip() if top else None)


def _remotes(base, here):
    """{name: {"url": [...], "pushurl": [...], "fetch": [...]}} as configured."""
    found = {}
    out = read([*base, "config", "-z", "--get-regexp", r"^remote\..*\.(url|pushurl|fetch)$"], here) or ""
    for record in filter(None, out.split("\0")):
        key, _, value = record.partition("\n")
        name, _, var = key[len("remote."):].rpartition(".")
        found.setdefault(name, {"url": [], "pushurl": [], "fetch": []})[var].append(value)
    return found


def _network(url):
    """True for a URL git reaches over a transport, false for a local path."""
    if "://" in url:
        return not url.startswith("file://")
    colon = url.find(":")
    return colon > 0 and "/" not in url[:colon]


def _tracking(base, here, name):
    """["<object> <ref>"] for the remote's refs under refs/remotes/<name>/."""
    out = read([*base, "for-each-ref", "--format=%(objectname) %(refname)", f"refs/remotes/{name}/"], here)
    return (out or "").splitlines()


def _build_shadow(at, path, name, branches):
    """A bare repository at `path` whose branches are `branches` (the
    remote's tracking refs) and whose tags are the local ones merged into
    `<name>/HEAD`, sharing the repository's objects. `at` is (base, here,
    scratch); no template, hook or program of the machine runs."""
    base, here, scratch = at
    common, fmt = read([*base, "rev-parse", "--path-format=absolute", "--git-common-dir",
                        "--show-object-format"], here).split()
    read(["init", "-q", "--bare", f"--template={os.path.join(scratch, 'template')}",
          f"--object-format={fmt}", path], here)
    with open(os.path.join(path, "objects", "info", "alternates"), "w", encoding="utf-8") as handle:
        handle.write(os.path.join(common, "objects") + "\n")
    prefix = f"refs/remotes/{name}/"
    updates = [f"create refs/heads/{ref[len(prefix):]} {sha}" for sha, ref in
               (line.split(" ", 1) for line in branches) if ref != prefix + "HEAD"]
    if read([*base, "rev-parse", "-q", "--verify", f"{prefix}HEAD"], here) is not None:
        tags = read([*base, "for-each-ref", "--format=%(objectname) %(refname)",
                     f"--merged={prefix}HEAD", "refs/tags/"], here) or ""
        updates += [f"create {ref} {sha}" for sha, ref in (line.split(" ", 1) for line in tags.splitlines())]
    hooks = f"core.hooksPath={os.path.join(scratch, 'hooks')}"
    read(["-c", hooks, "update-ref", "--stdin"], path, "\n".join(updates) + "\n")


def _mappings(base, here, scratch):
    """(the `-c` words that send each remote's URLs, as written, to its
    shadow, and every other URL or path to a missing folder, {shadow: remote
    name}). A remote whose fetch refspec is not git's default, or a local one
    with no remote-tracking refs, maps to a missing folder of its own."""
    words, targets = [], {}
    for index, (name, conf) in enumerate(_remotes(base, here).items()):
        words += ["-c", f"remote.{name}.receivepack=git-receive-pack"]
        urls = conf["url"] + conf["pushurl"]
        branches = _tracking(base, here, name)
        if conf["fetch"] != [f"+refs/heads/*:refs/remotes/{name}/*"]:
            target = os.path.join(scratch, "unknown", str(index))
        elif not branches and not any(_network(url) for url in urls):
            target = os.path.join(scratch, "untracked", str(index))
        else:
            target = os.path.join(scratch, f"shadow-{index}")
            _build_shadow((base, here, scratch), target, name, branches)
            targets[target] = name
        for url in urls:
            words += ["-c", f"url.{target}.insteadOf={url}", "-c", f"url.{target}.pushInsteadOf={url}"]
    # The longest prefix wins, so this empty one catches only what no remote names.
    return words + ["-c", f"url.{os.path.join(scratch, 'elsewhere', '')}.insteadOf="], targets


def _push_arguments(args):
    """The agent's push arguments with the guard's options where git's
    options end. Raises Uncomputable for an option that names a program to
    run."""
    words, cut = _read_options(args)
    if any(word.startswith("--") and _long_option(word) in _PROGRAMS for word in words):
        raise Uncomputable("it names its own receive-pack program")
    return list(args[:cut]) + _GUARD_OPTIONS + list(args[cut:])


def _failure(err, scratch):
    """The fixed reason for a dry run git refused; never a shadow path."""
    if os.path.join(scratch, "unknown") in err:
        return "the remote's fetch refspec is not git's default, so its branches are unknown"
    if os.path.join(scratch, "untracked") in err:
        return _ELSEWHERE
    elsewhere = re.search(re.escape(os.path.join(scratch, "elsewhere", "")) + r"([^']*)'", err)
    if elsewhere:
        return _OFFLINE if "protocol '" in err or _network(elsewhere.group(1)) else _ELSEWHERE
    if "transport '" in err and "not allowed" in err:
        return _OFFLINE
    if "refspec" in err or "unable to delete" in err:
        return "git cannot resolve its refspec"
    return "git's dry run failed"


def pairs(globals, args, here):
    """Every ref the push `git <globals> push <args>` run in `here` would move,
    as git's dry run reports it. Raises Uncomputable, or Rejected carrying
    the accepted refs when git would reject some."""
    base = _carried(globals)
    arguments = _push_arguments(args)
    with tempfile.TemporaryDirectory(prefix="push-refs-") as scratch:
        for folder in ("hooks", "template"):
            os.mkdir(os.path.join(scratch, folder))
        try:
            words, targets = _mappings(base, here, scratch)
            code, out, err = run([*base, "-c", "protocol.allow=never", "-c", "protocol.file.allow=always",
                                  "-c", f"core.hooksPath={os.path.join(scratch, 'hooks')}",
                                  "-c", "core.abbrev=no", "-c", "push.pushOption=", *words, "push",
                                  *arguments], here)
            if code not in (0, 1) or "Done" not in out.splitlines():
                raise Uncomputable(_failure(err, scratch))
            lines = _ref_lines(out, targets)
            moved = list(dict.fromkeys(_resolve([line for line in lines if line.flag != "!"], base, here)))
        except GitError:
            raise Uncomputable("git could not read this repository") from None
    if any(line.flag == "!" for line in lines):
        raise Rejected(moved)
    return moved


class _Line(NamedTuple):
    """One porcelain ref line and the target it went to."""
    flag: str
    source: str
    ref: str
    summary: str
    target: str
    remote: object


def _ref_lines(out, targets):
    """The dry run's ref lines other than `=` (up to date); every other line
    (`Would set upstream …`) is ignored."""
    target, lines = "", []
    for text in out.splitlines():
        if text.startswith("To "):
            target = text[3:]
            continue
        fields = text.split("\t")
        if len(fields) == 3 and fields[0] != "=":
            source, _, ref = fields[1].partition(":")
            lines.append(_Line(fields[0], source, ref, fields[2], target, targets.get(target)))
    return lines


def _resolve(lines, base, here):
    """The lines as Pairs. A new ref's tips are read in one call and its
    merge-bases with `<remote>/HEAD` side by side."""
    empty = _EMPTY_TREES[read([*base, "rev-parse", "--show-object-format"], here).strip()]
    news = [line for line in lines if line.flag == "*"]
    # The sources are git's own ref names and object names, never an option.
    tips = read([*base, "rev-parse", *(line.source for line in news)], here) if news else ""
    if tips is None:
        raise Uncomputable("the remote holds commits this repository lacks")
    tips = dict(zip(news, tips.split()))
    heads = {remote: read([*base, "rev-parse", "-q", "--verify", f"refs/remotes/{remote}/HEAD"], here)
             for remote in {line.remote for line in news if line.remote}}
    with ThreadPoolExecutor(max_workers=_READERS) as pool:
        forks = dict(zip(news, pool.map(
            lambda line: read([*base, "merge-base", tips[line], heads[line.remote].strip()], here)
            if heads.get(line.remote) else None, news)))
    return [_pair(line, tips, forks, (base, here, empty)) for line in lines]


def _pair(line, tips, forks, at):
    """One ref line as a Pair: an update reads `<old>..<new>`, a new ref is
    compared with its merge-base with `<remote>/HEAD` (else the empty tree),
    a deletion with what the target holds."""
    base, here, empty = at
    if line.flag == "-":
        old = read(["--git-dir", line.target, "rev-parse", "-q", "--verify", line.ref], here)
        if old is None:
            raise Uncomputable("the remote-tracking refs do not show this branch")
        return Pair(line.remote, line.ref, old.strip(), empty)
    if line.flag == "*":
        fork = forks[line]
        return Pair(line.remote, line.ref, fork.strip() if fork else empty, tips[line])
    old, _, new = line.summary.split()[0].replace("...", "..").partition("..")
    return Pair(line.remote, line.ref, old, new)
