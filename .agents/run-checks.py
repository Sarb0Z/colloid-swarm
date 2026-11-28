#!/usr/bin/env python3
"""Run the checks listed in a check-all.sh, several at a time.

Usage: python3 .agents/run-checks.py PATH/TO/check-all.sh [-j JOBS]

`check-all.sh` execs this with its own path. The list is the heredoc between
`cat <<'LIST'` and `LIST`; the checkout is the folder above the script's.

Every check runs in this process's own process group, the group that the
controller's killpg, suite.sh's stop_checks and its watchdog already kill, so
the death of the group is every check's death. A single check, or every check
when the run is interrupted, is stopped by process tree.

Environment: COLLOID_CHECK_JOBS, COLLOID_CHECK_LIMIT (seconds, default 900),
COLLOID_CHECK_TABLE (where the table goes), and COLLOID_CHECK_LOADAVG and
COLLOID_CHECK_CPUS, which stand in for the host's values in this runner's own
rows. None of them reaches a check.
"""
import argparse
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

CONTROL_VARIABLES = (
    "COLLOID_CHECK_TABLE",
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

INTEGER = re.compile(r"[0-9]+")
NUMBER = re.compile(r"[0-9]+(\.[0-9]+)?|\.[0-9]+")


class Refusal(Exception):
    """A value or a file the run cannot start from; the message says what to fix."""


def refuse(message):
    raise Refusal(message)


def positive_int(name, text):
    if not INTEGER.fullmatch(text) or int(text) < 1:
        refuse(f"{name} must be a positive integer, not {text!r}")
    return int(text)


def positive_number(name, text):
    if not NUMBER.fullmatch(text) or float(text) <= 0:
        refuse(f"{name} must be a positive number, not {text!r}")
    return float(text)


def choose_jobs(flag):
    """The job count and where it came from: -j, COLLOID_CHECK_JOBS, then the load rule."""
    environment = os.environ
    from_flag = positive_int("-j", flag) if flag is not None else None
    from_env = environment.get("COLLOID_CHECK_JOBS")
    from_env = positive_int("COLLOID_CHECK_JOBS", from_env) if from_env is not None else None
    cpus = environment.get("COLLOID_CHECK_CPUS")
    cpus = positive_int("COLLOID_CHECK_CPUS", cpus) if cpus is not None else (os.cpu_count() or 1)
    load = environment.get("COLLOID_CHECK_LOADAVG")
    load = positive_number("COLLOID_CHECK_LOADAVG", load) if load is not None else os.getloadavg()[0]
    if from_flag is not None:
        return from_flag, "-j", load
    if from_env is not None:
        return from_env, "COLLOID_CHECK_JOBS", load
    if load <= cpus:
        return cpus, f"load rule: load {load:g} within {cpus} cpus", load
    return max(MINIMUM_JOBS, math.floor(cpus * cpus / load + 0.5)), f"load rule: load {load:g} over {cpus} cpus", load


def read_list(script):
    inside, checks = False, []
    for line in Path(script).read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped == "cat <<'LIST'":
            inside = True
        elif stripped == "LIST":
            inside = False
        elif inside and stripped and not stripped.startswith("#"):
            checks.append(stripped)
    if not checks:
        refuse(f"{script} lists no check")
    return checks


def script_of(check):
    return check.removeprefix("python3 ").split()[0]


def read_serial(path, checks, carrier):
    """The checks that run alone, from the schedule file beside the list."""
    if not path.exists():
        print(f"no {path.name}: no check runs alone")
        return set()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        serial = data["serial"]
        if not isinstance(serial, list) or not all(isinstance(name, str) for name in serial):
            raise TypeError("serial must be a list of check lines")
    except (ValueError, KeyError, TypeError) as error:
        refuse(f"{path} does not parse as a schedule: {error!r}")
    unknown = [name for name in serial if name not in checks]
    if unknown and carrier:
        refuse(f"{path} names checks the list does not carry: {', '.join(unknown)}")
    return {name for name in serial if name in checks}


def snapshot():
    """(pid, ppid, pgid) of every process, or None when ps fails."""
    try:
        out = subprocess.run(["ps", "-axo", "pid=,ppid=,pgid="], capture_output=True, text=True, check=True).stdout
        return [tuple(int(field) for field in line.split()) for line in out.splitlines() if line.strip()]
    except (OSError, subprocess.CalledProcessError, ValueError):
        return None


def descendants(rows, roots):
    children = {}
    for pid, ppid, _ in rows:
        children.setdefault(ppid, []).append(pid)
    found, queue = set(), list(roots)
    while queue:
        for child in children.get(queue.pop(), []):
            if child not in found:
                found.add(child)
                queue.append(child)
    return found


def send(pid, number):
    try:
        os.kill(pid, number)
    except ProcessLookupError:
        pass


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


class Check:
    def __init__(self, index, line):
        self.index = index
        self.line = line
        self.outcome = "queued"
        self.start = self.end = None
        self.cpu = None
        self.process = None
        self.log = None
        self.home = None
        self.reaped = False

    def reap(self, block=False):
        """Collect the exit status and the CPU of the check and its waited-for descendants."""
        if self.reaped:
            return True
        pid, status, usage = os.wait4(self.process.pid, 0 if block else os.WNOHANG)
        if pid == 0:
            return False
        self.reaped = True
        self.process.returncode = os.waitstatus_to_exitcode(status)
        self.cpu = usage.ru_utime + usage.ru_stime
        return True


def stop_trees(checks):
    """TERM every check and its descendants, give them TERM_GRACE, then KILL what is left."""
    running = [check for check in checks if not check.reaped]
    roots = [check.process.pid for check in running]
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
    survivors = {pid for pid in first if not any(check.process.pid == pid and check.reaped for check in running)}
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


def kill_group_but_self():
    """Used on an interrupt by a runner that leads its group: nothing else of that group lives on."""
    rows = snapshot()
    if rows is None:
        return
    me, group = os.getpid(), os.getpgrp()
    for pid, _, pgid in rows:
        if pgid == group and pid != me:
            send(pid, signal.SIGKILL)


def sweep_logs(parent):
    """Remove log folders whose runner is gone; a lookup that fails any other way keeps the folder."""
    for old in Path(parent).glob(f"{LOG_PREFIX}*"):
        maker = old.name[len(LOG_PREFIX):].split(".")[0]
        if not maker.isdigit():
            continue
        try:
            os.kill(int(maker), 0)
        except ProcessLookupError:
            shutil.rmtree(old, ignore_errors=True)
        except PermissionError:
            pass


def check_environment(helper, home):
    """The environment one check runs in, from check-env.sh, or None when it fails."""
    environment = {k: v for k, v in os.environ.items() if k not in CONTROL_VARIABLES}
    if helper is None:
        return environment, ""
    done = subprocess.run([str(helper), "print", str(home)], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if done.returncode != 0:
        return None, done.stderr or done.stdout
    for setting in done.stdout.splitlines():
        if setting.startswith("unset "):
            environment.pop(setting[len("unset "):], None)
        elif "=" in setting:
            name, value = setting.split("=", 1)
            environment[name] = value
    return environment, ""


def tail(path):
    with open(path, "rb") as handle:
        handle.seek(0, os.SEEK_END)
        handle.seek(max(0, handle.tell() - 65536))
        lines = handle.read().decode("utf-8", "replace").splitlines()
    return lines[-TAIL_LINES:]


def write_table(path, rows, load):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    scratch = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    lines = ["check\toutcome\tstart_s\tend_s\telapsed_s\tcpu_s\tload"]
    for check in rows:
        def cell(value):
            return "" if value is None else f"{value:.2f}"
        elapsed = None if check.start is None or check.end is None else check.end - check.start
        lines.append("\t".join([check.line, check.outcome, cell(check.start), cell(check.end), cell(elapsed), cell(check.cpu), f"{load:g}"]))
    scratch.write_text("\n".join(lines) + "\n", encoding="utf-8")
    os.replace(scratch, path)


def keep_newest(folder):
    tables = sorted(Path(folder).glob("*.tsv"), key=lambda p: (p.stat().st_mtime, p.name), reverse=True)
    for old in tables[KEPT_TABLES:]:
        old.unlink(missing_ok=True)


class Run:
    def __init__(self, script, jobs, limit, helper, carrier, serial, checks, load):
        self.root = Path(script).resolve().parent.parent
        self.jobs, self.limit, self.helper, self.carrier = jobs, limit, helper, carrier
        self.checks = [Check(i, line) for i, line in enumerate(checks, 1)]
        self.serial = serial
        self.load = load
        self.began = time.monotonic()
        self.interrupted = None
        self.running = []
        self.logs = Path(tempfile.mkdtemp(prefix=f"{LOG_PREFIX}{os.getpid()}."))

    def now(self):
        return time.monotonic() - self.began

    def on_signal(self, number, _frame):
        if self.interrupted is None:
            self.interrupted = number

    def launch(self, check):
        check.start = self.now()
        print(f"== {check.line}", flush=True)
        check.log = self.logs / f"{check.index:03d}.log"
        check.home = self.logs / "env" / f"{check.index:03d}"
        environment, problem = check_environment(self.helper, check.home)
        if environment is None:
            check.log.write_text(f"check-env.sh failed: {problem}", encoding="utf-8")
            self.finish(check, "failed")
            return
        with open(check.log, "wb") as log:
            check.process = subprocess.Popen(
                ["bash", "-c", check.line], cwd=self.root, env=environment,
                stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
            )
        self.running.append(check)

    def finish(self, check, outcome):
        check.outcome = outcome
        check.end = self.now()
        if check.home is not None:
            shutil.rmtree(check.home, ignore_errors=True)
        print(f"   {outcome} {check.end - check.start:.1f}s {check.line}", flush=True)
        if outcome not in ("passed", "stopped"):
            print(f"   --- last {TAIL_LINES} lines of {check.line}:", flush=True)
            for line in tail(check.log):
                print(f"   | {line}", flush=True)

    def poll(self):
        for check in list(self.running):
            if check.reap():
                self.running.remove(check)
                self.finish(check, "passed" if check.process.returncode == 0 else "failed")
            elif self.now() - check.start > self.limit:
                stop_trees([check])
                self.running.remove(check)
                self.finish(check, "timed out")
                print(f"   {check.line} was stopped after {self.limit:g} s", flush=True)

    def drain(self, queue, width):
        while (queue or self.running) and self.interrupted is None:
            while queue and len(self.running) < width and self.interrupted is None:
                self.launch(queue.pop(0))
            time.sleep(POLL)
            self.poll()

    def absent(self):
        for check in self.checks:
            if os.path.exists(self.root / script_of(check.line)):
                continue
            check.start = check.end = self.now()
            if self.carrier:
                # The carrier lists only what it ships, so a missing script there is a defect;
                # a repository that pruned a skill or a subsystem skips it.
                print(f"== {check.line} (listed but missing)", flush=True)
                check.outcome = "missing"
            else:
                print(f"== {check.line} (absent here, skipped)", flush=True)
                check.outcome = "skipped"

    def execute(self):
        self.absent()
        todo = [c for c in self.checks if c.outcome == "queued"]
        parallel = [c for c in todo if c.line not in self.serial]
        alone = [c for c in todo if c.line in self.serial]
        self.drain(parallel, self.jobs)
        self.drain(alone, 1)
        if self.interrupted is not None:
            self.stop_all()

    def stop_all(self):
        names = [check.line for check in self.running]
        print(f"interrupted by signal {self.interrupted}; stopping {len(names)} running check(s)", flush=True)
        for name in names:
            print(f"   running: {name}", flush=True)
        stop_trees(self.running)
        for check in self.running:
            check.outcome, check.end = "stopped", self.now()
        self.running = []
        if os.getpgrp() == os.getpid():
            kill_group_but_self()

    def report(self):
        counted = [c for c in self.checks if c.outcome in ("passed", "failed", "timed out")]
        total = self.now()
        print("ten slowest:")
        for check in sorted(counted, key=lambda c: c.end - c.start, reverse=True)[:10]:
            print(f"  {check.end - check.start:7.1f}s  {check.line}")
        print(f"elapsed total: {total:.1f}s")
        bad = [c for c in self.checks if c.outcome in ("failed", "timed out", "missing")]
        if bad:
            print(f"logs kept in {self.logs}")
        return bad


def main():
    parser = argparse.ArgumentParser(prog="run-checks.py", description=__doc__.splitlines()[0])
    parser.add_argument("script", help="the check-all.sh whose list to run")
    parser.add_argument("-j", "--jobs", help="checks to run at once")
    args = parser.parse_args()
    script = Path(args.script).resolve()
    here = Path(__file__).resolve().parent
    try:
        jobs, source, load = choose_jobs(args.jobs)
        limit = os.environ.get("COLLOID_CHECK_LIMIT")
        limit = positive_number("COLLOID_CHECK_LIMIT", limit) if limit is not None else DEFAULT_LIMIT
        checks = read_list(script)
        root = script.parent.parent
        carrier = (root / ".agents" / "export-scaffold.py").exists()
        helper = here / "check-env.sh"
        if not helper.exists():
            if carrier:
                refuse(f"{helper} is missing; every check needs its environment")
            print(f"no {helper.name} beside the runner: checks run in the caller's environment")
            helper = None
        serial = read_serial(script.parent / "check-schedule.json", checks, carrier)
    except (Refusal, OSError) as error:
        print(f"run-checks.py: {error}", file=sys.stderr)
        return 2
    os.chdir(root)
    run = Run(script, jobs, limit, helper, carrier, serial, checks, load)
    sweep_logs(Path(run.logs).parent)
    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, run.on_signal)
    signal.signal(signal.SIGQUIT, signal.SIG_DFL)
    print(f"jobs: {jobs} ({source}); {len(serial)} check(s) run alone; limit {limit:g} s", flush=True)
    run.execute()
    table = os.environ.get("COLLOID_CHECK_TABLE")
    default_table = table is None
    if default_table:
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        table = root / ".agents" / ".readout" / "suite-times" / f"{stamp}-{os.getpid()}.tsv"
    write_table(table, run.checks, run.load)
    if default_table:
        keep_newest(Path(table).parent)
    print(f"table: {table}", flush=True)
    if run.interrupted is not None:
        shutil.rmtree(run.logs, ignore_errors=True)
        signal.signal(run.interrupted, signal.SIG_DFL)
        os.kill(os.getpid(), run.interrupted)
        time.sleep(5)  # the default action ends this process first
        return 1
    bad = run.report()
    if not bad:
        shutil.rmtree(run.logs, ignore_errors=True)
        print("all checks passed")
        return 0
    for check in bad:
        reason = {"timed out": " (timed out)", "missing": " (listed but missing)"}.get(check.outcome, "")
        print(f"FAILED: {check.line}{reason}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
