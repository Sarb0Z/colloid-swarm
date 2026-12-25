"""Which package.json files a package-manager call reads its script from.

`script_folders(call, here, cache)` takes a `pkg_command.Call`, the folder the
command starts in and a dict that holds each manifest once per run, and returns
the folders to read: the one a folder option names, or, for a workspace
selector or an every-package option, the matching workspace packages.
"""

import fnmatch
import json
import os
import re


class Unreadable(Exception):
    """A file the guard must read and cannot; its path is the first argument."""


def manifest(path, cache):
    """The parsed package.json at `path`, read once per run; raises Unreadable
    for a file that is not a JSON object."""
    if path not in cache:
        try:
            with open(path, encoding="utf-8-sig") as handle:
                document = json.load(handle)
        except (OSError, ValueError) as error:
            raise Unreadable(path) from error
        if not isinstance(document, dict):
            raise Unreadable(path)
        cache[path] = document
    return cache[path]


def scripts_at(folder, cache):
    """(directory, scripts) of the nearest package.json at or above `folder`,
    the one a package manager reads; (None, {}) when there is none."""
    while True:
        path = os.path.join(folder, "package.json")
        if os.path.isfile(path):
            scripts = manifest(path, cache).get("scripts")
            return folder, scripts if isinstance(scripts, dict) else {}
        parent = os.path.dirname(folder)
        if parent == folder:
            return None, {}
        folder = parent


PACKAGES_KEY = re.compile(r"""(['"]?)packages\1\s*:\s*(.*)""")
LIST_ITEM = re.compile(r"""\s*-\s+(?:'([^']+)'|"([^"]+)"|([^'"#\s]\S*))\s*(?:\s#.*)?""")


def pnpm_patterns(path):
    """The `packages:` list of a pnpm-workspace.yaml, [] for a file that holds
    only settings: pnpm then counts the root alone. A list in any other form
    than one item per line raises Unreadable, so the guard asks."""
    try:
        with open(path, encoding="utf-8-sig") as handle:
            lines = [line for line in handle.read().splitlines()
                     if line.strip() and not line.lstrip().startswith("#")]
    except (OSError, ValueError) as error:
        raise Unreadable(path) from error
    keys = [(at, found) for at, line in enumerate(lines) if (found := PACKAGES_KEY.fullmatch(line))]
    if not keys:
        return []
    start, key = keys[0]
    patterns = []
    for line in lines[start + 1:]:
        item = LIST_ITEM.fullmatch(line)
        if item:
            patterns.append(next(group for group in item.groups() if group))
        elif line[0].isspace() or line.startswith("-"):
            raise Unreadable(path)
        else:
            break                         # the next key of the file
    if not patterns or (key[2] and not key[2].startswith("#")):
        raise Unreadable(path)
    return patterns


def patterns_of(folder, cache):
    """The workspace patterns declared in `folder`, None when it declares none."""
    path = os.path.join(folder, "package.json")
    if os.path.isfile(path):
        found = manifest(path, cache).get("workspaces")
        found = found.get("packages") if isinstance(found, dict) else found
        if isinstance(found, list):
            return [pattern for pattern in found if isinstance(pattern, str)]
    path = os.path.join(folder, "pnpm-workspace.yaml")
    return pnpm_patterns(path) if os.path.isfile(path) else None


def expand(folder, segments):
    """Folders under `folder` matching the glob `segments`; `**` matches a
    symlinked folder but does not descend through it, since it could lead back
    up and never end; node_modules and dot folders are never entered."""
    if not segments:
        yield folder
        return
    head, rest = segments[0], segments[1:]
    try:
        children = sorted(entry.path for entry in os.scandir(folder)
                          if entry.is_dir() and entry.name != "node_modules" and not entry.name.startswith("."))
    except OSError:
        children = []
    if head == "**":
        yield from expand(folder, rest)
        for child in children:
            yield from expand(child, rest if os.path.islink(child) else segments)
    elif any(char in head for char in "*?["):
        for child in children:
            if fnmatch.fnmatchcase(os.path.basename(child), head):
                yield from expand(child, rest)
    else:
        child = os.path.join(folder, head)
        if os.path.isdir(child):
            yield from expand(child, rest)


def packages(root, patterns, cache):
    """[(name, folder)] of the workspace packages under `root`; a `!` pattern removes."""
    chosen = []
    for pattern in patterns:
        if not pattern.startswith("!"):
            for folder in expand(root, os.path.normpath(pattern).split(os.sep)):
                if os.path.isfile(os.path.join(folder, "package.json")) and folder not in chosen:
                    chosen.append(folder)
    for pattern in patterns:
        if pattern.startswith("!"):
            chosen = [folder for folder in chosen
                      if not fnmatch.fnmatchcase(os.path.relpath(folder, root), pattern[1:].rstrip("/"))]
    return [(str(manifest(os.path.join(folder, "package.json"), cache).get("name") or ""), folder)
            for folder in chosen]


def matches(selector, package, manager, base, root):
    """Whether a selector picks the package: a name (pnpm also without its
    scope), a name glob, or a path glob relative to the folder or the root."""
    name, folder = package
    if "..." in selector or selector.startswith("["):
        return True                       # a dependency or git range: every package
    selector = selector.strip("{}")
    if selector.startswith(("./", "../")) or selector in (".", ".."):
        return fnmatch.fnmatchcase(folder, os.path.normpath(os.path.join(base, selector)))
    names = [name] + ([name.split("/", 1)[1]] if manager == "pnpm" and name.startswith("@") else [])
    return (any(fnmatch.fnmatchcase(each, selector) for each in names)
            or any(fnmatch.fnmatchcase(os.path.relpath(folder, start), os.path.normpath(selector))
                   for start in (root, base)))


def script_folders(call, here, cache):
    """The folders whose package.json a call reads its script from."""
    base = os.path.normpath(os.path.join(here, os.path.expanduser(call.folder))) if call.folder else here
    if not call.selectors and not call.every:
        return [base]
    root = base
    while root and patterns_of(root, cache) is None:
        parent = os.path.dirname(root)
        if parent == root:
            return [base]                 # no workspace: the call reads this folder
        root = parent
    pool = packages(root, patterns_of(root, cache), cache)
    # pnpm counts the root among a selector's candidates; the others only on request.
    if call.include_root or (call.manager == "pnpm" and call.selectors):
        top = os.path.join(root, "package.json")
        pool = [(str(manifest(top, cache).get("name") or ""), root)] + pool if os.path.isfile(top) else pool
    chosen = pool
    if call.selectors:
        wanted = [selector for selector in call.selectors if not selector.startswith("!")]
        excluded = [selector[1:] for selector in call.selectors if selector.startswith("!")]
        picked = [package for package in pool
                  if any(matches(selector, package, call.manager, base, root) for selector in wanted)]
        # A name the guard cannot find reads every package, so a script one of them
        # defines is never skipped.
        chosen = (picked or pool) if wanted else pool
        chosen = [package for package in chosen
                  if not any(matches(selector, package, call.manager, base, root) for selector in excluded)]
    return [folder for _, folder in chosen] or [base]
