#!/usr/bin/env python3
"""Claude Code status line: the strip under the prompt, one process per refresh.

Usage: statusline.py <repo>   (the status JSON on stdin; statusline.sh calls it)

    ● PERSONAL   claims-app   mvp/roadmap ●3 ↑2   +156 −23   #41 ✓   session name  󰔛 1h12m
    Fable 5.1 ⚡ high 󰧑  ━━━━┄┄┄┄┄┄ 367K/1M  5h 42% ↻2h10m  7d 18%  style:colloid
    owed 2  ·  tests pass
    tok/s reviewer 61 · qa-verifier 74

The identity row and the model row share one line, joined by four spaces, when
their visible width fits the room $COLUMNS leaves; with no $COLUMNS, or when they do not fit,
they are two rows. The unit readouts follow on a row of their own
(hooks/lib/readout.py), and the `agent-rates` readout on one more.

The strip draws no cost. `hooks.status_strip.enabled` (default true) switches
it off, and then the person's own user status line runs instead, because the
project setting would otherwise leave them with nothing. The badge never names
an email.

Claude Code reruns the strip every 5 s (`statusLine.refreshInterval` in
settings.json), so the agent rates move while the lead is idle: debt:
status-strip-refresh.

The environment variable COLLOID_STATUSLINE_NOW (epoch seconds) replaces the
clock, so a test can pin the time the rate-limit reset counts down from.
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import unicodedata
from pathlib import Path

R = "\033[0m"
B = "\033[1m"


def colour(rgb):
    return f"\033[38;2;{rgb}m"


# TokyoNight Night
FG = colour("192;202;245")
DIM = colour("86;95;137")
BLUE = colour("122;162;247")
CYAN = colour("125;207;255")
MAG = colour("187;154;247")
GREEN = colour("158;206;106")
YEL = colour("224;175;104")
ORANGE = colour("255;158;100")
RED = colour("247;118;142")
SEP = f"{DIM}  {R}"

READOUT_SEPARATOR = "  ·  "
JOIN = "    "
# Claude Code draws a status row two columns in from the left and truncates it
# with an ellipsis past COLUMNS minus 4 (probed on 2.1.325): the room a row has.
MARGIN = 4
ANSI = re.compile(r"\x1b\[[0-9;]*m")
BAR_WIDTH = 10
DEFAULT_CONTEXT_SIZE = 200000


def at(node, *path):
    for name in path:
        if not isinstance(node, dict):
            return None
        node = node.get(name)
    return node


def text_of(value):
    """The value as jq's tostring would print it; null is empty."""
    if value is None:
        return ""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, float) and value == int(value):
        return str(int(value))
    return str(value)


def whole(value):
    """The integer part of a numeric field, or None when it is empty or not a number."""
    try:
        return int(float(text_of(value)))
    except ValueError:
        return None


def visible_width(row):
    """Columns a row takes: escapes cost nothing, East Asian wide and full-width characters two."""
    return sum(2 if unicodedata.east_asian_width(char) in "WF" else 1 for char in ANSI.sub("", row))


def columns(environ):
    value = environ.get("COLUMNS", "")
    return int(value) if value.isdigit() and int(value) > 0 else None


def basename(path):
    trimmed = path.rstrip("/")
    return trimmed.rsplit("/", 1)[-1] if trimmed else ("/" if path else "")


def badge(transcript, environ):
    """`● LABEL`: CLAUDE_PROFILE, else the name of a non-default config folder
    (~/.claude-<name>) read from the transcript path, or from CLAUDE_CONFIG_DIR
    when there is no transcript. A name is cut at an `@`, and a profile name
    the cut empties gives way to the folder name. Magenta for a named folder."""
    named = f"{environ.get('HOME', '')}/.claude-"
    folder = ""
    if transcript.startswith(named) and "/" in transcript[len(named):]:
        folder = transcript[len(named):].split("/", 1)[0]
    elif transcript == "" and environ.get("CLAUDE_CONFIG_DIR", "").startswith(named):
        folder = environ["CLAUDE_CONFIG_DIR"][len(named):]
    label = environ.get("CLAUDE_PROFILE", "").split("@")[0] or folder.split("@")[0]
    if label == "":
        return ""
    shown = re.sub(r"[a-z]+", lambda low: low.group(0).upper(), label)
    return f"{MAG if folder else YEL}{B}● {shown}{R}"


GIT_CACHE_TTL_SECONDS = 15


def _git_dir_of(cwd):
    """Locate `.git` directory (or linked worktree gitdir) by walking up from `cwd`."""
    cur = Path(cwd).resolve()
    for folder in (cur, *cur.parents):
        dot_git = folder / ".git"
        if dot_git.is_dir():
            return dot_git
        if dot_git.is_file():
            try:
                line = dot_git.read_text(encoding="utf-8", errors="replace").splitlines()[0]
                if line.startswith("gitdir:"):
                    target = Path(line.split(":", 1)[1].strip())
                    return target if target.is_absolute() else (folder / target).resolve()
            except (OSError, IndexError):
                return None
    return None


def _git_fingerprint(cwd, git_dir):
    """Cheap stat fingerprint of git index/HEAD/refs + cwd mtime."""
    paths = [Path(cwd), git_dir / "HEAD", git_dir / "index", git_dir / "packed-refs"]
    try:
        head_text = (git_dir / "HEAD").read_text(encoding="utf-8", errors="replace").strip()
        if head_text.startswith("ref: "):
            ref = head_text[5:].strip()
            paths.append(git_dir / ref)
            commondir = git_dir / "commondir"
            if commondir.is_file():
                common = (git_dir / commondir.read_text(encoding="utf-8").strip()).resolve()
                paths.append(common / ref)
                paths.append(common / "packed-refs")
    except OSError:
        pass
    stamp = []
    for p in paths:
        try:
            st = p.stat()
            stamp.append((str(p), st.st_mtime_ns, st.st_size))
        except OSError:
            stamp.append((str(p), 0, 0))
    return stamp


def _read_git_cache(cwd):
    """Return (cache_path, fp, cached_state_or_miss) where miss is False."""
    git_dir = _git_dir_of(cwd)
    if git_dir is None:
        return None, None, False
    fp = [list(x) for x in _git_fingerprint(cwd, git_dir)]
    key = hashlib.sha256(str(Path(cwd).resolve()).encode("utf-8")).hexdigest()[:16]
    cache_path = Path(tempfile.gettempdir()) / f"colloid-statusline-git-{key}.json"
    try:
        cached = json.loads(cache_path.read_text(encoding="utf-8"))
        if (isinstance(cached, dict)
                and time.time() - float(cached.get("ts", 0)) < GIT_CACHE_TTL_SECONDS
                and cached.get("fp") == fp):
            val = cached.get("state")
            return cache_path, fp, (tuple(val) if isinstance(val, list) and len(val) == 4 else None)
    except (OSError, ValueError, TypeError):
        pass
    return cache_path, fp, False


def git_state(cwd, environ, run):
    """(branch, changed paths, ahead, behind) of the work tree at cwd, or None outside one.

    Caches the result in `$TMPDIR` keyed by `.git/{HEAD,index,ref}` and `cwd`
    stat fingerprints (expiring after 15 s) so idle 5 s status-line refreshes
    avoid repeated full-tree `git status` walks; bypassed when tests pin
    `COLLOID_STATUSLINE_NOW` or pass a custom runner.
    """
    cache_path, fp = None, None
    if cwd and run is subprocess.run and not environ.get("COLLOID_STATUSLINE_NOW"):
        cache_path, fp, hit = _read_git_cache(cwd)
        if hit is not False:
            return hit

    env = {**environ, "GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"}
    done = run(["git", "status", "--porcelain=v2", "--branch"], cwd=cwd, env=env, capture_output=True, text=True)
    if done.returncode != 0:
        return None
    head, ahead, behind, changed = "", 0, 0, 0
    for line in done.stdout.splitlines():
        if line.startswith("# branch.head "):
            head = line[len("# branch.head "):]
        elif line.startswith("# branch.ab "):
            plus, minus = line[len("# branch.ab "):].split()
            ahead, behind = int(plus), -int(minus)
        elif not line.startswith("#"):
            changed += 1
    if head == "(detached)":
        head = run(["git", "rev-parse", "--short", "HEAD"], cwd=cwd, env=env, capture_output=True, text=True).stdout.strip()
    result = (head, changed, ahead, behind)
    if cache_path is not None:
        try:
            tmp = cache_path.with_suffix(f".{os.getpid()}.tmp")
            tmp.write_text(json.dumps({"ts": time.time(), "fp": fp, "state": list(result)}), encoding="utf-8")
            os.replace(tmp, cache_path)
        except OSError:
            pass
    return result


def identity_row(status, environ, run):
    cwd = text_of(at(status, "workspace", "current_dir"))
    added = text_of(at(status, "cost", "total_lines_added")) or "0"
    removed = text_of(at(status, "cost", "total_lines_removed")) or "0"
    pr_number = text_of(at(status, "pr", "number"))
    pr_state = text_of(at(status, "pr", "review_state"))
    worktree = at(status, "workspace", "git_worktree")
    if worktree is None or worktree is False:
        worktree = at(status, "worktree", "name")
    worktree = text_of(worktree)
    session_name = text_of(at(status, "session_name"))
    duration = whole(at(status, "cost", "total_duration_ms"))
    vim = text_of(at(status, "vim", "mode"))

    shown = badge(text_of(at(status, "transcript_path")), environ)
    row = shown
    if cwd:
        run_in = cwd if os.path.isdir(cwd) else None
        row += (SEP if shown else "") + f"{GREEN} {basename(cwd)}{R}"
        state = git_state(run_in, environ, run)
        if state:
            branch, changed, ahead, behind = state
            row += f" {MAG} {branch}{R}"
            if changed:
                row += f" {YEL}●{changed}{R}"
            if ahead:
                row += f" {CYAN}↑{ahead}{R}"
            if behind:
                row += f" {ORANGE}↓{behind}{R}"
    if added != "0" or removed != "0":
        row += f"  {DIM}{R} {GREEN}+{added}{R} {RED}−{removed}{R}"
    if pr_number:
        pr_colour, pr_icon = {
            "approved": (GREEN, "✓"), "changes_requested": (RED, "✗"), "draft": (DIM, "◌"),
        }.get(pr_state, (BLUE, "○"))
        row += f"{SEP}{pr_colour} #{pr_number} {pr_icon}{R}"
    if worktree:
        row += f"{SEP}{CYAN} {worktree}{R}"
    if session_name:
        row += f"{SEP}{DIM}{session_name}{R}"
    if duration is not None and duration > 0:
        minutes = duration // 60000
        elapsed = f"{minutes // 60}h{minutes % 60:02d}m" if minutes >= 60 else f"{minutes}m"
        row += f"{SEP}{DIM}󰔛 {elapsed}{R}"
    if vim:
        row += f"{SEP}{BLUE}{B}{vim}{R}"
    return row


def thousands(count):
    return f"{count / 1000000:.1f}M" if count >= 1000000 else f"{count // 1000}K"


def limit(label, used, left):
    percent = whole(used)
    shade = RED if percent >= 90 else ORANGE if percent >= 70 else FG
    row = f"{SEP}{DIM}{label}{R} {shade}{percent}%{R}"
    return row + (f" {DIM}↻{left}{R}" if left else "")


def model_row(status, now):
    model = text_of(at(status, "model", "display_name")) or "?"
    effort = text_of(at(status, "effort", "level"))
    row = f"{FG}{B}{model}{R}"
    if effort:
        row += f" {DIM}⚡{R} {FG}{effort}{R}"
    if at(status, "thinking", "enabled") is True:
        row += f" {MAG}󰧑{R}"
    if at(status, "fast_mode") is True:
        row += f" {ORANGE}󱐋fast{R}"

    percent = whole(at(status, "context_window", "used_percentage"))
    if percent is not None:
        filled = max(0, min(BAR_WIDTH, percent * BAR_WIDTH // 100))
        shade = RED if percent >= 85 else ORANGE if percent >= 60 else GREEN
        usage = at(status, "context_window", "current_usage") or {}
        used = sum(whole(usage.get(key)) or 0 for key in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
        size = whole(at(status, "context_window", "context_window_size")) or DEFAULT_CONTEXT_SIZE
        bar = "━" * filled + "┄" * (BAR_WIDTH - filled)
        row += f"{SEP}{shade}{bar}{R} {shade}{thousands(used)}{R}{DIM}/{thousands(size)}{R}"

    five_hour = at(status, "rate_limits", "five_hour", "used_percentage")
    if whole(five_hour) is not None:
        reset = whole(at(status, "rate_limits", "five_hour", "resets_at"))
        left = ""
        if reset is not None:
            seconds = max(0, reset - now)
            left = f"{seconds // 3600}h{seconds % 3600 // 60:02d}m"
        row += limit("5h", five_hour, left)
    seven_day = at(status, "rate_limits", "seven_day", "used_percentage")
    if whole(seven_day) is not None:
        row += limit("7d", seven_day, "")

    style = text_of(at(status, "output_style", "name"))
    if style and style != "default":
        row += f"{SEP}{DIM}style:{style}{R}"
    return row


def readout_rows(repo, session):
    """The readouts row and the agent-rates row, each empty when it has nothing to say."""
    sys.path.insert(0, str(repo / ".agents" / "hooks" / "lib"))
    try:
        import readout
        row, rates = readout.strip_rows(repo, session)
    except Exception as error:
        print(f"statusline: readout reader failed: {error!r}", file=sys.stderr)
        return "readouts: reader failed", ""
    return row, rates


def drawn(line):
    return f"{FG}{line.replace(READOUT_SEPARATOR, SEP)}{R}" if line else ""


def layout(identity, model, width):
    """One row when identity and model fit `width` together, else two."""
    if identity and model and width is not None and visible_width(identity) + len(JOIN) + visible_width(model) <= width - MARGIN:
        return [identity + JOIN + model]
    return [row for row in (identity, model) if row]


def draw(status, repo, environ, run, now):
    rows = layout(identity_row(status, environ, run), model_row(status, now), columns(environ))
    readouts, rates = readout_rows(repo, text_of(at(status, "session_id")))
    rows += [row for row in (drawn(readouts), drawn(rates)) if row]
    return "".join(row + "\n" for row in rows)


def own_status_line(raw, environ, run):
    """The person's own user status line, run on the same JSON; what a switched-off strip shows."""
    # A user status line that runs this script again would loop; the marker
    # stops the second pass.
    if environ.get("COLLOID_STATUS_DELEGATED"):
        return 0
    settings = os.path.join(environ.get("CLAUDE_CONFIG_DIR") or os.path.join(environ.get("HOME", ""), ".claude"), "settings.json")
    own = ""
    try:
        if os.path.exists(settings):
            with open(settings, encoding="utf-8") as source:
                own = (json.load(source).get("statusLine") or {}).get("command", "")
    except (OSError, ValueError, AttributeError) as error:
        print(f"status strip: switched off, and {settings} is unreadable")
        print(f"statusline: {error!r}", file=sys.stderr)
        return 0
    if not own:
        return 0
    sys.stdout.flush()
    return run(["bash", "-c", own], input=raw, env={**environ, "COLLOID_STATUS_DELEGATED": "1"}).returncode


def main(argv, environ, raw, run):
    repo = Path(argv[1])
    sys.path.insert(0, str(repo / ".agents" / "hooks" / "lib"))
    import config
    if not config.read(config.load(str(repo / ".agents" / "config.json")), "hooks.status_strip.enabled", True):
        return own_status_line(raw, environ, run)
    try:
        status = json.loads(raw)
    except ValueError as error:
        print("status strip: the status JSON is unreadable")
        print(f"statusline: {error!r}", file=sys.stderr)
        return 0
    now = int(environ.get("COLLOID_STATUSLINE_NOW") or time.time())
    sys.stdout.buffer.write(draw(status, repo, environ, run, now).encode("utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv, dict(os.environ), sys.stdin.buffer.read(), subprocess.run))
