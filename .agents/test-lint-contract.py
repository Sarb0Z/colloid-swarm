#!/usr/bin/env python3
"""Tests for lint-contract.py, run as a copy inside fixture repositories: a
pinned phrase present, missing, or split by a line wrap; a deleted phrase that
returned; malformed and CRLF pin lines; a missing pin list; and the budget,
read from policy.json and never from config.json, which only ever warns."""

import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SCRIPT = HERE / "lint-contract.py"
CONFIG = HERE / "hooks" / "lib" / "config.py"
OUTPUT_STYLE = HERE / "hooks" / "lib" / "output_style.py"
FRONTMATTER = HERE / "hooks" / "lib" / "rule_frontmatter.py"

ROOT_TEXT = (
    "# Contract\n\n"
    "- Never special-case a test, weaken an assertion or edit what a test runs against.\n"
    "- Run the relevant checks and state what remains\n  unverified.\n"
)
PINS = (
    "# The kit's pins.\n"
    "\n"
    "AGENTS.md\tweaken an assertion\n"
    "AGENTS.md\tstate what remains unverified\n"
)

failures = 0


def check(name, condition, detail=""):
    global failures
    if condition:
        print(f"ok {name}")
    else:
        failures += 1
        print(f"FAIL {name}: {detail}")


def fixture(base, name, root=ROOT_TEXT, pins=PINS, files=None):
    repo = base / name
    (repo / ".agents" / "hooks" / "lib").mkdir(parents=True)
    shutil.copy(SCRIPT, repo / ".agents" / "lint-contract.py")
    shutil.copy(CONFIG, repo / ".agents" / "hooks" / "lib" / "config.py")
    shutil.copy(OUTPUT_STYLE, repo / ".agents" / "hooks" / "lib" / "output_style.py")
    shutil.copy(FRONTMATTER, repo / ".agents" / "hooks" / "lib" / "rule_frontmatter.py")
    (repo / "AGENTS.md").write_text(root, encoding="utf-8")
    if pins is not None:
        (repo / ".agents" / "contract-pins.txt").write_bytes(pins.encode("utf-8"))
    for relative, text in (files or {}).items():
        (repo / relative).parent.mkdir(parents=True, exist_ok=True)
        (repo / relative).write_bytes(text.encode("utf-8"))
    return repo


def run(repo):
    done = subprocess.run([sys.executable, str(repo / ".agents" / "lint-contract.py")],
                          capture_output=True, text=True, env={"PATH": "/usr/bin:/bin"})
    return done.returncode, done.stdout, done.stderr


with tempfile.TemporaryDirectory() as scratch:
    base = pathlib.Path(scratch).resolve()
    size = len(ROOT_TEXT.encode("utf-8"))

    rc, out, err = run(fixture(base, "present"))
    check("present: exit 0", rc == 0, f"rc={rc} {err}")
    check("present: the size and default budget printed", f"AGENTS.md {size}/24000 bytes" in out, out)
    check("present: a phrase split by a line wrap still matches", "2 pinned phrases hold" in out, out)

    softened = ROOT_TEXT.replace("weaken an assertion", "soften a check")
    rc, out, err = run(fixture(base, "missing", root=softened))
    check("missing: exit 1", rc == 1, f"rc={rc}")
    check("missing: names the phrase and its pin line",
          "AGENTS.md lacks the phrase .agents/contract-pins.txt:3 pins: 'weaken an assertion'" in err, err)
    check("missing: the other phrase is not named", "state what remains unverified" not in err, err)
    check("missing: the size is still printed", f"AGENTS.md {len(softened.encode())}/24000 bytes" in out, out)

    overrides = "!AGENTS.md\tNever special-case a test\nAGENTS.md\tRun the relevant checks\n"
    rc, out, err = run(fixture(base, "returned", files={".agents/overrides.txt": overrides}))
    check("deleted phrase present: exit 1", rc == 1, f"rc={rc}")
    check("deleted phrase present: names it and its override line",
          "AGENTS.md holds deleted text that .agents/overrides.txt:1 keeps out: 'Never special-case a test'" in err, err)
    check("deleted phrase present: the satellite's own pin holds", "Run the relevant checks" not in err, err)

    gone = ROOT_TEXT.replace("Never special-case a test, ", "")
    rc, out, err = run(fixture(base, "deleted", root=gone, files={".agents/overrides.txt": overrides}))
    check("deleted phrase absent: exit 0", rc == 0, f"rc={rc} {err}")
    check("deleted phrase absent: the overrides count", "4 pinned phrases hold" in out, out)

    rc, out, err = run(fixture(base, "other-file", files={
        ".agents/overrides.txt": ".agents/skills/workflow-build/SKILL.md\tcommit only when asked\n"}))
    check("override on a file that is absent: exit 1", rc == 1, f"rc={rc}")
    check("override on a file that is absent: says so",
          ".agents/skills/workflow-build/SKILL.md is missing, so it lacks the phrase" in err, err)

    rc, out, err = run(fixture(base, "crlf", pins=PINS.replace("\n", "\r\n")))
    check("CRLF pin list: read as LF", rc == 0 and "2 pinned phrases hold" in out, f"rc={rc} {out} {err}")

    malformed = PINS + "AGENTS.md weaken an assertion\n" + "AGENTS.md\t   \n" + "../AGENTS.md\tx\n"
    rc, out, err = run(fixture(base, "malformed", pins=malformed))
    check("malformed: exit 1", rc == 1, f"rc={rc}")
    check("malformed: a line with no tab is named", ".agents/contract-pins.txt:5: not a <file><TAB><phrase> line" in err, err)
    check("malformed: an empty phrase is named", ".agents/contract-pins.txt:6: not a <file><TAB><phrase> line" in err, err)
    check("malformed: a path out of the repository is named",
          ".agents/contract-pins.txt:7: '../AGENTS.md' is not a path inside the repository" in err, err)

    rc, out, err = run(fixture(base, "no-list", pins=None))
    check("missing pin list: exit 1", rc == 1, f"rc={rc}")
    check("missing pin list: says so", ".agents/contract-pins.txt is missing" in err, err)

    rc, out, err = run(fixture(base, "budget", files={
        ".agents/policy.json": json.dumps({"contract": {"budget": 1000}}),
        ".agents/config.json": json.dumps({"contract": {"budget": 50}})}))
    check("budget: read from policy.json, not config.json", f"AGENTS.md {size}/1000 bytes" in out, out)
    check("budget: under it, no warning", "warning" not in err, err)

    rc, out, err = run(fixture(base, "config-only", files={
        ".agents/config.json": json.dumps({"contract": {"budget": 50}})}))
    check("budget: config.json alone leaves the default", f"AGENTS.md {size}/24000 bytes" in out, out)

    rc, out, err = run(fixture(base, "over", files={".agents/policy.json": json.dumps({"contract": {"budget": 10}})}))
    check("over budget: exit 0", rc == 0, f"rc={rc} {err}")
    check("over budget: the size is printed", f"AGENTS.md {size}/10 bytes" in out, out)
    check("over budget: a warning on stderr", f"AGENTS.md is {size} bytes, over the 10-byte budget" in err, err)

    rc, out, err = run(fixture(base, "bad-budget", files={".agents/policy.json": json.dumps({"contract": {"budget": "big"}})}))
    check("budget not a number: the default, said on stderr",
          rc == 0 and f"/24000 bytes" in out and "not a positive whole number" in err, f"rc={rc} {out} {err}")

    big_rule = "---\ntrigger: always_on\ndescription: \"Big.\"\n---\n" + ("x" * 200)
    scoped_rule = "---\npaths:\n  - '**/*.py'\ntrigger: glob\nglobs: '**/*.py'\n---\n" + ("y" * 500)
    rc, out, err = run(fixture(base, "always-on-per-file", files={
        ".agents/policy.json": json.dumps({"contract": {"budget": 180, "aggregate_budget": 1000}}),
        ".agents/rules/conduct.md": big_rule,
        ".agents/rules/scoped.md": scoped_rule,
    }))
    check("always_on per-file over budget: exit 0", rc == 0, f"rc={rc} {err}")
    check("always_on per-file over budget: names rule file",
          ".agents/rules/conduct.md is" in err and "over the 180-byte per-file budget" in err, err)
    check("glob rule excluded from always-on total", "always-on total" in out and "(2 files)" in out, out)

    rc, out, err = run(fixture(base, "aggregate-over", files={
        ".agents/policy.json": json.dumps({"contract": {"budget": 1000, "aggregate_budget": 200}}),
        ".agents/AGENTS.md": "Scaffold rules " + ("z" * 100),
        ".agents/rules/plain.md": "Frontmatterless rule loaded by Claude " + ("w" * 100),
    }))
    check("aggregate over budget: exit 0 and warns",
          rc == 0 and "over the 200-byte aggregate budget" in err and "(3 files)" in out, f"rc={rc} {out} {err}")

    rc, out, err = run(fixture(base, "malformed-rule-fm", files={
        ".agents/rules/broken.md": "---\ntrigger: always_on\ndescription: \"No close\"\nBody.\n",
        ".agents/rules/badline.md": "---\ntrigger always_on\n---\nBody.\n",
    }))
    check("malformed rule frontmatter: exit 1", rc == 1, f"rc={rc}")
    check("malformed rule frontmatter: names unclosed and bad-line files",
          ".agents/rules/broken.md" in err and ".agents/rules/badline.md" in err, err)

    rc, out, err = run(fixture(base, "cross-file-resurrection", root=gone, files={
        ".agents/overrides.txt": "!AGENTS.md\tNever special-case a test\n",
        ".agents/rules/conduct.md": "---\ntrigger: always_on\ndescription: \"Conduct.\"\n---\nNever special-case a test.\n",
        ".agents/rules/nopaths.md": "---\ntrigger: model_decision\ndescription: \"Unconditional on Claude.\"\n---\nNever special-case a test.\n",
    }))
    check("cross-file !AGENTS.md resurrection: exit 1", rc == 1, f"rc={rc}")
    check("cross-file !AGENTS.md resurrection: catches always_on and no-paths rules",
          ".agents/rules/conduct.md holds deleted text that .agents/overrides.txt:1 keeps out of AGENTS.md" in err
          and ".agents/rules/nopaths.md holds deleted text that .agents/overrides.txt:1 keeps out of AGENTS.md" in err, err)

sys.exit(1 if failures else 0)
