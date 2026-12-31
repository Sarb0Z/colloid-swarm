#!/usr/bin/env python3
"""Validate `.agents/rules/*.md` cross-host frontmatter schema (`glob` and `always_on`).

Schema only: size budgets live in `lint-contract.py` (warning only).
"""

import pathlib
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE / "hooks" / "lib"))
import rule_frontmatter  # noqa: E402

failures = 0


def check(label, ok, detail=""):
    global failures
    if ok:
        print(f"ok    {label}")
    else:
        failures += 1
        print(f"FAIL  {label}" + (f": {detail}" if detail else ""))


rules = sorted((REPO / ".agents" / "rules").glob("*.md"))
check("rules directory has rule files", len(rules) > 0)
for rule in rules:
    ok, reason = rule_frontmatter.validate(rule)
    check(f"repo rule {rule.name} has valid frontmatter", ok, reason)

invalid_cases = [
    ("missing frontmatter", "# No frontmatter\nBody.\n"),
    ("always_on without description", "---\ntrigger: always_on\n---\nBody.\n"),
    ("always_on with paths list", "---\ntrigger: always_on\ndescription: \"x\"\npaths:\n  - '**/*.py'\n---\nBody.\n"),
    ("always_on with inline paths", "---\ntrigger: always_on\ndescription: \"x\"\npaths: ['**/*.py']\n---\nBody.\n"),
    ("always_on with globs", "---\ntrigger: always_on\ndescription: \"x\"\nglobs: '**/*.py'\n---\nBody.\n"),
    ("model_decision rejected", "---\ntrigger: model_decision\ndescription: \"x\"\n---\nBody.\n"),
    ("closed malformed line", "---\ntrigger always_on\n---\nBody.\n"),
    ("block scalar rejected", "---\ntrigger: always_on\ndescription: |\n  Multi\n---\nBody.\n"),
]

with tempfile.TemporaryDirectory() as scratch:
    base = pathlib.Path(scratch)
    for label, content in invalid_cases:
        p = base / (label.replace(" ", "_") + ".md")
        p.write_text(content, encoding="utf-8")
        ok, reason = rule_frontmatter.validate(p)
        check(f"rejects {label}", not ok, f"ok={ok} reason={reason!r}")

sys.exit(1 if failures else 0)
