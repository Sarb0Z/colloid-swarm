#!/usr/bin/env python3
"""Drive the push check against fixture repositories.

`push_refs` must give git's own answer to "which refs does this push move",
offline: each row runs a push form against a work repository whose remote is
`https://example.invalid/…`, so a network leak fails fast instead of hanging,
and whose remote-tracking refs stand in for the remote.

Every git the test runs has GIT_DIR and the other GIT_* variables cleared, and
HOME points at an empty folder, so neither the repository under test nor the
operator's own git configuration decides a row.
"""

import json
import os
import pathlib
import textwrap
import subprocess
import sys
import tempfile
import time

here = pathlib.Path(__file__).resolve().parent
lib = here / "hooks" / "lib"
sys.path.insert(0, str(lib))
import protected_push  # noqa: E402
import push_refs  # noqa: E402

fails = 0


def check(name, ok, detail=""):
    global fails
    if ok:
        print(f"ok    {name}")
    else:
        fails += 1
        print(f"FAIL  {name}{(chr(10) + '  ' + str(detail)) if detail else ''}")


SCRATCH = tempfile.TemporaryDirectory(prefix="test-push-check-")
home = pathlib.Path(SCRATCH.name) / "home"
home.mkdir()
for key in [k for k in os.environ if k.startswith("GIT_")]:
    del os.environ[key]
os.environ.update(HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"))
git_env = dict(os.environ, GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
URL = "https://example.invalid/fixture.git"


def git(cwd, *args, stdin=None):
    done = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, text=True,
                          env=git_env, input=stdin)
    if done.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {done.stderr}")
    return done.stdout.strip()


def commit(work, files, message):
    for path, text in files.items():
        target = work / path
        if text is None:
            target.unlink()
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text)
    git(work, "add", "-A")
    git(work, "commit", "-q", "-m", message)
    return git(work, "rev-parse", "HEAD")


def publish(work, branch, sha, remote="origin"):
    """Record `sha` as the remote's `branch`, as a fetch would."""
    git(work, "update-ref", f"refs/remotes/{remote}/{branch}", sha)


SANCTIONED = {"tests": {"sanctioned": [{"tests": ["t/a.sh"], "depends_on": ["t/conftest.py"]}]}}


def fixture(object_format="sha1", policy=None):
    """A work repository on `main` whose remote `origin` is at its first
    commit, with `origin/HEAD` set and `main` tracking `origin/main`; `policy`
    is the first commit's `.agents/policy.json`, when given."""
    root = pathlib.Path(tempfile.mkdtemp(dir=SCRATCH.name))
    work = root / "work"
    git(root, "init", "-q", "-b", "main", f"--object-format={object_format}", str(work))
    files = {"t/a.sh": "one\ntwo\n", "README": "r\n"}
    if policy is not None:
        files[".agents/policy.json"] = json.dumps(policy)
    base = commit(work, files, "base")
    git(work, "remote", "add", "origin", URL)
    publish(work, "main", base)
    git(work, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
    git(work, "branch", "-q", "-u", "origin/main")
    return work, base


def pairs(work, args, globals=()):
    return push_refs.pairs(list(globals), list(args), str(work))


def uncomputable(work, args, globals=()):
    try:
        return f"computed {pairs(work, args, globals)}"
    except push_refs.Uncomputable as error:
        return str(error)


P = push_refs.Pair
EMPTY = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

# --- which refs move ------------------------------------------------------------

work, base = fixture()
tip = commit(work, {"t/a.sh": "one\ntwo\nthree\n"}, "edit")
for args in ([], ["origin", "main"], ["-q"], ["--quiet"], ["origin", "--", "main"], ["origin", "HEAD"]):
    got = pairs(work, args)
    check(f"git push {' '.join(args)} moves main from the remote's commit to HEAD",
          got == [P("origin", "refs/heads/main", base, tip)], got)

git(work, "branch", "lane-x", base)
git(work, "checkout", "-q", "lane-x")
lane = commit(work, {"t/b.sh": "b\n"}, "lane work")
git(work, "checkout", "-q", "main")
for args in (["-u", "origin", "lane-x"], ["-uq", "origin", "lane-x"], ["origin", "lane-x"]):
    got = pairs(work, args)
    check(f"git push {' '.join(args)}: a new branch is compared with its merge-base with origin/HEAD",
          got == [P("origin", "refs/heads/lane-x", base, lane)], got)
check("a dry run of -u writes no upstream",
      subprocess.run(["git", "-C", str(work), "config", "branch.lane-x.remote"], env=git_env,
                     capture_output=True).returncode == 1)
got = pairs(work, ["origin", "lane-x:main"])
check("git push origin lane-x:main moves main to lane-x's commit",
      got == [P("origin", "refs/heads/main", base, lane)], got)
got = pairs(work, ["origin", "refs/heads/zz*:refs/heads/zz*"])
check("a pattern refspec matching no branch moves nothing", got == [], got)

publish(work, "lane-x", lane)
for args in (["origin", ":lane-x"], ["--delete", "origin", "lane-x"]):
    got = pairs(work, args)
    check(f"git push {' '.join(args)} deletes lane-x: from its remote commit to the empty tree",
          got == [P("origin", "refs/heads/lane-x", lane, EMPTY)], got)
check("deleting a branch the remote-tracking refs lack is uncomputable",
      uncomputable(work, ["origin", ":refs/heads/nope"]) == "the remote-tracking refs do not show this branch",
      uncomputable(work, ["origin", ":refs/heads/nope"]))

# --all with one branch behind its remote-tracking ref: git rejects that one,
# which is said, and the accepted refs still count.
git(work, "branch", "stale", base)
publish(work, "stale", tip)
try:
    got = pairs(work, ["--all"])
    check("git push --all with a stale branch says git would reject it", False, got)
except push_refs.Rejected as error:
    check("git push --all with a stale branch says git would reject it, and keeps the accepted refs",
          str(error) == "git would reject this push against the remote-tracking refs, which may be stale"
          and error.pairs == [P("origin", "refs/heads/main", base, tip)], (str(error), error.pairs))
got = pairs(work, ["--mirror"])
check("git push --mirror lists no HEAD deletion",
      not any(p.ref == "refs/heads/HEAD" or p.new == EMPTY for p in got)
      and P("origin", "refs/heads/main", base, tip) in got, got)
git(work, "branch", "-q", "-D", "stale")
git(work, "update-ref", "-d", "refs/remotes/origin/stale")

git(work, "tag", "published", base)
git(work, "tag", "-a", "-m", "new", "fresh", tip)
got = pairs(work, ["--tags"])
check("git push --tags: a tag already on origin/HEAD is not new, an unpublished one is",
      [p.ref for p in got] == ["refs/tags/fresh"] and got[0].old == base, got)
got = pairs(work, ["--follow-tags"])
check("git push --follow-tags carries the annotated tag on the pushed commit",
      sorted(p.ref for p in got) == ["refs/heads/main", "refs/tags/fresh"], got)

git(work, "update-ref", "-d", "--no-deref", "refs/remotes/origin/HEAD")
got = pairs(work, ["origin", "lane-x:refs/heads/fresh-branch"])
check("with no origin/HEAD a new branch is compared with the empty tree",
      got == [P("origin", "refs/heads/fresh-branch", EMPTY, lane)], got)
git(work, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/gone")
got = pairs(work, ["origin", "lane-x:refs/heads/fresh-branch"])
check("an origin/HEAD naming a deleted branch counts as no origin/HEAD",
      got == [P("origin", "refs/heads/fresh-branch", EMPTY, lane)], got)

# --- nothing leaves the machine, nothing the command names runs ----------------

work, base = fixture()
commit(work, {"t/a.sh": "edit\n"}, "edit")
start = time.monotonic()
reason = uncomputable(work, ["https://example.invalid/other.git", "main"])
check("a raw https URL with no remote is uncomputable, fast",
      reason == "it goes to a URL the guard cannot read offline" and time.monotonic() - start < 5, reason)
marker = work.parent / "ran"
programs = work.parent / "programs"
programs.mkdir()
(programs / "git-receive-pack").write_text(f"#!/bin/sh\ntouch {marker}\n")
(programs / "git-receive-pack").chmod(0o755)
for args, globals in ((["--receive-pack=x"], ()), (["--exec=x"], ()), (["--receive", "x"], ()),
                      ([], ("--config-env=core.sshCommand=X",)), ([], (f"--exec-path={programs}",)),
                      ([], ("-c", "core.sshCommand=touch x"))):
    reason = uncomputable(work, args, globals)
    check(f"git {' '.join(globals)} push {' '.join(args)} is uncomputable",
          not reason.startswith("computed") and not marker.exists(), reason)
for globals in (("--config-env=core.sshCommand=X",), ("-c", "core.sshCommand=touch x")):
    reason = uncomputable(work, [], globals)
    check(f"git {' '.join(globals)} push: a fixed reason that does not echo the option",
          reason == "it carries a git option the guard does not run", reason)
hooks = work.parent / "hooks"
hooks.mkdir()
(hooks / "pre-push").write_text(f"#!/bin/sh\ntouch {marker}\n")
(hooks / "pre-push").chmod(0o755)
git(work, "config", "core.hooksPath", str(hooks))
pairs(work, [])
check("the repository's pre-push hook does not run", not marker.exists())
git(work, "config", "--unset", "core.hooksPath")

git(work, "remote", "add", "odd", "https://example.invalid/odd.git")
git(work, "config", "--replace-all", "remote.odd.fetch", "+refs/heads/main:refs/remotes/odd/main")
reason = uncomputable(work, ["odd", "main"])
check("a remote whose fetch refspec is not git's default is uncomputable",
      reason == "the remote's fetch refspec is not git's default, so its branches are unknown", reason)
check("its reason names no temporary path", "push-refs-" not in reason, reason)

git(work, "config", "url.https://mirror.invalid/.pushInsteadOf", "https://example.invalid/")
got = pairs(work, [])
check("a configured pushInsteadOf prefix still reaches the shadow",
      [p.ref for p in got] == ["refs/heads/main"], got)
git(work, "config", "--unset", "url.https://mirror.invalid/.pushInsteadOf")

reason = uncomputable(work, [], ("-c", "remote.pushDefault=odd"))
check("an agent's -c remote.pushDefault is carried: the push goes to odd",
      reason == "the remote's fetch refspec is not git's default, so its branches are unknown", reason)
git(work, "config", "alias.p", "push")
reason = uncomputable(work, [], ("-c", "alias.q=push"))
check("an agent's -c alias.* key is accepted and not carried", reason.startswith("computed"), reason)

# A sha256 repository needs a sha256 shadow.
work, base = fixture("sha256")
tip = commit(work, {"t/a.sh": "edit\n"}, "edit")
got = pairs(work, [])
check("a sha256 repository's push is computed", got == [P("origin", "refs/heads/main", base, tip)], got)

# A local-path remote is shadowed like a network one, so no program its own
# configuration names runs; a local path that is no remote is not read.
work, base = fixture()
bare = work.parent / "bare.git"
git(work.parent, "init", "-q", "--bare", "-b", "main", str(bare))
other = work.parent / "other.git"
git(work.parent, "init", "-q", "--bare", "-b", "main", str(other))
(bare / "objects" / "info" / "alternates").write_text(str(other / "objects") + "\n")
marker = work.parent / "alternate-refs-ran"
git(bare, "config", "core.alternateRefsCommand", f"touch {marker}; true")
git(work, "remote", "set-url", "origin", str(bare))
git(work, "push", "-q", "origin", "main")
marker.unlink(missing_ok=True)                  # the fixture's own real push ran it
tip = commit(work, {"t/a.sh": "edit\n"}, "edit")
got = pairs(work, [])
check("a local-path remote is shadowed: the push is computed",
      got == [P("origin", "refs/heads/main", base, tip)], got)
check("the local remote's core.alternateRefsCommand does not run", not marker.exists())
git(other, "config", "core.alternateRefsCommand", f"touch {marker}; true")
(other / "objects" / "info" / "alternates").write_text(str(bare / "objects") + "\n")
reason = uncomputable(work, [str(other), "main"])
check("a local path that is no remote is uncomputable, and not read",
      reason == "it goes to a local repository with no remote-tracking refs" and not marker.exists(), reason)
git(work, "remote", "add", "fresh", str(other))
reason = uncomputable(work, ["fresh", "main"])
check("a local-path remote with no remote-tracking refs is uncomputable",
      reason == "it goes to a local repository with no remote-tracking refs", reason)

# A file:// remote is keyed by its URL as written: a new branch is compared
# with its merge-base, not the empty tree.
work, base = fixture()
bare = work.parent / "bare.git"
git(work.parent, "init", "-q", "--bare", "-b", "main", str(bare))
git(work, "remote", "set-url", "origin", f"file://{bare}")
git(work, "checkout", "-q", "-b", "lane-f")
lane = commit(work, {"t/b.sh": "b\n"}, "lane")
got = pairs(work, ["origin", "lane-f"])
check("a file:// remote's new branch is compared with its merge-base",
      got == [P("origin", "refs/heads/lane-f", base, lane)], got)

# A template folder from the machine's git configuration is not copied into
# the shadow, and no hook runs while it is built.
work, base = fixture()
commit(work, {"t/a.sh": "edit\n"}, "edit")
template = pathlib.Path(SCRATCH.name) / "template"
(template / "hooks").mkdir(parents=True)
marker = pathlib.Path(SCRATCH.name) / "template-hook-ran"
(template / "hooks" / "reference-transaction").write_text(f"#!/bin/sh\ntouch {marker}\n")
(template / "hooks" / "reference-transaction").chmod(0o755)
(home / ".gitconfig").write_text(f"[init]\n\ttemplateDir = {template}\n")
try:
    pairs(work, [])
finally:
    (home / ".gitconfig").unlink()
check("a configured init.templateDir hook does not run while the shadow is built", not marker.exists())

# --- aliases --------------------------------------------------------------------

git(work, "config", "alias.p", "push -u")
check("a configured alias expands to its verb and arguments",
      push_refs.expand([], "p", ["origin"], str(work)) == ("push", ["-u", "origin"]),
      push_refs.expand([], "p", ["origin"], str(work)))
check("an alias given with -c expands",
      push_refs.expand(["-c", "alias.q=push"], "q", [], str(work)) == ("push", []),
      push_refs.expand(["-c", "alias.q=push"], "q", [], str(work)))
git(work, "config", "alias.s", "!git push")
check("a shell alias stays a generic command", push_refs.expand([], "s", [], str(work)) is None)
git(work, "config", "alias.status", "push")
check("an alias that names a built-in is ignored, as git ignores it",
      push_refs.expand([], "status", [], str(work)) == ("status", []))

# --- what the prompt names ------------------------------------------------------

CLOSING = "Approve only if you meant these changes."


def named(work, args=()):
    where = push_refs.where([], str(work))
    return protected_push.line([(where, pairs(work, args))])


def names(items):
    return f"This push changes sanctioned tests or what they depend on: {items}. {CLOSING}"


work, base = fixture(policy=SANCTIONED)
commit(work, {"t/a.sh": "one\nx\ny\nz\n"}, "edit a")
got = named(work)
check("an edited sanctioned test is named with its counts", got == names("t/a.sh (+3 −1)"), got)
commit(work, {"t/a.sh": None}, "delete a")
got = named(work)
check("a deleted sanctioned test is named (deleted)", got == names("t/a.sh (deleted)"), got)

work, base = fixture(policy=SANCTIONED)
git(work, "checkout", "-q", "-b", "lane-x")
commit(work, {"t/conftest.py": "fixture\n"}, "add conftest")
got = named(work, ["origin", "lane-x"])
check("a dependency added on a new branch is named (added)", got == names("t/conftest.py (added)"), got)
git(work, "checkout", "-q", "main")
commit(work, {"README": "changed\n"}, "readme")
check("a push changing no protected path names nothing", named(work) is None, named(work))

work, base = fixture(policy=SANCTIONED)
publish(work, "main", commit(work, {"t/a.sh": "newer\n"}, "newer"))
commit(work, {"t/a.sh": "one\ntwo\n"}, "back to the older blob")
got = named(work)
check("a sanctioned test reverted to an older blob is named", got is not None and "t/a.sh" in got, got)

work, base = fixture(policy=SANCTIONED)
commit(work, {".agents/policy.json": json.dumps({"tests": {"sanctioned": []}}), "t/a.sh": "one\ntwo\nthree\n"},
       "unsanction and edit")
got = named(work)
check("a commit that removes the entry and edits the test names both",
      got == names("policy.json `tests` key, t/a.sh (+1 −0)"), got)

work, base = fixture(policy={"tests": {"sanctioned": []}})
commit(work, {".agents/policy.json": json.dumps(
    {"tests": {"sanctioned": [], "quarantine": [{"path": "t/a.sh", "expires": "2027-01-01"}]}})}, "quarantine")
got = named(work)
check("a quarantine entry added with no sanctioned entry names the tests key",
      got == names("policy.json `tests` key"), got)

work, base = fixture(policy={"tests": {"sanctioned": []}})
commit(work, {".agents/policy.json": json.dumps(
    {"tests": {"sanctioned": []}, "check_time": {"rebaseline": {"bash .agents/x.sh": "2026-12-12"}}})}, "rebaseline")
got = named(work)
check("a check_time change is named in the push line", got == names("policy.json `check_time` key"), got)

work, base = fixture(policy=SANCTIONED)
commit(work, {".agents/policy.json": json.dumps({"tests": {"sanctioned": "t/a.sh"}})}, "valid JSON, wrong shape")
try:
    check("a pushed policy.json the loader refuses is unreadable", False, named(work))
except push_refs.Uncomputable as error:
    check("a pushed policy.json the loader refuses is unreadable",
          str(error) == "a pushed policy.json is unreadable", error)

# Twelve protected files and a tests-key change: the prefix and the line fit
# eight lines at 68 columns, with the policy item first and the closing kept.
many = [f"t/suite/sanctioned-feature-check-{n:02}.sh" for n in range(12)]
work, base = fixture(policy={"tests": {"sanctioned": [{"tests": ["t/suite/*.sh"]}]}})
commit(work, {**{path: "x\n" for path in many},
              ".agents/policy.json": json.dumps({"tests": {"sanctioned": [{"tests": ["t/suite/*.sh"]}],
                                                           "files": ["t/**"]}})}, "twelve")
got = named(work) or ""
wrapped = textwrap.wrap(f"git push publishes commits to the remote. {got}", 68)
check("twelve files fit eight lines at 68 columns", len(wrapped) <= 8, "\n".join(wrapped))
check("the policy item comes first and the list ends with 'and <N> more'",
      got.startswith("This push changes sanctioned tests or what they depend on: policy.json `tests` key, ")
      and got.endswith(f" more. {CLOSING}") and ", and " in got, got)

# A push moving more changed refs than the ceiling is not computed.
work, base = fixture(policy=SANCTIONED)
for n in range(50):
    git(work, "branch", f"b{n:02}", commit(work, {f"f{n:02}": "x\n"}, f"c{n}"))
git(work, "update-ref", "-d", "refs/heads/b49")     # 49 new branches and main: 50 refs
start = time.monotonic()
named(work, ["--all"])
check("fifty changed refs are computed in under 5 s", time.monotonic() - start < 5,
      f"{time.monotonic() - start:.1f} s")
git(work, "branch", "b50", "HEAD")
try:
    named(work, ["--all"])
    check("fifty-one changed refs are uncomputable", False, "computed")
except push_refs.Uncomputable as error:
    check("fifty-one changed refs are uncomputable", str(error) == "the push moves more than 50 refs", error)

# Where tests are sanctioned: any side the push touches.
work, base = fixture(policy=SANCTIONED)
commit(work, {".agents/policy.json": "{}"}, "unsanction locally")
where = push_refs.where([], str(work))
check("an entry only on origin/main counts", protected_push.sanctioned_anywhere(where, pairs(work, [])))
work, base = fixture(policy={})
git(work, "checkout", "-q", "-b", "lane-x")
commit(work, {".agents/policy.json": json.dumps(SANCTIONED)}, "sanction on the branch")
(work / ".agents" / "policy.json").write_text("{}")
where = push_refs.where([], str(work))
check("an entry only on the pushed branch counts",
      protected_push.sanctioned_anywhere(where, pairs(work, ["origin", "lane-x"])))
root = pathlib.Path(tempfile.mkdtemp(dir=SCRATCH.name))
git(root, "init", "-q", "-b", "main")
commit(root, {"README": "r\n"}, "no policy")
git(root, "checkout", "-q", "-b", "new")
where = push_refs.where([], str(root))
check("no entry on any side, no upstream and no policy.json at HEAD: not sanctioned",
      not protected_push.sanctioned_anywhere(where, []))
(root / ".agents").mkdir()
(root / ".agents" / "policy.json").write_text("{broken")
check("a working policy.json that does not parse counts as sanctioned",
      protected_push.sanctioned_anywhere(where, []))

# --- the publish guard, as the hook runs it -------------------------------------

GUARD = lib / "guard-publish.py"
PUSH = "git push publishes commits to the remote."
ALONE = "Run git push as its own command so its prompt can name protected test changes."


def guard(work, command, mode="default", **extra):
    """The guard's PreToolUse output for a Bash call run from `work`, or None.
    The guard process starts in `work` too, as the hook does in a session
    there, so no row depends on the folder the test runs from."""
    payload = {"tool_name": "Bash", "tool_input": {"command": command}, "permission_mode": mode,
               "cwd": str(work), **extra}
    result = subprocess.run([sys.executable, str(GUARD), str(work)], input=json.dumps(payload),
                            capture_output=True, text=True, env=os.environ, cwd=work)
    if result.returncode:
        raise RuntimeError(result.stderr)
    return json.loads(result.stdout)["hookSpecificOutput"] if result.stdout.strip() else None


def reason_of(work, command, **extra):
    out = guard(work, command, **extra)
    return out["permissionDecisionReason"] if out and out["permissionDecision"] == "ask" else out


def token(work, call_id, text):
    path = work / ".agents" / f".publish-approved-{call_id}"
    path.write_bytes(text.encode("utf-8") if isinstance(text, str) else text)
    return path


work, base = fixture(policy=SANCTIONED)
commit(work, {"t/a.sh": "one\nx\ny\nz\n"}, "edit a")
got = reason_of(work, "git push")
check("the prompt starts with the push sentence and the protected line",
      isinstance(got, str) and got.startswith(f"{PUSH} {names('t/a.sh (+3 −1)')}"), got)
for command in ("git push -q", "git push --quiet", "git push origin -- main", "git -c alias.p=push p"):
    got = reason_of(work, command)
    check(f"{command}: named exactly as git push", isinstance(got, str)
          and got.startswith(f"{PUSH} {names('t/a.sh (+3 −1)')}"), got)
git(work, "config", "alias.p", "push")
got = reason_of(work, "git p")
check("a configured alias.p = push is asked and named", isinstance(got, str) and "t/a.sh (+3 −1)" in got, got)
git(work, "config", "alias.sp", "!git push")
check("a shell alias stays a generic command: no decision", guard(work, "git sp") is None, guard(work, "git sp"))
for command in ("git push -n --no-dry-run", "git push -o n"):
    got = reason_of(work, command)
    check(f"{command}: a real push, asked and named", isinstance(got, str) and "t/a.sh" in got, got)
git(work, "config", "push.pushOption", "n")
got = reason_of(work, "git push")
check("a push option from push.pushOption: asked and named", isinstance(got, str) and "t/a.sh" in got, got)
git(work, "config", "--unset", "push.pushOption")
got = uncomputable(work, [], globals=["-c", "push.pushOption=n"])
check("a push option from `git -c push.pushOption` is dropped too: main's move computed",
      got == f"computed {[P('origin', 'refs/heads/main', base, git(work, 'rev-parse', 'HEAD'))]}", got)
# git reads `--` as an option's value, and stops reading options at `--end-of-options`.
for command in ("git push -q --repo -- origin main", "git push -o x --end-of-options origin"):
    got = reason_of(work, command)
    check(f"{command}: a real push, asked and named", isinstance(got, str) and "t/a.sh" in got, got)
dash_n, _ = fixture(policy=SANCTIONED)
git(dash_n, "remote", "add", "--", "-n", URL)
got = reason_of(dash_n, "git push --end-of-options -n HEAD:main")
check("git push --end-of-options -n HEAD:main pushes to the remote named -n: asked",
      isinstance(got, str) and got.startswith(PUSH), got)
check("git push --no-dry-run -n: a dry run, no decision", guard(work, "git push --no-dry-run -n") is None)

lane_tree = work.parent / "lane-tree"
git(work, "worktree", "add", "-q", "-b", "lane-x", str(lane_tree), base)
commit(lane_tree, {"t/conftest.py": "f\n"}, "conftest on lane-x")
for command in ("git push origin lane-x", f"git -C {lane_tree} push origin lane-x", "git push -u origin lane-x"):
    got = reason_of(work, command)
    check(f"{command}: names the change git reports for it",
          isinstance(got, str) and got.startswith(f"{PUSH} {names('t/conftest.py (added)')}"), got)
got = reason_of(work, "git push origin lane-x:main")
check("git push origin lane-x:main names main's move to lane-x",
      isinstance(got, str) and "t/conftest.py (added)" in got and "t/a.sh" not in got, got)
got = reason_of(work, "git push --all")
check("git push --all names both branches' changes in one line",
      isinstance(got, str) and "t/a.sh (+3 −1)" in got and "t/conftest.py (added)" in got, got)
publish(work, "lane-x", git(lane_tree, "rev-parse", "HEAD"))
for command in ("git push origin :lane-x", "git push --delete origin lane-x"):
    got = reason_of(work, command)
    check(f"{command}: a deletion names what it removes",
          isinstance(got, str) and "t/conftest.py (deleted)" in got, got)
got = reason_of(work, "git push origin :refs/heads/nope")
check("deleting a ref the remote-tracking refs lack says it could not be computed",
      isinstance(got, str) and got.startswith(f"{PUSH} The protected state of this push could not be computed: "
                                              "the remote-tracking refs do not show this branch."), got)
got = reason_of(work, "git push origin 'refs/heads/zz*:refs/heads/zz*'")
check("a pattern refspec matching nothing names nothing",
      isinstance(got, str) and "sanctioned" not in got and "could not be computed" not in got, got)

for command, why in (("git push --receive-pack=x", "it names its own receive-pack program"),
                     ("git --config-env=core.sshCommand=X push", "it carries a git option the guard does not run"),
                     ("git push https://example.invalid/other.git main",
                      "it goes to a URL the guard cannot read offline")):
    # Where nothing is sanctioned, so a global other than -C is not refused.
    loose, _ = fixture(policy={})
    start = time.monotonic()
    got = reason_of(loose, command)
    check(f"{command}: the could-not-be-computed line with its fixed reason, fast",
          isinstance(got, str) and got.startswith(
              f"{PUSH} The protected state of this push could not be computed: {why}.")
          and time.monotonic() - start < 5, got)
out = guard(work, "git --config-env=core.sshCommand=X push")
check("where tests are sanctioned, a push carrying a git global other than -C is refused",
      out is not None and out["permissionDecisionReason"] == ALONE, out)
got = reason_of(work, "ssh host 'git push'")
check("a push over ssh is asked as today, with no protected line",
      isinstance(got, str) and "sanctioned" not in got and "could not be computed" not in got, got)

# A push that does not run alone, where tests are sanctioned, is refused in
# every mode, token or not.
(work / "x.sh").write_text("true\n")
(work / "deploy.sh").write_text("true\n")
(work / "package.json").write_text(json.dumps({"scripts": {"ship": "true", "postship": "git push",
                                                           "release": "vercel deploy",
                                                           "postrelease": "git push"}}))
(work / ".agents" / "policy.json").write_text(json.dumps(
    {**SANCTIONED, "hooks": {"guard_publish": {"outward_commands": ["deploy.sh"]}}}))
for command in ("git commit -am x && git push", "npm version patch && git push --follow-tags",
                "./x.sh && git push", "git fetch && git push", "echo main | xargs git push",
                "eval 'git push'", "npx -c 'git push'", "npm run ship", "eval 'npm publish; git push'",
                "npx -c 'vercel deploy && git push'", "npm run release", "GIT_DIR=.git git push",
                "env -C . git push", "./deploy.sh && git push", 'cd "$D" && git push',
                'git log -1 "$REV" && git push', "git -c core.pager=./x.sh log -1 && git push"):
    for mode in ("default", "auto"):
        token(work, "toolu_alone", "anything")
        out = guard(work, command, mode=mode, tool_use_id="toolu_alone")
        check(f"{command} ({mode}, with a token): refused",
              out is not None and out["permissionDecision"] == "deny" and out["permissionDecisionReason"] == ALONE,
              out)
(work / ".agents" / ".publish-approved-toolu_alone").unlink(missing_ok=True)
(work / ".agents" / "policy.json").write_text(json.dumps(SANCTIONED))
(work / "sub").mkdir()
for command in ("git status && git push", "git diff && git push", "git log -1 && git push", "cd sub && git push"):
    got = reason_of(work, command)
    check(f"{command}: asked and named", isinstance(got, str) and "t/a.sh (+3 −1)" in got, got)
commit(lane_tree, {"t/conftest.py": "g\n"}, "conftest edit on lane-x")
got = reason_of(work, "git push origin main && git push origin lane-x")
check("two pushes, each changing a different protected file: one line naming both",
      isinstance(got, str) and got.startswith(
          f"{PUSH} These pushes change sanctioned tests or what they depend on: t/a.sh (+3 −1), "
          f"t/conftest.py (+1 −1). {CLOSING}"), got)
check("git commit -am x && git push --dry-run is not refused",
      guard(work, "git commit -am x && git push --dry-run") is None)

work, base = fixture(policy=SANCTIONED)
commit(work, {".agents/policy.json": "{}"}, "unsanction locally")
git(work, "branch", "lane-x")
out = guard(work, "git commit -am x && git push origin lane-x")
check("an entry only on origin/main refuses a push that is not alone",
      out is not None and out["permissionDecisionReason"] == ALONE, out)
work, base = fixture(policy={})
git(work, "checkout", "-q", "-b", "lane-x")
commit(work, {".agents/policy.json": json.dumps(SANCTIONED)}, "sanction on the branch")
(work / ".agents" / "policy.json").write_text("{}")
git(work, "commit", "-q", "-am", "unsanction in the working tree")
git(work, "checkout", "-q", "main")
out = guard(work, "git commit -am x && git push origin lane-x~1:refs/heads/lane-x")
check("an entry only on the pushed commit refuses a push that is not alone",
      out is not None and out["permissionDecisionReason"] == ALONE, out)

work, base = fixture(policy={})
commit(work, {"t/a.sh": "edit\n"}, "edit")
got = reason_of(work, "git commit -am x && git push")
check("with no entry on any side a push that is not alone is asked as today",
      isinstance(got, str) and got.startswith(PUSH), got)
root = pathlib.Path(tempfile.mkdtemp(dir=SCRATCH.name))
git(root, "init", "-q", "-b", "main")
commit(root, {"README": "r\n"}, "no policy")
git(root, "remote", "add", "origin", URL)
git(root, "checkout", "-q", "-b", "new")
got = reason_of(root, "git commit -am x && git push -u origin new")
check("no upstream and no policy.json at HEAD: asked as today", isinstance(got, str) and got.startswith(PUSH), got)

# With no entry anywhere, a push destination git cannot name is not there, not
# a failure: each of these is asked, not refused.
for label, setup in (
        ("remote.pushDefault names a second remote", [("config", "remote.pushDefault", "second")]),
        ("branch.main.pushRemote names a second remote", [("config", "branch.main.pushRemote", "second")]),
        ("push.default is nothing", [("config", "push.default", "nothing")]),
        ("the upstream is a local branch", [("branch", "-q", "local-base", "HEAD~1"),
                                            ("branch", "-q", "--set-upstream-to=local-base")])):
    work, base = fixture(policy={})
    commit(work, {"t/a.sh": "edit\n"}, "edit")
    git(work, "remote", "add", "second", "https://example.invalid/second.git")
    for step in setup:
        git(work, *step)
    got = reason_of(work, "git commit -am x && git push")
    check(f"no entry anywhere and {label}: asked, not refused",
          isinstance(got, str) and got.startswith(PUSH), got)

# A push git would partly reject names the accepted refs and says the rest.
work, base = fixture(policy=SANCTIONED)
commit(work, {"t/a.sh": "one\nx\ny\nz\n"}, "edit a")
git(work, "branch", "stale", base)
publish(work, "stale", git(work, "rev-parse", "HEAD"))
got = reason_of(work, "git push --all")
check("git push --all with a stale branch names the accepted change and says git would reject the rest",
      isinstance(got, str) and got.startswith(
          f"{PUSH} {names('t/a.sh (+3 −1)')} The protected state of this push could not be computed: "
          "git would reject this push against the remote-tracking refs, which may be stale."), got)

# Auto mode, the dialog's token, and the session's directory.
work, base = fixture(policy=SANCTIONED)
commit(work, {"t/a.sh": "one\nx\ny\nz\n"}, "edit a")
out = guard(work, "git push", mode="auto")
check("in auto mode the deny carries the protected line and asks for it to be quoted",
      out["permissionDecision"] == "deny" and names("t/a.sh (+3 −1)") in out["permissionDecisionReason"]
      and out["permissionDecisionReason"].endswith(
          "Quote the protected-test line above to the operator word for word."), out)
shown = reason_of(work, "git push")
token(work, "toolu_ok", shown)
out = guard(work, "git push", mode="default", tool_use_id="toolu_ok")
check("a token holding the reason the dialog showed admits the push",
      out["permissionDecision"] == "allow", out)
clean, _ = fixture(policy=SANCTIONED)
token(work, "toolu_clean", reason_of(clean, "git push"))
out = guard(work, "git push", mode="default", tool_use_id="toolu_clean")
check("a token written for a clean directory does not admit a push carrying a protected change",
      out["permissionDecision"] == "ask", out)
token(work, "toolu_bytes", b"\xff\xfe")
out = guard(work, "git push", mode="default", tool_use_id="toolu_bytes")
check("an unreadable token is refused", out["permissionDecision"] == "ask", out)

# Twelve protected files and a tests-key change, from the session's directory
# and from the call's: the same protected text, inside the budget.
work, base = fixture(policy={"tests": {"sanctioned": [{"tests": ["t/suite/*.sh"]}]}})
commit(work, {**{path: "x\n" for path in many},
              ".agents/policy.json": json.dumps({"tests": {"sanctioned": [{"tests": ["t/suite/*.sh"]}],
                                                           "files": ["t/**"]}})}, "twelve")
from_call = reason_of(work, "git push")
from_session = reason_of(work, "git push", cwd_source="session")
resolved = os.path.realpath(work)
check("a session-directory run adds only `Computed in`, naming the push's directory",
      from_session.replace(f" Computed in {resolved}.", "") == from_call
      and f"Computed in {resolved}." in from_session, from_session)
for label, text in (("from the call", from_call), ("from the session", from_session)):
    protected = text[:text.index(CLOSING) + len(CLOSING)]
    check(f"the push sentence and the protected text fit eight lines at 68 columns ({label})",
          len(textwrap.wrap(protected, 68)) <= 8 and " more. " in protected
          and "on: policy.json `tests` key, " in protected, protected)
token(work, "toolu_session", from_session)
out = guard(work, "git push", mode="auto", tool_use_id="toolu_session")
check("the session run's reason, as a token, admits the hook's run", out["permissionDecision"] == "allow", out)

# Fifty changed refs in one judgment, within 5 s; fifty-one are not computed.
work, base = fixture(policy=SANCTIONED)
for n in range(50):
    git(work, "branch", f"b{n:02}", commit(work, {f"f{n:02}": "x\n"}, f"c{n}"))
git(work, "update-ref", "-d", "refs/heads/b49")
start = time.monotonic()
guard(work, "git push --all")
check("a push moving fifty changed refs is judged in under 5 s", time.monotonic() - start < 5,
      f"{time.monotonic() - start:.1f} s")
git(work, "branch", "b49", "HEAD")
got = reason_of(work, "git push --all")
check("fifty-one changed refs: the could-not-be-computed line",
      "could not be computed: the push moves more than 50 refs." in got, got)

print()
print("ALL PASS" if fails == 0 else f"{fails} FAILURE(S)")
SCRATCH.cleanup()
sys.exit(1 if fails else 0)
