#!/usr/bin/env python3
"""Export the committed scaffold without Colloid-only subsystems.

Usage: export-scaffold.py <empty-target-dir>. The export subtracts whole paths,
hook entries, JSON keys, and marked regions; it never copies ignored state.
"""

import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

REPO = pathlib.Path(__file__).resolve().parent.parent

# The .github paths the export archives, the one place they are named; a satellite's own
# workflows are not the scaffold's.
GITHUB_FILES = (".github/lsp.json", ".github/copilot-instructions.md")
GITHUB_SHIPPED = (*GITHUB_FILES, ".github/instructions")

DROPPED_PATHS = (
    ".agents/genome.sh",
    ".agents/mutagen.sh",
    ".agents/mutagen.md",
    ".agents/hooks/policy/genome-inject.sh",
    ".agents/hooks/lib/genome-exempt.py",
    ".agents/skills/panspermia-mutation",
    ".agents/eval",
    ".agents/iterm",
    ".agents/claude/device",
    ".agents/claude/install-device-policy.sh",
    ".agents/test-device-policy.sh",
    ".agents/fixtures",
    ".agents/export-scaffold.py",
    ".agents/test-export.sh",
    ".agents/test-export-servers.sh",
    ".agents/leak_gate.py",
    ".agents/test-leak-gate.sh",
    ".githooks/pre-commit",
    ".githooks/pre-push",
    ".agents/test-stack-packs.sh",
    ".agents/test-showcase.sh",
    ".agents/lint-suite.py",
    ".agents/policy.json",
    ".agents/breadcrumbs.md",
    ".agents/breadcrumbs.md.example",
    ".agents/debt-log.md",
    ".agents/decisions.md",
    ".agents/decisions.md.example",
    ".agents/knowledge/index.md",
    ".agents/knowledge/index.md.example",
    ".agents/knowledge/research",
    ".agents/knowledge/transcripts",
)

# What a satellite receives of each repository-owned MCP server: the program
# and its licence. Build inputs, tests, manifests and lockfiles stay in the
# carrier, so a satellite's dependency graph sees none of them.
SERVER_SHIPPED = ("dist", "LICENSE", "README.md", "UPSTREAM.json")

DROPPED_POLICIES = ("genome-inject.sh",)

DROPPED_KEYS = {
    ".agents/config.json.example": ("swarm", "hooks.genome_inject", "stack_packs"),
}

SUBSTITUTIONS = {
    ".agents/hooks/policy/session-wrap.sh": (
        ("debt: colloid-wrap-concurrent-attribution",
         "debt: wrap-01-concurrent-attribution"),
    ),
}

ID_RENAMES = {
    "colloid-wrap-concurrent-attribution": "wrap-01-concurrent-attribution",
}

DEBT_POINTER = re.compile(r"debt: ([a-z0-9][a-z0-9-]*)")
DEBT_CITATION = re.compile(r"`([a-z0-9][a-z0-9-]*)`")

MARKERS = (
    (re.compile(r"^[ \t]*<!-- colloid-only -->[ \t]*$"),
     re.compile(r"^[ \t]*<!-- /colloid-only -->[ \t]*$")),
    (re.compile(r"^[ \t]*#[ \t]*colloid-only[ \t]*$"),
     re.compile(r"^[ \t]*#[ \t]*/colloid-only[ \t]*$")),
)

TEXT_SUFFIXES = {".md", ".sh", ".py", ".toml", ".json", ".txt", ".example"}

DEBT_SUFFIXES = TEXT_SUFFIXES | {".ts", ".mjs", ".js"}


def tracked_export(destination, commit):
    """Copy the canonical scaffold and static host adapters of `commit` from Git."""
    with tempfile.TemporaryDirectory() as staging:
        archive = os.path.join(staging, "scaffold.tar")
        with open(archive, "wb") as stream:
            subprocess.run(
                [
                    "git", "-C", str(REPO), "archive", commit,
                    ".agents", ".claude", ".codex", ".kimi", "AGENTS.md", "CLAUDE.md",
                    *GITHUB_SHIPPED, ".worktreeinclude",
                ],
                stdout=stream, check=True,
            )
        with tarfile.open(archive) as tar:
            tar.extractall(destination, filter="data")


def head_commit():
    """The full hash of HEAD, read once: the archive and the stamp must name one commit."""
    return subprocess.run(["git", "-C", str(REPO), "rev-parse", "HEAD"],
                          capture_output=True, text=True, check=True).stdout.strip()


def write_base_stamp(target, commit):
    """Record the commit the archive read, so a later sync names its base."""
    (target / "export/base").write_text(commit + "\n", encoding="utf-8")


def strip_markers(text, path):
    """Remove every marked region. An unbalanced marker is a source defect."""
    lines = text.splitlines(keepends=True)
    out, opener = [], None
    for number, line in enumerate(lines, 1):
        if opener is None:
            for start, end in MARKERS:
                if start.match(line):
                    opener = (start, end, number)
                    break
            else:
                out.append(line)
            continue
        if opener[1].match(line):
            opener = None
        elif opener[0].match(line):
            raise SystemExit(f"export: nested colloid-only marker at {path}:{number}")
    if opener is not None:
        raise SystemExit(f"export: unclosed colloid-only marker at {path}:{opener[2]}")
    return "".join(out).rstrip() + "\n"


def prune_hook_entries(node):
    """Drop hook entries whose command names a policy the export does not ship."""
    if isinstance(node, list):
        kept = []
        for item in node:
            if isinstance(item, dict):
                command = item.get("command")
                if isinstance(command, str) and any(p in command for p in DROPPED_POLICIES):
                    continue
                had_hooks = "hooks" in item
                prune_hook_entries(item)
                if had_hooks and not item.get("hooks"):
                    continue       # a matcher group whose every command was dropped
            else:
                prune_hook_entries(item)
            kept.append(item)
        node[:] = kept
    elif isinstance(node, dict):
        for key, value in list(node.items()):
            prune_hook_entries(value)
            if value == [] or (key == "hooks" and value == {}):
                del node[key]


def drop_key(document, dotted):
    node = document
    parts = dotted.split(".")
    for part in parts[:-1]:
        node = node.get(part)
        if not isinstance(node, dict):
            return False
    return node.pop(parts[-1], None) is not None


def debt_sections(path):
    ledger = path.read_text(encoding="utf-8")
    sections = {}
    current = None
    for line in ledger.splitlines(keepends=True):
        if line.startswith("### "):
            current = line[4:].strip()
            sections[current] = []
        elif current:
            sections[current].append(line)
    return sections


def wanted_debts(target):
    wanted = set()
    for path in sorted(target.rglob("*")):
        if path.is_symlink() or not path.is_file() or path.suffix not in DEBT_SUFFIXES:
            continue
        if "node_modules" in path.parts or "dist" in path.parts:
            continue                   # generated output mirrors its own source
        try:
            wanted.update(DEBT_POINTER.findall(path.read_text(encoding="utf-8")))
        except (UnicodeDecodeError, OSError):
            continue
    return wanted


def write_debt_entries(target, sections):
    wanted = wanted_debts(target)

    source_of = {new: old for old, new in ID_RENAMES.items()}
    missing = sorted(i for i in wanted if source_of.get(i, i) not in sections)
    if missing:
        raise SystemExit(f"export: exported code points at absent debt entries: {missing}")
    # An entry that cites another by its backticked id carries that one too.
    pending = list(wanted)
    while pending:
        identifier = pending.pop()
        body = "".join(sections[source_of.get(identifier, identifier)])
        for cited in DEBT_CITATION.findall(body):
            if cited in sections and cited not in wanted:
                wanted.add(cited)
                pending.append(cited)

    out = [
        "# Seed entries for the target repository's `.agents/debt-log.md`\n\n",
        "Merge these referenced entries into the target debt log, preserving its own entries.\n\n",
        "---\n",
    ]
    for identifier in sorted(wanted):
        body = "".join(sections[source_of.get(identifier, identifier)]).strip("\n")
        out.append(f"\n### {identifier}\n\n{body}\n")

    (target / "export/debt-log-entry.md").write_text("".join(out), encoding="utf-8")
    return len(wanted)


def warn_dirty():
    dirty = subprocess.run(
        [
            "git", "-C", str(REPO), "status", "--porcelain", "--",
            ".agents", ".claude", ".codex", ".kimi", *GITHUB_SHIPPED, "AGENTS.md", "CLAUDE.md",
        ],
        capture_output=True, text=True, check=True,
    ).stdout.strip()
    if dirty:
        print("export: WARNING -- uncommitted scaffold changes are NOT in this export:",
              file=sys.stderr)
        for line in dirty.splitlines():
            print(f"  {line}", file=sys.stderr)


def drop_paths(target):
    for relative in DROPPED_PATHS:
        path = target / relative
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path)
        elif path.exists() or path.is_symlink():
            path.unlink()


def prune_servers(target):
    """Keep only SERVER_SHIPPED in each server folder; the list fails closed."""
    for server in sorted((target / ".agents/mcp-servers").iterdir()):
        if not server.is_dir():
            continue
        for path in sorted(server.iterdir()):
            if path.name in SERVER_SHIPPED:
                continue
            if path.is_dir() and not path.is_symlink():
                shutil.rmtree(path)
            else:
                path.unlink()


def rewrite_documents(target):
    for relative in (".agents/claude/settings.json", ".agents/codex/hooks.json"):
        path = target / relative
        document = json.loads(path.read_text(encoding="utf-8"))
        prune_hook_entries(document)
        path.write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")

    for relative, keys in DROPPED_KEYS.items():
        path = target / relative
        document = json.loads(path.read_text(encoding="utf-8"))
        for dotted in keys:
            if not drop_key(document, dotted):
                raise SystemExit(f"export: {relative} has no key {dotted}")
        path.write_text(json.dumps(document, indent=2) + "\n", encoding="utf-8")

    for relative, pairs in SUBSTITUTIONS.items():
        path = target / relative
        if not path.exists():
            continue                   # AGENTS.md rides along only when asked for
        text = path.read_text(encoding="utf-8")
        for old, new in pairs:
            if old not in text:
                raise SystemExit(f"export: {relative} no longer contains {old!r}")
            text = text.replace(old, new)
        path.write_text(text, encoding="utf-8")


def strip_tree(target):
    stripped = 0
    for path in sorted(target.rglob("*")):
        if path.is_symlink() or not path.is_file() or path.suffix not in TEXT_SUFFIXES:
            continue
        if "mcp-servers" in path.parts and "dist" in path.parts:
            continue                   # a bundle's files carry no markers
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        if "colloid-only" not in text:
            continue
        path.write_text(strip_markers(text, path.relative_to(target)), encoding="utf-8")
        stripped += 1
    return stripped


# Files every satellite holds itself, whatever the export ships: a satellite's change to
# one must still select the checks that read it, so the schedule keeps their literal globs.
SATELLITE_HELD = (".gitignore", "package.json", ".mcp.json", ".gitattributes")


def prune_schedule(target):
    """Rewrite the exported check-schedule.json to the checks and paths the export ships.

    A `depends` or `serial` entry whose check line is not in the exported
    check-all.sh goes. A wildcard-free glob goes when it names a carrier-only
    path: one the export does not hold and no satellite holds itself
    (SATELLITE_HELD), which covers everything under DROPPED_PATHS. `.github/**`
    narrows to GITHUB_SHIPPED, and a path under .agents/export is renamed to where
    `finalize` puts it. A check left with no glob is unmapped, so it always runs;
    a group left with no glob goes with the `@group` references to it.
    """
    sys.path.insert(0, str(REPO / ".agents/hooks/lib"))
    import quarantine
    path = target / ".agents/check-schedule.json"
    listed = set(quarantine.check_lines((target / ".agents/check-all.sh").read_text(encoding="utf-8")))
    schedule = json.loads(path.read_text(encoding="utf-8"))

    def exported(glob):
        """The globs this one becomes in the kit; none when it names a carrier-only path."""
        if glob == ".github/**":
            return [path if path in GITHUB_FILES else f"{path}/**" for path in GITHUB_SHIPPED]
        if glob.startswith(".agents/export/"):
            glob = "export/" + glob.removeprefix(".agents/export/")   # `finalize` moves it
        literal = not glob.startswith("@") and not any(mark in glob for mark in "*?[")
        return [glob] if not literal or glob in SATELLITE_HELD or (target / glob).exists() else []

    groups = {}
    for name, globs in schedule.get("groups", {}).items():
        kept = [kept_glob for glob in globs for kept_glob in exported(glob)]
        if kept:
            groups[name] = kept
    depends = {}
    for line, globs in schedule["depends"].items():
        kept = [kept_glob for glob in globs for kept_glob in exported(glob)
                if not (kept_glob.startswith("@") and kept_glob[1:] not in groups)]
        if line in listed and kept:
            depends[line] = kept
    schedule = {"serial": [line for line in schedule["serial"] if line in listed], "groups": groups, "depends": depends}
    path.write_text(json.dumps(schedule, indent=2) + "\n", encoding="utf-8")


def finalize(target, sections):
    shutil.copytree(target / ".agents/export", target / "export", symlinks=True)
    shutil.rmtree(target / ".agents/export")
    for path in sorted(target.rglob("*")):
        if path.is_symlink() and not path.exists():
            path.unlink()
    return write_debt_entries(target, sections)


def main():
    if len(sys.argv) != 2 or sys.argv[1].startswith("-"):
        raise SystemExit("usage: export-scaffold.py <target-dir>  (an empty or absent directory)")
    target = pathlib.Path(sys.argv[1]).resolve()
    if target.exists() and any(target.iterdir()):
        raise SystemExit(f"export: {target} exists and is not empty")
    target.mkdir(parents=True, exist_ok=True)
    warn_dirty()
    commit = head_commit()
    tracked_export(target, commit)
    sections = debt_sections(target / ".agents/debt-log.md")
    drop_paths(target)
    prune_servers(target)
    rewrite_documents(target)
    stripped = strip_tree(target)
    entries = finalize(target, sections)
    prune_schedule(target)
    write_base_stamp(target, commit)

    print(f"exported to {target}")
    print(f"  dropped {len(DROPPED_PATHS)} paths, stripped markers from {stripped} files")
    print(f"  seeded {entries} debt-log entr{'y' if entries == 1 else 'ies'}")
    print("  next: read export/README.md")


if __name__ == "__main__":
    main()
