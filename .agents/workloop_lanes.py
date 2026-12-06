"""Commands that move one lane through its life: claim, heartbeat, submit, review, attention, and the readouts."""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

import workloop_cells as wc
import workloop_docker as wd
import workloop_git as wg
import workloop_main as wm
from workloop_paths import (
    BRIEF_FOLDER,
    IMPLEMENT_AND_TEST,
    WORKING_PRACTICE,
    WORKTREES,
    canonical_reference,
    changed_paths,
    foreign_paths,
    owning_lane,
    reference_roots,
    review_start,
    scratch_line,
    skill_body,
    source_branch,
    start_point,
    uncommitted_owned,
)
from workloop_shared import LOCKFILE_ONLY, share_line, shared_lines
from workloop_state import (
    ReadStore,
    Store,
    activity_columns,
    closed_record,
    fail,
    lane_of,
    now,
    pending_messages,
    record,
    replayed,
    require_workspace,
    run_of,
    shared_of,
    state_path,
    waiting_agents,
)

BRIEF_FILES = {"worker": "BRIEF.md", "reviewer": "BRIEF-reviewer.md", "qa": "BRIEF-qa.md"}
BRIEF_SUFFIXES = {"worker": "", "reviewer": "-reviewer", "qa": "-qa"}
# A main lane's reviewer or QA cell reads the checkout a writer works in; the
# marker makes the parallel-writers gate hold it to reading.
READ_ONLY = "READ-ONLY — this lane works in the checkout itself; read it and write nothing."
# Reopen verdicts a lane takes before its next review needs the operator's ruling.
MAX_REVIEW_ROUNDS = 4
MINOR_REFUSAL = "a minor finding is filed, not reopened: accept the lane and file the finding"


def cmd_claim(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run)
        if replayed(run, args.event_id): print("replayed event"); return
        lane = lane_of(run, args.lane)
        if wm.is_main(lane) and lane["state"] == "active" and not lane.get("claimed_by"):
            # init claimed the main lane; its writer binds its agent id, so the
            # digest can tell a dead writer from a busy one and its stamps land.
            lane["claimed_by"] = args.agent
            record(args.run, run, "claim", args.lane, args.agent, args.event_id)
            print(f"lane {args.lane!r} is claimed since init; bound it to {args.agent}")
            return
        if lane["state"] not in {"ready", "reopened"}:
            fail(f"lane is {lane['state']}, not ready to claim")
        blocked = [name for name in lane["depends_on"] if lane_of(run, name)["state"] != "reviewed"]
        if blocked:
            fail(f"dependencies are not reviewed: {', '.join(blocked)}")
        if lane["attention"]:
            fail("lane has unacknowledged attention")
        workspace = require_workspace(lane)
        shared = [name for name, other in run["lanes"].items()
                  if name != args.lane and other["state"] == "active" and other["workspace"] == lane["workspace"]]
        if shared:
            fail("concurrent writing lanes need separate Git worktrees; shared with " + ", ".join(shared))
        # A named exclusive resource is held by one active lane at a time —
        # a browser pool, a device, one shared service that cannot be given
        # a copy per lane. The next lane waits rather than contends.
        held = {name: other for name, other in run["lanes"].items()
                if name != args.lane and other["state"] == "active"
                and set(other.get("exclusive") or []) & set(lane.get("exclusive") or [])}
        if held:
            holders = "; ".join(f"{name} holds {', '.join(sorted(set(other['exclusive']) & set(lane['exclusive'])))}" for name, other in held.items())
            fail(f"exclusive resource in use: {holders}. Claim again when that lane submits or is released.")
        if wm.is_main(lane):
            # The checkout's own install serves the lane; its work is measured
            # from where the checkout stood at the first claim, across reopens.
            lane.setdefault("start", wg.head_of(workspace))
        else:
            # A lane whose lockfiles moved since its install would fail its first
            # test on a missing module and read that as a code defect.
            repair = f"run: .agents/workloop.py provision {args.run} {args.lane}"
            if lane.get("env") != "ready":
                fail(f"lane environment is {lane.get('env')}; {repair}")
            if wg.lock_hash(workspace) != lane.get("lock_hash"):
                fail(f"lockfiles changed since the lane was provisioned; {repair}")
        lane["state"] = "active"
        lane["claimed_by"] = args.agent
        lane["claimed_at"] = now()
        lane["heartbeat_at"] = now()
        # The new claimant has not acted yet: the last claimant's stamp and action are not its own.
        lane.pop("activity", None)
        lane.pop("activity_at", None)
        record(args.run, run, "claim", args.lane, args.agent, args.event_id)
    print(f"claimed lane {args.lane!r} for {args.agent}")


def cmd_submit(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run)
        if replayed(run, args.event_id): print("replayed event"); return
        lane = lane_of(run, args.lane)
        # A lane whose work moved after submit, before or after its review was
        # accepted, is re-submitted for a fresh review.
        if lane["state"] not in ("active", "review", "reviewed"):
            fail(f"lane is {lane['state']}, not active")
        if pending_messages(run, args.lane):
            fail("lane has acknowledgement-required peer messages; read inbox and acknowledge them first")
        # Review and integration read the lane branch, so the work has to be
        # on it: an uncommitted tree would merge as nothing and pass.
        workspace = require_workspace(lane)
        dirty = uncommitted_owned(run, lane, workspace)
        if dirty:
            where = "in the checkout" if wm.is_main(lane) else "on the lane branch"
            fail(f"lane has uncommitted changes; commit them {where} first: " + ", ".join(dirty))
        mixed: list[dict] = []
        outside: list[str] = []
        if wm.is_main(lane):
            actual, others, mixed = wm.submit_main(args.run, run, lane, workspace)
            for sha in others:
                print(f"submit {args.lane}: commit {sha[:12]} is not this lane's: it touches none of its paths", file=sys.stderr)
            for entry in mixed:
                print(f"submit {args.lane}: {entry['text']}", file=sys.stderr)
        else:
            head = wg.head_of(workspace)
            # Measured from where the lane leaves its source branch now, so
            # a merge of that branch or a rebase onto it adds nothing here.
            start = start_point(run, args.lane, head)
            if head == start:
                fail(f"lane branch {lane.get('branch')} has no commits beyond {source_branch(run) or 'the base'}; nothing to review")
            actual = changed_paths(lane, start)
            elsewhere, outside = foreign_paths(run, args.lane, lane, actual)
            if elsewhere:
                fail("lane changed paths another lane owns: " + ", ".join(f"{path} ({owning_lane([path], run['lanes'], args.lane)})" for path in elsewhere))
            for path in outside:
                print(f"submit {args.lane}: outside the lane: {path} — listed for the reviewer", file=sys.stderr)
            # The pair the review reads; an accepting review must name the tip.
            lane["start"], lane["tip"] = start, head
        lane["evidence"].append({"at": now(), "text": args.evidence, "paths": actual, "mixed": mixed, "outside": outside})
        lane["state"] = "review"
        record(args.run, run, "submit", args.lane, args.evidence, args.event_id)
        waiting = [name for name, other in run["lanes"].items() if other["state"] not in ("review", "reviewed")]
    print(f"lane {args.lane!r} is ready for final review at {lane['tip'][:12]}")
    if waiting:
        print(f"the review round starts once every lane is in; still out: {', '.join(sorted(waiting))}")
        return
    # Every lane is in: the one review round of this wave goes out now, one
    # reviewer brief per lane awaiting review, each naming the tip it accepts.
    for name, other in sorted(run["lanes"].items()):
        if other["state"] == "review" and not Path(other["workspace"]).is_dir():
            print(f"lane {name}'s worktree is not on disk, so its reviewer brief waits: resume {args.run}, then brief {args.run} {name} --role reviewer")
        elif other["state"] == "review":
            print(f"reviewer dispatch for lane {name}:")
            print(dispatch_prompt(state_path(args.state), args.run, run, name, other, "reviewer"))


def cmd_review(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run)
        if replayed(run, args.event_id): print("replayed event"); return
        lane = lane_of(run, args.lane)
        if lane["state"] != "review":
            fail(f"lane is {lane['state']}, not awaiting final review")
        if args.result == "reopen":
            if not args.severity:
                fail("--result reopen needs --severity blocking or serious")
            if args.severity == "minor":
                fail(MINOR_REFUSAL)
        # A round is a reopen verdict (ruling R10): a re-submit a peer's commit
        # forced, or an attention cycle, is no review finding and spends none.
        reopens = sum(1 for entry in lane["review_refs"] if entry["result"] == "reopen")
        if reopens >= MAX_REVIEW_ROUNDS and not args.ruling:
            fail(f"lane has been reopened {reopens} times; review after the {MAX_REVIEW_ROUNDS}th reopen needs the operator's ruling: pass --ruling \"<operator's words>\"")
        reference = canonical_reference(args.reference, reference_roots(run, lane))
        if args.result == "accept":
            lane["accepted_tip"] = accepted_tip(args, run, lane)
            if not wm.is_main(lane):
                # The accept binds the (start, tip) pair the reviewer brief named.
                # A lane submitted before starts were recorded is measured afresh at its tip.
                lane["accepted_start"] = lane.get("start") or start_point(run, args.lane, lane["accepted_tip"])
            lane["state"] = "reviewed"
        else:
            lane["state"] = "reopened"
            lane["attention"] = {"severity": args.severity, "message": args.message, "reference": reference}
        entry = {"at": now(), "reference": reference, "result": args.result,
                 "copy": str(keep_reference(run, args.run, args.lane, lane, reference, len(lane["review_refs"]) + 1))}
        if args.ruling:
            entry["ruling"] = args.ruling
        lane["review_refs"].append(entry)
        record(args.run, run, "review-" + args.result, args.lane, reference, args.event_id)
    print(f"recorded {args.result} review for lane {args.lane!r}")


def keep_reference(run: dict, run_name: str, lane_name: str, lane: dict, reference: str, number: int) -> Path:
    """Copy the review's report into the run's `.workloop/reviews/`, which outlives every worktree; return the copy.

    A report the lane committed in its own worktree would otherwise go with
    the worktree at teardown, and the review record would point at nothing.
    """
    name = reference.partition("#")[0]
    source = Path(name) if Path(name).is_absolute() else next(root / name for root in reference_roots(run, lane) if (root / name).is_file())
    folder = Path(run["repo"]) / WORKTREES / run_name / BRIEF_FOLDER
    target = folder / "reviews" / lane_name / f"{number}-{source.name}"
    target.parent.mkdir(parents=True, exist_ok=True)
    (folder / ".gitignore").write_text("*\n")
    shutil.copyfile(source, target)
    return target


def accepted_tip(args: argparse.Namespace, run: dict, lane: dict) -> str:
    """The commit an accepting review binds: the one submit recorded, named by --tip, still the lane's live tip.

    A review reads one commit. Without the binding, an accept after the lane
    moved would record commits the reviewer's brief never named.
    """
    repo, recorded = Path(run["repo"]), lane.get("tip")
    if not args.tip:
        fail(f"--result accept needs --tip <commit>: the commit the review read, {str(recorded)[:12]} (the reviewer brief names it)")
    if not recorded:
        fail("the lane has no submitted tip; re-submit it, then review that commit")
    if wg.resolve_commit(repo, args.tip) != recorded:
        fail(f"--tip {args.tip} is not the submitted tip {recorded[:12]}; review that commit (the reviewer brief names it)")
    if wm.is_main(lane):
        head = wg.head_of(repo)
        if not wg.is_ancestor(repo, recorded, head):
            fail(wm.rewrite_remedy(args.run, lane, repo, head, recorded))
        moved = wm.moved_since(run, lane, repo, recorded, head)
        if moved:
            fail(f"the lane moved since the reviewed commit {recorded[:12]}: {', '.join(sha[:12] for sha in moved)} touch its paths; re-submit, then review {head[:12]}")
    else:
        live = wg.branch_tip(repo, lane["branch"])
        if live != recorded:
            fail(f"the lane moved since the reviewed commit {recorded[:12]}; re-submit, then review {str(live)[:12]}")
    return recorded


def cmd_attention(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run)
        if replayed(run, args.event_id): print("replayed event"); return
        lane = lane_of(run, args.lane)
        if lane["state"] not in {"active", "review", "reopened"}:
            fail(f"lane is {lane['state']}; attention applies only to live work")
        if args.severity == "minor" and lane["state"] == "review":
            fail(MINOR_REFUSAL)
        reference = canonical_reference(args.reference, reference_roots(run, lane)) if args.reference else ""
        lane["attention"] = {"severity": args.severity, "message": args.message, "reference": reference}
        record(args.run, run, "attention", args.lane, args.severity + ": " + args.message, args.event_id)
    print("\n".join((
        f"WORKLOOP ATTENTION — {args.run}/{args.lane} [{args.severity}]",
        args.message,
        f"Pause this lane if it is a blocking finding or ownership conflict. Inspect {reference or 'the workloop state'}.",
        f"Acknowledge with: .agents/workloop.py ack {args.run} {args.lane} --agent <agent-id>",
        "This prompt is for the lead to deliver; workloop does not claim to interrupt a provider.",
    )))


def cmd_ack(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run)
        if replayed(run, args.event_id): print("replayed event"); return
        lane = lane_of(run, args.lane)
        if not lane["attention"]:
            fail("lane has no pending attention")
        lane["attention"] = None
        lane["state"] = "active"
        lane["claimed_by"] = args.agent
        record(args.run, run, "ack", args.lane, args.agent, args.event_id)
    print(f"acknowledged attention for lane {args.lane!r}")


def cmd_release_stale(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run)
        if replayed(run, args.event_id): print("replayed event"); return
        lane = lane_of(run, args.lane)
        if lane["state"] != "active":
            fail("only an active lane can be released")
        claimant = lane.get("claimed_by")
        if claimant and claimant in waiting_agents(Path(run["repo"])):
            fail(f"lane {args.lane!r}'s writer {claimant} is waiting on its own background work, not gone: "
                 "its notification arrives when that work ends; SendMessage it to ask, and release the lane only once its agent reads as dead")
        lane["state"] = "reopened"
        lane.pop("claimed_by", None)
        lane.pop("claimed_at", None)
        record(args.run, run, "release-stale", args.lane, args.reason, args.event_id)
        lane_names = sorted(run["lanes"])
    # The worker is gone; what it started in Docker is not.
    result = wd.reap(args.run, lane_names, args.lane)
    print(f"released stale claim for lane {args.lane!r}; {wd.summary(result)}")


def cmd_heartbeat(args: argparse.Namespace) -> None:
    with Store(state_path(args.state)) as data:
        run = run_of(data, args.run); lane = lane_of(run, args.lane)
        if wm.is_main(lane) and lane["state"] == "active" and not lane.get("claimed_by"):
            lane["claimed_by"] = args.agent
        if lane.get("claimed_by") != args.agent:
            fail("heartbeat requires a lane claimed by this agent")
        # The payload is what separates a slow lane from a dead one: the
        # lead's digest shows it beside the age.
        lane["heartbeat_at"] = now()
        if args.progress:
            lane["progress"] = args.progress
        record(args.run, run, "heartbeat", args.lane, args.progress or args.agent, args.event_id)
    print(f"heartbeat recorded for {args.lane!r}")


def cmd_status(args: argparse.Namespace) -> None:
    with ReadStore(state_path(args.state)) as data:
        closed = closed_record(state_path(args.state), args.run) if args.run not in data["runs"] else None
        run = json.loads((closed / "state.json").read_text()) if closed else run_of(data, args.run)
        print(f"workloop {args.run}: {run['objective']}")
        if closed:
            print(f"closed\t{run['closed']['how']} at {run['closed']['at']}\trecord={closed}")
        print(f"source\t{source_branch(run) or 'detached ' + run['base'][:12]}")
        if shared_of(run):
            print(f"shared\t{', '.join(share_line(run, path) for path in shared_of(run))}")
        for name, lane in sorted(run["lanes"].items()):
            attention = " attention" if lane["attention"] else ""
            pending = len(pending_messages(run, name))
            progress = f"\t{lane['progress']}" if lane.get("progress") else ""
            lease = f"\texclusive={','.join(lane['exclusive'])}" if lane.get("exclusive") else ""
            model = f"\tmodel={lane['model']}" if lane.get("model") else ""
            # The reviewer's accept names this commit (--tip).
            tip = f"\ttip={lane['tip'][:12]}" if lane.get("tip") and lane["state"] in ("review", "reviewed") else ""
            away = activity_columns(lane, "claimed_at") if lane["state"] == "active" and lane.get("claimed_at") else ""
            print(f"{name}\t{lane['state']}{attention}\tpending={pending}\t{lane['worker']}{model}\t{', '.join(lane['paths'])}{tip}{lease}{progress}{away}")
        for line in wc.status_lines(run):
            print(line)
        if run.get("verify"):
            print("qa\t" + (run["qa"]["evidence"] if run["qa"] else "pending"))
            # The composed test's last run: a one-writer run's at its accepted commit, a worktree run's over the merge.
            composed = run.get("verified") or run.get("integration")
            if composed:
                print(f"verify\t{composed['result']} at {composed['head'][:12]}\t{composed['verify']}")
                for line in (composed.get("tail") or "").splitlines():
                    print(f"  {line}")


def place_lines(run: dict, run_name: str, lane_name: str, lane: dict, role: str, command: str) -> list[str]:
    """Where the lane works and how it commits: a main lane in the checkout, any other in its worktree."""
    if wm.is_main(lane):
        repo = lane["workspace"]
        found = wm.review_range(run, lane) if role == "reviewer" else None
        return [
            f"Workspace: the checkout {repo}, on its current branch — no worktree" + ("." if role == "qa" else "; this lane's work is the commits since its first claim that touch its paths."),
            *([f"Diff: {found[0][:12]}..{found[1][:12]} in the checkout; this lane's commits: {', '.join(sha[:12] for sha in found[2])} — build its diff with: git diff {found[0]}..{found[1]} -- {' '.join(lane['paths'] + shared_of(run))}"] if found else []),
            *([f"Mixed commits — {'; '.join(found[3])}: paths outside the lane's in its own commits; judge whether they are this lane's work or another writer's"] if found and found[3] else []),
            f"Provision: .agents/provision.sh {repo} — a test failure naming a missing module, binary, or runtime version is an environment failure, not a code failure; run this and rerun before touching source.",
            *(["Commit on the checkout's current branch before submit, staging by path only (git add -- <path>..., never -A, . or commit -a): others may hold uncommitted work in this checkout. Review reads the commits, not the working tree."] if role == "worker" else []),
        ]
    return [
        f"Workspace: {lane['workspace']} (branch {lane.get('branch')})",
        *([f"Diff: start point {start} — build this lane's diff with: git diff {start}..{lane.get('tip') or lane.get('branch')}"] if role == "reviewer" and (start := review_start(run, lane_name, lane)) else []),
        *([f"Outside the lane: {', '.join(outside)} — paths no lane owns that this lane changed or left untracked; judge whether each belongs in this change"]
          if role == "reviewer" and lane["evidence"] and (outside := lane["evidence"][-1].get("outside")) else []),
        *([f"Sparse cone: {', '.join(lane['sparse'])} — files outside it are absent from this worktree, not deleted; ask the lead to widen it ({command} widen {run_name} {lane_name} --also <dir>)"] if lane.get("sparse") else []),
        *([f"node_modules here is a link into the checkout this lane branched from. Never install into it: change the lockfile with {LOCKFILE_ONLY}, then run .agents/provision.sh {lane['workspace']}, which gives this lane its own tree."] if "shared from" in (lane.get("env_detail") or "") else []),
        f"Provision: .agents/provision.sh {lane['workspace']} — a test failure naming a missing module, binary, or runtime version is an environment failure, not a code failure; run this and rerun before touching source.",
        *(["Commit on the lane branch before submit; review and integration read the branch, not the working tree."] if role == "worker" else []),
    ]


def dispatch_prompt(state: Path, run_name: str, run: dict, lane_name: str, lane: dict, role: str) -> str:
    """Write the role's full brief and return the short prompt the lead pastes."""
    command = f".agents/workloop.py --state {state}"
    if wm.is_main(lane):
        brief_file = Path(lane["workspace"]) / WORKTREES / run_name / BRIEF_FOLDER / f"{lane_name}{BRIEF_SUFFIXES[role]}.md"
    else:
        brief_file = require_workspace(lane) / BRIEF_FOLDER / BRIEF_FILES[role]
    brief_file.parent.mkdir(parents=True, exist_ok=True)
    # Ignored in every repository, so a `git add -A` never stages a brief.
    (brief_file.parent / ".gitignore").write_text("*\n")
    supervised = (f"Peer inbox: {command} inbox {run_name} {lane_name} — check it after claim and before every state-changing handoff." if run["supervised"] else "Peer inbox is disabled for this ordinary workloop.")
    header = f"WORKLOOP {role.upper()} BRIEF — {run_name}/{lane_name}"
    opening = [READ_ONLY] if wm.is_main(lane) and role != "worker" else []
    brief_file.write_text("\n".join((
        *opening,
        header,
        f"Objective: {run['objective']}",
        f"Acceptance: {run['acceptance']}",
        *([f"Model: {lane['model']}"] if lane.get("model") else []),
        # QA reproduces the acceptance written before the code, not what the diff suggests:
        # its brief names the run's test suite and no owned or changed paths.
        *(([f"Test suite: {run['verify']}"] if run.get("verify") else []) if role == "qa" else [f"Owned paths: {', '.join(lane['paths'])}"]),
        *shared_lines(run, f".agents/provision.sh {lane['workspace']}"),
        *place_lines(run, run_name, lane_name, lane, role, command),
        f"Environment: export COLLOID_RUN={run_name} COLLOID_LANE={lane_name} COMPOSE_PROJECT_NAME={wd.project_name(run_name, lane_name)}. Label what only this lane uses with --label colloid.run={run_name} --label colloid.lane={lane_name} (or that compose project name); label what the whole run shares, such as one Postgres, with --label colloid.run={run_name} only. The controller reaps lane-labelled resources when this lane ends and run-labelled ones at teardown; it never touches anything else, including containers a test framework starts with its own labels — leave that framework's reaper on.",
        *([f"Exclusive: {', '.join(lane['exclusive'])} — held while this lane is active and freed at submit; the lead dispatches the next holder, and what you started stays until reap or teardown."] if lane.get("exclusive") else []),
        *([scratch_line(run, run_name, lane_name if role == "worker" else f"{lane_name}-qa"),
           WORKING_PRACTICE.read_text().strip()] if role in {"worker", "qa"} else []),
        *([skill_body(IMPLEMENT_AND_TEST)] if role == "worker" else []),
        f"Progress: {command} heartbeat {run_name} {lane_name} --agent <AGENT_ID> --progress '<what is running, e.g. e2e 12/40>' — a lane that is slow reads as slow, not dead.",
        "Preserve unrelated work. Record executable evidence before handoff." if role == "qa" else "Do not edit outside owned or shared paths. Preserve unrelated work. Record executable evidence before handoff.",
        # A reviewer closes with its contract's AMBIGUITY and HANDOFF lines.
        *([wc.OPEN_GATES] if role != "reviewer" else []),
        "Commits follow .agents/playbooks/commits.md: split along seams, each one building and passing its checks.",
        supervised,
        f"State: {command} status {run_name}",
        (f"Claim: init claimed this lane for its writer; as the writer, bind your agent id once with {command} claim {run_name} {lane_name} --agent <AGENT_ID>, using the AGENT_ID your host injected at your start, so the lead can tell a busy writer from a dead one."
         if wm.is_main(lane) else
         f"Claim: as the writer, claim your workloop lane before your first edit: {command} claim {run_name} {lane_name} --agent <AGENT_ID> — use the AGENT_ID your host injected at your start; messages for this lane then reach you between tool calls."),
        f"Worker handoff: {command} submit {run_name} {lane_name} --evidence '<command and observed result>'",
        f"Reviewer handoff: {command} review {run_name} {lane_name} --reference '<canonical-review-path>#<finding>' --result accept --tip {lane.get('tip') or '<the commit submit recorded; status shows it>'}",
        "A finding must live in its canonical review report; use --result reopen to require a correction cycle.",
    )) + "\n")
    # The gate that recognises a lane cell reads the header line of the prompt,
    # and a READ-ONLY marker before it outranks the header.
    return "\n".join((*opening, header, f"Read the full brief at {brief_file} before anything else; it holds your scope, your commands and your handoff."))
