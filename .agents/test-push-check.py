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

# --all with one branch behind its remote-tracking ref: git rejects that one and
# the accepted refs still count.
git(work, "branch", "stale", base)
publish(work, "stale", tip)
got = pairs(work, ["--all"])
check("git push --all names the accepted refs and skips the rejected one",
      sorted(got) == sorted([P("origin", "refs/heads/main", base, tip)]), got)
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

# A local-path remote is read directly.
work, base = fixture()
bare = work.parent / "bare.git"
git(work.parent, "init", "-q", "--bare", "-b", "main", str(bare))
git(work, "remote", "set-url", "origin", str(bare))
git(work, "push", "-q", "origin", "main")
tip = commit(work, {"t/a.sh": "edit\n"}, "edit")
got = pairs(work, [])
check("a local-path remote is read directly", got == [P("origin", "refs/heads/main", base, tip)], got)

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

print()
print("ALL PASS" if fails == 0 else f"{fails} FAILURE(S)")
SCRATCH.cleanup()
sys.exit(1 if fails else 0)
