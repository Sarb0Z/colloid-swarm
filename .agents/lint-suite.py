"""Fail when `.github/workflows/ci.yml` does not run `check-all.sh`'s list through
the suite runner, or when a test file is reached by neither.

Usage: python3 .agents/lint-suite.py [--script PATH] [--ci PATH] [--root DIR]

The suite script is the list a session runs (`suite.sh` runs it as
`owed.suite`). CI gates a merge on the same list by running RUNNER_STEP, so
both apply the same quarantine and the two cannot drift. A listed check is a
command line naming a script under `.agents/`, `demo/` or `scripts/`, with at
most one argument. The workflow is read by indentation, job by job and step by
step, and a step runs every repository script its `run:` text names, whatever
the prefix (`bash`, `env X=1`, `$GITHUB_WORKSPACE/`) or arguments. The
workflow fails the lint when:

  - no step, or more than one, runs `.agents/check-all.sh`, or the one that
    does has a `run:` other than exactly RUNNER_STEP (an `|| true` or a pipe
    would hide its exit status);
  - the runner step, its job, or a CLEAN_STEP step after it carries
    `continue-on-error:` or `if:`; one step carries every check, so a masked
    step masks them all;
  - in the runner's job, a check step comes before ENVIRONMENT_STEP (which
    gives the job's later steps the environment suite.sh gives each check), or
    no ENVIRONMENT_STEP step precedes the runner;
  - in the runner's job, no CLEAN_STEP step follows the runner;
  - any step of any job runs a repository script other than the runner and
    the CI_ONLY steps, listed or not.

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

In the carrier (where export-scaffold.py sits beside the list), every listed
check must have a `depends` entry in check-schedule.json, the globs
run-checks.py selects it by. For an entry traced to its own files (neither
`**` nor `.agents/**` among its globs), every `$repo/<path>` its test file
names must fall under one of them; a path reached through another variable,
an import or a sourced file is not seen.

The tree check runs on the real tree when `--script` is the default
`check-all.sh`, and otherwise only on the tree named by `--root`.
"""
import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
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

# A path a check script names under the repository root it runs against:
# `$repo/<path>`, `${repo}/<path>` or `"$repo"/<path>`, cut at the first
# character that ends a literal path (a quote, a space, a glob or a variable).
REPO_PATH = re.compile(r"""(?:\$repo|\$\{repo\}|"\$repo")/([A-Za-z0-9._/-]+)""")
CHECKOUT_REPO = re.compile(r'''^repo="\$\(cd "\$\(dirname "\$\{BASH_SOURCE\[0\]\}"\)/\.\." && pwd\)"$''', re.M)
REPO_ASSIGNMENT = re.compile(r"^\s*(?:local\s+)?repo=", re.M)
CHECK = re.compile(r"^(?:python3\s+)?((?:\.agents|demo|scripts)/\S+(?:\s+[A-Za-z][\w-]*)?)\s*(?:$|\|)")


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


KEY = re.compile(r"^\s*(?:- )?([A-Za-z][\w-]*):")
# Keys that let a step or job fail without failing the workflow, or skip it.
MASKS = ("continue-on-error", "if")


# A repository script anywhere in a `run:` line, whatever runs it (`bash`, `env X=1`, a
# `$GITHUB_WORKSPACE/` prefix) and whatever follows it.
SCRIPT = re.compile(r"(?<![\w.-])((?:\.agents|demo|scripts)/[^\s'\"|;&()<>]+)")


@dataclass
class Step:
    scripts: list  # the repository scripts its `run:` names, in order
    run: str  # its `run:` text, a block's lines stripped and joined by newlines
    keys: set  # its own keys: `run`, `name`, `if`, ...


@dataclass
class Job:
    keys: set = field(default_factory=set)
    steps: list = field(default_factory=list)


def read_step(lines):
    """One step's scripts, `run:` text and keys, from its lines (the first one starts with `- `)."""
    run, keys, block, indent = [], set(), False, 0
    key_indent = len(lines[0]) - len(lines[0].lstrip()) + 2
    for line in lines:
        stripped = line.strip()
        if block:
            if stripped and len(line) - len(line.lstrip()) <= indent:
                block = False
            else:
                if stripped:
                    run.append(stripped)
                continue
        key = KEY.match(line)
        if key and (line is lines[0] or len(line) - len(line.lstrip()) == key_indent):
            keys.add(key.group(1))
        match = re.match(r"^(\s*)(?:- )?run:\s*(.*)$", line)
        if not match:
            continue
        if match.group(2) in ("|", ">", "|-", ">-"):
            block, indent = True, len(match.group(1))
        else:
            run.append(match.group(2).strip())
    scripts = [path for line in run if not line.startswith("#") for path in SCRIPT.findall(line)]
    return Step(scripts, "\n".join(run), keys)


def ci_jobs(path):
    """{job: Job} from the workflow's `jobs:` block, read by indentation."""
    jobs, job, step = {}, None, None
    in_jobs, job_indent, key_indent, steps_indent, dash_indent = False, None, None, None, None

    def close_step():
        nonlocal step
        if step is not None:
            jobs[job].steps.append(read_step(step))
            step = None

    def job_key(line, indent):
        nonlocal key_indent
        if key_indent is None:
            key_indent = indent
        key = KEY.match(line)
        if key and indent == key_indent:
            jobs[job].keys.add(key.group(1))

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
            job, key_indent, steps_indent, dash_indent = stripped.rstrip(":"), None, None, None
            jobs[job] = Job()
            continue
        if job is None:
            continue
        if steps_indent is None:
            job_key(line, indent)
            if stripped == "steps:":
                steps_indent = indent
            continue
        dash = stripped.startswith("- ")
        if indent < steps_indent or (indent == steps_indent and not dash):
            close_step()
            steps_indent = None
            job_key(line, indent)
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
    listed_by_path = {script_path(check): check for check in listed}
    errors = []
    for entry in CI_ONLY:
        if entry in listed_by_path:
            errors.append(f"CI_ONLY entry {entry}: listed in {Path(script).name}, but CI runs it beside the list")
    for job, spec in jobs.items():
        for step in spec.steps:
            for path in step.scripts:
                if path in listed_by_path:
                    errors.append(f"{listed_by_path[path]}: listed in {Path(script).name}, and {name} also runs it as a step of its own in job {job}")
                elif path != RUNNER and path not in CI_ONLY:
                    errors.append(f"{path}: {name} runs it as a step of its own in job {job}; list it in {Path(script).name} instead")
    runners = [(job, index, step) for job, spec in jobs.items() for index, step in enumerate(spec.steps)
               for path in step.scripts if path == RUNNER]
    if not runners:
        errors.append(f"no step of {name} runs {RUNNER_STEP}")
        return errors, len(listed)
    if len(runners) > 1:
        errors.append(f"{RUNNER}: {name} runs it in {len(runners)} steps; it must run once")
        return errors, len(listed)
    job, index, runner = runners[0]
    if runner.run != RUNNER_STEP:
        errors.append(f"{RUNNER}: {name} must run it as {RUNNER_STEP}, alone on its run: line, not {runner.run!r}")
    steps = jobs[job].steps
    cleans = [step for step in steps[index + 1:] if CLEAN_STEP in step.scripts]
    for place, keys in ([(f"the runner step of job {job}", runner.keys), (f"job {job}", jobs[job].keys)]
                        + [(f"the clean-tree step of job {job}", step.keys) for step in cleans]):
        for key in MASKS:
            if key in keys:
                errors.append(f"{place} in {name} carries {key}:, so a failing check could pass")
    first = next(step.scripts[0] for step in steps if step.scripts)
    if not any(ENVIRONMENT_STEP in step.scripts for step in steps[:index]):
        errors.append(f"job {job} of {name} runs {RUNNER_STEP} with no {ENVIRONMENT_STEP} step before it")
    elif first != ENVIRONMENT_STEP:
        errors.append(f"{first}: runs before {ENVIRONMENT_STEP} in job {job} of {name}, in the runner's own environment")
    if not cleans:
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


def schedule_problems(script):
    """In the carrier, every listed check needs a `depends` entry in the
    check-schedule.json beside the list, so a new check is mapped to what it
    reads when it is added. A satellite's own checks have none and always run."""
    folder = Path(script).resolve().parent
    if not (folder / "export-scaffold.py").exists():
        return []
    sys.path.insert(0, str(folder / "hooks" / "lib"))
    import owed
    import quarantine
    listed = quarantine.check_lines(Path(script).read_text(encoding="utf-8"))
    schedule = folder / "check-schedule.json"
    try:
        data = json.loads(schedule.read_text(encoding="utf-8"))
        depends, groups = data.get("depends", {}), data.get("groups", {})
    except (OSError, ValueError) as error:
        return [f"{schedule}: cannot be read as a schedule: {error}"]
    errors = [f"{line}: no depends entry in {schedule.name}; map it to the paths it reads"
              for line in listed if line not in depends]
    runner = importlib.util.spec_from_file_location("run_checks", folder / "run-checks.py")
    assert runner and runner.loader
    run_checks = importlib.util.module_from_spec(runner)
    runner.loader.exec_module(run_checks)
    for line in listed:
        globs = [g for raw in depends.get(line, []) for g in (groups.get(raw[1:], []) if raw.startswith("@") else [raw])]
        if not globs or "**" in globs or ".agents/**" in globs:
            continue
        test = folder.parent / script_path(line)
        if not test.is_file():
            continue
        text = test.read_text(encoding="utf-8", errors="replace")
        # Only a script whose $repo is the checkout it runs from, set once.
        if not CHECKOUT_REPO.search(text) or len(REPO_ASSIGNMENT.findall(text)) != 1:
            continue
        for path in sorted(set(REPO_PATH.findall(text))):
            path = path.rstrip("/")
            # A literal cut at a glob or a variable is a prefix: any glob under it covers it.
            covered = (path in run_checks.RUNS_EVERY_CHECK
                       or any(owed.glob_regex(g).match(path) or g.startswith(path) for g in globs))
            if path and not covered:
                errors.append(f"{line}: its test reads $repo/{path}, which no glob of its depends entry covers")
    return errors


def rebaseline_problems(script):
    """A `check_time.rebaseline` entry of the policy.json beside the list names a listed check,
    so a renamed or removed check does not leave a stale entry."""
    policy = Path(script).resolve().parent / "policy.json"
    try:
        entries = json.loads(policy.read_text(encoding="utf-8")).get("check_time", {}).get("rebaseline", {})
    except (OSError, ValueError, AttributeError):
        return []
    sys.path.insert(0, str(Path(script).resolve().parent / "hooks" / "lib"))
    import quarantine
    listed = quarantine.check_lines(Path(script).read_text(encoding="utf-8"))
    return [f"{policy}: check_time.rebaseline names {line!r}, which is not in {Path(script).name}"
            for line in entries if line not in listed]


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
    errors += schedule_problems(script)
    errors += rebaseline_problems(script)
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
