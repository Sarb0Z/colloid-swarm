#!/usr/bin/env python3
"""Tests for redden.py on fixture repositories: every case of the reddening
check's acceptance row, the two exit-2 states, the scratch copy's removal and
the dependency folders linked into it."""

import json
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SCRIPT = HERE / "redden.py"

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


def write(repo, rel, text, mode=None):
    path = pathlib.Path(repo, rel)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def commit(repo, message):
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", message)
    return git(repo, "rev-parse", "HEAD")


POLICY = {
    "tests": {
        "files": ["**/test-*.sh", "**/test-*.py", "**/test-*.rb"],
        "support": ["helpers/**"],
        "run": {"**/*.sh": "bash {path}", "**/*.py": "python3 {path}"},
    }
}
SUM_BROKEN = 'echo $(( $1 - $2 ))\n'
SUM_FIXED = 'echo $(( $1 + $2 ))\n'
SUM_TEST = 'test "$(bash lib/add.sh 2 3)" = 5\n'


def fixture(tmp, policy=POLICY):
    repo = tempfile.mkdtemp(dir=tmp, prefix="repo.")
    git(repo, "init", "-q", "-b", "main")
    if policy is not None:
        write(repo, ".agents/policy.json", policy if isinstance(policy, str) else json.dumps(policy))
    write(repo, ".gitignore", "node_modules/\n__pycache__/\n")
    write(repo, ".agents/check-env.sh",
          '#!/usr/bin/env bash\nmkdir -p "$2"\necho "unset FIXTURE_SECRET"\necho "FIXTURE_MARK=on"\n')
    write(repo, "lib/ret.py", "def f():\n    return 1\n")
    write(repo, "lib/add.sh", SUM_BROKEN)
    write(repo, "helpers/h.sh", "HELPER=old\n")
    write(repo, "tests/test-old.sh", 'test "$(bash lib/add.sh 0 0)" = 0\n')
    write(repo, "tests/test-old2.sh", 'test 1 = 1\n')
    return repo


def run(repo, base, *extra, tmp):
    env = dict(os.environ, TMPDIR=tmp)
    done = subprocess.run([sys.executable, str(SCRIPT), base, *extra], cwd=repo,
                          capture_output=True, text=True, env=env)
    return done.returncode, done.stdout.splitlines(), done.stderr.strip()


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    scratch_root = os.path.join(tmp, "scratch")
    os.makedirs(scratch_root)

    # --- the main fixture: one fix commit carrying every kind of test
    repo = fixture(tmp)
    # An ignored dependency folder in the checkout, to be linked into the copy.
    write(repo, "node_modules/marker", "x\n")
    base = commit(repo, "base")

    write(repo, "lib/add.sh", SUM_FIXED)
    write(repo, "helpers/h.sh", "HELPER=new\n")
    write(repo, "lib/newmod.py", "VALUE = 7\n")
    write(repo, "tests/test-red.sh", SUM_TEST)
    write(repo, "tests/test-vacuous.sh", "test 1 = 1\n")
    write(repo, "tests/test-broken.sh", 'echo "boom: the test is broken" >&2\nexit 1\n')
    write(repo, "tests/test-case.rb", "puts 1\n")
    write(repo, "tests/test-old.sh", 'test "$(bash lib/add.sh 0 0)" = 0\n' + SUM_TEST)
    write(repo, "tests/test-old2.sh", 'test 1 = 1\ntest 2 = 2\n')
    write(repo, "tests/test-helper-fix.sh", '. helpers/h.sh\ntest "$HELPER" = new\n' + SUM_TEST)
    write(repo, "tests/test-helper-only.sh", '. helpers/h.sh\ntest "$HELPER" = new\n')
    write(repo, "tests/test-newmod.py", 'import sys\nsys.path.insert(0, "lib")\nimport newmod\nassert newmod.VALUE == 7\n')
    write(repo, "tests/test-missing.sh", "this-command-does-not-exist-xyz\n")
    write(repo, "tests/test-deps.sh", "test -f node_modules/marker\n")
    write(repo, "tests/test-slow.sh", "sleep 20\n")
    write(repo, "tests/test-print.py", 'print("ModuleNotFoundError is handled below")\n')
    write(repo, "tests/test-bashimp.sh", 'echo "ImportError: not python" >&2\nexit 1\n')
    write(repo, "tests/test-env.sh", 'test -z "${FIXTURE_SECRET:-}" && test "$FIXTURE_MARK" = on\n')
    commit(repo, "fix with tests")

    os.environ["FIXTURE_SECRET"] = "leak"
    code, out, err = run(repo, base, "--timeout", "3", tmp=scratch_root)
    del os.environ["FIXTURE_SECRET"]
    got = {line.split(" ")[-1] if not ":" in line else line.split(":")[0].split(" ")[-1]: line for line in out}
    check("exit code", code, 0)
    check("added test failing without the fix reddens", got.get("tests/test-red.sh"), "reddened tests/test-red.sh")
    check("added test passing without the fix still passes", got.get("tests/test-vacuous.sh"), "still passes tests/test-vacuous.sh")
    check("test failing before the revert",
          got.get("tests/test-broken.sh"), "fails before revert tests/test-broken.sh: boom: the test is broken")
    check("test with no template", got.get("tests/test-case.rb"), "no run template tests/test-case.rb")
    check("regression case added to an existing file reddens", got.get("tests/test-old.sh"), "reddened tests/test-old.sh")
    check("case added to an existing file that passes", got.get("tests/test-old2.sh"),
          "still passes (changed file) tests/test-old2.sh")
    check("support helper changed, the fix matters", got.get("tests/test-helper-fix.sh"), "reddened tests/test-helper-fix.sh")
    check("support helper changed, the fix does not matter", got.get("tests/test-helper-only.sh"),
          "still passes tests/test-helper-only.sh")
    check("test of a module the diff added runs against it", got.get("tests/test-newmod.py"), "still passes tests/test-newmod.py")
    missing = got.get("tests/test-missing.sh", "")
    check("bash exit 127 is inconclusive", missing.startswith("inconclusive tests/test-missing.sh: "), True)
    check("main checkout's dependency folder is linked in", got.get("tests/test-deps.sh"), "still passes tests/test-deps.sh")
    slow = got.get("tests/test-slow.sh", "")
    check("a test over the timeout is inconclusive", slow, "inconclusive tests/test-slow.sh: timed out after 3s")
    check("error text in a passing Python run is not inconclusive", got.get("tests/test-print.py"), "still passes tests/test-print.py")
    check("error text from a non-Python template is not inconclusive", got.get("tests/test-bashimp.sh"),
          "fails before revert tests/test-bashimp.sh: ImportError: not python")
    check("tests run in check-env.sh's environment", got.get("tests/test-env.sh"), "still passes tests/test-env.sh")
    check("one line per changed test file", len(out), 15)
    check("scratch copy is removed", os.listdir(scratch_root), [])
    check("the checkout is untouched", git(repo, "status", "--porcelain"), "")

    # --- a fix of the same size, run quickly: bytecode compiled from the fixed
    # file in the first run must not serve the reverted one in the second.
    quick = fixture(tmp)
    first = commit(quick, "base")
    write(quick, "lib/ret.py", "def f():\n    return 2\n")
    write(quick, "tests/test-ret.py", 'import sys\nsys.path.insert(0, "lib")\nimport ret\nassert ret.f() == 2\n')
    commit(quick, "same-size fix")
    code, out, err = run(quick, first, tmp=scratch_root)
    check("a same-size fix reddens, not served from stale bytecode", out, ["reddened tests/test-ret.py"])

    # --- the import-error pattern for Python output
    write(repo, "tests/test-import.py", "import no_such_module_xyz\n")
    commit(repo, "import test")
    code, out, err = run(repo, "HEAD~1", tmp=scratch_root)
    check("Python ImportError is inconclusive",
          [l for l in out if l.startswith("inconclusive tests/test-import.py: ")] != [], True)

    # --- no test changed
    write(repo, "lib/add.sh", SUM_FIXED + "# note\n")
    commit(repo, "no tests")
    code, out, err = run(repo, "HEAD~1", tmp=scratch_root)
    check("no test files changed", (code, out), (0, ["no test files changed"]))

    # --- not configured: no policy.json, and a policy without tests.files
    for name, policy in (("no policy.json", None), ("no tests key", {"owed": {}}), ("empty tests.files", {"tests": {"files": []}})):
        bare = fixture(tmp, policy)
        first = commit(bare, "base")
        write(bare, "tests/test-new.sh", "true\n")
        commit(bare, "test")
        code, out, err = run(bare, first, tmp=scratch_root)
        check(f"not configured ({name})", (code, out, err), (2, [], "tests.files is not configured in .agents/policy.json"))

    # --- unreadable policy
    broken = fixture(tmp, "{not json")
    first = commit(broken, "base")
    write(broken, "tests/test-new.sh", "true\n")
    commit(broken, "test")
    code, out, err = run(broken, first, tmp=scratch_root)
    check("unreadable policy exits 2", (code, out, "unreadable" in err or "not valid JSON" in err), (2, [], True))

    # --- a satellite's own `inconclusive` pattern, on a fixture of its own
    # whose globs match none of the files above. The object entry comes first
    # in file order, so it wins for test-dbcheck*.sh; plain .sh tests fall to
    # the string entry.
    DB_POLICY = {
        "tests": {
            "files": ["**/test-*.sh", "**/test-*.py"],
            "run": {
                "**/test-dbcheck*.sh": {"command": "bash {path}", "inconclusive": "^db: unreachable"},
                "**/*.sh": "bash {path}",
                "**/*.py": {"command": "python3 {path}", "inconclusive": "unrelated text"},
            },
        }
    }
    DB_FAILS = 'echo starting\necho "db: unreachable"\nexit 1\n'
    dbrepo = fixture(tmp, DB_POLICY)
    db_base = commit(dbrepo, "base")
    write(dbrepo, "lib/add.sh", SUM_FIXED)
    write(dbrepo, "tests/test-dbcheck-a.sh", DB_FAILS)
    write(dbrepo, "tests/test-dbcheck-b.sh", SUM_TEST.rstrip("\n") + ' || { echo "db: unreachable"; exit 1; }\n')
    write(dbrepo, "tests/test-dbcheck-c.sh", 'echo "db: unreachable"\n')
    write(dbrepo, "tests/test-dbcheck-d.sh", "this-command-does-not-exist-xyz\n")
    write(dbrepo, "tests/test-dbcheck-e.sh", "sleep 20\n")
    write(dbrepo, "tests/test-dbcheck-f.py", "import no_such_module_xyz\n")
    write(dbrepo, "tests/test-plain-a.sh", DB_FAILS)
    write(dbrepo, "tests/test-plain-b.sh", SUM_TEST)
    commit(dbrepo, "tests under a pattern")
    code, out, err = run(dbrepo, db_base, "--timeout", "3", tmp=scratch_root)
    by_test = {line.split(":")[0].split(" ")[-1]: line for line in out}
    check("pattern: exit code", code, 0)
    check("pattern matches a later line of a failing first run",
          by_test.get("tests/test-dbcheck-a.sh"), "inconclusive tests/test-dbcheck-a.sh: db: unreachable")
    check("pattern matches after the revert, so it is not reddened",
          by_test.get("tests/test-dbcheck-b.sh"), "inconclusive tests/test-dbcheck-b.sh: db: unreachable")
    check("pattern text in a passing run is not inconclusive",
          by_test.get("tests/test-dbcheck-c.sh"), "still passes tests/test-dbcheck-c.sh")
    check("the same failure under a string entry is a plain failure",
          by_test.get("tests/test-plain-a.sh"), "fails before revert tests/test-plain-a.sh: db: unreachable")
    check("a string entry in the same policy still reddens", by_test.get("tests/test-plain-b.sh"),
          "reddened tests/test-plain-b.sh")
    check("exit 127 stays inconclusive under a pattern",
          by_test.get("tests/test-dbcheck-d.sh", "").startswith("inconclusive tests/test-dbcheck-d.sh: "), True)
    check("a timeout stays inconclusive under a pattern", by_test.get("tests/test-dbcheck-e.sh"),
          "inconclusive tests/test-dbcheck-e.sh: timed out after 3s")
    check("the Python import rule stays under an object entry",
          by_test.get("tests/test-dbcheck-f.py", "").startswith("inconclusive tests/test-dbcheck-f.py: "), True)

    # --- a malformed run entry is unreadable at load: exit 2 naming tests.run and the glob
    for name, entry in (
        ("a pattern that does not compile", {"command": "bash {path}", "inconclusive": "("}),
        ("a pattern that matches the empty string", {"command": "bash {path}", "inconclusive": "x*"}),
        ("a command that is not a string", {"command": 3}),
    ):
        bad = fixture(tmp, {"tests": {"files": ["**/test-*.sh"], "run": {"**/*.sh": entry}}})
        first = commit(bad, "base")
        write(bad, "tests/test-new.sh", "true\n")
        commit(bad, "test")
        code, out, err = run(bad, first, tmp=scratch_root)
        check(f"malformed run entry exits 2 ({name})", (code, out, "tests.run['**/*.sh']" in err), (2, [], True))

    # --- help text names the file-granularity gap
    helped = subprocess.run([sys.executable, str(SCRIPT), "--help"], capture_output=True, text=True)
    check("help names the file-granularity gap", "the unit is the file" in helped.stdout.lower(), True)
    check("scratch copy is removed after every run", os.listdir(scratch_root), [])

sys.exit(1 if failures else 0)
