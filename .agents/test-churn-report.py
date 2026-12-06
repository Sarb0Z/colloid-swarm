#!/usr/bin/env python3
"""Tests for churn-report.py on a fixture history: the 28-day and 14-day
shares, the preceding period, the style, generated and rename exclusions, the
mutation score through a stub command and the exit-2 states."""

import json
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SCRIPT = HERE / "churn-report.py"

# Clear GIT_DIR and the other GIT_* variables so a run inside `git rebase -x` acts on the fixtures, not on the
# repository being rebased.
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
    return subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True, text=True).stdout.strip()


def write(repo, rel, lines):
    path = pathlib.Path(repo, rel)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(f"{line}\n" for line in lines))


def commit(repo, date, message):
    git(repo, "add", "-A")
    stamp = f"{date}T12:00:00+00:00"
    os.environ.update(GIT_AUTHOR_DATE=stamp, GIT_COMMITTER_DATE=stamp)
    git(repo, "commit", "-q", "-m", message)


def run(repo, *args):
    done = subprocess.run([sys.executable, str(SCRIPT), "--as-of", "2026-12-06", *args], cwd=repo,
                          capture_output=True, text=True)
    return done.returncode, done.stdout.splitlines(), done.stderr.strip()


def policy(repo, **extra):
    tests = {"files": ["**/test-*.sh", "**/*.snap"], "generated": ["**/*.snap"], **extra}
    write(repo, ".agents/policy.json", [json.dumps({"tests": tests})])


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    stub = os.path.join(tmp, "mutate.sh")
    ranges_file = os.path.join(tmp, "ranges.txt")
    pathlib.Path(stub).write_text(f'printf "%s" "$1" > {ranges_file}\necho "mutating"\necho 3/4\n')

    repo = os.path.join(tmp, "repo")
    os.makedirs(repo)
    git(repo, "init", "-q", "-b", "main")
    # A repository that writes diffs without a/ and b/ prefixes.
    git(repo, "config", "diff.noprefix", "true")
    policy(repo)
    write(repo, "src/old.sh", [f"old{i}" for i in range(1, 5)])
    commit(repo, "2026-08-01", "base")

    # Preceding period (2026-09-09..2026-10-09): 4 lines, 1 replaced 5 days later.
    write(repo, "tests/test-p.sh", ["p1", "p2", "p3", "p4"])
    commit(repo, "2026-09-20", "preceding tests")
    write(repo, "tests/test-p.sh", ["P1", "p2", "p3", "p4"])
    commit(repo, "2026-09-25", "edit one")

    # The period (2026-10-09..2026-11-08): 10 test lines, plus a generated
    # snapshot and eight non-test lines that never count as test lines.
    write(repo, "tests/test-a.sh", [f"a{i}" for i in range(1, 7)])
    write(repo, "tests/test-b.sh", ["b1", "b2"])
    write(repo, "tests/test-c.sh", ["c1", "c2"])
    write(repo, "tests/__snapshots__/x.snap", [f"s{i}" for i in range(5)])
    write(repo, "src/lib.sh", [f"lib{i}" for i in range(1, 9)])
    commit(repo, "2026-10-31", "tests and code")
    git(repo, "rm", "-q", "tests/__snapshots__/x.snap")
    commit(repo, "2026-11-01", "drop snapshot")
    write(repo, "tests/test-c.sh", ["c1 ", "c2 "])
    commit(repo, "2026-11-02", "style: trailing space")
    git(repo, "mv", "tests/test-b.sh", "tests/test-b2.sh")
    commit(repo, "2026-11-03", "rename b")
    # 10 days after the lines were added: 3 of them change.
    write(repo, "tests/test-a.sh", ["A1", "A2", "A3", "a4", "a5", "a6"])
    write(repo, "src/lib.sh", ["lib1", "lib2", "LIB3"] + [f"lib{i}" for i in range(4, 9)])
    commit(repo, "2026-11-10", "edit three")
    # 20 days after: one deleted.
    write(repo, "tests/test-a.sh", ["A1", "A2", "A3", "a5", "a6"])
    commit(repo, "2026-11-20", "delete one")

    code, out, err = run(repo, "--period", "30")
    check("exit code", code, 0)
    check("period line", out[0], "test churn (first-parent history; work inside merged branches counts at the merge): 10 test lines added 2026-10-09..2026-11-08 (30 days); each is followed for 28 days after it was added")
    check("28-day share and the preceding period", out[1],
          "28-day churn: 40% (4 of 10); preceding period 2026-09-09..2026-10-09: 20% (1 of 5)")
    check("14-day share and the preceding period", out[2],
          "14-day churn: 30% (3 of 10); preceding period 2026-09-09..2026-10-09: 20% (1 of 5)")
    check("no mutation tool", out[3], "mutation score: no mutation tool configured")
    check("four lines of output", len(out), 4)

    # Same history with a mutation command: the stub gets only the changed
    # non-test line ranges the period added and still holds at HEAD.
    policy(repo, mutation_command=f"sh {stub} {{ranges}}")
    code, out, err = run(repo, "--period", "30")
    check("mutation score from the stub", out[3],
          "mutation score: 75% (3 of 4 mutants killed) over 7 changed non-test lines in 2 ranges")
    check("ranges argument holds only changed non-test line ranges",
          pathlib.Path(ranges_file).read_text(), "src/lib.sh:1-2,src/lib.sh:4-8")
    check("test figures do not change with the command", out[:3] and out[1:3],
          ["28-day churn: 40% (4 of 10); preceding period 2026-09-09..2026-10-09: 20% (1 of 5)",
           "14-day churn: 30% (3 of 10); preceding period 2026-09-09..2026-10-09: 20% (1 of 5)"])

    # A formatter commit named by hash is excluded like a `style:` subject.
    policy(repo, formatter_commits=[git(repo, "log", "-1", "--format=%H", "--grep=edit three")])
    code, out, err = run(repo, "--period", "30")
    check("formatter_commits excludes a named commit", out[1].split(";")[0], "28-day churn: 10% (1 of 10)")

    # An unconfigured and an unreadable policy exit 2 without a result.
    bare = os.path.join(tmp, "bare")
    os.makedirs(bare)
    git(bare, "init", "-q", "-b", "main")
    write(bare, "README", ["x"])
    commit(bare, "2026-08-01", "base")
    code, out, err = run(bare)
    check("not configured", (code, out, err), (2, [], "tests.files is not configured in .agents/policy.json"))
    write(bare, ".agents/policy.json", ["{not json"])
    code, out, err = run(bare)
    check("unreadable policy", (code, out, "not valid JSON" in err), (2, [], True))

    helped = subprocess.run([sys.executable, str(SCRIPT), "--help"], capture_output=True, text=True)
    check("help names the style and rename exclusions", "style:" in helped.stdout and "find-renames" in helped.stdout, True)

sys.exit(1 if failures else 0)
