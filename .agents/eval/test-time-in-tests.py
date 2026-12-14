#!/usr/bin/env python3
"""Run time-in-tests.py over hand-written transcripts and check each figure.

Sessions: A, in a satellite, holds every kind of run; B, in a colloid-swarm
worktree, a stopped and a never-ended background run; C, in a group folder, commands that are not tests and two cells; D, in a satellite on a
later day, a push that reports its selection and a cell whose meta file is
broken; E, a few minutes ago, for --days; F and G, one suite each, in a temp folder and in a worktree of the satellite. Times are seconds after the day's
base, so the dated windows hold exactly the sessions written for them.
"""

import datetime
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "time-in-tests.py")
DAY_ONE = datetime.datetime(2026, 12, 3, 10, 0, tzinfo=datetime.timezone.utc).timestamp()
DAY_TWO = datetime.datetime(2026, 12, 5, 10, 0, tzinfo=datetime.timezone.utc).timestamp()
RECENT = int(time.time()) - 600
SATELLITE = "-Users-tester-Projects-Group-fixturerepo"
WORKTREE = "-Users-tester-Projects-colloid-swarm--agents-worktrees-lane-a"
GROUP = "-Users-tester-Projects-Group"      # a group folder, no repository
TEMP = "-private-tmp"
SATELLITE_WORKTREE = SATELLITE + "--claude-worktrees-w1"
SATELLITE_DOC = "Satellites sync from colloid-swarm: `~/Projects/Group/fixturerepo` and `fixturetwo`.\n"
SUITE = "bash .agents/suite.sh"
PYTEST_A = "pytest tests/test_a.py -k x"


class Day:
    """Builds transcript records whose times are seconds after one base."""

    def __init__(self, base):
        self.base = base

    def stamp(self, offset):
        moment = datetime.datetime.fromtimestamp(self.base + offset, datetime.timezone.utc)
        return moment.isoformat().replace("+00:00", "Z")

    def say(self, offset, role, text):
        content = text if role == "user" else [{"type": "text", "text": text}]
        return {"timestamp": self.stamp(offset), "type": role, "message": {"content": content}}

    def use(self, offset, tool_id, name, **tool_input):
        block = {"type": "tool_use", "id": tool_id, "name": name, "input": tool_input}
        return {"timestamp": self.stamp(offset), "type": "assistant", "message": {"content": [block]}}

    def result(self, offset, tool_id, text="ok"):
        block = {"type": "tool_result", "tool_use_id": tool_id, "content": text}
        return {"timestamp": self.stamp(offset), "type": "user", "message": {"content": [block]}}

    def bash(self, start, end, tool_id, command, text="ok"):
        return [self.use(start, tool_id, "Bash", command=command), self.result(end, tool_id, text)]

    def launch(self, start, end, tool_id, task_id, command):
        return [self.use(start, tool_id, "Bash", command=command, run_in_background=True),
                self.result(end, tool_id, f"Command running in background with ID: {task_id}")]

    def notification(self, offset, task_id):
        content = f"<task-notification><task-id>{task_id}</task-id><status>completed</status></task-notification>"
        return {"timestamp": self.stamp(offset), "type": "queue-operation", "operation": "enqueue", "content": content}


def write_jsonl(path, records):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        for record in records:
            handle.write(json.dumps(record) + "\n")


def write_cell(root, project, session, name, records, agent_type, description, meta_text=None):
    folder = os.path.join(root, project, session, "subagents")
    write_jsonl(os.path.join(folder, f"agent-{name}.jsonl"), records)
    with open(os.path.join(folder, f"agent-{name}.meta.json"), "w", encoding="utf-8") as handle:
        handle.write(meta_text if meta_text is not None else json.dumps({"agentType": agent_type, "description": description}))


def session_a(d):
    """A satellite session. A background suite is backgrounded while the agent reads and edits."""
    return [
        d.say(0, "user", "go"),
        *d.bash(10, 70, "t1", SUITE),                            # whole-suite, first run
        *d.bash(80, 130, "t3", f"cd /work/fixturerepo && {SUITE}"),  # rerun, no edit since t1
        *d.launch(150, 151, "t2", "bg1", PYTEST_A),              # background, ends at its notification
        d.use(160, "r1", "Read", file_path="/work/fixturerepo/src/a.py"),
        d.result(170, "r1"),
        d.use(180, "e0", "Edit", file_path="/work/fixturerepo/src/a.py"),
        d.result(181, "e0"),
        *d.bash(200, 250, "l1", "ls"),                           # a non-test command inside that run
        d.notification(331, "bg1"),
        d.use(340, "e1", "Edit", file_path="/work/fixturerepo/.agents/x.sh"),
        d.result(341, "e1"),
        *d.bash(350, 410, "t4", SUITE, text="selection: 2 of 5 checks for 1 changed path(s) since abc; 3 skipped"),
        *d.bash(420, 440, "t5", PYTEST_A),                       # rerun after edits: narrow
        *d.bash(450, 470, "t6", "pnpm test"),                    # package
        d.say(480, "assistant", "done"),
    ]


def qa_cell_a(d):
    return [d.say(475, "user", "verify"), *d.bash(480, 490, "p1", "pytest tests/test_b.py"), d.say(500, "assistant", "ok")]


def session_b(d):
    """Worktree: one background run is stopped, another never ends."""
    return [
        d.say(0, "user", "go"),
        *d.bash(10, 70, "w1", SUITE),
        *d.bash(80, 140, "w2", SUITE),                           # rerun, no edit
        *d.launch(150, 151, "w3", "bg9", "pnpm test"),           # no notification, no TaskStop
        *d.launch(160, 161, "w4", "bgS", "pytest tests/test_c.py"),
        d.use(200, "k1", "TaskStop", task_id="bgS"),             # ends w4 at 200
        d.result(201, "k1"),
        d.say(220, "assistant", "done"),
    ]


def session_c(d):
    """Not a satellite. Only the suite at 100 is a run; the wait loop counts in the shares alone."""
    return [
        d.say(0, "user", "go"),
        *d.bash(10, 12, "n1", "wc -l .agents/test-a.sh .agents/test-b.sh"),
        *d.bash(20, 22, "n2", "git add .agents/test-x.sh .agents/test-y.sh"),
        *d.bash(30, 32, "n3", "bash -n .agents/suite.sh"),
        *d.bash(40, 42, "n4", "python3 .agents/workloop.py check run1 --recorded"),
        *d.bash(50, 52, "n5", "python3 .agents/workloop.py check fanout-abc"),
        *d.bash(60, 90, "n6", "until grep -q done /tmp/o; do sleep 5; done; echo suite"),
        *d.bash(100, 120, "s1", SUITE),
        d.say(130, "assistant", "done"),
    ]


def cell_c_latest(d):
    return [d.say(140, "user", "tidy"), *d.bash(150, 155, "c1", "ls"), d.say(170, "assistant", "ok")]


def cell_c_qa(d):
    return [d.say(180, "user", "check the form"), d.say(190, "assistant", "looking"), d.say(1190, "assistant", "ok")]


def session_d(d):
    return [
        d.say(0, "user", "go"),
        *d.bash(10, 40, "d1", SUITE),
        *d.bash(45, 55, "d2", "git push origin main", text="selection: 3 of 7 checks for 2 changed path(s); 4 skipped"),
    ]


def cell_d_bad(d):
    return [d.say(12, "user", "x"), d.say(20, "assistant", "y")]


def session_f(d):
    return [d.say(0, "user", "go"), *d.bash(10, 30, "f1", SUITE)]


def session_e(d):
    return [d.say(0, "user", "go"), *d.bash(10, 40, "e1", SUITE)]


class TimeInTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.mkdtemp(prefix="time-in-tests-")
        cls.addClassCleanup(shutil.rmtree, cls.dir)
        cls.root = os.path.join(cls.dir, "projects")
        one, two, recent = Day(DAY_ONE), Day(DAY_TWO), Day(RECENT)
        write_jsonl(os.path.join(cls.root, SATELLITE, "sa.jsonl"), session_a(one))
        write_cell(cls.root, SATELLITE, "sa", "q1", qa_cell_a(one), "qa-verifier", "check it")
        write_jsonl(os.path.join(cls.root, WORKTREE, "sb.jsonl"), session_b(one))
        write_jsonl(os.path.join(cls.root, GROUP, "sc.jsonl"), session_c(one))
        write_cell(cls.root, GROUP, "sc", "latest", cell_c_latest(one), "general-purpose", "latest test-time cleanup")
        write_cell(cls.root, GROUP, "sc", "qa", cell_c_qa(one), "general-purpose", "QA the form")
        write_jsonl(os.path.join(cls.root, SATELLITE, "sd.jsonl"), session_d(two))
        write_cell(cls.root, SATELLITE, "sd", "bad", cell_d_bad(two), "", "", meta_text="{broken")
        write_jsonl(os.path.join(cls.root, SATELLITE, "se.jsonl"), session_e(recent))
        write_jsonl(os.path.join(cls.root, TEMP, "sf.jsonl"), session_f(one))
        write_jsonl(os.path.join(cls.root, SATELLITE_WORKTREE, "sg.jsonl"), session_f(one))
        cls.doc = os.path.join(cls.dir, "satellites.md")
        with open(cls.doc, "w", encoding="utf-8") as handle:
            handle.write(SATELLITE_DOC)
        link = os.path.join(cls.dir, "second-root")
        os.symlink(cls.root, link)
        cls.link = link
        cls.day_one = cls.run_report("--since", "2026-12-03", "--until", "2026-12-03", "--root", cls.root, "--root", link)

    @classmethod
    def run_report(cls, *args):
        done = subprocess.run([sys.executable, SCRIPT, *args, "--satellite-doc", cls.doc, "--json"],
                              capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(done.stderr)
        return json.loads(done.stdout)

    def test_satellite_session_pins_every_figure(self):
        self.assertEqual(self.day_one["projects"][SATELLITE], {
            "sessions": 1,
            "wall_hours": 0.14,                          # 500 s: main 0-480 and the QA cell 475-500
            "test_runs": 7,                              # six in main, the background one included, one in the cell
            "test_hours": 0.11,                          # 60 + 50 + 181 + 60 + 20 + 20 + 10 = 401 s
            "test_running_share_pct": 83,                # 416 of 500 s: the cell's alive time 475-500 counts whole
            # Only waiting: the Read and Edit during the background suite 150-331 are the agent's own work, so
            # just 250-331 of it counts, 311 of 500 s.
            "test_only_share_pct": 62,
            "unknown_end_test_hours": 0.0,
            "breadth": {"whole-suite": {"runs": 3, "hours": 0.05},
                        "package": {"runs": 1, "hours": 0.01},
                        "narrow": {"runs": 3, "hours": 0.06}},
            "reruns_no_edit": {"runs": 1, "hours": 0.01},        # t3, 50 s; t4 and t5 follow edits
            "scaffold_in_satellite": {"runs": 3, "hours": 0.05, "runs_with_selection": 1,
                                      "checks_ran": 2, "checks_listed": 5},
            "scaffold_in_satellite_no_agents_change": {"runs": 1, "hours": 0.01},   # t3; t4 follows an .agents/ edit
        })

    def test_stopped_background_run_ends_at_taskstop_and_one_with_no_end_stays_out(self):
        self.assertEqual(self.day_one["projects"][WORKTREE], {
            "sessions": 1,
            "wall_hours": 0.06,                          # 220 s
            "test_runs": 3,                              # w1, w2 and the stopped w4 (160-200); w3 is not a run
            "test_hours": 0.04,                          # 60 + 60 + 40 = 160 s
            "test_running_share_pct": 73,                # 160 of 220 s
            "test_only_share_pct": 55,                   # 120 s: w4 ran while the agent worked
            "unknown_end_test_hours": 0.02,              # w3 from 150 to the last event, 70 s
            "breadth": {"whole-suite": {"runs": 2, "hours": 0.03},
                        "package": {"runs": 0, "hours": 0.0},
                        "narrow": {"runs": 1, "hours": 0.01}},
            "reruns_no_edit": {"runs": 1, "hours": 0.02},        # w2, 60 s
            "scaffold_in_satellite": {"runs": 0, "hours": 0.0, "runs_with_selection": 0,
                                      "checks_ran": 0, "checks_listed": 0},
            "scaffold_in_satellite_no_agents_change": {"runs": 0, "hours": 0.0},
        })

    def test_commands_that_only_name_a_test_script_are_not_runs_and_cells_count_by_rule(self):
        # wc, git add, bash -n, check --recorded and check on a fan-out are no runs; the wait loop is no run.
        # Cell "latest test-time cleanup" is no test cell; "QA the form" is, alive 180-490 (its 1000 s gap capped to 300).
        self.assertEqual(self.day_one["projects"][GROUP], {
            "sessions": 1,
            "wall_hours": 0.13,                          # 470 s: main 130, cell 30, QA cell 310
            "test_runs": 1,
            "test_hours": 0.01,                          # 20 s
            "test_running_share_pct": 77,                # 360 of 470 s: wait 30, suite 20, QA cell 310
            "test_only_share_pct": 77,
            "unknown_end_test_hours": 0.0,
            "breadth": {"whole-suite": {"runs": 1, "hours": 0.01},
                        "package": {"runs": 0, "hours": 0.0},
                        "narrow": {"runs": 0, "hours": 0.0}},
            "reruns_no_edit": {"runs": 0, "hours": 0.0},
            "scaffold_in_satellite": {"runs": 0, "hours": 0.0, "runs_with_selection": 0,
                                      "checks_ran": 0, "checks_listed": 0},   # a suite run in a folder that is no satellite
            "scaffold_in_satellite_no_agents_change": {"runs": 0, "hours": 0.0},
        })

    def test_overall_sums_the_projects_and_a_second_root_to_the_same_files_adds_nothing(self):
        overall = self.day_one["overall"]
        self.assertEqual((overall["sessions"], overall["test_runs"]), (5, 13))
        self.assertEqual((overall["wall_hours"], overall["test_hours"]), (0.35, 0.17))
        self.assertEqual((overall["test_running_share_pct"], overall["test_only_share_pct"]), (78, 66))
        self.assertEqual(overall["reruns_no_edit"], {"runs": 2, "hours": 0.03})
        self.assertEqual(overall["breadth"]["whole-suite"], {"runs": 8, "hours": 0.1})
        # A's three and a satellite's worktree's one; the suites in the group, temp and colloid-swarm folders are none.
        self.assertEqual(overall["scaffold_in_satellite"]["runs"], 4)

    def test_a_later_day_reports_its_push_selection_and_lists_the_broken_meta_file(self):
        later = self.run_report("--since", "2026-12-05", "--until", "2026-12-05", "--root", self.root)
        self.assertEqual(later["projects"][SATELLITE], {
            "sessions": 1,
            "wall_hours": 0.02,                          # 55 s
            "test_runs": 1,                              # the push is no test run
            "test_hours": 0.01,
            "test_running_share_pct": 55,                # suite 30 of 55 s
            "test_only_share_pct": 40,                   # 22 s: the cell with the broken meta worked 12-20
            "unknown_end_test_hours": 0.0,
            "breadth": {"whole-suite": {"runs": 1, "hours": 0.01},
                        "package": {"runs": 0, "hours": 0.0},
                        "narrow": {"runs": 0, "hours": 0.0}},
            "reruns_no_edit": {"runs": 0, "hours": 0.0},
            "scaffold_in_satellite": {"runs": 2, "hours": 0.01, "runs_with_selection": 1,
                                      "checks_ran": 3, "checks_listed": 7},
            "scaffold_in_satellite_no_agents_change": {"runs": 0, "hours": 0.0},
        })
        self.assertEqual(len(later["unreadable_files"]), 1)
        self.assertIn("agent-bad.meta.json", later["unreadable_files"][0])

    def test_days_window_holds_only_a_recent_session(self):
        recent = self.run_report("--days", "1", "--root", self.root)
        self.assertEqual((recent["overall"]["sessions"], recent["overall"]["test_runs"]), (1, 1))

    def test_text_report_names_the_figures(self):
        text = subprocess.run([sys.executable, SCRIPT, "--since", "2026-12-03", "--until", "2026-12-03", "--root", self.root,
                               "--satellite-doc", self.doc],
                              capture_output=True, text=True, check=True).stdout
        self.assertIn("overall: 5 sessions", text)
        self.assertIn("reruns with no edit since the same command: 2 runs", text)
        self.assertIn(SATELLITE, text)


if __name__ == "__main__":
    unittest.main()
