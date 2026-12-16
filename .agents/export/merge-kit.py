#!/usr/bin/env python3
"""Three-way merge of a scaffold kit into a satellite that already carries one.

Usage:
  merge-kit.py --find-base <satellite>             run inside the carrier
  merge-kit.py <satellite> <base-kit> <new-kit> [--apply]

A satellite edits its copy of the scaffold, and a two-way copy of the new kit
erases those edits. The base kit is the export of the carrier commit the
satellite was last synced from; the difference between it and the new kit is
the carrier's change, and only that change is applied.

--find-base prints the commit in the satellite's committed .agents/scaffold-base
(the kit's export/base, kept at the last sync). Without that file, or when it
holds anything but a full commit hash the carrier knows, it ranks carrier commits by how many scaffold
files the satellite holds byte-identical, oldest first among equal counts, and
prints the best three. Build the base kit by running that commit's own exporter
from a detached worktree.

The merge reports the new kit's export/base. With --apply it also writes that
hash to the satellite's .agents/scaffold-base, so the next --find-base names
this sync; a new kit without export/base leaves the stamp as it is.

Without --apply the merge only reports. A file the satellite deleted stays
deleted: a pruned skill or stack pack is an adaptation, not drift, and so does
a file the carrier adds under a directory the satellite pruned. Every path is
decided before any is written, so a path the merge cannot place is a conflict,
never a half-applied merge.

The root AGENTS.md merges three ways like every other file, with conflicts
written as git merge markers. CLAUDE.md is never written: a link to AGENTS.md
takes the merged root as it is, and a file of its own is reported for a hand
merge whenever the kit's root changed.

The new kit's export/renames.tsv names the paths the carrier moved, one
`<old path><TAB><new path>` line each. Where the base kit has the old path and
the new kit has the new one, the satellite's file at the old path is merged
into the kit's file at the new path, with the base kit's old file as the base;
the old path is deleted and the pair is reported as moved, or as a conflict at
the new path when both sides changed the same lines. A satellite without the
old file takes the new one as an addition.

Exit 1 when any path is a conflict or needs a hand merge.
"""

import filecmp
import os
import pathlib
import re
import shutil
import subprocess
import sys

# Retired host paths (.codex, .kimi, .github/*) stay here so --find-base matches unstamped pre-removal satellites.
SCAFFOLD_ROOTS = (".agents", ".claude", ".codex", ".kimi", ".github/instructions",
                  ".github/lsp.json", ".github/copilot-instructions.md", ".worktreeinclude")
ROOT_CONTRACT = "AGENTS.md"
CLAUDE_FILE = "CLAUDE.md"
RENAMES = "export/renames.tsv"
# The carrier commit the satellite was last synced from. It lives in neither
# kit (the kit's copy is export/base, which files() skips), so the merge loop
# never visits it; merge() writes it from the new kit's export/base under --apply.
STAMP = ".agents/scaffold-base"
FULL_HASH = re.compile(r"[0-9a-f]{40}(?:[0-9a-f]{24})?")


def git(*args, cwd):
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True,
                          check=True).stdout


def blobs(repo, rev):
    out = git("ls-tree", "-r", rev, "--", *SCAFFOLD_ROOTS, cwd=repo)
    return {line.split("\t", 1)[1]: line.split()[2] for line in out.splitlines()}


def stamped_base(satellite, carrier):
    """Print the commit in the satellite's committed .agents/scaffold-base and
    return True; return False, after saying why, when the ranking must decide."""
    shown = subprocess.run(["git", "show", f"HEAD:{STAMP}"], cwd=satellite,
                           capture_output=True, text=True, check=False)
    if shown.returncode:
        return False                                      # no committed stamp: a pre-stamp sync
    commit = shown.stdout.removesuffix("\n")
    if not FULL_HASH.fullmatch(commit):
        print(f"{STAMP} holds {commit!r}, which is not a full commit hash; ranking instead.")
        return False
    known = subprocess.run(["git", "cat-file", "-e", f"{commit}^{{commit}}"], cwd=carrier,
                           capture_output=True, check=False)
    if known.returncode:
        print(f"{STAMP} names {commit!r}, which is not in the carrier; ranking instead.")
        return False
    print(f"{commit}  (from {STAMP} in {satellite})")
    return True


def toplevel(path, what):
    """The real root of the repository holding `path`, or a SystemExit saying what to fix."""
    run = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=path,
                         capture_output=True, text=True, check=False)
    if run.returncode:
        raise SystemExit(f"merge-kit: {what} is not inside a git repository")
    return pathlib.Path(run.stdout.strip()).resolve()


def check_satellite(satellite):
    """Refuse a satellite path that is not the root of a repository with commits:
    a subdirectory would take the kit's paths one level down."""
    if not satellite.is_dir():
        raise SystemExit(f"merge-kit: the satellite {satellite} is not a directory")
    if toplevel(satellite, f"the satellite {satellite}") != satellite:
        raise SystemExit(f"merge-kit: {satellite} is not the root of its git repository; "
                         "pass the satellite's top-level directory")
    if subprocess.run(["git", "rev-parse", "--verify", "-q", "HEAD"], cwd=satellite,
                      capture_output=True, check=False).returncode:
        raise SystemExit(f"merge-kit: the satellite {satellite} has no commits; commit its scaffold first")


def find_base(satellite):
    carrier = toplevel(os.getcwd(), f"the current directory {os.getcwd()} (run --find-base inside the carrier)")
    check_satellite(satellite)
    if stamped_base(satellite, carrier):
        return
    held = blobs(satellite, "HEAD")
    revisions = git("log", "--format=%h %ad %s", "--date=short", "--", *SCAFFOLD_ROOTS,
                    cwd=carrier).splitlines()
    ranked = []
    for line in revisions:
        tree = blobs(carrier, line.split()[0])
        ranked.append((sum(1 for p, b in held.items() if tree.get(p) == b), line))
    # git log lists newest first; a stable sort on the count alone keeps that
    # order among ties, so reverse first and the oldest tied commit leads.
    ranked.reverse()
    ranked.sort(key=lambda item: item[0], reverse=True)
    print(f"{len(held)} scaffold files in {satellite}; identical-file count per carrier commit:")
    for same, line in ranked[:3]:
        print(f"  {same:4d}  {line}")


def files(root):
    """Map each file and link to its path. A linked directory is one entry:
    descending into it would write through the link into its target."""
    found = {}
    for directory, subdirectories, names in os.walk(root, followlinks=False):
        # Running a kit's scripts leaves bytecode in it; that is not kit content.
        subdirectories[:] = [d for d in subdirectories if d != "__pycache__"]
        here = pathlib.Path(directory)
        linked = [d for d in subdirectories if (here / d).is_symlink()]
        for name in names + linked:
            relative = (here / name).relative_to(root).as_posix()
            if not relative.startswith("export/"):
                found[relative] = here / name
    return found


def same(a, b):
    if a.is_symlink() or b.is_symlink():
        return a.is_symlink() and b.is_symlink() and os.readlink(a) == os.readlink(b)
    if a.is_dir() or b.is_dir():
        return False                                      # a real directory where a link was
    # A hook that loses its executable bit stops running, so mode is content.
    return ((a.stat().st_mode ^ b.stat().st_mode) & 0o111) == 0 and filecmp.cmp(a, b, shallow=False)


def place(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.is_symlink() or destination.exists():
        destination.unlink()
    if source.is_symlink():
        destination.symlink_to(os.readlink(source))
    else:
        shutil.copy2(source, destination)


def text_merge(ours, base, theirs):
    """Return (merged bytes, conflicted), or None when a side is not text.
    Bytes, so CRLF line endings survive the merge."""
    if any(p.is_symlink() or p.is_dir() for p in (ours, base, theirs)):
        return None
    try:
        for p in (ours, base, theirs):
            p.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        return None
    run = subprocess.run(["git", "merge-file", "-p", "-L", "satellite", "-L", "base-kit",
                          "-L", "new-kit", str(ours), str(base), str(theirs)],
                         capture_output=True, check=False)
    if run.returncode < 0 or run.returncode > 127:
        raise SystemExit(f"merge-kit: git merge-file failed on {ours}: {run.stderr.decode(errors='replace')}")
    return run.stdout, run.returncode > 0


def blocked(satellite, relative):
    """The nearest ancestor the satellite holds as a file or link, or None:
    placing the kit's file would have to write through or over it."""
    for parent in reversed(pathlib.PurePosixPath(relative).parents[:-1]):
        held = satellite / parent
        if held.is_symlink() or (held.exists() and not held.is_dir()):
            return parent.as_posix()
    return None


def pruned(satellite, base_kit, relative):
    """True when an ancestor directory the base kit had is gone from the satellite."""
    return any((base_kit / parent).is_dir() and not (satellite / parent).exists()
               for parent in pathlib.PurePosixPath(relative).parents[:-1])


def held(path):
    return path.is_symlink() or path.exists()


def renames(new_kit):
    """{old path: new path} from the new kit's renames.tsv; a kit without one moved nothing."""
    source = new_kit / RENAMES
    if not source.is_file():
        return {}
    moved = {}
    for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
        line = line.rstrip("\r")
        if not line.strip() or line.startswith("#"):
            continue
        old, _, new = line.partition("\t")
        if not old or not new or "\t" in new:
            raise SystemExit(f"merge-kit: {RENAMES}:{number} is not an <old path><TAB><new path> line")
        moved[old] = new
    return moved


def claude_file(satellite, root_changed):
    """(category, note, action) for CLAUDE.md, which the merge never writes."""
    ours = satellite / CLAUDE_FILE
    if not root_changed or not held(ours):
        return None, "", None
    if ours.is_symlink() and ours.resolve() == (satellite / ROOT_CONTRACT).resolve():
        return None, "", None
    return "hand-merge", "  (not a link to AGENTS.md: carry the kit root's change into it by hand)", None


def decide_move(satellite, base_kit, old, new, b, n):
    """(category, note, action) for a path the carrier moved from `old` to `new`;
    the "move" action writes the kit's file or the merge at `new` and deletes `old`."""
    if not held(satellite / old):
        return decide(satellite, base_kit, new, None, n)
    if held(satellite / new):
        return "conflict", f"  (satellite holds both {old} and this path)", None
    holder = blocked(satellite, new)
    if holder:
        return "conflict", f"  (satellite has a file at {holder}, where the kit has a directory)", None
    if same(satellite / old, b):
        return "moved", "", "move"
    return "merge", "", "move"


def decide(satellite, base_kit, relative, b, n):
    """(category, note, action) for one path; action is None, "place",
    "unlink" or "merge" and is taken only under --apply."""
    ours = satellite / relative
    if n and (b is None or not same(b, n)):
        holder = blocked(satellite, relative)
        if holder:
            return "conflict", f"  (satellite has a file at {holder}, where the kit has a directory)", None
    present = held(ours)
    if n and not b:                                       # the carrier added it
        if present:
            return (None, "", None) if same(ours, n) else ("conflict", "  (satellite has its own file here)", None)
        if pruned(satellite, base_kit, relative):
            return "kept-deleted", "", None
        return "added", "", "place"
    if b and not n:                                       # the carrier removed it
        if not present:
            return None, "", None
        if same(ours, b):
            return "removed", "", "unlink"
        return "conflict", "  (carrier removed it; satellite edited it)", None
    if same(b, n):
        return None, "", None                             # no carrier change
    if not present:
        return "kept-deleted", "", None
    if same(ours, n):
        return None, "", None
    if same(ours, b):
        return "updated", "", "place"
    return "merge", "", "merge"


def record_stamp(satellite, new_kit, apply):
    """Report the new kit's carrier commit, and under --apply record it as the
    satellite's base for the next sync."""
    source = new_kit / "export/base"
    if not source.is_file():
        print(f"new kit has no export/base: {STAMP} left as it is")
        return
    commit = source.read_text(encoding="utf-8").strip()
    if apply:
        (satellite / STAMP).parent.mkdir(parents=True, exist_ok=True)
        (satellite / STAMP).write_text(commit + "\n", encoding="utf-8")
        print(f"wrote {STAMP}: {commit}")
    else:
        print(f"would write {STAMP}: {commit}")


def write_merged(source, destination, merged, n):
    """Write a three-way result keeping the satellite file's mode plus the kit's executable bits."""
    mode = source.stat().st_mode
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(merged)
    os.chmod(destination, mode | (n.stat().st_mode & 0o111))


def merge(satellite, base_kit, new_kit, apply):
    base, new = files(base_kit), files(new_kit)
    moves = {old: target for old, target in renames(new_kit).items()
             if old in base and old not in new and target in new and target not in base}
    root_changed = not (ROOT_CONTRACT in base and ROOT_CONTRACT in new
                        and same(base[ROOT_CONTRACT], new[ROOT_CONTRACT]))
    report = {key: [] for key in ("added", "updated", "merged", "moved", "removed",
                                  "kept-deleted", "hand-merge", "conflict")}
    # (path, the path it moved from or None, category, note, action)
    decisions = [(target, old, *decide_move(satellite, base_kit, old, target, base[old], new[target]))
                 for old, target in moves.items()]
    for relative in set(base) | set(new):
        if relative in moves or relative in moves.values():
            continue
        if relative == CLAUDE_FILE:
            decisions.append((relative, None, *claude_file(satellite, root_changed)))
        else:
            decisions.append((relative, None, *decide(satellite, base_kit, relative,
                                                      base.get(relative), new.get(relative))))
    actions = []
    for relative, old, category, note, action in sorted(decisions, key=lambda d: d[0]):
        source = satellite / (old or relative)
        b, n = base.get(old or relative), new.get(relative)
        merged = None
        if category == "merge":
            merged = text_merge(source, b, n)
            if merged is None:
                category, note, action = "conflict", "  (link, directory or binary changed on both sides)", None
            elif merged[1]:
                category = "conflict"
            else:
                category = "moved" if old else "merged"
        if old and category == "conflict" and action:
            note = f"  (moved from {old}; merge markers at this path)"
        if category:
            report[category].append(f"{old} -> {relative}" if category == "moved" else relative + note)
        if action:
            actions.append((relative, old, action, n, merged))
    if apply:
        for relative, old, action, n, merged in actions:
            ours = satellite / relative
            if action == "place":
                place(n, ours)
            elif action == "unlink":
                ours.unlink()
            elif action == "merge":
                write_merged(ours, ours, merged[0], n)
            else:                                         # move: the kit's file, or the merge, at the new path
                if merged is None:
                    place(n, ours)
                else:
                    write_merged(satellite / old, ours, merged[0], n)
                (satellite / old).unlink()
    for key, paths in report.items():
        if paths:
            print(f"{key}: {len(paths)}")
            for path in paths:
                print(f"  {path}")
    record_stamp(satellite, new_kit, apply)
    if not apply:
        print("dry run: nothing written; rerun with --apply")
    return 1 if report["conflict"] or report["hand-merge"] else 0


def main(argv):
    if len(argv) == 2 and argv[0] == "--find-base":
        find_base(pathlib.Path(argv[1]).resolve())
        return 0
    apply = "--apply" in argv
    positional = [a for a in argv if a != "--apply"]
    if len(positional) != 3 or any(a.startswith("-") for a in positional):
        raise SystemExit(__doc__.strip().split("\n\n")[0])
    satellite, base_kit, new_kit = (pathlib.Path(a).resolve() for a in positional)
    check_satellite(satellite)
    for kit in (base_kit, new_kit):
        if not (kit / ".agents").is_dir():
            raise SystemExit(f"merge-kit: {kit} is not an exported kit")
    return merge(satellite, base_kit, new_kit, apply)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
