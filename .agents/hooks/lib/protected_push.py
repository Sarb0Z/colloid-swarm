#!/usr/bin/env python3
"""What the operator reads in a push prompt about sanctioned tests.

A sanctioned test, or a file one depends on, changes only with the operator's
OK; the push that publishes the change is where that OK is given. So the push
prompt names every protected change the push carries, as one line, and a push
that runs inside a longer command line, where the commands before it may make
the commits it then publishes, is refused wherever tests are sanctioned: no
check before the line runs can see those commits.

The refs a push moves are git's answer (`push_refs`); which paths are
protected is each side's own `tests.sanctioned` (`tests_policy`), so removing
a test from the list in the same commit that edits it still names it.

The line fits the host's prompt: "git push publishes commits to the remote."
and this line wrap to at most LINES lines at WIDTH columns, which leaves one of
the prompt's ten lines for `Computed in`; file items are dropped from the end
into "and <N> more" until it fits.
"""

import json
import os
import sys
import textwrap
from concurrent.futures import ThreadPoolExecutor
from typing import NamedTuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import push_refs  # noqa: E402
import tests_policy  # noqa: E402

PREFIX = "git push publishes commits to the remote."
WIDTH, LINES = 68, 8
CEILING = 50
READERS = 8                     # git reads run side by side for a push of many refs
ONE = ("This push changes sanctioned tests or what they depend on: {}. "
       "Approve only if you meant these changes.")
MANY = ("These pushes change sanctioned tests or what they depend on: {}. "
        "Approve only if you meant these changes.")
UNKNOWN = "The protected state of this push could not be computed: {}."
ALONE = "Run git push as its own command so its prompt can name protected test changes."
COMPUTED = "Computed in {}."
READ_ONLY = {"status", "diff", "log", "show", "rev-parse"}
POLICY = tests_policy.POLICY.replace(os.sep, "/")


class Assessment(NamedTuple):
    """The push pass's answer for one command line: whether it is refused,
    the protected and could-not-be-computed lines, and the first local push's
    directory."""
    deny: bool
    lines: list
    dir: object


def policy_at(git_dir, rev, cache):
    """The Policy committed at `rev`: empty where `rev` or its policy.json is
    not there. Raises Unreadable or GitError."""
    if rev not in cache:
        text = push_refs.read(["--git-dir", git_dir, "show", f"{rev}:{POLICY}"], git_dir)
        cache[rev] = tests_policy.Policy(tests_policy.read_document(text) if text is not None else {})
    return cache[rev]


def resolved(git_dir, rev):
    """The commit `rev` names, or None when it names none: no upstream, no
    push destination (`push.default=nothing`, a push remote other than the
    upstream's), an upstream that is a local branch with no such ref."""
    code, out, _ = push_refs.run(["--git-dir", git_dir, "rev-parse", "-q", "--verify", f"{rev}^{{commit}}"],
                                 git_dir)
    return out.strip() if code == 0 and out.strip() else None


def sanctioned_anywhere(where, pairs):
    """True when any side a push touches carries a `sanctioned` entry: the
    working tree's policy.json, HEAD, its upstream and push target, every
    remote's HEAD, and both ends of every pair. Each named side is resolved to
    a commit first, and a side that resolves to none is not there; a policy
    that does not parse, or a failed read of a resolved commit, counts as
    true."""
    cache = {}
    try:
        if where.top and tests_policy.load(where.top).entries():
            return True
        heads = push_refs.read(["--git-dir", where.git_dir, "for-each-ref", "--format=%(refname)",
                                "refs/remotes/"], where.git_dir) or ""
        named = ["HEAD", "@{u}", "@{push}"] + [ref for ref in heads.split() if ref.endswith("/HEAD")]
        revs = [commit for commit in (resolved(where.git_dir, rev) for rev in named) if commit]
        revs += [end for pair in pairs for end in (pair.old, pair.new)]
        return any(policy_at(where.git_dir, rev, cache).entries() for rev in dict.fromkeys(revs))
    except (tests_policy.Unreadable, push_refs.GitError):
        return True


def plain(segments, shell):
    """True when every top-level segment is a git push or a read-only git verb
    with no environment prefix, no wrapper, no `$` or backtick and no git
    global but `-C` and `-c alias.*` (git refuses an alias that sets
    configuration, so one names no program), or a `cd` the guard followed.
    `segments` holds (words, directory, followed cd)."""
    for words, here, followed in segments:
        if followed:
            continue
        if not words or shell.base(words[0]) != "git" or any("$" in word or "`" in word for word in words):
            return False
        verb, after = shell.git_verb(words)
        globals = words[1:len(words) - len(after) - 1]
        pairs = list(zip(globals[::2], globals[1::2]))
        if len(globals) % 2 or not all(flag == "-C" or (flag == "-c" and value.lower().startswith("alias."))
                                       for flag, value in pairs):
            return False
        expanded = push_refs.expand(globals, verb, after, here)
        if expanded is None or expanded[0] not in READ_ONLY | {"push"}:
            return False
    return True


def policy_items(old, new):
    """The policy.json items a pair names, once the part of policy.json a
    change must not hide (`protected_view`) differs: its `tests` key, its
    `owed.suite`, its `check_time` key."""
    if old.protected_view() == new.protected_view():
        return []
    items = []
    if json.dumps(old.tests if old.configured else None, sort_keys=True) != \
            json.dumps(new.tests if new.configured else None, sort_keys=True):
        items.append("policy.json `tests` key")
    if old.suite != new.suite:
        items.append("policy.json `owed.suite`")
    if old.check_time != new.check_time:
        items.append("policy.json `check_time` key")
    return items


def changes(git_dir, old, new):
    """{path: "(+a −d)" | "(added)" | "(deleted)" | "(binary)"} between two commits."""
    out = push_refs.read(["--git-dir", git_dir, "diff", "--raw", "--numstat", "-z", "--no-renames",
                          "--no-ext-diff", "--no-textconv", old, new, "--"], git_dir) or ""
    tokens, status, found, index = out.split("\0"), {}, {}, 0
    while index < len(tokens):
        token = tokens[index]
        if token.startswith(":"):
            status[tokens[index + 1]] = token.split()[-1]
            index += 2
            continue
        if token:
            added, deleted, path = token.split("\t", 2)
            found[path] = "(binary)" if added == "-" else f"(+{added} −{deleted})"
        index += 1
    words = {"A": "(added)", "D": "(deleted)"}
    return {path: words.get(status.get(path), text) for path, text in found.items()}


def changed_pairs(where, pairs, counted):
    """The pairs whose two trees differ. `counted` is a one-element list of
    changed pairs so far, across pushes; past CEILING, Uncomputable."""
    trees = push_refs.read(["--git-dir", where.git_dir, "rev-parse"]
                           + [f"{end}^{{tree}}" for pair in pairs for end in (pair.old, pair.new)],
                           where.git_dir) if pairs else ""
    if trees is None:
        raise push_refs.Uncomputable("the remote holds commits this repository lacks")
    trees = trees.split()
    changed = [pair for index, pair in enumerate(pairs) if trees[2 * index] != trees[2 * index + 1]]
    counted[0] += len(changed)
    if counted[0] > CEILING:
        raise push_refs.Uncomputable(f"the push moves more than {CEILING} refs")
    return changed


def items_of(where, pairs, seen, counted):
    """(policy items, file items) a push's pairs add that `seen` does not hold.
    The policy and diff reads run side by side; a pair with no sanctioned
    entry on either side has no protected path, so it is not diffed."""
    changed = changed_pairs(where, pairs, counted)
    revs = list(dict.fromkeys(end for pair in changed for end in (pair.old, pair.new)))
    with ThreadPoolExecutor(max_workers=READERS) as pool:
        policy = dict(zip(revs, pool.map(lambda rev: policy_at(where.git_dir, rev, {}), revs)))
        diffs = list(pool.map(lambda pair: changes(where.git_dir, pair.old, pair.new)
                              if policy[pair.old].entries() or policy[pair.new].entries() else {}, changed))
    policies, files = [], []
    for pair, diff in zip(changed, diffs):
        old, new = policy[pair.old], policy[pair.new]
        policies += [item for item in policy_items(old, new) if item not in seen and not seen.add(item)]
        for path, text in diff.items():
            if (old.is_protected(path) or new.is_protected(path)) and path not in seen:
                seen.add(path)
                files.append(f"{path} {text}")
    return policies, files


def line(pushes):
    """The protected line for every (Where, pairs) push of a command, or None
    when none changes a protected path. Raises Uncomputable."""
    policies, files, seen, counted, pushing = [], [], set(), [0], 0
    try:
        for where, pairs in pushes:
            added = items_of(where, pairs, seen, counted)
            policies, files, pushing = policies + added[0], files + added[1], pushing + any(added)
    except push_refs.GitError:
        raise push_refs.Uncomputable("git could not read the pushed commits") from None
    except tests_policy.Unreadable:
        raise push_refs.Uncomputable("a pushed policy.json is unreadable") from None
    if not policies and not files:
        return None
    return fit(MANY if pushing > 1 else ONE, policies, files)


def fit(template, policies, files):
    """The line, with file items dropped from the end into "and <N> more"
    until PREFIX and the line wrap to LINES lines at WIDTH columns."""
    kept = list(files)
    while True:
        more = [f"and {len(files) - len(kept)} more"] if len(kept) < len(files) else []
        text = template.format(", ".join(policies + kept + more))
        if len(textwrap.wrap(f"{PREFIX} {text}", WIDTH)) <= LINES or not kept:
            return text
        kept.pop()


def located(push):
    """The push's repository, located without its globals when they are ones
    the guard does not run; None outside a repository."""
    try:
        return push_refs.where(push["globals"], push["dir"])
    except push_refs.Uncomputable:
        return push_refs.where([], push["dir"])


def assess(pushes, segments, shell):
    """The push pass over a command line's recorded pushes. A push on another
    host gets no computation. Where any local push touches a sanctioned entry
    and any push is nested or the top-level line is not plain, it is denied."""
    local = [(push, located(push)) for push in pushes if not push["remote"]]
    local = [(push, where) for push, where in local if where is not None]
    computed, unknown = [], None
    for push, where in local:
        try:
            computed.append((where, push_refs.pairs(push["globals"], push["args"], push["dir"])))
        except push_refs.Uncomputable as error:
            # A partly rejected push still names the refs git accepts.
            computed.append((where, error.pairs if isinstance(error, push_refs.Rejected) else []))
            unknown = unknown or str(error)
    alone = not any(push["nested"] for push in pushes) and plain(segments, shell)
    if not alone and any(sanctioned_anywhere(where, pairs) for where, pairs in computed):
        return Assessment(True, [], None)
    lines = []
    try:
        protected = line([(where, pairs) for where, pairs in computed if pairs])
        lines += [protected] if protected else []
    except push_refs.Uncomputable as error:
        unknown = unknown or str(error)
    lines += [UNKNOWN.format(unknown)] if unknown else []
    first = local[0][1] if local else None
    return Assessment(False, lines, (first.top or first.git_dir) if first else None)
