#!/usr/bin/env python3
"""Check the status strip against its golden captures.

Usage: check.py <repo>

`expected.json` holds, for each fixture below, the bytes the strip drew
without a terminal width: one capture per segment and value class, taken from
the bash strip that drew them before the status band (git 36a3177). The two
e-mail fixtures expect the badge cut at `@` (the badge never names an email).

Each fixture runs the strip of <repo> in throwaway git repositories with the
clock pinned to NOW, twice: with no COLUMNS, where the output must equal the
capture, and with a COLUMNS far wider than any fixture, where the identity row
and the model row must come out joined by four spaces and every later row
unchanged. A mismatch prints both and the check exits 1.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

NOW = 1764300000
HOME = "/Users/fixture"
MODEL = {"display_name": "Fable 5.1"}
WIDE = "1000"
GIT_ENV = {
    "GIT_AUTHOR_NAME": "fixture", "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
    "GIT_COMMITTER_NAME": "fixture", "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
    "GIT_AUTHOR_DATE": "2025-11-28T00:00:00Z", "GIT_COMMITTER_DATE": "2025-11-28T00:00:00Z",
    "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
}
BROKEN_READER = "raise RuntimeError('the reader is broken')\n"


def fixtures():
    """(name, status, env, folder, readout) for each segment and value class."""
    def status(folder="plain", **extra):
        return {"transcript_path": f"{HOME}/.claude/projects/p/s.jsonl",
                "workspace": {"current_dir": folder}, "model": MODEL, **extra}

    rows = [
        ("plain folder", status(), {}, "plain", None),
        ("git branch and dirty count", status("tree"), {}, "tree", None),
        ("git clean, no upstream", status("clean"), {}, "clean", None),
        ("git ahead and behind", status("app"), {}, "app", None),
        ("git detached head", status("detached"), {}, "detached", None),
        ("lines both zero", status(cost={"total_lines_added": 0, "total_lines_removed": 0}), {}, "plain", None),
        ("lines added and removed", status(cost={"total_lines_added": 156, "total_lines_removed": 23}), {}, "plain", None),
        ("lines added only", status(cost={"total_lines_added": 5, "total_lines_removed": 0}), {}, "plain", None),
        ("pr approved", status(pr={"number": 41, "review_state": "approved"}), {}, "plain", None),
        ("pr changes requested", status(pr={"number": 42, "review_state": "changes_requested"}), {}, "plain", None),
        ("pr draft", status(pr={"number": 43, "review_state": "draft"}), {}, "plain", None),
        ("pr pending", status(pr={"number": 44, "review_state": "pending"}), {}, "plain", None),
        ("worktree from workspace", status(workspace={"current_dir": "plain", "git_worktree": "feature-x"}), {}, "plain", None),
        ("worktree from worktree.name", status(worktree={"name": "wt-name"}), {}, "plain", None),
        ("session name", status(session_name="fix the login"), {}, "plain", None),
        ("duration 12m", status(cost={"total_duration_ms": 720000}), {}, "plain", None),
        ("duration 1h12m", status(cost={"total_duration_ms": 4320000.5}), {}, "plain", None),
        ("duration 0 hidden", status(cost={"total_duration_ms": 0}), {}, "plain", None),
        ("vim mode", status(vim={"mode": "INSERT"}), {}, "plain", None),
        ("effort", status(effort={"level": "high"}), {}, "plain", None),
        ("thinking on", status(thinking={"enabled": True}), {}, "plain", None),
        ("thinking off", status(thinking={"enabled": False}), {}, "plain", None),
        ("fast mode", status(fast_mode=True), {}, "plain", None),
        ("context under 60 in K", status(context_window={"used_percentage": 42.7, "context_window_size": 200000,
                                                          "current_usage": {"input_tokens": 80000, "cache_creation_input_tokens": 1500,
                                                                            "cache_read_input_tokens": 3999}}), {}, "plain", None),
        ("context at 60", status(context_window={"used_percentage": 60, "context_window_size": 1000000,
                                                 "current_usage": {"input_tokens": 600000}}), {}, "plain", None),
        ("context at 85 past a million", status(context_window={"used_percentage": 85, "context_window_size": 1250000,
                                                                "current_usage": {"input_tokens": 1062500}}), {}, "plain", None),
        ("context default size", status(context_window={"used_percentage": 10, "current_usage": {"input_tokens": 20000}}), {}, "plain", None),
        ("context with no usage", status(context_window={"used_percentage": 0}), {}, "plain", None),
        ("5h under 70", status(rate_limits={"five_hour": {"used_percentage": 42}}), {}, "plain", None),
        ("5h at 70 with reset", status(rate_limits={"five_hour": {"used_percentage": 70.9, "resets_at": NOW + 2 * 3600 + 10 * 60 + 5}}), {}, "plain", None),
        ("5h at 90, reset passed", status(rate_limits={"five_hour": {"used_percentage": 90, "resets_at": NOW - 60}}), {}, "plain", None),
        ("7d", status(rate_limits={"seven_day": {"used_percentage": 18}}), {}, "plain", None),
        ("5h and 7d", status(rate_limits={"five_hour": {"used_percentage": 5, "resets_at": NOW + 59}, "seven_day": {"used_percentage": 95}}), {}, "plain", None),
        ("style default hidden", status(output_style={"name": "default"}), {}, "plain", None),
        ("style shown", status(output_style={"name": "colloid"}), {}, "plain", None),
        ("missing model", {k: v for k, v in status().items() if k != "model"}, {}, "plain", None),
        ("badge from CLAUDE_PROFILE", status(), {"CLAUDE_PROFILE": "work"}, "plain", None),
        ("badge from a named transcript folder", status(transcript_path=f"{HOME}/.claude-personal/projects/p/s.jsonl"), {}, "plain", None),
        ("badge from CLAUDE_PROFILE in a named folder", status(transcript_path=f"{HOME}/.claude-guest/projects/p/s.jsonl"),
         {"CLAUDE_PROFILE": "guest"}, "plain", None),
        ("badge from CLAUDE_CONFIG_DIR", status(transcript_path=""), {"CLAUDE_CONFIG_DIR": f"{HOME}/.claude-family"}, "plain", None),
        ("no badge for the default CLAUDE_CONFIG_DIR", status(transcript_path=""), {"CLAUDE_CONFIG_DIR": f"{HOME}/.claude"}, "plain", None),
        ("no badge for the default folder", status(), {}, "plain", None),
        ("everything at once", status("app", transcript_path=f"{HOME}/.claude-personal/projects/p/s.jsonl",
                                      cost={"total_lines_added": 156, "total_lines_removed": 23, "total_duration_ms": 4320000,
                                            "total_cost_usd": 3.25},
                                      pr={"number": 41, "review_state": "approved"}, workspace={"current_dir": "app", "git_worktree": "feat"},
                                      session_name="session name", vim={"mode": "NORMAL"}, effort={"level": "high"},
                                      thinking={"enabled": True}, fast_mode=True,
                                      context_window={"used_percentage": 36.7, "context_window_size": 1000000,
                                                      "current_usage": {"input_tokens": 367000}},
                                      rate_limits={"five_hour": {"used_percentage": 42, "resets_at": NOW + 7800},
                                                   "seven_day": {"used_percentage": 18}},
                                      output_style={"name": "colloid"}), {}, "app", None),
        # Badge names that hold an @ are cut there.
        ("email in CLAUDE_PROFILE", status(), {"CLAUDE_PROFILE": "me@example.com"}, "plain", None),
        ("email in a folder name", status(transcript_path=f"{HOME}/.claude-a@b.io/projects/p/s.jsonl"), {}, "plain", None),
        # The readout rows: the readout folder in the checkout running the strip.
        ("readouts: no folder", status(session_id="sess-1"), {}, "plain", "none"),
        ("readouts: empty folder", status(session_id="sess-1"), {}, "plain", "empty"),
        ("readouts: one repository-wide, another session's hidden", status(), {}, "plain", "global"),
        ("readouts: the payload's own session", status(session_id="sess-1"), {}, "plain", "session"),
        ("readouts: two, backslash kept", status(), {}, "plain", "two"),
        ("readouts: reader failed", status(), {}, "plain", "failed"),
    ]
    return rows


def run(argv, cwd=None, env=None, check=True):
    done = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True)
    if check and done.returncode != 0:
        raise SystemExit(f"check: {argv} failed: {done.stderr}")
    return done


def git(folder, *args):
    return run(["git", "-C", str(folder), *args], env={**os.environ, **GIT_ENV})


def make_folders(root):
    (root / "plain").mkdir()
    for name in ("tree", "clean", "detached"):
        (root / name).mkdir()
    for name in ("tree", "clean", "detached"):
        git(root / name, "init", "-q", "-b", "trunk")
        (root / name / "a.txt").write_text("a\n")
        git(root / name, "add", "a.txt")
        git(root / name, "commit", "-q", "-m", "base")
    (root / "tree" / "new.txt").write_text("x\n")
    (root / "detached" / "a.txt").write_text("b\n")
    git(root / "detached", "commit", "-qam", "second")
    git(root / "detached", "checkout", "-q", "--detach", "HEAD~1")
    # app: tracks origin/trunk, two commits ahead and one behind.
    git(root, "init", "-q", "--bare", "-b", "trunk", "origin.git")
    git(root, "clone", "-q", str(root / "origin.git"), "app")
    (root / "app" / "a.txt").write_text("a\n")
    git(root / "app", "add", "a.txt")
    git(root / "app", "commit", "-q", "-m", "base")
    git(root / "app", "push", "-q", "origin", "trunk")
    git(root, "clone", "-q", str(root / "origin.git"), "other")
    (root / "other" / "b.txt").write_text("b\n")
    git(root / "other", "add", "b.txt")
    git(root / "other", "commit", "-q", "-m", "theirs")
    git(root / "other", "push", "-q", "origin", "trunk")
    for n in (1, 2):
        (root / "app" / f"m{n}.txt").write_text(f"{n}\n")
        git(root / "app", "add", f"m{n}.txt")
        git(root / "app", "commit", "-q", "-m", f"mine {n}")
    git(root / "app", "fetch", "-q")


def make_checkout(root, repo):
    """A checkout holding only what the strip reads from its own repository."""
    checkout = root / "checkout"
    (checkout / ".agents/claude").mkdir(parents=True)
    (checkout / ".agents/hooks/lib").mkdir(parents=True)
    for script in ("statusline.sh", "statusline.py"):
        shutil.copy(repo / ".agents/claude" / script, checkout / ".agents/claude" / script)
    for lib in ("config.py", "readout.py"):
        shutil.copy(repo / ".agents/hooks/lib" / lib, checkout / ".agents/hooks/lib" / lib)
    return checkout


def set_readouts(checkout, kind):
    folder = checkout / ".agents/.readout"
    reader = checkout / ".agents/hooks/lib/readout.py"
    shutil.rmtree(folder, ignore_errors=True)
    if kind == "none":
        return
    folder.mkdir()

    def write(name, text, session=None):
        args = ["python3", str(reader), "write", name, "--repo", str(checkout), "--strip", text]
        run(args + (["--session", session] if session else []))

    if kind in ("global", "session", "two", "failed"):
        write("owed", "2 replies owed")
        write("other", "hidden", "elsewhere")
    if kind == "session":
        write("mine", "my own readout", "sess-1")
    if kind == "two":
        write("second", "back\\slash")


def joined(raw):
    """What the strip must draw at a wide terminal: rows 1 and 2 on one line."""
    lines = raw.split("\n")
    return "\n".join([lines[0] + "    " + lines[1], *lines[2:]])


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: check.py <repo>")
    repo = Path(sys.argv[1]).resolve()
    expected = json.loads((Path(__file__).resolve().parent / "expected.json").read_text(encoding="utf-8"))
    scratch = Path(tempfile.mkdtemp(prefix="statusline-golden."))
    failures = 0
    try:
        root = scratch / "fixture"
        root.mkdir()
        make_folders(root)
        checkout = make_checkout(scratch, repo)
        path = f"{Path(sys.executable).parent}:{Path(shutil.which('git')).parent}:/usr/bin:/bin"
        seen = set()
        for name, status, env, folder, readout in fixtures():
            seen.add(name)
            status = json.loads(json.dumps(status))
            status["workspace"]["current_dir"] = str(root / folder)
            set_readouts(checkout, readout or "none")
            reader = checkout / ".agents/hooks/lib/readout.py"
            kept = reader.read_text()
            if readout == "failed":
                reader.write_text(BROKEN_READER)
            payload = json.dumps(status)
            base = {"HOME": HOME, "PATH": path, "GIT_CEILING_DIRECTORIES": str(scratch), "LC_ALL": "C",
                    "COLLOID_STATUSLINE_NOW": str(NOW), **env}
            for width, want in ((None, expected[name]), (WIDE, joined(expected[name]))):
                env_run = {**base, **({"COLUMNS": width} if width else {})}
                done = subprocess.run(["bash", str(checkout / ".agents/claude/statusline.sh")], input=payload,
                                      env=env_run, capture_output=True, text=True)
                # A broken reader is the one fixture that must name its cause on stderr.
                stderr_ok = "readout reader failed" in done.stderr if readout == "failed" else not done.stderr
                if done.returncode != 0 or not stderr_ok or done.stdout != want:
                    failures += 1
                    print(f"FAIL: {name} (COLUMNS={width or 'unset'})\n  want {want!r}\n  got  {done.stdout!r}\n  exit {done.returncode} {done.stderr}",
                          file=sys.stderr)
            reader.write_text(kept)
        if seen != set(expected):
            failures += 1
            print(f"FAIL: expected.json and the fixtures differ: {sorted(seen ^ set(expected))}", file=sys.stderr)
        print(f"{len(seen)} captures, each at two widths: {'FAIL' if failures else 'ok'}")
    finally:
        shutil.rmtree(scratch)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
