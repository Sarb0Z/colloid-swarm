#!/usr/bin/env python3
"""Firing tests for `run-checks.py --annotations`, the flag CI's one check step
passes: GitHub workflow commands for what failed, what quarantine held or
ignored, and what a check flagged, plus one step summary listing all of it.

Seams under test:
  lib/annotations.py's escaping, with plain values: catches a message or a
    title GitHub would cut at a newline, a colon or a comma; misses how the
    run page renders them.
  run-checks.py over a fixture check-all.sh, with and without the flag:
    catches an outcome with no annotation, a quarantine line that stays in the
    log only, a check's own notice left unforwarded, a cap that drops failures
    silently, a summary missing a check, and any of it printed without the
    flag (the nested fixture runs of test-suite-runner.sh and
    test-quarantine.sh see GITHUB_ACTIONS=true on CI); misses GitHub's own
    caps and rendering, which only a run on GitHub shows.
"""

import datetime
import importlib.util
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
LIB = HERE / "lib" / "annotations.py"
spec = importlib.util.spec_from_file_location("annotations", LIB)
assert spec and spec.loader, f"cannot load {LIB}"
annotations = importlib.util.module_from_spec(spec)
spec.loader.exec_module(annotations)

failures = 0


def check(name: str, ok: bool, detail: object = "") -> None:
    global failures
    if ok:
        print(f"ok    {name}")
    else:
        failures += 1
        print(f"FAIL  {name}" + (f": {detail}" if detail else ""))


check("a message escapes %, CR and LF",
      annotations.escape_data("50% done\r\nnext") == "50%25 done%0D%0Anext",
      annotations.escape_data("50% done\r\nnext"))
check("a title also escapes : and ,",
      annotations.escape_property("a:b,c 9%\n") == "a%3Ab%2Cc 9%25%0A",
      annotations.escape_property("a:b,c 9%\n"))

today = datetime.date.today()
until = (today + datetime.timedelta(days=5)).isoformat()
expired = (today - datetime.timedelta(days=1)).isoformat()

scratch = pathlib.Path(tempfile.mkdtemp(prefix="test-run-annotations."))
fx = scratch / "fx"
(fx / ".agents" / "hooks" / "lib").mkdir(parents=True)
(fx / ".agents" / "lib").mkdir()
(fx / ".agents" / "fx").mkdir()
for name in ("run-checks.py", "check-env.sh"):
    shutil.copy(HERE / name, fx / ".agents" / name)
shutil.copy(LIB, fx / ".agents" / "lib" / "annotations.py")
for name in ("config", "tests_policy", "quarantine", "owed", "cell_markers"):
    shutil.copy(HERE / "hooks" / "lib" / f"{name}.py", fx / ".agents" / "hooks" / "lib")
# The carrier's marker: a listed script that is missing is then a failure, not a skip.
(fx / ".agents" / "export-scaffold.py").write_text("")

SCRIPTS = {
    # Only a line starting at column 0 is forwarded, as the plan's ^:: says.
    "test-good.sh": "echo passing\necho '::notice title=X::Y'\necho '  ::notice::indented, not forwarded'\necho '::notice::Z'\n",
    "test-bad.sh": "echo failing\nexit 1\n",
    "test-slow.sh": "sleep 60\n",
    "test-qbad.sh": "echo flaky\nexit 1\n",
}
for name, body in SCRIPTS.items():
    path = fx / ".agents" / "fx" / name
    path.write_text("#!/usr/bin/env bash\n" + body)
    path.chmod(0o755)
for number in range(1, 13):
    path = fx / ".agents" / "fx" / f"test-f{number:02d}.sh"
    path.write_text(f"#!/usr/bin/env bash\necho 'f{number:02d} broke'\nexit 1\n")
    path.chmod(0o755)


def write_list(lines):
    (fx / ".agents" / "check-all.sh").write_text(
        "#!/usr/bin/env bash\nset -uo pipefail\ncd \"$(dirname \"${BASH_SOURCE[0]}\")/..\"\n"
        "checks() {\n  cat <<'LIST'\n" + "\n".join(lines) + "\nLIST\n}\n"
        "exec python3 \"$PWD/.agents/run-checks.py\" \"$PWD/.agents/check-all.sh\" \"$@\"\n")
    (fx / ".agents" / "check-all.sh").chmod(0o755)


def write_policy(quarantine):
    (fx / ".agents" / "policy.json").write_text(json.dumps({
        "tests": {"files": ["**/test-*.sh"], "sanctioned": [{"tests": [".agents/fx/test-q*.sh"], "depends_on": []}],
                  "quarantine": quarantine}}))


summary = scratch / "summary.md"
# The runner keeps a failed run's logs under TMPDIR; on CI the caller's is runner.temp, whose
# colloid-checks.* folders the workflow uploads, so the fixture runs keep theirs in the scratch folder.
private_tmp = scratch / "tmp"
private_tmp.mkdir()
ENV = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "COLLOID_CHECK_", "GITHUB_"))}
ENV.update(TMPDIR=str(private_tmp), GITHUB_ACTIONS="true", GITHUB_STEP_SUMMARY=str(summary), PLAYWRIGHT_BROWSERS_PATH="0",
           COLLOID_CHECK_TABLE=str(scratch / "table.tsv"), COLLOID_CHECK_JOBS="4", COLLOID_CHECK_LIMIT="3")


def run(*flags):
    summary.unlink(missing_ok=True)
    done = subprocess.run([str(fx / ".agents" / "check-all.sh"), *flags], env=ENV, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, timeout=120)
    return done.returncode, done.stdout + done.stderr


def commands(out):
    return [line for line in out.splitlines() if line.startswith("::")]


def summary_text():
    return summary.read_text() if summary.exists() else ""


try:
    write_list([".agents/fx/test-good.sh", ".agents/fx/test-bad.sh when:now,here", ".agents/fx/test-slow.sh",
                ".agents/fx/test-gone.sh", ".agents/fx/test-qbad.sh"])
    write_policy([
        {"path": ".agents/fx/test-qbad.sh", "expires": until, "why": "flaky"},
        {"path": ".agents/fx/test-qold.sh", "expires": expired, "why": "old"},
        {"path": ".agents/fx/test-good.sh", "expires": until, "why": "not sanctioned"},
    ])
    code, out = run("--annotations")
    lines = commands(out)
    check("a run with failures still exits 1 with the flag", code == 1, out)
    kept = [line.removeprefix("logs kept in ") for line in out.splitlines() if line.startswith("logs kept in ")]
    check("the failed run keeps its logs in the private TMPDIR, not the caller's",
          len(kept) == 1 and pathlib.Path(kept[0]).resolve().parent == private_tmp.resolve(), kept)
    check("each failed, timed-out and missing check prints one error, its title escaped",
          [line for line in lines if line.startswith("::error")] == [
              "::error title=.agents/fx/test-bad.sh when%3Anow%2Chere::failed",
              "::error title=.agents/fx/test-slow.sh::timed out",
              "::error title=.agents/fx/test-gone.sh::listed but missing",
          ], lines)
    check("a quarantined failure prints a warning naming its path and date",
          f"::warning title=quarantined .agents/fx/test-qbad.sh::failed; quarantined until {until}" in lines, lines)
    check("an expired and an unsanctioned entry each print a warning",
          f"::warning::quarantine expired {expired}: .agents/fx/test-qold.sh gates the suite again" in lines
          and "::warning::quarantine ignored: .agents/fx/test-good.sh is not sanctioned" in lines, lines)
    check("a check's own notices are forwarded, and only lines with :: at column 0",
          [line for line in lines if line.startswith("::notice")] == ["::notice title=X::Y", "::notice::Z"], lines)
    text = summary_text()
    check("the step summary lists every failed and quarantined check and every notice",
          all(part in text for part in ("test-bad.sh when:now,here", "test-slow.sh", "test-gone.sh", "test-qbad.sh",
                                        "test-qold.sh", "not sanctioned", "Y", "Z")), text)

    code, out = run()
    check("without the flag, with GITHUB_ACTIONS=true: no workflow command and no summary file",
          code == 1 and commands(out) == [] and not summary.exists(), out)

    write_list([".agents/fx/test-good.sh", ".agents/fx/test-qbad.sh"])
    write_policy([{"path": ".agents/fx/test-qbad.sh", "expires": until, "why": "flaky"}])
    code, out = run("--annotations")
    check("a quarantined failure alone exits 0 and still warns",
          code == 0 and f"::warning title=quarantined .agents/fx/test-qbad.sh::failed; quarantined until {until}"
          in commands(out), out)

    write_list([f".agents/fx/test-f{number:02d}.sh" for number in range(1, 13)])
    (fx / ".agents" / "policy.json").write_text("not json\n")
    code, out = run("--annotations")
    errors = [line for line in commands(out) if line.startswith("::error")]
    named = [line for line in errors if line.startswith("::error title=.agents/fx/test-f")]
    check("with 12 failing checks, 9 errors name a check and one names the 3 left out",
          len(errors) == 10 and len(named) == 9 and errors[-1].startswith("::error title=3 more errors::"), errors)
    text = summary_text()
    check("the summary lists all 12 failing checks",
          all(f"test-f{number:02d}.sh" in text for number in range(1, 13)), text)
    check("an unreadable policy.json prints a not-applied warning",
          any(line.startswith("::warning::quarantine is not applied: ") for line in commands(out)), out)
    check("an unreadable policy.json leaves the CPU-time gate on its built-in limits, with a warning",
          any(line.startswith("::warning::CPU-time gate uses its built-in limits: ") for line in commands(out)), out)

    # The run cannot show the limits themselves without a check over 30 CPU-s, so the
    # settings reader is called directly: a broken policy.json must never loosen the gate.
    runner_spec = importlib.util.spec_from_file_location("run_checks", HERE / "run-checks.py")
    assert runner_spec and runner_spec.loader, "cannot load run-checks.py"
    runner = importlib.util.module_from_spec(runner_spec)
    runner_spec.loader.exec_module(runner)
    built_in = {"warn_ratio": 1.5, "fail_ratio": 2.5, "floor_cpu_s": 30, "baseline_runs": 10, "min_rows": 3}
    for broken in ("not json\n", "[]\n"):
        (fx / ".agents" / "policy.json").write_text(broken)
        gate, rebaseline, notice = runner.read_time_gate(fx, [".agents/fx/test-f01.sh"])
        check(f"a policy.json of {broken.strip()!r} keeps every built-in gate limit, no rebaseline, and a notice",
              gate == built_in and rebaseline == {} and bool(notice)
              and notice.startswith("CPU-time gate uses its built-in limits: "), (gate, rebaseline, notice))
finally:
    shutil.rmtree(scratch, ignore_errors=True)

sys.exit(1 if failures else 0)
