#!/usr/bin/env python3
"""Tests for hooks/lib/tests_policy.py, the one reader of the `tests` and `qa`
keys: globs, the three configuration states, protected paths, run entries,
the policy.json change rule, and the CLI the warning hook calls."""

import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
LIB = HERE / "hooks" / "lib" / "tests_policy.py"
spec = importlib.util.spec_from_file_location("tests_policy", LIB)
assert spec and spec.loader, f"cannot load {LIB}"
tp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tp)

# A test run inside `git rebase -x` inherits GIT_DIR and friends; clear them so
# the fixture repositories below are the ones git acts on.
ENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
ENV.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
           GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
           GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
os.environ.clear()
os.environ.update(ENV)

failures = 0


def check(name, got, want):
    global failures
    if got == want:
        print(f"ok {name}")
    else:
        failures += 1
        print(f"FAIL {name}: got {got!r}, want {want!r}")


def git(repo, *args):
    subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True)


def repo_with(policy_text):
    root = tempfile.mkdtemp()
    git(root, "init", "-q", "-b", "main")
    os.makedirs(os.path.join(root, ".agents"))
    if policy_text is not None:
        pathlib.Path(root, ".agents", "policy.json").write_text(policy_text)
    pathlib.Path(root, "README").write_text("x\n")
    git(root, "add", "-A")
    git(root, "commit", "-qm", "init")
    return root


# Globs: `*` stays in a segment, `**/` spans zero or more segments.
check("glob ** at root", tp.matches(["**/test-*.sh"], "test-a.sh"), True)
check("glob ** nested", tp.matches(["**/test-*.sh"], "a/b/test-a.sh"), True)
check("glob * one segment", tp.matches(["t/*.sh"], "t/x/a.sh"), False)
check("glob trailing **", tp.matches(["**/fixtures/**"], "a/fixtures/x/y.json"), True)
check("glob literal dot", tp.matches(["**/*.test.ts"], "a/bXtestYts"), False)

POLICY = {
    "tests": {
        "files": ["**/test-*.sh", "**/test_*.py"],
        "exclude": ["lib/test_runs.py"],
        "run": {"**/*.sh": "bash {path}", "**/*.py": "python3 {path}"},
        "sanctioned": [{"tests": ["t/test-a.sh"], "depends_on": ["t/conftest.py"]}],
        "quarantine": [{"path": "t/test-a.sh", "expires": "2026-12-31", "why": "flaky"}],
    },
    "qa": {"state_paths": ["state/**", "~/saves/*.json"]},
    "owed": {"suite": ".agents/check-all.sh"},
}
p = tp.Policy(POLICY)
check("configured", p.configured, True)
check("test file", p.is_test_file("t/test-a.sh"), True)
check("excluded production file", p.is_test_file("lib/test_runs.py"), False)
check("sanctioned test protected", p.is_protected("t/test-a.sh"), True)
check("dependency protected", p.is_protected("t/conftest.py"), True)
check("other test not protected", p.is_protected("t/test-b.sh"), False)
check("run entry by glob", p.run_entry("t/test-a.sh").command, "bash {path}")
check("a string entry carries no pattern", p.run_entry("t/test-a.sh").inconclusive, None)
check("no run entry", p.run_entry("t/a_spec.rb"), None)
objects = tp.Policy({"tests": {"run": {
    "**/test-db*.sh": {"command": "bash {path}", "inconclusive": "^db: unreachable"},
    "**/*.sh": "sh {path}",
}}})
check("object entry wins in file order", objects.run_entry("t/test-db1.sh").command, "bash {path}")
check("object entry pattern compiled", objects.run_entry("t/test-db1.sh").inconclusive.pattern, "^db: unreachable")
check("string entry after an object entry", objects.run_entry("t/test-x.sh").command, "sh {path}")
check("quarantine entries", [q["path"] for q in p.quarantine()], ["t/test-a.sh"])
check("state paths", p.state_paths(), ["state/**", "~/saves/*.json"])

# A malformed entry is unreadable, never "no entries": a lone string, a null
# dependency list, an object for the list, a quarantine with no date.
MALFORMED = {
    "lone string tests": {"tests": {"sanctioned": [{"tests": "t/a.sh"}]}},
    "null depends_on": {"tests": {"sanctioned": [{"tests": ["t/a.sh"], "depends_on": None}]}},
    "object for sanctioned": {"tests": {"sanctioned": {"tests": ["t/a.sh"]}}},
    "tests not an object": {"tests": ["t/a.sh"]},
    "quarantine without expiry": {"tests": {"quarantine": [{"path": "t/a.sh"}]}},
    "files a lone string": {"tests": {"files": "**/test-*.sh"}},
}
BASH = "bash {path}"
for name, entry in {
    "run pattern does not compile": {"command": BASH, "inconclusive": "("},
    "run pattern empty": {"command": BASH, "inconclusive": ""},
    "run pattern matches the empty string": {"command": BASH, "inconclusive": "x*"},
    "run pattern null": {"command": BASH, "inconclusive": None},
    "run pattern a number": {"command": BASH, "inconclusive": 3},
    "run object without command": {"inconclusive": "x"},
    "run command a number": {"command": 3},
    "run command empty": {"command": ""},
    "run command unbalanced quote": {"command": 'bash "{path}'},
    "run object with an extra key": {"command": BASH, "codes": [2]},
    "run entry a list": [BASH],
    "run entry a number": 3,
    "run string entry empty": "",
}.items():
    MALFORMED[name] = {"tests": {"run": {"**/*.sh": entry}}}
MALFORMED["run not an object"] = {"tests": {"run": [BASH]}}
for name, doc in MALFORMED.items():
    try:
        tp.Policy(doc)
        check(f"malformed: {name}", "accepted", "Unreadable")
    except tp.Unreadable as error:
        want = "tests.run" if name.startswith("run") else ""
        check(f"malformed: {name}", ("Unreadable", want in str(error)), ("Unreadable", True))
        if want and "not an object" not in name:
            check(f"malformed: {name} names the glob", "**/*.sh" in str(error), True)
check("leading ./ in a glob", tp.Policy({"tests": {"sanctioned": [{"tests": ["./t/a.sh"]}]}}).is_protected("t/a.sh"), True)

empty = tp.Policy({})
check("absent key: unconfigured", empty.configured, False)
check("absent key: no entries", empty.entries(), [])
check("absent key: files not configured", empty.files_configured, False)

# A tree's policy: absent file, unreadable file, and the CLI verdict.
absent = repo_with(None)
check("absent file: unconfigured", tp.load(absent).configured, False)

broken = repo_with("{not json")
try:
    tp.load(broken)
    check("unreadable raises", "no error", "Unreadable")
except tp.Unreadable:
    check("unreadable raises", "Unreadable", "Unreadable")
verdict = json.loads(subprocess.run(
    [sys.executable, str(LIB), "check", os.path.join(broken, "t", "x.sh")],
    capture_output=True, text=True, check=True).stdout)
check("CLI reports unreadable", "unreadable" in verdict, True)

good = repo_with(json.dumps(POLICY))
os.makedirs(os.path.join(good, "t"))
verdict = json.loads(subprocess.run(
    [sys.executable, str(LIB), "check", os.path.join(good, "t", "test-a.sh")],
    capture_output=True, text=True, check=True).stdout)
check("CLI rel path", verdict["rel"], "t/test-a.sh")
check("CLI protected", verdict["protected"], True)

# policy.json is protected by content: a change to `tests`, `owed.suite` or `check_time`
# against HEAD, never a change elsewhere in the file.
pol = pathlib.Path(good, ".agents", "policy.json")
pol.write_text(json.dumps({**POLICY, "systems": [{"name": "x"}]}))
check("systems change not protected", tp.policy_change(good), False)
changed = json.loads(json.dumps(POLICY))
changed["tests"]["quarantine"].append({"path": "t/test-b.sh", "expires": "2027-01-01"})
pol.write_text(json.dumps(changed))
check("quarantine change protected", tp.policy_change(good), True)
suite = json.loads(json.dumps(POLICY))
suite["owed"]["suite"] = "true"
pol.write_text(json.dumps(suite))
check("suite change protected", tp.policy_change(good), True)
gate = json.loads(json.dumps(POLICY))
gate["check_time"] = {"fail_ratio": 100}
pol.write_text(json.dumps(gate))
check("check_time change protected", tp.policy_change(good), True)
verdict = json.loads(subprocess.run(
    [sys.executable, str(LIB), "check", str(pol)],
    capture_output=True, text=True, check=True).stdout)
check("CLI policy.json protected by content", verdict["protected"], True)

# The file's own tree decides: a worktree of `good` reads its own policy.
lane = tempfile.mkdtemp()
os.rmdir(lane)
git(good, "worktree", "add", "-q", lane)
pathlib.Path(lane, ".agents", "policy.json").write_text(json.dumps({"tests": {"files": [], "sanctioned": []}}))
verdict = json.loads(subprocess.run(
    [sys.executable, str(LIB), "check", os.path.join(lane, "t", "test-a.sh")],
    capture_output=True, text=True, check=True).stdout)
check("worktree reads its own policy", (verdict["rel"], verdict["protected"]), ("t/test-a.sh", False))

if failures:
    print(f"{failures} failed")
    sys.exit(1)
print("all tests_policy checks passed")
