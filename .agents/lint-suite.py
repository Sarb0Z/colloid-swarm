"""Fail when `.github/workflows/ci.yml` does not run `check-all.sh`'s list through
the suite runner, or when a test file is reached by neither.

Usage: python3 .agents/lint-suite.py [--script PATH] [--ci PATH] [--root DIR]

The suite script is the list a session runs (`suite.sh` runs it as
`owed.suite`). CI gates a merge on the same list by running RUNNER_STEP, so
both apply the same quarantine and the two cannot drift. A check is a command
line naming a script under `.agents/`, `demo/` or `scripts/`, with at most one
argument, read from the script's list and from the `run:` lines of the
workflow's steps; the workflow is read by indentation, job by job and step by
step. The workflow fails the lint when:

  - no step, or more than one, runs `.agents/check-all.sh`, or the one that
    does lacks `--annotations`;
  - in the runner's job, a check step comes before ENVIRONMENT_STEP (which
    gives the job's later steps the environment suite.sh gives each check), or
    no ENVIRONMENT_STEP step precedes the runner;
  - in the runner's job, no CLEAN_STEP step follows the runner;
  - any step of any job runs a listed check on its own.

CI_ONLY holds the steps CI runs beside the list, which the list must not carry.

The same list must also reach every test file. Every `test-*` file under
`.agents/` that git tracks or could track (ignored files, and folders named
node_modules, worktrees and mcp-servers, are not walked) must be a listed check
or be called by a file that is reached, however deep. A test nobody runs passes
nothing. A call is any non-comment line of a reached file that names the test's
file name: a string, an echo, or a call behind a condition counts, since the
match is on text and nothing runs. A call built from a variable is not seen.
The lint's own file is never read as a caller, since its UNLISTED_TESTS line
names tests. Two test files sharing a name are both reached when either is
named; none share a name today. UNLISTED_TESTS holds the tests that are meant
to be unreached, each with its reason; an entry whose test is reached or gone
fails.

The tree check runs on the real tree when `--script` is the default
`check-all.sh`, and otherwise only on the tree named by `--root`.
"""
import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SKIPPED_FOLDERS = {"node_modules", "worktrees", "mcp-servers"}
# A test is a script; a document named `test-…` (the test-cleanup playbook) is not.
TEST_SUFFIXES = {".sh", ".py", ".js", ".mjs", ".ts"}

CI_ONLY = {
    ".agents/check-env.sh": "gives the job's later steps the environment suite.sh gives each check",
    ".agents/check-clean-tree.sh": "asserts the workflow's own earlier steps left the tree clean",
}
UNLISTED_TESTS = {}
ENVIRONMENT_STEP = ".agents/check-env.sh"
CLEAN_STEP = ".agents/check-clean-tree.sh"
RUNNER = ".agents/check-all.sh"
RUNNER_STEP = ".agents/check-all.sh --annotations"

CHECK = re.compile(r"^(?:python3\s+)?((?:\.agents|demo|scripts)/\S+(?:\s+(?:--)?[A-Za-z][\w-]*)?)\s*(?:$|\|)")


def normalize(line):
    """The check a command line names, or None for a line that runs no check."""
    match = CHECK.match(line.strip())
    if not match:
        return None
    command = match.group(1).strip()
    # `port-public.py check` keeps its argument; a script path alone stays alone.
    return command


def script_checks(path):
    inside, found = False, []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if line.strip() == "cat <<'LIST'":
            inside = True
        elif line.strip() == "LIST":
            inside = False
        elif inside and line.strip() and not line.startswith("#"):
            check = normalize(line)
            if check is None:
                raise SystemExit(f"lint-suite: {path}: {line!r} is not a check line")
            found.append(check)
    return found


def step_checks(lines):
    """The checks one step's `run:` names, inline or in a block."""
    found, block, indent = [], False, 0
    for line in lines:
        stripped = line.strip()
        if block:
            if stripped and len(line) - len(line.lstrip()) <= indent:
                block = False
            else:
                check = normalize(stripped)
                if check:
                    found.append(check)
                continue
        match = re.match(r"^(\s*)(?:- )?run:\s*(.*)$", line)
        if not match:
            continue
        if match.group(2) in ("|", ">", "|-", ">-"):
            block, indent = True, len(match.group(1))
        else:
            check = normalize(match.group(2))
            if check:
                found.append(check)
    return found


def ci_jobs(path):
    """{job: [checks of each step, in order]} from the workflow's `jobs:` block, read by indentation."""
    jobs, job, step = {}, None, None
    in_jobs, job_indent, steps_indent, dash_indent = False, None, None, None

    def close_step():
        nonlocal step
        if step is not None:
            jobs[job].append(step_checks(step))
            step = None

    for line in Path(path).read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            if step is not None:
                step.append(line)
            continue
        indent = len(line) - len(line.lstrip())
        if indent == 0:
            close_step()
            in_jobs, job = stripped == "jobs:", None
            continue
        if not in_jobs:
            continue
        if job_indent is None:
            job_indent = indent
        if indent == job_indent:
            close_step()
            job, steps_indent, dash_indent = stripped.rstrip(":"), None, None
            jobs[job] = []
            continue
        if job is None:
            continue
        if steps_indent is None:
            if stripped == "steps:":
                steps_indent = indent
            continue
        dash = stripped.startswith("- ")
        if indent < steps_indent or (indent == steps_indent and not dash):
            close_step()
            steps_indent = None
            continue
        if dash and indent == (dash_indent if dash_indent is not None else indent):
            dash_indent = indent
            close_step()
            step = [line]
        elif step is not None:
            step.append(line)
    close_step()
    return jobs


def script_path(check):
    return check.split()[0]


def problems(script, ci):
    listed = script_checks(script)
    jobs = ci_jobs(ci)
    name = Path(ci).name
    listed_paths = {script_path(check) for check in listed}
    errors = []
    for entry in CI_ONLY:
        if entry in listed_paths:
            errors.append(f"CI_ONLY entry {entry}: listed in {Path(script).name}, but CI runs it beside the list")
    for job, steps in jobs.items():
        for checks in steps:
            for check in checks:
                if script_path(check) in listed_paths:
                    errors.append(f"{check}: listed in {Path(script).name}, and {name} also runs it as a step of its own in job {job}")
    runners = [(job, index, check) for job, steps in jobs.items() for index, checks in enumerate(steps)
               for check in checks if script_path(check) == RUNNER]
    if not runners:
        errors.append(f"no step of {name} runs {RUNNER_STEP}")
        return errors, len(listed)
    if len(runners) > 1:
        errors.append(f"{RUNNER}: {name} runs it in {len(runners)} steps; it must run once")
        return errors, len(listed)
    job, index, check = runners[0]
    if check != RUNNER_STEP:
        errors.append(f"{RUNNER}: {name} must run it as {RUNNER_STEP}")
    steps = jobs[job]
    first = next(checks[0] for checks in steps if checks)
    if not any(script_path(c) == ENVIRONMENT_STEP for checks in steps[:index] for c in checks):
        errors.append(f"job {job} of {name} runs {RUNNER_STEP} with no {ENVIRONMENT_STEP} step before it")
    elif script_path(first) != ENVIRONMENT_STEP:
        errors.append(f"{first}: runs before {ENVIRONMENT_STEP} in job {job} of {name}, in the runner's own environment")
    if not any(script_path(c) == CLEAN_STEP for checks in steps[index + 1:] for c in checks):
        errors.append(f"job {job} of {name} has no {CLEAN_STEP} step after {RUNNER_STEP}")
    return errors, len(listed)


def test_files(root):
    """Relative paths of the test-* files under .agents/ that git sees and the walk keeps."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    listing = subprocess.run(
        ["git", "-C", str(root), "ls-files", "--cached", "--others", "--exclude-standard", "-z", "--", ".agents"],
        env=env, capture_output=True, text=True, check=False,
    )
    if listing.returncode != 0:
        raise SystemExit(f"lint-suite: {root}: {listing.stderr.strip()}")
    found = set()
    for rel in filter(None, listing.stdout.split("\0")):
        parts = Path(rel).parts
        if (
            parts[-1].startswith("test-")
            and Path(rel).suffix in TEST_SUFFIXES
            and not SKIPPED_FOLDERS.intersection(parts[:-1])
            and (Path(root) / rel).is_file()
        ):
            found.add(rel)
    return found


def active_lines(path):
    return [line for line in path.read_text(encoding="utf-8", errors="replace").splitlines()
            if line.strip() and not line.lstrip().startswith("#")]


def reached_tests(root, listed, tests):
    """The test files the listed checks run, directly or through a file they call."""
    by_name = {}
    for rel in tests:
        by_name.setdefault(Path(rel).name, []).append(rel)
    patterns = {name: re.compile(r"(?<![\w.-])" + re.escape(name) + r"(?![\w-])") for name in by_name}
    reached = {script_path(check) for check in listed} & tests
    queue = [script_path(check) for check in listed]
    seen = set()
    while queue:
        rel = queue.pop()
        if rel in seen or not (Path(root) / rel).is_file():
            continue
        seen.add(rel)
        if Path(rel).name == Path(__file__).name:
            continue
        text = "\n".join(active_lines(Path(root) / rel))
        for name, pattern in patterns.items():
            if pattern.search(text):
                for hit in by_name[name]:
                    reached.add(hit)
                    queue.append(hit)
    return reached


def test_problems(root, script):
    tests = test_files(root)
    reached = reached_tests(root, script_checks(script), tests)
    errors = []
    for rel in sorted(tests - reached - set(UNLISTED_TESTS)):
        errors.append(f"{rel}: test file is neither listed in {Path(script).name} nor called by a listed check")
    for rel in UNLISTED_TESTS:
        if rel in reached or rel not in tests:
            errors.append(f"UNLISTED_TESTS entry {rel} no longer describes an unlisted test")
    return errors, len(tests & reached)


def main(argv):
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n\n")[0])
    default_script = ROOT / ".agents" / "check-all.sh"
    parser.add_argument("--script", default=str(default_script))
    parser.add_argument("--ci", default=str(ROOT / ".github" / "workflows" / "ci.yml"))
    parser.add_argument("--root", default=None, help="tree whose test files must be reached (default: this one, when --script is the default)")
    args = parser.parse_args(argv)
    script = args.script
    uses_default = Path(script).resolve() == default_script.resolve()
    root = args.root or (str(ROOT) if uses_default else None)
    errors, count = problems(script, args.ci)
    tests_reached = None
    if root:
        more, tests_reached = test_problems(root, script)
        errors += more
    for error in errors:
        print(f"FAIL: {error}", file=sys.stderr)
    if errors:
        return 1
    suffix = f"; {tests_reached} test files reached" if tests_reached is not None else ""
    print(f"suite lint: {count} checks, run by CI through {RUNNER_STEP}{suffix}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
