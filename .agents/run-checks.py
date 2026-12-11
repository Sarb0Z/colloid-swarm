#!/usr/bin/env python3
"""Run the checks listed in a check-all.sh, several at a time.

Usage: python3 .agents/run-checks.py PATH/TO/check-all.sh [-j JOBS] [--annotations]

`check-all.sh` execs this with its own path. The list is the heredoc between
`cat <<'LIST'` and `LIST`; the checkout is the folder above the script's.

`--annotations`, which only CI's check step passes, ends the run with GitHub
workflow commands for each failed, timed-out or missing check, each quarantined
failure and each quarantine entry not applied, and the `::notice` and
`::warning` lines the checks printed, and appends one table of all of them to
`$GITHUB_STEP_SUMMARY` (`lib/annotations.py`). Nothing reacts to
`GITHUB_ACTIONS`, so a nested run inside a check prints none of it.

Every check runs in this process's own process group, the group that the
controller's killpg, suite.sh's stop_checks and its watchdog already kill, so
the death of the group is every check's death. A single check, or every check
when the run is interrupted, is stopped by process tree. On an interrupt the
runner kills what is left of its group only when it leads that group, and then
spares what was in the group when it started and what descends from its parent
without passing through itself (its pipeline siblings and their children). The
residual, which a snapshot cannot tell apart: a member that appeared after the
start and was already orphaned to init is killed, whoever started it.

A closed standard output (`check-all.sh | head`) counts as an interrupt by
SIGPIPE: the checks stop, the table is written, and the runner dies of SIGPIPE.

The exits that stop every check: an exception that escapes the run, INT, TERM,
HUP, and a closed output. Two residuals. With `ps` unable to run, only the
check processes are signalled, so their children can outlive the runner outside
suite.sh; there is no group fallback. QUIT, USR1, USR2 and ALRM keep their
default action, which ends the runner at once, checks running and no table (a
terminal's Ctrl-\\ reaches the whole group).

Environment: COLLOID_CHECK_JOBS, COLLOID_CHECK_LIMIT (seconds, default 900),
COLLOID_CHECK_TABLE (where the table goes), COLLOID_CHECK_FAIL_FAST (`1`, which
suite.sh sets: the first failed, timed-out or missing check stops the running
checks and starts no more, so a pre-push run reports its first failure at once;
a workloop verify runs without it and names every failure), COLLOID_CHECK_SINCE
(a commit or tree, which suite.sh sets to the checkout's last passing tree:
only the checks a change since then can affect run, by `depends` in
check-schedule.json; a check it does not map always runs, and a change to a
RUNS_EVERY_CHECK file runs them all), and
COLLOID_CHECK_LOADAVG and
COLLOID_CHECK_CPUS, which stand in for the host's values in this runner's own
rows. None of them reaches a check.
"""
import argparse
import json
import math
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any, Callable

sys.path.insert(0, str(Path(__file__).resolve().parent / "hooks" / "lib"))
import quarantine
import tests_policy

SUMMARY = "Run the checks listed in a check-all.sh, several at a time."
CONTROL_VARIABLES = (
    "COLLOID_CHECK_TABLE",
    "COLLOID_CHECK_FAIL_FAST",
    "COLLOID_CHECK_SINCE",
    "COLLOID_CHECK_JOBS",
    "COLLOID_CHECK_LIMIT",
    "COLLOID_CHECK_LOADAVG",
    "COLLOID_CHECK_CPUS",
)
DEFAULT_LIMIT = 900.0
TAIL_LINES = 30
KEPT_TABLES = 50
MINIMUM_JOBS = 4
TERM_GRACE = 2.0
REAP_GRACE = 0.4
POLL = 0.05
LOG_PREFIX = "colloid-checks."
FAILED_OUTCOMES = ("failed", "timed out", "missing")
INTERRUPTS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)

INTEGER = re.compile(r"[0-9]+")
NUMBER = re.compile(r"[0-9]+(\.[0-9]+)?|\.[0-9]+")

# The signal that ends the run early: an interrupt, or SIGPIPE from a closed output.
stop_signal: int | None = None


class Refusal(Exception):
    """A value or a file the run cannot start from; the message says what to fix."""


def refuse(message: str) -> None:
    raise Refusal(message)


def request_stop(number: int) -> None:
    global stop_signal
    if stop_signal is None:
        stop_signal = number


def output_closed() -> None:
    """Point fd 1 at /dev/null and ask for a stop by SIGPIPE: nobody reads the output any more."""
    null = os.open(os.devnull, os.O_WRONLY)
    os.dup2(null, 1)
    os.close(null)
    request_stop(signal.SIGPIPE)


def say(text: str = "") -> None:
    """Print one line. A write that fails (EPIPE on a pipe, EIO on a closed terminal, anything else)
    means nobody reads the output, and counts as an interrupt. A non-blocking output whose reader is
    slow (EAGAIN) is waited for until it takes the rest. A character the output's encoding lacks is
    written escaped; the bytes go straight to fd 1, so a partial write is never lost."""
    pending = memoryview((text + "\n").encode(sys.stdout.encoding or "utf-8", "backslashreplace"))
    try:
        while pending:
            try:
                pending = pending[os.write(1, pending):]
            except BlockingIOError:
                select.select([], [1], [], POLL)
    except OSError:
        output_closed()


def watch_output() -> None:
    """A reader that went away between two lines (`check-all.sh | head`) shows as a hung-up pipe."""
    poller = select.poll()
    try:
        poller.register(1, select.POLLOUT)
        events = poller.poll(0)
    except (OSError, ValueError):
        return
    if any(event & (select.POLLHUP | select.POLLERR) for _, event in events):
        output_closed()


def positive_int(name: str, text: str) -> int:
    if not INTEGER.fullmatch(text) or int(text) < 1:
        refuse(f"{name} must be a positive integer, not {text!r}")
    return int(text)


def positive_number(name: str, text: str) -> float:
    if not NUMBER.fullmatch(text) or float(text) <= 0:
        refuse(f"{name} must be a positive number, not {text!r}")
    return float(text)


def choose_jobs(flag: str | None) -> tuple[int, str, float]:
    """The job count, where it came from, and the load: -j, COLLOID_CHECK_JOBS, then the load rule."""
    environment = os.environ
    from_flag = positive_int("-j", flag) if flag is not None else None
    jobs_text = environment.get("COLLOID_CHECK_JOBS")
    from_env = positive_int("COLLOID_CHECK_JOBS", jobs_text) if jobs_text is not None else None
    cpus_text = environment.get("COLLOID_CHECK_CPUS")
    cpus = positive_int("COLLOID_CHECK_CPUS", cpus_text) if cpus_text is not None else (os.cpu_count() or 1)
    load_text = environment.get("COLLOID_CHECK_LOADAVG")
    load = positive_number("COLLOID_CHECK_LOADAVG", load_text) if load_text is not None else os.getloadavg()[0]
    if from_flag is not None:
        return from_flag, "-j", load
    if from_env is not None:
        return from_env, "COLLOID_CHECK_JOBS", load
    if load <= cpus:
        return cpus, f"load rule: load {load:g} within {cpus} cpus", load
    return max(MINIMUM_JOBS, math.floor(cpus * cpus / load + 0.5)), f"load rule: load {load:g} over {cpus} cpus", load


def read_list(script: Path) -> list[str]:
    checks = quarantine.check_lines(script.read_text(encoding="utf-8"))
    if not checks:
        refuse(f"{script} lists no check")
    return checks


def script_of(check: str) -> str:
    return check.removeprefix("python3 ").split()[0]


def read_quarantine(root: Path, checks: list[str]) -> tuple[dict[str, Any], list[str]]:
    """The check lines the policy's quarantine entries cover today, by line, and one printed
    notice per entry not applied. An entry counts only for a sanctioned check, so each one that
    does not is named and its check gates as usual."""
    try:
        entries = quarantine.entries(str(root))
    except tests_policy.Unreadable as error:
        notice = f"quarantine is not applied: {error}"
        say(notice)
        return {}, [notice]
    today = date.today()
    covered: dict[str, Any] = {}
    notices: list[str] = []
    for entry in entries:
        if not entry.sanctioned:
            notices.append(f"quarantine ignored: {entry.path} is not sanctioned")
        elif entry.expires is None:
            notices.append(f"quarantine ignored: {entry.path} has no valid expires date (YYYY-MM-DD)")
        elif entry.expired(today):
            notices.append(f"quarantine expired {entry.expires_text}: {entry.path} gates the suite again")
        else:
            for line in checks:
                if quarantine.line_path(str(root), line) == entry.path:
                    covered.setdefault(line, entry)
    for notice in notices:
        say(notice)
    return covered, notices


def read_schedule(path: Path, checks: list[str], carrier: bool) -> tuple[set[str], dict[str, list[str]]]:
    """The checks that run alone, and each mapped check's path globs, from the
    schedule file beside the list. `depends` maps a check line to globs; a glob
    `@name` stands for the list `groups.name`. A check with no entry always runs."""
    if not path.exists():
        say(f"no {path.name}: no check runs alone, and every check runs")
        return set(), {}
    serial: list[str] = []
    depends: dict[str, list[str]] = {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        serial = data["serial"]
        if not isinstance(serial, list) or not all(isinstance(name, str) for name in serial):
            raise TypeError("serial must be a list of check lines")
        groups = data.get("groups", {})
        if not isinstance(groups, dict) or not all(
                isinstance(globs, list) and all(isinstance(g, str) for g in globs) for globs in groups.values()):
            raise TypeError("groups must map names to lists of globs")
        raw = data.get("depends", {})
        if not isinstance(raw, dict):
            raise TypeError("depends must map check lines to lists of globs")
        for line, globs in raw.items():
            if not isinstance(globs, list) or not globs or not all(isinstance(g, str) for g in globs):
                raise TypeError(f"depends[{line!r}] must be a non-empty list of globs")
            expanded: list[str] = []
            for glob in globs:
                if glob.startswith("@"):
                    if glob[1:] not in groups:
                        raise KeyError(f"depends[{line!r}] names group {glob}, which groups does not define")
                    expanded += groups[glob[1:]]
                else:
                    expanded.append(glob)
            depends[line] = expanded
    except (ValueError, KeyError, TypeError) as error:
        refuse(f"{path} does not parse as a schedule: {error!r}")
    unknown = [name for name in serial + list(depends) if name not in checks]
    if unknown and carrier:
        refuse(f"{path} names checks the list does not carry: {', '.join(unknown)}")
    return {name for name in serial if name in checks}, {k: v for k, v in depends.items() if k in checks}


# A change to the runner, its list, its schedule or the suite's own setup can
# change any check's result, so it runs them all.
RUNS_EVERY_CHECK = (
    ".agents/check-all.sh",
    ".agents/check-schedule.json",
    ".agents/run-checks.py",
    ".agents/suite.sh",
    ".agents/check-env.sh",
    ".agents/policy.json",
    ".agents/hooks/lib/quarantine.py",
    ".agents/hooks/lib/tests_policy.py",
    ".agents/hooks/lib/owed.py",
    ".agents/hooks/lib/config.py",
)


def changed_paths(root: Path, since: str, work_tree: Callable[[str], str]) -> list[str] | None:
    """The paths whose content differs between `since` (a commit or tree) and
    the work tree, tracked and untracked unignored files alike; None when git
    cannot resolve `since`. `work_tree` hashes the work tree (`owed.tree`)."""
    resolved = subprocess.run(["git", "-C", str(root), "rev-parse", "-q", "--verify", f"{since}^{{tree}}"],
                              capture_output=True, text=True)
    if resolved.returncode:
        return None
    current = work_tree(str(root))
    out = subprocess.run(["git", "-C", str(root), "diff-tree", "-r", "-z", "--name-only", "--no-renames",
                          resolved.stdout.strip(), current], capture_output=True, text=True, check=True).stdout
    return [path for path in out.split("\0") if path]


def select_checks(checks: list[str], depends: dict[str, list[str]], changed: list[str],
                  glob_regex: Callable[[str], re.Pattern[str]]) -> list[str]:
    """The checks a change to `changed` can affect: every one when a path in
    RUNS_EVERY_CHECK changed, else each unmapped check and each mapped one
    whose globs match a changed path (`glob_regex` is `owed.glob_regex`)."""
    if any(path in RUNS_EVERY_CHECK for path in changed):
        return checks
    chosen = []
    for line in checks:
        globs = depends.get(line)
        if globs is None:
            chosen.append(line)
            continue
        either = re.compile("|".join(f"(?:{glob_regex(g).pattern})" for g in globs))
        if any(either.match(path) for path in changed):
            chosen.append(line)
    return chosen


def selection(root: Path, since: str, checks: list[str], depends: dict[str, list[str]]) -> list[str]:
    """The checks to run for COLLOID_CHECK_SINCE, with one `selection:` line
    saying why. Every check runs when the base cannot be read, the selection
    fails, or it picks none, so a run never records a pass on zero checks."""
    try:
        # owed.py is loaded only here, so a run with no selection needs
        # nothing beyond the quarantine readers.
        import owed
        changed = changed_paths(root, since, owed.tree)
        if changed is None:
            say(f"selection: git cannot resolve COLLOID_CHECK_SINCE {since!r}; every check runs")
            return checks
        chosen = select_checks(checks, depends, changed, owed.glob_regex)
    except (ImportError, RuntimeError, subprocess.CalledProcessError, re.error) as error:
        say(f"selection: failed ({error}); every check runs")
        return checks
    if not chosen:
        say(f"selection: no check matches the {len(changed)} changed path(s) since {since[:12]}; every check runs")
        return checks
    say(f"selection: {len(chosen)} of {len(checks)} checks for {len(changed)} changed path(s) "
        f"since {since[:12]}; {len(checks) - len(chosen)} skipped")
    return chosen


def snapshot() -> list[tuple[int, int, int]] | None:
    """(pid, ppid, pgid) of every process, or None when ps fails."""
    try:
        out = subprocess.run(["ps", "-axo", "pid=,ppid=,pgid="], capture_output=True, text=True, check=True).stdout
        rows = []
        for line in out.splitlines():
            if line.strip():
                pid, ppid, pgid = (int(field) for field in line.split())
                rows.append((pid, ppid, pgid))
        return rows
    except (OSError, subprocess.CalledProcessError, ValueError):
        return None


def descendants(rows: list[tuple[int, int, int]], roots: set[int] | list[int]) -> set[int]:
    children: dict[int, list[int]] = {}
    for pid, ppid, _ in rows:
        children.setdefault(ppid, []).append(pid)
    found: set[int] = set()
    queue = list(roots)
    while queue:
        for child in children.get(queue.pop(), []):
            if child not in found:
                found.add(child)
                queue.append(child)
    return found


def send(pid: int, number: int) -> None:
    try:
        os.kill(pid, number)
    except (ProcessLookupError, PermissionError):
        pass


def alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def default_interrupts() -> None:
    """Runs in each check's process before exec: a check starts with INT and QUIT at their defaults."""
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGQUIT, signal.SIG_DFL)


class Check:
    def __init__(self, index: int, line: str, log: Path) -> None:
        self.index = index
        self.line = line
        self.log = log
        self.outcome = "queued"
        self.started = False
        self.start = 0.0
        self.end = 0.0
        self.cpu: float | None = None
        self.process: subprocess.Popen[bytes] | None = None
        self.pid = 0
        self.home: Path | None = None
        self.reaped = False
        self.returncode = 0

    def reap(self) -> bool:
        """Collect the exit status and the CPU of the check and its waited-for descendants."""
        if self.reaped:
            return True
        pid, status, usage = os.wait4(self.pid, os.WNOHANG)
        if pid == 0:
            return False
        self.reaped = True
        returncode = os.waitstatus_to_exitcode(status)
        if self.process is not None:
            self.process.returncode = returncode
        self.returncode = returncode
        self.cpu = usage.ru_utime + usage.ru_stime
        return True


def stop_trees(checks: list[Check]) -> None:
    """TERM every check and its descendants, give them TERM_GRACE, then KILL what is left."""
    running = [check for check in checks if not check.reaped]
    roots = [check.pid for check in running]
    rows = snapshot()
    first = set(roots) | (descendants(rows, roots) if rows else set())
    for pid in first:
        send(pid, signal.SIGTERM)
    deadline = time.monotonic() + TERM_GRACE
    while time.monotonic() < deadline:
        for check in running:
            check.reap()
        others = [pid for pid in first if pid not in roots and alive(pid)]
        if all(check.reaped for check in running) and not others:
            return
        time.sleep(0.02)
    for check in running:
        check.reap()
    rows = snapshot()
    reaped = {check.pid for check in running if check.reaped}
    survivors = first - reaped
    kill = {pid for pid in survivors if alive(pid)}
    if rows:
        kill |= descendants(rows, survivors)
    for pid in kill:
        send(pid, signal.SIGKILL)
    deadline = time.monotonic() + REAP_GRACE
    while time.monotonic() < deadline and not all(check.reaped for check in running):
        for check in running:
            check.reap()
        time.sleep(0.02)


def group_members() -> set[int]:
    """The processes of this runner's group, other than itself."""
    rows = snapshot() or []
    me, group = os.getpid(), os.getpgrp()
    return {pid for pid, _, pgid in rows if pgid == group and pid != me}


def kill_group_leftovers(spared: set[int], parent: int) -> None:
    """On an interrupt, a runner that leads its group kills what is left of it, except what was in
    the group when it started and what descends from its parent without passing through itself
    (its pipeline siblings and their children). The descent is read from one snapshot at stop time.

    The residual: a member that was not there at the start and whose parent chain ended at init
    before the stop is killed, whoever started it, because a snapshot cannot tell it from a check's
    orphan. A runner whose parent is init spares nothing by descent, for every chain ends there."""
    rows = snapshot()
    if rows is None:
        return
    me, group = os.getpid(), os.getpgrp()
    parents = {pid: ppid for pid, ppid, _ in rows}

    def descends_from_parent(pid: int) -> bool:
        seen: set[int] = set()
        while pid not in seen and pid > 1:
            seen.add(pid)
            pid = parents.get(pid, 0)
            if pid == me:
                return False
            if pid == parent:
                return parent > 1
        return False

    for pid, _, pgid in rows:
        if pgid == group and pid != me and pid not in spared and not descends_from_parent(pid):
            send(pid, signal.SIGKILL)


def sweep_logs(parent: Path) -> None:
    """Remove log folders whose runner is gone; a lookup that fails any other way keeps the folder."""
    for old in parent.glob(f"{LOG_PREFIX}*"):
        maker = old.name[len(LOG_PREFIX):].split(".")[0]
        if not maker.isdigit():
            continue
        try:
            os.kill(int(maker), 0)
        except ProcessLookupError:
            shutil.rmtree(old, ignore_errors=True)
        except PermissionError:
            pass


def apply_settings(environment: dict[str, str], settings: str) -> None:
    """Apply check-env.sh's `unset NAME` and `NAME=VALUE` lines."""
    for setting in settings.splitlines():
        if setting.startswith("unset "):
            environment.pop(setting[len("unset "):], None)
        elif "=" in setting:
            name, value = setting.split("=", 1)
            environment[name] = value


def tail(path: Path) -> list[str]:
    with open(path, "rb") as handle:
        handle.seek(0, os.SEEK_END)
        handle.seek(max(0, handle.tell() - 65536))
        lines = handle.read().decode("utf-8", "replace").splitlines()
    return lines[-TAIL_LINES:]


def write_table(path: str | Path, rows: list[Check], load: float) -> None:
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    scratch = path.with_name(f".{path.name}.{os.getpid()}.tmp")

    def cell(value: float | None) -> str:
        return "" if value is None else f"{value:.2f}"

    lines = ["check\toutcome\tstart_s\tend_s\telapsed_s\tcpu_s\tload"]
    for check in rows:
        begin = check.start if check.started else None
        end = check.end if check.started else None
        elapsed = check.end - check.start if check.started else None
        lines.append("\t".join([check.line, check.outcome, cell(begin), cell(end), cell(elapsed), cell(check.cpu), f"{load:g}"]))
    scratch.write_text("\n".join(lines) + "\n", encoding="utf-8")
    os.replace(scratch, path)


def keep_newest(folder: Path) -> None:
    tables = sorted(folder.glob("*.tsv"), key=lambda p: (p.stat().st_mtime, p.name), reverse=True)
    for old in tables[KEPT_TABLES:]:
        old.unlink(missing_ok=True)


class Run:
    def __init__(self, script: Path, jobs: int, limit: float, helper: Path | None, carrier: bool,
                 serial: set[str], checks: list[str], load: float, spared: set[int], parent: int,
                 quarantined: dict[str, Any], fail_fast: bool) -> None:
        self.root = script.resolve().parent.parent
        self.quarantined = quarantined
        self.fail_fast = fail_fast
        self.first_failure: Check | None = None
        self.jobs, self.limit, self.helper, self.carrier = jobs, limit, helper, carrier
        self.serial = serial
        self.load = load
        self.spared, self.parent = spared, parent
        self.began = time.monotonic()
        self.running: list[Check] = []
        self.logs = Path(tempfile.mkdtemp(prefix=f"{LOG_PREFIX}{os.getpid()}.")).resolve()
        self.checks = [Check(i, line, self.logs / f"{i:03d}.log") for i, line in enumerate(checks, 1)]
        self.environment = {k: v for k, v in os.environ.items() if k not in CONTROL_VARIABLES}
        self.base_home: str | None = None

    def prepare(self) -> None:
        """Run check-env.sh once: the checks' shared settings and one clone of the Playwright browsers."""
        if self.helper is None:
            return
        base = self.logs / "env" / "base"
        done = subprocess.run([str(self.helper), "print", str(base)], capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if done.returncode != 0:
            refuse(f"{self.helper.name} print failed: {(done.stderr or done.stdout).strip()}")
        apply_settings(self.environment, done.stdout)
        self.base_home = self.environment["HOME"]

    def check_environment(self, check: Check) -> dict[str, str]:
        """A check's own small HOME, where each setting that pointed into the shared home points into it,
        and the Playwright folder is a link to the run's one clone."""
        if self.base_home is None:
            return dict(self.environment)
        base = self.base_home
        home = self.logs / "env" / f"{check.index:03d}"
        check.home = home
        for folder in (".claude", ".codex"):
            (home / folder).mkdir(parents=True)
        shutil.copy(Path(base) / ".gitconfig", home / ".gitconfig")
        environment = {}
        for name, value in self.environment.items():
            if value == base or value.startswith(base + "/"):
                value = str(home) + value[len(base):]
            environment[name] = value
        shared = self.environment.get("PLAYWRIGHT_BROWSERS_PATH", "")
        if shared.startswith(base + "/"):
            link = Path(environment["PLAYWRIGHT_BROWSERS_PATH"])
            link.parent.mkdir(parents=True, exist_ok=True)
            link.symlink_to(shared)
        return environment

    def now(self) -> float:
        return time.monotonic() - self.began

    def on_signal(self, number: int, _frame: object) -> None:
        request_stop(number)

    def launch(self, check: Check) -> None:
        check.started = True
        check.start = check.end = self.now()
        say(f"== {check.line}")
        environment = self.check_environment(check)
        with open(check.log, "wb") as log:
            check.process = subprocess.Popen(
                ["bash", "-c", check.line], cwd=self.root, env=environment,
                stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                preexec_fn=default_interrupts,
            )
        check.pid = check.process.pid
        self.running.append(check)

    def finish(self, check: Check, outcome: str) -> None:
        entry = self.quarantined.get(check.line)
        held = entry is not None and outcome in ("passed", "failed", "timed out")
        if held:
            outcome = "quarantined pass" if outcome == "passed" else "quarantined fail"
        check.outcome = outcome
        check.end = self.now()
        if outcome in FAILED_OUTCOMES and self.first_failure is None:
            self.first_failure = check
        if check.home is not None:
            shutil.rmtree(check.home, ignore_errors=True)
        say(f"   {outcome} {check.end - check.start:.1f}s {check.line}")
        if held:
            say(f"   quarantined {entry.path} (until {entry.expires_text}): {outcome.split()[1]}")
        if outcome in FAILED_OUTCOMES or outcome == "quarantined fail":
            say(f"   --- last {TAIL_LINES} lines of {check.line}:")
            for line in tail(check.log):
                say(f"   | {line}")

    def outcome_of(self, check: Check) -> str:
        """A check reaped after a stop was requested that died of a signal, or exited 128 plus a
        signal number, was stopped by the interrupt, not failed; one reaped before it keeps its outcome.
        Only INT, TERM and HUP reclassify: a closed output leaves a real failure failed."""
        if check.returncode == 0:
            return "passed"
        if stop_signal in INTERRUPTS and (check.returncode < 0 or check.returncode >= 128):
            return "stopped"
        return "failed"

    def poll(self, limits: bool = True) -> None:
        over = []
        for check in list(self.running):
            if check.reap():
                self.running.remove(check)
                self.finish(check, self.outcome_of(check))
            elif limits and self.now() - check.start > self.limit:
                over.append(check)
        if over:
            stop_trees(over)  # one stop pass for every check over its limit
            for check in over:
                self.running.remove(check)
                self.finish(check, "timed out")
                say(f"   {check.line} was stopped after {self.limit:g} s")

    def halted(self) -> bool:
        """Fail-fast and a check has failed: start nothing more."""
        return self.fail_fast and self.first_failure is not None

    def drain(self, queue: list[Check], width: int) -> None:
        while (queue or self.running) and stop_signal is None and not self.halted():
            while queue and len(self.running) < width and stop_signal is None and not self.halted():
                self.launch(queue.pop(0))
            time.sleep(POLL)
            watch_output()
            self.poll(limits=stop_signal is None)

    def absent(self) -> None:
        for check in self.checks:
            if os.path.exists(self.root / script_of(check.line)):
                continue
            check.started = True
            check.start = check.end = self.now()
            if self.carrier:
                # The carrier lists only what it ships, so a missing script there is a defect;
                # a repository that pruned a skill or a subsystem skips it.
                say(f"== {check.line} (listed but missing)")
                check.outcome = "missing"
                if self.first_failure is None:
                    self.first_failure = check
            else:
                say(f"== {check.line} (absent here, skipped)")
                check.outcome = "skipped"

    def execute(self) -> None:
        self.absent()
        todo = [c for c in self.checks if c.outcome == "queued"]
        parallel = [c for c in todo if c.line not in self.serial]
        alone = [c for c in todo if c.line in self.serial]
        self.drain(parallel, self.jobs)
        self.drain(alone, 1)
        if stop_signal is not None:
            self.stop_all()
        elif self.halted():
            self.stop_at_failure()

    def stop_running(self, headline: Callable[[int], str]) -> None:
        """Stop every running check in one pass of at most 2.5 s. A check that already exited
        keeps its real outcome, so no limit check here; `headline` gets the number still running."""
        self.poll(limits=False)
        say(headline(len(self.running)))
        for check in self.running:
            say(f"   running: {check.line}")
        stop_trees(self.running)
        for check in self.running:
            check.outcome, check.end = "stopped", self.now()
        self.running = []

    def stop_at_failure(self) -> None:
        """Fail-fast: stop the checks still running; the ones never started stay queued."""
        first = self.first_failure
        assert first is not None
        waiting = sum(1 for c in self.checks if c.outcome == "queued" and c not in self.running)
        self.stop_running(lambda running: f"fail-fast: {first.line} {first.outcome}; stopping "
                                          f"{running} running check(s), {waiting} not started")

    def stop_all(self) -> None:
        self.stop_running(lambda running: f"interrupted by signal {stop_signal}; stopping {running} running check(s)")
        if os.getpgrp() == os.getpid():
            kill_group_leftovers(self.spared, self.parent)

    def abort(self) -> None:
        """An exception escaped the run: stop every check at once, as an interrupt would. A check
        that had already exited keeps its real outcome, recorded before the stop, so a failure
        still prints its FAILED: line. The exits this covers are in the module's docstring."""
        for check in self.running:
            if check.reap():
                check.outcome, check.end = self.outcome_of(check), self.now()
        self.running = [check for check in self.running if not check.reaped]
        request_stop(signal.SIGTERM)
        stop_trees(self.running)
        for check in self.running:
            check.outcome, check.end = "stopped", self.now()
        self.running = []
        if os.getpgrp() == os.getpid():
            kill_group_leftovers(self.spared, self.parent)

    def failed(self) -> list[Check]:
        return [c for c in self.checks if c.outcome in FAILED_OUTCOMES]

    def report(self) -> None:
        counted = [c for c in self.checks if c.outcome in ("passed", "failed", "timed out", "quarantined pass", "quarantined fail")]
        say("ten slowest:")
        for check in sorted(counted, key=lambda c: c.end - c.start, reverse=True)[:10]:
            say(f"  {check.end - check.start:7.1f}s  {check.line}")
        say(f"elapsed total: {self.now():.1f}s")

    def failed_lines(self) -> None:
        say(f"logs kept in {self.logs}")
        for check in self.failed():
            reason = {"timed out": " (timed out)", "missing": " (listed but missing)"}.get(check.outcome, "")
            say(f"FAILED: {check.line}{reason}")

    def clean(self, keep_logs: bool) -> None:
        shutil.rmtree(self.logs / "env", ignore_errors=True)
        if not keep_logs:
            shutil.rmtree(self.logs, ignore_errors=True)


def store_table(run: Run, root: Path) -> None:
    """Write the run's one table; a table that cannot be written is one line on stderr, not a crash."""
    table = os.environ.get("COLLOID_CHECK_TABLE")
    default_table = table is None
    if table is None:
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        table = str(root / ".agents" / ".readout" / "suite-times" / f"{stamp}-{os.getpid()}.tsv")
    try:
        write_table(table, run.checks, run.load)
    except OSError as error:
        print(f"run-checks.py: cannot write the table {table}: {error}", file=sys.stderr)
        return
    say(f"table: {table}")
    if default_table:
        try:
            keep_newest(Path(table).parent)
        except OSError as error:
            print(f"run-checks.py: the table is written, but old tables were not pruned: {error}", file=sys.stderr)


def annotate(run: Run, notices: list[str]) -> None:
    """Print the run's GitHub annotations and append its step summary, for `--annotations`."""
    # Imported here, so the fixture runners of this file's own tests, which copy it without lib/,
    # keep running it without the flag.
    sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
    import annotations

    notes = [annotations.failure(check.line, check.outcome) for check in run.failed()]
    for check in run.checks:
        if check.outcome == "quarantined fail":
            entry = run.quarantined[check.line]
            notes.append(annotations.quarantined(entry.path, entry.expires_text))
    notes += [annotations.quarantine_notice(notice) for notice in notices]
    for check in run.checks:
        if check.process is not None and check.log.exists():
            with open(check.log, encoding="utf-8", errors="replace") as log:
                notes += annotations.forwarded(check.line, log)
    for line in annotations.capped(notes):
        say(line)
    target = os.environ.get("GITHUB_STEP_SUMMARY")
    if target:
        try:
            with open(target, "a", encoding="utf-8") as stream:
                stream.write(annotations.summary(notes))
        except OSError as error:
            print(f"run-checks.py: cannot append the step summary to {target}: {error}", file=sys.stderr)


def die_of(number: int) -> int:
    """End this process by the signal's default action."""
    signal.signal(number, signal.SIG_DFL)
    os.kill(os.getpid(), number)
    time.sleep(5)  # the default action ends this process first
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(prog="run-checks.py", description=SUMMARY)
    parser.add_argument("script", help="the check-all.sh whose list to run")
    parser.add_argument("-j", "--jobs", help="checks to run at once")
    parser.add_argument("--annotations", action="store_true",
                        help="end with GitHub workflow commands and a $GITHUB_STEP_SUMMARY table (CI's check step)")
    args = parser.parse_args()
    script = Path(args.script).resolve()
    here = Path(__file__).resolve().parent
    spared, parent = group_members(), os.getppid()
    try:
        jobs, source, load = choose_jobs(args.jobs)
        limit_text = os.environ.get("COLLOID_CHECK_LIMIT")
        limit = positive_number("COLLOID_CHECK_LIMIT", limit_text) if limit_text is not None else DEFAULT_LIMIT
        checks = read_list(script)
        root = script.parent.parent
        carrier = (root / ".agents" / "export-scaffold.py").exists()
        helper: Path | None = here / "check-env.sh"
        if not helper.exists():
            if carrier:
                refuse(f"{helper} is missing; every check needs its environment")
            say(f"no {helper.name} beside the runner: checks run in the caller's environment")
            helper = None
        serial, depends = read_schedule(script.parent / "check-schedule.json", checks, carrier)
        quarantined, notices = read_quarantine(root, checks)
        fail_fast_text = os.environ.get("COLLOID_CHECK_FAIL_FAST", "")
        if fail_fast_text not in ("", "0", "1"):
            refuse(f"COLLOID_CHECK_FAIL_FAST must be 1 or 0, not {fail_fast_text!r}")
        fail_fast = fail_fast_text == "1"
        since = os.environ.get("COLLOID_CHECK_SINCE", "")
        if since:
            checks = selection(root, since, checks, depends)
            serial &= set(checks)
    except (Refusal, OSError) as error:
        print(f"run-checks.py: {error}", file=sys.stderr)
        return 2
    os.chdir(root)
    run = Run(script, jobs, limit, helper, carrier, serial, checks, load, spared, parent, quarantined,
              fail_fast)
    try:
        run.prepare()
    except Refusal as error:
        run.clean(keep_logs=False)
        print(f"run-checks.py: {error}", file=sys.stderr)
        return 2
    sweep_logs(run.logs.parent)
    # A signal ignored at start (nohup, `&` from a script) stays ignored.
    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        if signal.getsignal(number) != signal.SIG_IGN:
            signal.signal(number, run.on_signal)
    say(f"jobs: {jobs} ({source}); {len(serial)} check(s) run alone; limit {limit:g} s"
        + ("; stops at the first failure" if fail_fast else ""))
    try:
        run.execute()
    except BaseException:
        run.abort()
        store_table(run, root)
        run.failed_lines()
        run.clean(keep_logs=True)
        raise
    store_table(run, root)
    if stop_signal is not None:
        # An interrupt keeps the logs of checks that had already failed, and names them.
        if run.failed():
            run.failed_lines()
        if args.annotations:
            annotate(run, notices)
        run.clean(keep_logs=bool(run.failed()))
        return die_of(stop_signal)
    run.report()
    failed = run.failed()
    if failed:
        run.failed_lines()
    else:
        say("all checks passed")
    if args.annotations:
        annotate(run, notices)
    run.clean(keep_logs=bool(failed))
    if stop_signal is not None:
        return die_of(stop_signal)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
