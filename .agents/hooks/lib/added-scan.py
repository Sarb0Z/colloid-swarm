#!/usr/bin/env python3
"""Scan the lines this edit added for one advisory rule.

Usage: added-scan.py [--added-file <json>] <tombstones|nullsafety|suppressions> <project-dir>
       # file list on stdin, one absolute path per line

When `--added-file` supplies the edit payload's newly added lines per file
(`{path: [lines]}`), only those edit-touched lines are scanned so earlier
uncommitted lines in the same file do not nag on unrelated edits (#233).
Without `--added-file`, each file is diffed against HEAD (or read whole if new).

Advisory, never a gate. Both rules are deliberately narrow — a false miss beats
crying wolf on every line.
"""

import json
import os
import re
import subprocess
import sys

# Tombstones: phrasings that narrate a change rather than describe present
# behaviour. The standing rationale belongs in .agents/debt-log.md, not inline.
TOMBSTONE_PHRASES = re.compile(r'''(?ix)
    \b(
      previously | formerly | no\s+longer |
      used\s+to(\s+be)? |
      was\s+(previously\s+|formerly\s+)?(refactored|renamed|removed|replaced|changed|moved|deprecated) |
      refactored\s+(this|the|from|to|out|into) |
      changed\s+(this|the|it|these)?\s*from |
      renamed\s+(this|the|it|from) |
      moved\s+(this|the|it)\s+(from|to|out) |
      replaced\s+(the\s+)?old |
      instead\s+of\s+the\s+old |
      prior\s+to\s+this\s+(change|refactor) |
      as\s+part\s+of\s+(the\s+)?refactor |
      legacy\s+(behaviou?r|version|impl|code|path)
    )\b
    | \bTODO\b[^\n]*\b(19|20)\d\d\b
''')

# Only lines that read as comments, plus every line of a prose document.
CODE_COMMENT = re.compile(r'(^\s*(//|\#|\*|/\*|<!--|--|;))|(//|/\*|<!--|\#\s)')
DOC_EXT = (".md", ".mdx", ".markdown", ".rst", ".txt")

# Files whose whole job is to narrate history — exempt, or they nag on every edit.
SKIP_NAMES = re.compile(
    r'^(CHANGELOG|CHANGES|HISTORY|RELEASES?|NEWS|MIGRATION|UPGRADING)(\.|$)', re.I)

# The knowledge store holds dated observations of things outside this repository.
# An entry reporting that a claim "no longer" holds describes a source that
# moved, not a change to this code, so the rule does not reach it.
SKIP_PATHS = re.compile(r'(^|/)\.agents/knowledge/')

# Null safety: high-signal patterns tsc is blind to by construction — a cast
# silences strictNullChecks, and parsed JSON is typed `any`.
NULLSAFETY_PATTERNS = [
    (re.compile(r'\bas\s+(any|unknown)\b'),
     "a cast to any or unknown launders the type past tsc"),
    (re.compile(r'[\w\)\]]\!(?=[.\[(])'),
     "a non-null `!` assertion proves nothing at runtime; guard instead"),
    (re.compile(r'\b(JSON\.parse|await\s+[\w.]+\.json)\s*\('),
     "parsed data is `any`; validate its shape before use"),
]

# A banned phrase inside double quotes or backticks is a citation, not narration,
# so those spans are blanked before matching — this file's own rules would trip
# otherwise, while a bare `// previously returned X` still does.
#
# The two rules disagree about single quotes, deliberately. For tombstones,
# prose apostrophes (it's, user's) far outnumber single-quoted comment strings,
# and a `'...'` pair straddling a banned phrase would hide a real tombstone. For
# null safety the input is code with comment-leading lines already skipped, and
# prettier may have rewritten "…" to '…', so single quotes must count.
TOMBSTONE_QUOTED = re.compile(r'"[^"]*"|`[^`]*`')
NULLSAFETY_QUOTED = re.compile(r'"[^"]*"|`[^`]*`' + r"|'[^']*'")


def relative(path, project):
    return path[len(project) + 1:] if path.startswith(project + "/") else path


def added_lines(path):
    """The lines a file adds to HEAD, or the whole file when new.

    Git runs in the file's own folder, so the working tree that holds the file
    answers: the project's checkout ignores a worktree nested in it and would
    call every file there new. An ignored file has no HEAD version to compare
    with, so it reports nothing.
    """
    folder, name = os.path.split(path)
    try:
        diff = subprocess.run(["git", "-C", folder, "diff", "HEAD", "-U0", "--", name],
                              capture_output=True, text=True, timeout=10)
        if diff.returncode != 0:
            return []
        if diff.stdout.strip():
            return [line[1:] for line in diff.stdout.splitlines()
                    if line.startswith("+") and not line.startswith("+++")]
        new = subprocess.run(
            ["git", "-C", folder, "ls-files", "--others", "--exclude-standard", "--", name],
            capture_output=True, text=True, timeout=10)
        if new.stdout.strip():                # untracked new file: scan it whole
            with open(path, encoding="utf-8", errors="replace") as handle:
                return handle.read().splitlines()
    except (OSError, subprocess.SubprocessError):
        pass
    return []


def lines_for(path, added_map=None):
    """Lines to scan for `path`: the edit's own added lines when supplied, else `added_lines(path)`."""
    if added_map:
        for key in (path, os.path.normpath(path), os.path.realpath(path)):
            if key in added_map:
                return added_map[key]
    return added_lines(path)


def tombstones(files, project, added_map=None):
    seen = []
    for path in files:
        if SKIP_NAMES.match(os.path.basename(path)) or SKIP_PATHS.search(relative(path, project)):
            continue
        is_doc = path.lower().endswith(DOC_EXT)
        for line in lines_for(path, added_map):
            if not (is_doc or CODE_COMMENT.search(line)):
                continue
            if not TOMBSTONE_PHRASES.search(TOMBSTONE_QUOTED.sub(" ", line)):
                continue
            entry = f"{relative(path, project)}: {line.strip()[:120]}"
            if entry not in seen:
                seen.append(entry)
    return seen[:12]


def nullsafety(files, project, added_map=None):
    seen, hits = set(), []
    for path in files:
        rel = relative(path, project)
        for line in lines_for(path, added_map):
            stripped = line.strip()
            if stripped.startswith(("//", "*", "/*")):
                continue
            probe = NULLSAFETY_QUOTED.sub(" ", line)
            for pattern, message in NULLSAFETY_PATTERNS:
                if not pattern.search(probe):
                    continue
                key = f"{rel}: {message}"
                if key not in seen:
                    seen.add(key)
                    hits.append(f"{key}\n    {stripped[:100]}")
                break
    return hits[:10]


# Blanket linter/typechecker suppressions: silencing the whole line or file
# without naming a rule hides real defects. Scoped directives (e.g. `# noqa: E402`,
# `eslint-disable-next-line no-console`, `//nolint:errcheck`) are intentionally
# excluded.
SUPPRESSION_PATTERNS = [
    (re.compile(r'#\s*noqa\s*(?:$|#)', re.I),
     "blanket `# noqa` suppresses every rule; fix the issue or name a specific rule code"),
    (re.compile(r'\beslint-disable(?:-(?:next-)?line)?\s*(?:\*/|\s*$)'),
     "blanket `eslint-disable` suppresses every rule; fix the issue or name a specific rule"),
    (re.compile(r'@ts-(?:ignore|nocheck)\b'),
     "`@ts-ignore`/`@ts-nocheck` silences TypeScript blindly; fix the type or narrow safely"),
    (re.compile(r'//\s*nolint\s*(?:$|//)'),
     "blanket `//nolint` suppresses every linter; fix the issue or name a specific linter"),
]


def suppressions(files, project, added_map=None):
    seen, hits = set(), []
    for path in files:
        if path.lower().endswith(DOC_EXT):
            continue
        rel = relative(path, project)
        for line in lines_for(path, added_map):
            probe = NULLSAFETY_QUOTED.sub(" ", line)
            for pattern, message in SUPPRESSION_PATTERNS:
                if not pattern.search(probe):
                    continue
                key = f"{rel}: {message}"
                if key not in seen:
                    seen.add(key)
                    hits.append(f"{key}\n    {line.strip()[:100]}")
                break
    return hits[:10]


RULES = {"tombstones": tombstones, "nullsafety": nullsafety, "suppressions": suppressions}


def _load_added_map(path, project):
    try:
        raw = json.loads(open(path, encoding="utf-8").read())
    except (OSError, ValueError):
        return None
    if not isinstance(raw, dict):
        return None
    resolved = {}
    for key, lines in raw.items():
        if not isinstance(key, str) or not isinstance(lines, list):
            continue
        full = key if os.path.isabs(key) else os.path.join(project, key)
        vals = [str(line) for line in lines]
        resolved[full] = vals
        resolved[os.path.normpath(full)] = vals
        resolved[os.path.realpath(full)] = vals
    return resolved


def main():
    args = sys.argv[1:]
    added_file = None
    if len(args) >= 2 and args[0] == "--added-file":
        added_file, args = args[1], args[2:]
    if len(args) != 2 or args[0] not in RULES:
        raise SystemExit("added-scan.py: usage: added-scan.py [--added-file <json>] <tombstones|nullsafety|suppressions> <project-dir>")
    project = args[1]
    added_map = _load_added_map(added_file, project) if added_file else None
    files = [path for path in sys.stdin.read().splitlines()
             if path.strip() and os.path.isfile(path)]
    for line in RULES[args[0]](files, project, added_map):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
