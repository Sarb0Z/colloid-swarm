#!/usr/bin/env python3
"""Drive the publish guard against the calls it must and must not flag.

The table is the contract. A row states one tool call and whether the guard
asks for approval, so a rule that widens or narrows shows up as a named
failure rather than as a behaviour nobody notices.
"""

import importlib.util
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

here = pathlib.Path(__file__).resolve().parent
policy = here / "hooks" / "lib" / "guard-publish.py"
spec = importlib.util.spec_from_file_location("guard_publish", policy)
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)

fails = 0


def check(name, ok, detail=""):
    global fails
    if ok:
        print(f"ok    {name}")
    else:
        fails += 1
        print(f"FAIL  {name}{(chr(10) + '  ' + detail) if detail else ''}")


# (tool_name, tool_input, asks) — the whole policy, one row per shape.
ASK = [
    ("Bash", {"command": "git push"}),
    ("Bash", {"command": "git push origin main"}),
    ("Bash", {"command": "git -C /srv/example/repo push origin main"}),
    ("Bash", {"command": "git -c user.name=x push"}),
    ("Bash", {"command": "git --git-dir=/r/.git push"}),
    ("Bash", {"command": "git commit -m x && git push"}),
    ("Bash", {"command": "gh pr create --title x"}),
    ("Bash", {"command": "gh release create v1.0"}),
    ("Bash", {"command": "gh issue comment 5 --body hi"}),
    ("Bash", {"command": "gh api repos/o/r/issues -f title=x"}),
    ("Bash", {"command": "gh api -X POST repos/o/r/issues"}),
    ("Bash", {"command": "gh api --method DELETE repos/o/r"}),
    ("Bash", {"command": "npm publish"}),
    ("Bash", {"command": "pnpm publish --access public"}),
    ("Bash", {"command": "npm unpublish pkg"}),
    ("Bash", {"command": "yarn npm publish"}),
    ("Bash", {"command": "vercel"}),
    ("Bash", {"command": "vercel deploy --prod"}),
    ("Bash", {"command": "vercel --prod"}),
    ("Bash", {"command": "vercel --cwd /tmp deploy --prod"}),
    ("Bash", {"command": "vercel -t TOKEN"}),
    ("Bash", {"command": "vercel --target production"}),
    ("Bash", {"command": "vercel --target=production"}),
    ("Bash", {"command": "vercel -S myteam"}),
    ("Bash", {"command": "vercel --prod -t TOK"}),
    ("Bash", {"command": "vercel -A vercel.json"}),
    ("Bash", {"command": "vercel -d"}),
    ("Bash", {"command": "npx vercel --scope myteam"}),
    ("Bash", {"command": "npx -p vercel vercel --prod"}),
    ("Bash", {"command": "npx -c 'git push origin main'"}),
    ("Bash", {"command": "npx --call \"vercel --prod\""}),
    ("Bash", {"command": "vercel promote dpl_123"}),
    ("Bash", {"command": "npx vercel --prod deploy"}),
    ("Bash", {"command": "netlify deploy --prod"}),
    ("Bash", {"command": "wrangler deploy"}),
    ("Bash", {"command": "firebase deploy"}),
    ("Bash", {"command": "railway up"}),
    # Expo's cloud: every `eas build` (a local one can write signing credentials),
    # every verb off the read list, an unknown verb, and `--eas` sessions.
    ("Bash", {"command": "eas build -p ios"}),
    ("Bash", {"command": "eas build --local"}),
    ("Bash", {"command": "eas build --local -p android --freeze-credentials --non-interactive"}),
    ("Bash", {"command": "eas --non-interactive build"}),
    ("Bash", {"command": "eas build -e list"}),
    # eas names a group's action with a colon only.
    ("Bash", {"command": "eas build list"}),
    ("Bash", {"command": "eas update list"}),
    ("Bash", {"command": "eas config"}),
    # Wrappers that run the rest of the line do not hide it.
    ("Bash", {"command": "cross-env CI=1 eas submit"}),
    ("Bash", {"command": "env-cmd -f .env.prod eas submit"}),
    ("Bash", {"command": "gtimeout 600 eas submit"}),
    ("Bash", {"command": "fnm exec --using=22 eas submit"}),
    ("Bash", {"command": "cross-env CI=1 git push"}),
    ("Bash", {"command": "env-cmd -f .env.prod git push"}),
    ("Bash", {"command": "gtimeout 600 git push"}),
    ("Bash", {"command": "fnm exec --using=22 git push"}),
    ("Bash", {"command": "npm create -y launch"}),
    ("Bash", {"command": "npm init --yes launch"}),
    ("Bash", {"command": "npm innit launch"}),
    ("Bash", {"command": "bun c launch"}),
    ("Bash", {"command": "eas submit"}),
    ("Bash", {"command": "eas update"}),
    ("Bash", {"command": "eas env:set"}),
    ("Bash", {"command": "eas env:list"}),
    ("Bash", {"command": "eas credentials"}),
    ("Bash", {"command": "eas observe:feedback:set-status"}),
    ("Bash", {"command": "eas made-up-verb"}),
    ("Bash", {"command": "bunx eas-cli@latest submit"}),
    ("Bash", {"command": "timeout 600 npx eas-cli submit"}),
    ("Bash", {"command": "npx eas-cli build:inspect -s post-build"}),
    ("Bash", {"command": "eas build:inspect -p ios"}),
    ("Bash", {"command": "eas build -- --help"}),
    ("Bash", {"command": "npx testflight"}),
    ("Bash", {"command": "npx testflight -- --help"}),
    ("Bash", {"command": "npx create-launch"}),
    ("Bash", {"command": "bun create launch"}),
    ("Bash", {"command": "npm init launch"}),
    ("Bash", {"command": "pnpm --filter app create launch@latest"}),
    ("Bash", {"command": "yarn create launch"}),
    ("Bash", {"command": "npx @expo/agent-cli deploy"}),
    ("Bash", {"command": "npx @expo/agent-cli made-up"}),
    ("Bash", {"command": "npx @expo/agent-cli skills made-up"}),
    ("Bash", {"command": "npx @expo/agent-cli dev --ios --eas"}),
    ("Bash", {"command": "npx @expo/agent-cli navigate / --eas"}),
    ("Bash", {"command": "npx expo run:ios --device"}),
    ("Bash", {"command": "npx expo run:ios --device=iPhone"}),
    ("Bash", {"command": "npx expo run:ios -d iPhone"}),
    ("Bash", {"command": "npx @expo/agent-cli run:ios -d"}),
    ("Bash", {"command": "docker push repo/img:latest"}),
    ("Bash", {"command": "gh workflow run deploy.yml"}),
    ("Bash", {"command": "gh secret set TOKEN --body x"}),
    ("Bash", {"command": "gh variable set NAME --body x"}),
    ("Bash", {"command": "gh run rerun 123"}),
    ("Bash", {"command": "gh run cancel 123"}),
    ("Bash", {"command": "echo 1 | xargs gh pr merge"}),
    ("Bash", {"command": "gh secret delete TOKEN"}),
    ("Bash", {"command": "gh variable delete NAME"}),
    ("Bash", {"command": "gh run delete 123"}),
    ("Bash", {"command": "gh ssh-key add key.pub"}),
    ("Bash", {"command": "gh repo deploy-key add key.pub"}),
    ("Bash", {"command": "gh repo archive o/r --yes"}),
    ("Bash", {"command": "gh repo rename new-name"}),
    ("Bash", {"command": "gh repo sync"}),
    ("Bash", {"command": "gh repo fork o/r"}),
    ("Bash", {"command": "gh cache delete --all"}),
    ("Bash", {"command": "gh codespace delete --all"}),
    ("Bash", {"command": "gh label clone o/r"}),
    ("Bash", {"command": "gh project item-add 1 --owner o --url u"}),
    ("Bash", {"command": "gh release upload v1 dist.tgz"}),
    # A wrapper that runs the rest of the line does not hide the publish.
    ("Bash", {"command": "timeout 600 git push"}),
    ("Bash", {"command": "setsid git push origin staging"}),
    ("Bash", {"command": "sudo --user u git push origin main"}),
    # `-R/--repo` may come before the area.
    ("Bash", {"command": "gh -R o/r pr merge 1"}),
    ("Bash", {"command": "gh --repo o/r pr create --title x"}),
    ("Bash", {"command": "gh -Ro/r pr close 2"}),
    ("Bash", {"command": "gh --repo=o/r release create v1"}),
    ("Bash", {"command": "gh -R o/r api -X POST repos/o/r/issues"}),
    ("Bash", {"command": "bash -lc 'git push origin main'"}),
    ("Bash", {"command": "/usr/bin/env npm publish"}),
    ("Bash", {"command": "nice -n 5 vercel --prod"}),
    ("Bash", {"command": "caffeinate -i docker push repo/img"}),
    ("Bash", {"command": "uv run --with x wrangler deploy"}),
    ("Bash", {"command": "npx wrangler@3 deploy"}),
    ("Bash", {"command": "npx -w apps/web vercel deploy --prod"}),
    ("Bash", {"command": "bunx vercel@latest --prod"}),
    ("Bash", {"command": "pnpm dlx vercel@39 --prod"}),
    # The package a runner installs is not the tool it runs.
    ("Bash", {"command": "yarn dlx -p netlify-cli netlify deploy --prod"}),
    ("Bash", {"command": "yarn dlx --package firebase-tools firebase deploy"}),
    ("Bash", {"command": "pnpm dlx --package netlify-cli netlify deploy --prod"}),
    ("Bash", {"command": "pnpm vercel deploy --prod"}),
    ("Bash", {"command": "pnpm exec vercel deploy --prod"}),
    ("Bash", {"command": "pnpm --filter web exec vercel deploy --prod"}),
    ("Bash", {"command": "pnpm -F web wrangler deploy"}),
    ("Bash", {"command": "yarn wrangler deploy"}),
    ("Bash", {"command": "yarn --cwd apps/web vercel --prod"}),
    ("Bash", {"command": "yarn workspace web exec netlify deploy"}),
    ("Bash", {"command": "npm exec -- wrangler deploy"}),
    ("Bash", {"command": "bundle exec git push"}),
    ("Bash", {"command": "poetry run git push"}),
    ("Bash", {"command": "dotenv -e .env.production -- vercel deploy --prod"}),
    ("Bash", {"command": "git \\\n push origin main"}),
    ("Bash", {"command": "bun vercel deploy --prod"}),
    ("Bash", {"command": "eval 'git push origin main'"}),
    ("PowerShell", {"command": "git push origin main"}),
    ("Monitor", {"command": "while true; do git push; sleep 60; done"}),
    ("Artifact", {"file_path": "/tmp/report.html", "favicon": "x"}),
    ("Artifact", {"file_path": "/tmp/report.html", "action": "publish"}),
    # Comment and asset actions reach the published page without a file_path.
    ("Artifact", {"url": "https://claude.ai/x", "action": "reply",
                  "thread_id": "t1", "text": "hi"}),
    ("Artifact", {"url": "https://claude.ai/x", "action": "resolve", "thread_id": "t1"}),
    ("Artifact", {"url": "https://claude.ai/x", "action": "upload_asset",
                  "file_path": "/tmp/a.png"}),
    ("Artifact", {"url": "https://claude.ai/x", "action": "delete_asset",
                  "asset_id": "0" * 32}),
    # An action this guard has never seen asks rather than passing silently.
    ("Artifact", {"url": "https://claude.ai/x", "action": "transfer_ownership"}),
]

# The reason reaches the user as the permission prompt, so an unknown action
# must be named in it. Asserting only that a reason exists hides a prompt that
# describes the wrong operation.
unknown = guard.verdict("Artifact", {"action": "transfer_ownership"})
check("an unknown Artifact action names itself in the prompt",
      "transfer_ownership" in unknown
      and "puts this page on a claude.ai URL" not in unknown,
      f"reason was: {unknown}")

PASS = [
    ("Bash", {"command": "git status"}),
    ("Bash", {"command": "git commit -m 'push later'"}),
    ("Bash", {"command": "git log origin/main..HEAD"}),
    ("Bash", {"command": "echo git push"}),
    ("Bash", {"command": "grep -r 'git push' docs/"}),
    ("Bash", {"command": "gh pr view 5"}),
    ("Bash", {"command": "gh pr list"}),
    ("Bash", {"command": "gh api repos/o/r/issues"}),
    ("Bash", {"command": "gh run view 123"}),
    ("Bash", {"command": "gh secret list"}),
    ("Bash", {"command": "echo 1 | xargs gh pr view"}),
    ("Bash", {"command": "gh api -X GET repos/o/r"}),
    ("Bash", {"command": "npm install"}),
    ("Bash", {"command": "npm run publish-report"}),
    ("Bash", {"command": "vercel ls"}),
    ("Bash", {"command": "vercel inspect dpl_123"}),
    ("Bash", {"command": "vercel --help"}),
    ("Bash", {"command": "vercel --version"}),
    ("Bash", {"command": "vercel --cwd /tmp ls"}),
    ("Bash", {"command": "vercel --scope=myteam ls"}),
    ("Bash", {"command": "vercel -t TOK ls --debug"}),
    ("Bash", {"command": "npx -y vercel ls"}),
    ("Bash", {"command": "npx -c 'ls -la'"}),
    ("Bash", {"command": "git push --dry-run"}),
    ("Bash", {"command": "git push -n origin main"}),
    ("Bash", {"command": "npx create-react-app my-app"}),
    ("Bash", {"command": "docker build -t repo/img ."}),
    ("Bash", {"command": "netlify status"}),
    ("Bash", {"command": "timeout 60 git status"}),
    ("Bash", {"command": "bash -lc 'git log'"}),
    ("Bash", {"command": "command -v vercel"}),
    ("Bash", {"command": "npx wrangler@3 dev"}),
    ("Bash", {"command": "npx vercel@latest ls"}),
    ("Bash", {"command": "pnpm --filter web build"}),
    ("Bash", {"command": "yarn workspace web vercel ls"}),
    ("Bash", {"command": "pnpm exec wrangler dev"}),
    ("Bash", {"command": "python3 -m pytest tests"}),
    ("Bash", {"command": "bun run build"}),
    ("Bash", {"command": "bun install"}),
    ("Bash", {"command": "eval 'git status'"}),
    ("Bash", {"command": "gh workflow list"}),
    # Expo reads and the free local builds; a flag's value is not the verb, a
    # space counts as a colon, and `--help` counts before a bare `--` only.
    ("Bash", {"command": "eas whoami"}),
    ("Bash", {"command": "eas build:list"}),
    ("Bash", {"command": "eas build:list --limit 5"}),
    ("Bash", {"command": "eas config --eas-json-only"}),
    ("Bash", {"command": "eas update:view x"}),
    ("Bash", {"command": "eas build -h"}),
    ("Bash", {"command": "eas --version"}),
    ("Bash", {"command": "npx @expo/agent-cli -h"}),
    ("Bash", {"command": "eas build --help"}),
    ("Bash", {"command": "eas build:inspect --stage archive -p ios -o out"}),
    ("Bash", {"command": "eas build:inspect -s archive -p ios -o out"}),
    ("Bash", {"command": "npx testflight --help"}),
    ("Bash", {"command": "npx create-launch --help"}),
    ("Bash", {"command": "npm create vite"}),
    ("Bash", {"command": "expo run:ios"}),
    ("Bash", {"command": "expo run:android"}),
    ("Bash", {"command": "expo start"}),
    ("Bash", {"command": "npx expo run:ios --configuration Release"}),
    ("Bash", {"command": "npx @expo/agent-cli smoke --ios"}),
    ("Bash", {"command": "npx @expo/agent-cli run:ios"}),
    ("Bash", {"command": "npx @expo/agent-cli dev --device iPhone --ios"}),
    ("Bash", {"command": "npx @expo/agent-cli skills list"}),
    ("Bash", {"command": "npx @expo/agent-cli dev:stop --eas"}),
    ("Bash", {"command": "npx @expo/agent-cli stop --eas"}),
    ("Bash", {"command": "bunx @expo/agent-cli@latest status"}),
    ("Artifact", {"action": "list"}),
    ("Artifact", {"url": "https://claude.ai/x", "action": "comments"}),
    ("Artifact", {"url": "https://claude.ai/x", "action": "list_assets"}),
    ("Artifact", {"url": "https://claude.ai/x", "action": "read_asset",
                  "asset_id": "0" * 32}),
    ("Read", {"file_path": "/tmp/x"}),
    ("Bash", {}),
]

for tool, tool_input in ASK:
    reason = guard.verdict(tool, tool_input)
    check(f"asks: {tool} {json.dumps(tool_input)[:60]}", reason is not None)

for tool, tool_input in PASS:
    reason = guard.verdict(tool, tool_input)
    check(f"quiet: {tool} {json.dumps(tool_input)[:60]}", reason is None,
          f"unexpected: {reason}")

# The entry point: envelope shape on ask, silence on pass, broken input, toggle.
env = dict(os.environ)


def run(payload, repo=None):
    args = [sys.executable, str(policy)] + ([repo] if repo else [])
    return subprocess.run(args, input=payload, capture_output=True, text=True, env=env)


result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                         "permission_mode": "default"}))
out = json.loads(result.stdout)
check("entry point exits 0 and emits the ask envelope",
      result.returncode == 0
      and out["hookSpecificOutput"]["permissionDecision"] == "ask"
      and out["hookSpecificOutput"]["hookEventName"] == "PreToolUse"
      and "approval" in out["hookSpecificOutput"]["permissionDecisionReason"])

result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "ls"}}))
check("entry point is silent on a quiet call",
      result.returncode == 0 and result.stdout.strip() == "")

# The mode decides whether a human can answer. Where no prompt is shown, the
# same verdict denies and the reason tells the model how the user approves.
for mode in ("auto", "bypassPermissions", "dontAsk", "", "someFutureMode"):
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                             "permission_mode": mode}))
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check(f"entry point denies a push in {mode or 'an unnamed'} mode",
          result.returncode == 0 and out["permissionDecision"] == "deny"
          and (mode or "unnamed") in out["permissionDecisionReason"]
          and "Shift+Tab" in out["permissionDecisionReason"]
          and out["permissionDecisionReason"].startswith("git push publishes"),
          f"got: {out}")
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "ls"},
                             "permission_mode": mode}))
    check(f"entry point stays silent on a quiet call in {mode or 'an unnamed'} mode",
          result.returncode == 0 and result.stdout.strip() == "")
    result = run(json.dumps({"tool_name": "Bash", "permission_mode": mode}))
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check(f"an incomplete payload denies in {mode or 'an unnamed'} mode",
          result.returncode == 0 and out["permissionDecision"] == "deny")
for mode in ("default", "acceptEdits", "plan"):
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                             "permission_mode": mode}))
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check(f"entry point asks for a push in {mode} mode",
          result.returncode == 0 and out["permissionDecision"] == "ask"
          and "Shift+Tab" not in out["permissionDecisionReason"])

result = run("not json")
out = json.loads(result.stdout)
check("entry point asks on unreadable input",
      result.returncode == 0
      and out["hookSpecificOutput"]["permissionDecision"] == "ask")

with tempfile.TemporaryDirectory() as tmp:
    isolated = pathlib.Path(tmp) / "guard-publish.py"
    shutil.copy2(policy, isolated)
    result = subprocess.run(
        [sys.executable, str(isolated)],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                          "permission_mode": "default"}),
        capture_output=True, text=True, env=env)
    out = json.loads(result.stdout)
    check("entry point asks when the shell parser is missing",
          result.returncode == 0
          and out["hookSpecificOutput"]["permissionDecision"] == "ask")
    result = subprocess.run(
        [sys.executable, str(isolated)],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "ls -la"}}),
        capture_output=True, text=True, env=env)
    check("a missing shell parser leaves a non-publish command quiet",
          result.returncode == 0 and result.stdout.strip() == "")

# Every segment is judged after the first reason, so a later one the guard cannot
# evaluate decides the call: here a package.json nested past the parser's limit.
with tempfile.TemporaryDirectory() as tmp:
    (pathlib.Path(tmp) / "package.json").write_text("[" * 200_000)
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push && npm run x"},
                             "permission_mode": "default", "cwd": tmp}))
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check("a later segment that raises gives the could-not-evaluate ask",
          out["permissionDecision"] == "ask"
          and out["permissionDecisionReason"].startswith("The publish guard could not evaluate this tool call."),
          f"got: {out}")

with tempfile.TemporaryDirectory() as tmp:
    (pathlib.Path(tmp) / "package.json").write_text("{not json")
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "true && npm run x"},
                             "permission_mode": "default", "cwd": tmp}))
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check("a package.json that does not parse asks and names the file",
          out["permissionDecision"] == "ask"
          and str(pathlib.Path(tmp) / "package.json") in out["permissionDecisionReason"],
          f"got: {out}")

# The agent's own dry-run flag: the last of -n, --dry-run and --no-dry-run
# decides, a long option read by any prefix git reads, and -o takes its value,
# so `-o n` and `-on` push for real.
for args in ("-n --no-dry-run", "-o n", "-on", "--push-option n", "-xn", "-n --no-dry",
             "--dry-run --no-dry-r", "--push-o -n", "--push-opt -n origin main"):
    check(f"git push {args}: a real push", guard.push_modules()[0].dry_run(args.split()) is False)
for command in ("git push --no-dry-run -n", "git push -un origin x", "git push --dry-run",
                "git push -n -o ci.skip", "git push --dry"):
    reason = guard.verdict("Bash", {"command": command})
    check(f"{command}: a dry run is quiet", reason is None, reason or "quiet")

# A non-built-in verb is read for an alias in its -C folder; a folder that does
# not exist yet is dropped, as git would fail there anyway.
reason = guard.verdict("Bash", {"command": "git -C /nonexistent-dir lfs pull"})
check("git -C <missing folder> lfs pull gets no decision", reason is None, reason or "")

# A hosted-script ask and a push on one line: the push pass still runs, and its
# line goes in front of the hosted reason.
with tempfile.TemporaryDirectory() as tmp:
    clean = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}   # clears GIT_DIR
    subprocess.run(["git", "init", "-q", tmp], check=True, env=clean)
    command = "curl -X PATCH https://api." + "vercel.com/v9/projects/web -d '{}' && git push"
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": command},
                             "permission_mode": "default", "cwd": tmp}))
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check("a hosted ask with a push carries the push line in front of the hosted reason",
          out["permissionDecision"] == "ask" and out["permissionDecisionReason"].startswith(
              "The protected state of this push could not be computed: git's dry run failed. curl writes"),
          f"got: {out}")

# The publish-approval dialog's token: one fresh token for this exact call turns
# a rule's ask into allow in any mode, once. Nothing else reads it.
with tempfile.TemporaryDirectory() as tmp:
    repo = pathlib.Path(tmp)
    agents = repo / ".agents"
    agents.mkdir()

    def token(call_id, age=0):
        path = agents / f".publish-approved-{call_id}"
        path.write_text("")
        stamp = path.stat().st_mtime - age
        os.utime(path, (stamp, stamp))
        return path

    # A Claude Code payload, mapped by the adapter's own normalizer, so the id
    # the token is named for is the one the guard receives in a live session.
    def decide(call_id, mode="auto", command="git push"):
        claude = json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash",
                             "tool_input": {"command": command}, "tool_use_id": call_id,
                             "permission_mode": mode, "cwd": str(repo)})
        mapped = subprocess.run([sys.executable, str(here / "claude" / "normalize-hook.py"),
                                 "guard-publish.sh", str(repo)],
                                input=claude, capture_output=True, text=True, check=True)
        result = run(mapped.stdout, str(repo))
        return json.loads(result.stdout)["hookSpecificOutput"] if result.stdout.strip() else None

    approved = token("toolu_A")
    out = decide("toolu_A")
    check("a fresh dialog token allows its call in auto mode",
          out["permissionDecision"] == "allow" and "publish-approval dialog" in out["permissionDecisionReason"]
          and not approved.exists(), f"got: {out}")
    out = decide("toolu_A")
    check("the token is spent on first use", out["permissionDecision"] == "deny", f"got: {out}")

    other = token("toolu_B")
    out = decide("toolu_C")
    check("another call's token neither allows nor is spent",
          out["permissionDecision"] == "deny" and other.exists(), f"got: {out}")

    stale = token("toolu_D", age=121)
    out = decide("toolu_D")
    check("a token past the window is removed and the call denied",
          out["permissionDecision"] == "deny" and not stale.exists(), f"got: {out}")

    token("x")
    out = decide("../.publish-approved-x")
    check("a malformed call id never names a token", out["permissionDecision"] == "deny", f"got: {out}")

    (agents / ".publish-approved-toolu_dir").mkdir()
    os.utime(agents / ".publish-approved-toolu_dir", (0, 0))
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                             "tool_use_id": "toolu_G", "permission_mode": "auto"}), str(repo))
    check("an unremovable token path is reported and approves nothing",
          result.returncode == 0 and json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"] == "deny"
          and "approves nothing" in result.stderr, f"got: {result.stdout} {result.stderr}")
    (agents / ".publish-approved-toolu_dir").rmdir()

    (agents / "policy.json").write_text('{"hooks": {"publish_approval": {"enabled": false}}}')
    switched_off = token("toolu_H")
    out = decide("toolu_H")
    check("with the dialog switched off, the guard reads no token",
          out["permissionDecision"] == "deny" and switched_off.exists(), f"got: {out}")
    (agents / "policy.json").unlink()
    switched_off.unlink()

    unreadable = token("toolu_U")
    unreadable.write_bytes(b"\xff\xfe not utf-8")
    out = decide("toolu_U")
    check("a token that is not UTF-8 approves nothing and is removed",
          out["permissionDecision"] == "deny" and not unreadable.exists(), f"got: {out}")

    kept = token("toolu_E")
    check("a quiet call leaves the token alone",
          decide("toolu_E", command="ls") is None and kept.exists())

    # The hosted-write refusal is the agent's to fix, not the user's to approve.
    # The host is assembled here so this file does not read as such a script.
    host = "api." + "vercel.com"
    script = repo / "setup.py"
    script.write_text(f'import urllib.request\nurllib.request.urlopen(urllib.request.Request('
                      f'"https://{host}/v9/projects/web", data=b"{{}}", method="PATCH"))\n')
    refused = token("toolu_F")
    out = decide("toolu_F", mode="default", command=f"python3 {script}")
    check("the hosted-write refusal ignores a dialog token",
          out is not None and out["permissionDecision"] == "deny" and refused.exists(), f"got: {out}")

adapter = here / "claude" / "adapter.sh"
claude_payload = {"session_id": "t", "hook_event_name": "PreToolUse", "cwd": str(here.parent),
                  "permission_mode": "default",
                  "tool_name": "Bash", "tool_input": {"command": "git push origin main"}}
result = subprocess.run(
    [str(adapter), "guard-publish.sh"], input=json.dumps(claude_payload),
    capture_output=True, text=True, env=dict(env, CLAUDE_PROJECT_DIR=str(here.parent)))
out = json.loads(result.stdout)
check("the wired Claude adapter path asks on git push",
      result.returncode == 0 and out["hookSpecificOutput"]["permissionDecision"] == "ask")
result = subprocess.run(
    [str(adapter), "guard-publish-missing.sh"], input=json.dumps(claude_payload),
    capture_output=True, text=True, env=dict(env, CLAUDE_PROJECT_DIR=str(here.parent)))
out = json.loads(result.stdout)
check("the adapter asks when a PreToolUse policy file is missing",
      result.returncode == 0 and out["hookSpecificOutput"]["permissionDecision"] == "ask")

# The host names the mode at the top of its payload; the adapter carries it
# through, and every fallback that would have asked denies where nobody answers.
auto_payload = dict(claude_payload, permission_mode="auto")
result = subprocess.run(
    [str(adapter), "guard-publish.sh"], input=json.dumps(auto_payload),
    capture_output=True, text=True, env=dict(env, CLAUDE_PROJECT_DIR=str(here.parent)))
out = json.loads(result.stdout)["hookSpecificOutput"]
check("the wired Claude adapter path denies a push in auto mode",
      result.returncode == 0 and out["permissionDecision"] == "deny"
      and "auto" in out["permissionDecisionReason"], f"got: {out}")
result = subprocess.run(
    [str(adapter), "guard-publish-missing.sh"], input=json.dumps(auto_payload),
    capture_output=True, text=True, env=dict(env, CLAUDE_PROJECT_DIR=str(here.parent)))
out = json.loads(result.stdout)
check("the adapter denies a missing PreToolUse policy in auto mode",
      result.returncode == 0 and out["hookSpecificOutput"]["permissionDecision"] == "deny")

with tempfile.TemporaryDirectory() as tmp:
    wrapper = pathlib.Path(tmp) / ".agents" / "hooks" / "policy" / "guard-publish.sh"
    wrapper.parent.mkdir(parents=True)
    shutil.copy2(here / "hooks" / "policy" / "guard-publish.sh", wrapper)
    result = subprocess.run(
        [str(wrapper)],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                          "permission_mode": "default"}),
        capture_output=True, text=True, env=env)
    out = json.loads(result.stdout)
    check("policy wrapper asks when its decision library is missing",
          result.returncode == 0
          and out["hookSpecificOutput"]["permissionDecision"] == "ask")
    result = subprocess.run(
        [str(wrapper)],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"}}),
        capture_output=True, text=True, env=env)
    out = json.loads(result.stdout)
    check("policy wrapper denies a missing decision library when no mode is named",
          result.returncode == 0
          and out["hookSpecificOutput"]["permissionDecision"] == "deny")

with tempfile.TemporaryDirectory() as tmp:
    root = pathlib.Path(tmp)
    wrapper = root / ".agents" / "hooks" / "policy" / "guard-publish.sh"
    decision = root / ".agents" / "hooks" / "lib" / "guard-publish.py"
    wrapper.parent.mkdir(parents=True)
    decision.parent.mkdir(parents=True)
    shutil.copy2(here / "hooks" / "policy" / "guard-publish.sh", wrapper)
    shutil.copy2(policy, decision)
    path_dir = root / "path"
    path_dir.mkdir()
    os.symlink(shutil.which("dirname"), path_dir / "dirname")
    os.symlink(shutil.which("cat"), path_dir / "cat")
    os.symlink(shutil.which("grep"), path_dir / "grep")   # the mode check needs it
    missing_env = dict(env, PATH=str(path_dir))
    result = subprocess.run(
        ["/bin/bash", str(wrapper)],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                          "permission_mode": "default"}),
        capture_output=True, text=True, env=missing_env)
    out = json.loads(result.stdout)
    check("policy wrapper asks when python3 is unavailable",
          result.returncode == 0
          and out["hookSpecificOutput"]["permissionDecision"] == "ask")

    fake_python = path_dir / "python3"
    fake_python.write_text("#!/bin/sh\nexit 23\n")
    fake_python.chmod(0o755)
    result = subprocess.run(
        ["/bin/bash", str(wrapper)],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                          "permission_mode": "default"}),
        capture_output=True, text=True, env=missing_env)
    out = json.loads(result.stdout)
    check("policy wrapper asks when the evaluator exits nonzero",
          result.returncode == 0
          and out["hookSpecificOutput"]["permissionDecision"] == "ask")

with tempfile.TemporaryDirectory() as tmp:
    agents = pathlib.Path(tmp) / ".agents"
    agents.mkdir()
    (agents / "config.json").write_text(
        json.dumps({"hooks": {"guard_publish": {"enabled": False}}}))
    result = run(json.dumps({"tool_name": "Bash",
                             "tool_input": {"command": "git push"}}), repo=tmp)
    check("the config toggle turns the guard off",
          result.returncode == 0 and result.stdout.strip() == "")

    # The workloop controller asks this way. It screens a --verify command it
    # will later run unattended in the integration worktree, with no PreToolUse
    # hook in front of it, so the toggle that governs the hook must not take
    # its floor away.
    forced = subprocess.run(
        [sys.executable, str(policy), tmp, "--force"],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "npm publish"},
                          "permission_mode": "default"}),
        capture_output=True, text=True, env=env)
    check("--force keeps the verdict when the toggle is off",
          forced.returncode == 0 and forced.stdout.strip() != "",
          forced.stdout.strip() or "no envelope emitted")

# A policy file that does not parse hides which scripts are outward, so while it
# is broken the guard asks on every command that could run one, names the file,
# and reports the parse failure once per call.
for broken_name in ("policy.json", "config.json"):
    with tempfile.TemporaryDirectory() as tmp:
        agents = pathlib.Path(tmp) / ".agents"
        agents.mkdir()
        (agents / broken_name).write_text('{"hooks": {"guard_publish": ')

        def call(command, mode="default"):
            return run(json.dumps({"tool_name": "Bash", "tool_input": {"command": command},
                                   "permission_mode": mode, "cwd": tmp}), tmp)

        for command in ("npm run anything", "pnpm deploy", "bash scripts/x.sh",
                        "./scripts/x.sh", "npx tsx scripts/seed.ts", "python3 tools/sync.py",
                        "cd scripts && sh ./x.sh", "git push"):
            result = call(command)
            out = json.loads(result.stdout or "{}").get("hookSpecificOutput", {})
            check(f"broken {broken_name}: asks on {command}",
                  out.get("permissionDecision") == "ask"
                  and f".agents/{broken_name}" in out.get("permissionDecisionReason", "")
                  and "fix" in out.get("permissionDecisionReason", "").lower(),
                  f"got: {result.stdout.strip() or 'silence'}")
            check(f"broken {broken_name}: the parse report prints once for {command}",
                  result.stderr.count("config.py:") == 1, result.stderr)
        result = call("npm run anything", "auto")
        out = json.loads(result.stdout or "{}").get("hookSpecificOutput", {})
        check(f"broken {broken_name}: denies where no prompt reaches the user",
              out.get("permissionDecision") == "deny"
              and f".agents/{broken_name}" in out.get("permissionDecisionReason", ""),
              f"got: {result.stdout.strip() or 'silence'}")
        for command in ("ls -la", "cat scripts/x.sh", "rg deploy scripts/", "python3 -c 'print(1)'"):
            result = call(command)
            check(f"broken {broken_name}: quiet on {command}", result.stdout.strip() == "",
                  result.stdout.strip())

with tempfile.TemporaryDirectory() as tmp:
    agents = pathlib.Path(tmp) / ".agents"
    agents.mkdir()
    (agents / "policy.json").write_text(json.dumps({"hooks": {"guard_publish": {
        "outward_commands": ["scripts/deploy.sh"]}}}))
    for command in ("npm run anything", "bash scripts/x.sh", "./scripts/x.sh"):
        result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": command},
                                 "permission_mode": "default", "cwd": tmp}), tmp)
        check(f"a valid policy.json leaves an unlisted script quiet: {command}",
              result.stdout.strip() == "" and result.stderr == "", result.stdout + result.stderr)

# A repository's own deploy script shows the guard no vercel or gh word, so the
# repository lists it in the tracked policy.json and the guard asks by path.
with tempfile.TemporaryDirectory() as tmp:
    agents = pathlib.Path(tmp) / ".agents"
    agents.mkdir()
    (agents / "policy.json").write_text(json.dumps({"hooks": {"guard_publish": {
        "outward_commands": ["scripts/deploy.sh", "switch-on/02-vercel.sh",
                             "tools/copy-env-to-prod.py"],
        "dry_run_commands": ["scripts/deploy.sh"]}}}))
    outward = guard.outward_commands(tmp)
    rehearsals = guard.dry_run_commands(tmp)
    check("dry_run_commands reads the tracked policy file", rehearsals == ["scripts/deploy.sh"],
          str(rehearsals))
    check("outward_commands reads the tracked policy file",
          outward == ["scripts/deploy.sh", "switch-on/02-vercel.sh", "tools/copy-env-to-prod.py"],
          str(outward))
    for command in ("./scripts/deploy.sh", "scripts/deploy.sh --prod",
                    "bash scripts/deploy.sh", "sh -x ./scripts/deploy.sh",
                    "ALLOW_DIRTY=1 ./scripts/deploy.sh",
                    "cd switch-on && ./02-vercel.sh",
                    "python3 ../tools/copy-env-to-prod.py SENTRY_DSN",
                    f"{tmp}/scripts/deploy.sh"):
        reason = guard.verdict("Bash", {"command": command}, outward)
        check(f"asks on a listed script: {command}", reason is not None and "hosted system" in (reason or ""),
              reason or "quiet")
    reason = guard.verdict("Bash", {"command": "timeout 600 eas build"}, ["eas"])
    check("a listed command behind timeout asks", reason is not None, "quiet")
    # A listed path matches by its directory too: the bare file name counts
    # only once a `cd`, or the session's working directory, puts it there.
    nested = ["deploy/provision.sh", "e2e/judge/cli.ts"]
    for command, cwd in (("cd deploy && ./provision.sh", None), ("cd e2e/judge && npx tsx cli.ts", None),
                         ("bash deploy/provision.sh", None), ("cd /srv/app/deploy; bash provision.sh", None),
                         ("cd e2e && cd judge && node ./cli.ts", None), ("./provision.sh", "/srv/app/deploy"),
                         ("cd ../deploy && ./provision.sh", "/srv/app/e2e")):
        reason = guard.verdict("Bash", {"command": command}, nested, cwd=cwd)
        check(f"asks on a listed path reached by its directory: {command} (cwd {cwd})", reason is not None, "quiet")
    for command, cwd in ((".agents/provision.sh", None), ("bash .agents/provision.sh /tmp/wt", None),
                         ("npx tsx src/cli.ts", None), ("cd src && npx tsx cli.ts", None),
                         ("./provision.sh", "/srv/app/.agents"), ("cd deploy && ./other.sh && ../provision.sh", None)):
        reason = guard.verdict("Bash", {"command": command}, nested, cwd=cwd)
        check(f"quiet on a file sharing only a listed name: {command} (cwd {cwd})", reason is None, reason or "")
    # A `cd` the guard cannot follow leaves the folder unknown, so the bare
    # listed file name asks rather than being located against a stale folder.
    for command in ('cd "$(git rev-parse --show-toplevel)/deploy" && ./provision.sh',
                    "D=deploy; cd $D && ./provision.sh", "cd - && bash provision.sh"):
        reason = guard.verdict("Bash", {"command": command}, nested, cwd="/srv/app")
        check(f"asks on a listed file name after a cd it cannot follow: {command}", reason is not None, "quiet")
    reason = guard.verdict("Bash", {"command": "cd $D && ./other.sh"}, nested, cwd="/srv/app")
    check("quiet on an unlisted file name after a cd it cannot follow", reason is None, reason or "")
    # After a lost cd, a typed path still rules out a listed one it does not
    # end, and an absolute path needs no folder.
    for command in ('cd "$(git rev-parse --show-toplevel)" && bash .agents/provision.sh /tmp/wt',
                    'cd "$(mktemp -d)" && bash /srv/app/.agents/provision.sh',
                    "cd $D && ./judge/other.ts"):
        reason = guard.verdict("Bash", {"command": command}, nested, cwd="/srv/app")
        check(f"quiet on a path a listed one does not end, after a lost cd: {command}", reason is None, reason or "")
    reason = guard.verdict("Bash", {"command": "cd $D && npx tsx judge/cli.ts"}, nested, cwd="/srv/app")
    check("asks on a listed path's tail after a lost cd", reason is not None, "quiet")
    # Two listed scripts share a file name and only one rehearses: after a
    # lost cd either could run, so --dry-run asks whatever the list order.
    for listed in (["deploy/provision.sh", "infra/provision.sh"], ["infra/provision.sh", "deploy/provision.sh"]):
        reason = guard.verdict("Bash", {"command": "cd $D && ./provision.sh --dry-run"}, listed,
                               rehearsals=("deploy/provision.sh",), cwd="/srv/app")
        check(f"asks on --dry-run when an unexempt listed script shares the name: {listed}",
              reason is not None and "infra/provision.sh" in (reason or ""), reason or "quiet")
    reason = guard.verdict("Bash", {"command": "cd $D && ./provision.sh --dry-run"}, ["deploy/provision.sh"],
                           rehearsals=("deploy/provision.sh",), cwd="/srv/app")
    check("quiet on --dry-run of a declared script after a lost cd", reason is None, reason or "")
    # A script after a control keyword, and a cd scoped to a subshell, a
    # nested shell, an option or a glob.
    deploy = ["cad-data/vercel-api/deploy.sh"]
    for command, cwd in (("{ cd cad-data/vercel-api && ./deploy.sh; } 2>&1 | tail -50", "/srv/app"),
                         ("if [ -f .env ]; then ./cad-data/vercel-api/deploy.sh; fi", "/srv/app"),
                         ("for e in preview prod; do ./cad-data/vercel-api/deploy.sh $e; done", "/srv/app"),
                         ("! ./cad-data/vercel-api/deploy.sh", "/srv/app"),
                         ("(cd ../.. && npm run build) && ./deploy.sh", "/srv/app/cad-data/vercel-api"),
                         ("cd cad-data/vercel-api && (cd .. && ls) && ./deploy.sh", "/srv/app"),
                         ("bash -c 'cd frontend && make'; ./deploy.sh", "/srv/app/cad-data/vercel-api"),
                         ("cd -P cad-data && cd vercel-api && ./deploy.sh", "/srv/app"),
                         ("cd cad-data/vercel-ap? && ./deploy.sh", "/srv/app")):
        reason = guard.verdict("Bash", {"command": command}, deploy, cwd=cwd)
        check(f"asks on a listed script the guard cannot place: {command} (cwd {cwd})", reason is not None, "quiet")
    # TypeScript runners name the script they run like any interpreter.
    for command in ("tsx scripts/seed-prod.ts", "npx tsx scripts/seed-prod.ts --env prod",
                    "ts-node scripts/seed-prod.ts", "ts-node-transpile-only scripts/seed-prod.ts"):
        reason = guard.verdict("Bash", {"command": command}, ["scripts/seed-prod.ts"])
        check(f"asks on a listed script run by a TypeScript runner: {command}", reason is not None, "quiet")
    reason = guard.verdict("Bash", {"command": "tsx scripts/seed-local.ts"}, ["scripts/seed-prod.ts"])
    check("quiet on an unlisted script run by tsx", reason is None, reason or "")
    # terraform changes live infrastructure and its remote state on these
    # verbs; planning, validating and formatting touch neither.
    for command in ("terraform apply", "terraform apply tfplan", "terraform -chdir=infra apply -auto-approve",
                    "terraform destroy", "terraform import aws_s3_bucket.b b", "tofu apply tfplan",
                    "terraform state rm aws_instance.web", "terraform taint aws_instance.web",
                    "terraform workspace delete staging"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a terraform write: {command}", reason is not None, "quiet")
    for command in ("terraform plan -out tfplan", "terraform validate", "terraform fmt -check -recursive",
                    "terraform init", "terraform show tfplan", "terraform output -json",
                    "terraform state list", "terraform -chdir=infra plan", "tofu plan",
                    "terraform workspace select staging"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a terraform read or local step: {command}", reason is None, reason or "")
    # A runner's pinned version is not part of the package name.
    for command in ("npx eas-cli@16 submit", "npx eas-cli@latest build -p ios",
                    "bunx eas-cli@16.3.1 submit", "pnpm dlx eas-cli@16 submit",
                    "npx @acme/deploy@2 run", "npx -y @acme/deploy@^2.1 run"):
        reason = guard.verdict("Bash", {"command": command}, ["eas-cli", "@acme/deploy"])
        check(f"asks on a listed package pinned to a version: {command}", reason is not None, "quiet")
    for command in ("npx eas-cli-helper@16 submit", "npx @acme/other@2 run", "npx prettier@3 --check ."):
        reason = guard.verdict("Bash", {"command": command}, ["eas-cli", "@acme/deploy"])
        check(f"quiet on another package pinned to a version: {command}", reason is None, reason or "")
    # The command an ssh session runs on the far host is read like a local one.
    for command in ("ssh host 'cd /opt/app && bash scripts/deploy.sh'",
                    "ssh -p 2222 -i key.pem deploy@host ./scripts/deploy.sh --prod",
                    "ssh host 'cd /opt/app/scripts && ./deploy.sh'",
                    "ssh host 'cd /opt/app && git push origin main'",
                    "ssh -o BatchMode=yes host \"cd /srv && npx wrangler deploy\""):
        reason = guard.verdict("Bash", {"command": command}, outward)
        check(f"asks on an outward command run over ssh: {command}", reason is not None, "quiet")
    for command in ("ssh host 'cat /opt/app/scripts/deploy.sh'", "ssh host uptime",
                    "ssh host 'ls /opt/app/scripts'", "ssh host 'cd /opt/app && git status'"):
        reason = guard.verdict("Bash", {"command": command}, outward)
        check(f"quiet on a read over ssh: {command}", reason is None, reason or "")
    for command in ("cat scripts/deploy.sh", "grep vercel scripts/deploy.sh",
                    "./scripts/deploy.sh --dry-run",
                    "./scripts/verify.sh", "ls switch-on"):
        reason = guard.verdict("Bash", {"command": command}, outward, rehearsals)
        check(f"quiet on a read or dry run: {command}", reason is None, reason or "")
    # Only a script the policy says honours --dry-run rehearses with it. One
    # that ignores its arguments deploys with the flag appended.
    for command in ("./scripts/deploy.sh --dry-run", "cd switch-on && ./02-vercel.sh --dry-run",
                    "python3 tools/copy-env-to-prod.py X --dry-run"):
        reason = guard.verdict("Bash", {"command": command}, outward)
        check(f"a script not declared to honour --dry-run asks: {command}", reason is not None, "quiet")
    reason = guard.verdict("Bash", {"command": "cd switch-on && ./02-vercel.sh --dry-run"}, outward, rehearsals)
    check("--dry-run on an undeclared script asks beside a declared one", reason is not None, "quiet")
    # A script whose flag takes a value reads `--dry-run false` as a live run.
    for command in ("./scripts/deploy.sh --dry-run false", "./scripts/deploy.sh --dry-run FALSE",
                    "./scripts/deploy.sh --dry-run 0", "./scripts/deploy.sh --dry-run no",
                    "./scripts/deploy.sh --dry-run off"):
        reason = guard.verdict("Bash", {"command": command}, outward, rehearsals)
        check(f"a dry-run flag switched off is a live run: {command}", reason is not None, "quiet")
    # The script reads the last occurrence; any switched-off one may be it.
    for command in ("./scripts/deploy.sh --dry-run n", "./scripts/deploy.sh --dry-run=false",
                    "./scripts/deploy.sh --dry-run true --dry-run false"):
        reason = guard.verdict("Bash", {"command": command}, outward, rehearsals)
        check(f"a dry-run flag switched off is a live run: {command}", reason is not None, "quiet")
    # Only a value known to switch the flag on rehearses: an empty, padded or
    # unfamiliar value may read as off.
    for command in ("./scripts/deploy.sh --dry-run=", "./scripts/deploy.sh --dry-run=disabled",
                    "./scripts/deploy.sh --dry-run \"false \"", "./scripts/deploy.sh --dry-run ''",
                    "./scripts/deploy.sh --dry-run=maybe", "./scripts/deploy.sh --dry-run disabled",
                    "./scripts/deploy.sh --dry-run --dry-run=off"):
        reason = guard.verdict("Bash", {"command": command}, outward, rehearsals)
        check(f"a dry-run flag not clearly on is a live run: {command}", reason is not None, "quiet")
    # A following word outside the boolean vocabulary is an operand, so the
    # flag before it was bare.
    for command in ("./scripts/deploy.sh --dry-run=YES", "./scripts/deploy.sh --dry-run=' on'",
                    "./scripts/deploy.sh --dry-run 1", "./scripts/deploy.sh --dry-run production",
                    "./scripts/deploy.sh --dry-run true --dry-run"):
        reason = guard.verdict("Bash", {"command": command}, outward, rehearsals)
        check(f"quiet on a dry run switched on: {command}", reason is None, reason or "")
    for command in ("./scripts/deploy.sh --dry-run true", "./scripts/deploy.sh --dry-run --prod",
                    "./scripts/deploy.sh --dry-run=true"):
        reason = guard.verdict("Bash", {"command": command}, outward, rehearsals)
        check(f"quiet on a dry run followed by a value or flag: {command}", reason is None, reason or "")
    # -n is git's rehearsal flag, not these scripts': deploy.sh ignores it.
    for command in ("./scripts/deploy.sh -n", "scripts/deploy.sh -vn", "./scripts/deploy.sh -newer"):
        reason = guard.verdict("Bash", {"command": command}, outward)
        check(f"a short flag is not a dry run: {command}", reason is not None, "quiet")
    # gcloud ends a group path with its verb, and firebase namespaces verbs
    # with colons; a write is the verb, wherever the path puts it.
    for command in ("gcloud services api-keys delete k --project rumah-y3ecek",
                    "gcloud run deploy web --image i", "gcloud --project p functions delete f",
                    "gcloud run services update s --set-env-vars A=1",
                    "gcloud secrets versions add s --data-file=-", "gcloud storage rm gs://b/o",
                    "gcloud storage cp ./f gs://b/", "gcloud projects add-iam-policy-binding p",
                    "gcloud builds approve b1 --project p --location australia-southeast1",
                    "gcloud beta builds approve b1",
                    "gcloud secrets versions access latest --secret cd-website-ssh-key --project p",
                    "firebase firestore:delete /vendors -r", "firebase database:set /a d.json",
                    "firebase functions:delete f", "firebase auth:import u.json",
                    "firebase functions:secrets:set KEY", "firebase hosting:disable"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a hosted gcloud or firebase write: {command}", reason is not None, "quiet")
    # gcloud names a write by a verb family as well as a fixed verb, and a
    # traffic split, a message, a job run or a bucket sync is a write too.
    for command in ("gcloud run services update-traffic web --to-latest",
                    "gcloud app services set-traffic default --splits v2=1",
                    "gcloud compute instances add-metadata vm --metadata k=v",
                    "gcloud compute instances remove-metadata vm --keys k",
                    "gcloud compute instances set-machine-type vm --machine-type e2",
                    "gcloud compute backend-services create-signed-url-key b",
                    "gcloud compute disks delete-snapshot-schedule d",
                    "gcloud compute instances enable-oslogin vm",
                    "gcloud iam service-accounts disable-key k",
                    "gcloud storage rsync ./dist gs://b", "gcloud storage rsync -r ./dist gs://b/site",
                    "gcloud pubsub topics publish t --message m", "gcloud scheduler jobs run j",
                    "gcloud firestore export gs://b", "gcloud app versions migrate v2",
                    "gcloud functions call f --data {}", "gcloud deploy apply --file=pipeline.yaml",
                    "gcloud beta run deploy web --image i", "gcloud alpha scheduler jobs run j",
                    "gcloud run deploy emulators --image i"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a hosted gcloud write: {command}", reason is not None, "quiet")
    for command in ("gcloud run services describe update-checker", "gcloud run services list",
                    "gcloud secrets versions get latest", "gcloud projects get-iam-policy p",
                    "gcloud logging read x", "gcloud app logs tail", "gcloud run services logs read web",
                    "gcloud config set run/region us-east1", "gcloud auth login",
                    "gcloud storage rsync gs://b ./local", "gcloud storage ls gs://b/run",
                    "gcloud emulators firestore start", "gcloud beta emulators pubsub start",
                    "gcloud alpha emulators bigtable start", "gcloud beta config set project p"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a gcloud read or local command: {command}", reason is None, reason or "")
    # A global flag's separate value is not the verb.
    for command in ("firebase --project prod firestore:delete /vendors -r",
                    "firebase -P prod database:set /a d.json", "firebase --project prod deploy",
                    "firebase -P prod deploy --only hosting", "firebase --project=prod deploy",
                    "firebase --project=prod firestore:delete /vendors",
                    "firebase --account a@b.c -c alt.json hosting:disable",
                    "firebase --token T --json deploy", "npx firebase -P prod deploy"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a firebase write after a global flag: {command}", reason is not None, "quiet")
    for command in ("firebase -P prod projects:list", "firebase --project prod emulators:start",
                    "firebase --json use prod"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a firebase read after a global flag: {command}", reason is None, reason or "")
    for command in ("gcloud run services describe s", "gcloud services api-keys list",
                    "gcloud config set project p", "gcloud auth list",
                    "gcloud storage cp gs://b/o .", "gcloud logging read x",
                    "gcloud beta emulators firestore start", "gcloud emulators pubsub start",
                    "firebase emulators:start", "firebase firestore:indexes",
                    "firebase projects:list", "firebase use p"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a gcloud or firebase read: {command}", reason is None, reason or "")
    # The Supabase CLI groups its verbs under a noun, and one of them is both
    # the routine local reset and the production rebuild. Splitting on the
    # remote flag is what lets the dangerous form ask without the safe form
    # asking several times an hour.
    for command in ("supabase db push", "supabase db push --linked",
                    "supabase functions deploy purchase-ticket",
                    "supabase secrets set STRIPE_KEY=x", "supabase secrets unset STRIPE_KEY",
                    "supabase projects delete abcd", "supabase branches create preview",
                    "supabase db reset --linked", "supabase migration up --linked",
                    "supabase db reset --db-url postgres://host/db"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a hosted Supabase command: {command}", reason is not None, "quiet")
    # A deploy CLI's value-taking global flag sits before the verb without
    # becoming it.
    for command in ("wrangler --env prod deploy", "wrangler -e prod deploy",
                    "wrangler -c wrangler.prod.toml deploy", "wrangler --config w.toml --env production publish",
                    "npx wrangler --env-file .env.prod deploy", "wrangler --cwd apps/worker deploy",
                    "fly -a web deploy", "flyctl --app web deploy", "fly -c fly.prod.toml deploy",
                    "fly -t TOKEN deploy", "fly -r ord -a web deploy",
                    "supabase --workdir apps/api db push", "supabase --profile prod functions deploy hello",
                    "supabase -o json secrets set A=1", "supabase --project-ref abcd config push",
                    "supabase --workdir apps/api storage rm ss:///b/a",
                    "supabase --network-id n db reset --linked"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a deploy verb after a global flag: {command}", reason is not None, "quiet")
    for command in ("wrangler --env prod dev", "wrangler -e prod tail", "fly -a web status",
                    "fly -a web logs", "supabase --workdir apps/api db reset",
                    "supabase --workdir apps/api start", "supabase -o json status"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a local verb after a global flag: {command}", reason is None, reason or "")
    # The AWS CLI names a write by its operation's verb family; a global flag
    # before the service does not hide it, and s3 writes only toward a bucket.
    for command in ("aws lambda update-function-code --function-name f --zip-file fileb://f.zip",
                    "aws --region us-east-1 --profile prod lambda update-function-code --function-name f",
                    "aws --profile=prod s3 sync ./dist s3://bucket", "aws s3 cp ./f s3://b/f --acl public-read",
                    "aws s3 mv s3://a/x s3://a/y", "aws s3 rm s3://b/key", "aws s3 rb s3://b", "aws s3 mb s3://new",
                    "aws cloudformation deploy --template-file t.yml --stack-name s",
                    "aws ec2 terminate-instances --instance-ids i-1", "aws ec2 run-instances --image-id ami-1",
                    "aws ec2 start-instances --instance-ids i-1", "aws ec2 stop-instances --instance-ids i-1",
                    "aws iam attach-role-policy --role-name r --policy-arn a",
                    "aws iam detach-role-policy --role-name r --policy-arn a",
                    "aws dynamodb put-item --table-name t --item {}",
                    "aws rds modify-db-instance --db-instance-identifier d",
                    "aws ssm put-parameter --name n --value v", "aws lambda invoke --function-name f out.json",
                    "aws secretsmanager create-secret --name n", "aws --output json ecs update-service --cluster c",
                    "aws s3api delete-object --bucket b --key k",
                    "aws route53 change-resource-record-sets --hosted-zone-id Z --change-batch file://c.json",
                    "aws sns publish --topic-arn t --message m", "aws sqs purge-queue --queue-url u",
                    "aws dynamodb batch-write-item --request-items file://i.json",
                    "aws kms schedule-key-deletion --key-id k", "aws rds-data execute-statement --sql x",
                    "aws ecs execute-command --cluster c --task t --command sh",
                    "aws ec2 release-address --allocation-id a"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on an AWS write: {command}", reason is not None, "quiet")
    for command in ("aws sts get-caller-identity", "aws s3 ls s3://b", "aws s3 cp s3://b/f ./f",
                    "aws s3 sync s3://b ./local", "aws ec2 describe-instances", "aws lambda list-functions",
                    "aws logs tail /aws/lambda/f --follow", "aws configure", "aws configure set region us-east-1",
                    "aws --region us-east-1 --profile prod ec2 describe-instances",
                    "aws logs start-query --log-group-name g --query-string q", "aws s3 presign s3://b/k",
                    "aws ecr get-login-password", "aws --version", "aws help", "aws lambda help", "aws s3api get-object --bucket b --key k o",
                    "aws eks update-kubeconfig --name prod", "aws logs start-live-tail --log-group-identifiers g",
                    "aws sts assume-role --role-arn r --role-session-name s", "aws sso login --profile p",
                    "aws codeartifact login --tool npm --domain d", "aws dynamodb scan --table-name t",
                    "aws dynamodb query --table-name t", "aws dynamodb batch-get-item --request-items x",
                    "aws s3api head-object --bucket b --key k", "aws cloudformation wait stack-create-complete",
                    "aws cloudtrail lookup-events", "aws logs filter-log-events --log-group-name g",
                    "aws iam simulate-principal-policy --policy-source-arn a",
                    "aws cloudformation validate-template --template-body x",
                    "aws pricing get-products --service-code AmazonEC2"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on an AWS read or local command: {command}", reason is None, reason or "")
    # The hosted-only management verbs: config, functions, storage, SSO,
    # custom domains, Postgres settings and network rules.
    for command in ("supabase config push", "supabase config push --project-ref abcd",
                    "supabase functions delete hello", "supabase storage rm ss:///avatars/a.png",
                    "supabase storage rm -r ss:///avatars --linked", "supabase storage mv ss:///b/a ss:///b/c",
                    "supabase storage cp ./a.png ss:///avatars/a.png",
                    "supabase storage cp --cache-control no-cache -r ./dir ss:///b",
                    "supabase sso add --type saml --metadata-url https://idp/x", "supabase sso remove 1234",
                    "supabase sso update 1234 --domains a.com", "supabase domains create --custom-hostname a.com",
                    "supabase domains activate", "supabase domains delete", "supabase domains reverify",
                    "supabase postgres-config update --config max_connections=100",
                    "supabase postgres-config delete --config max_connections",
                    "supabase network-restrictions update --db-allow-cidr 10.0.0.0/8",
                    "supabase vanity-subdomains activate --desired-subdomain acme",
                    "supabase ssl-enforcement update --enable-db-ssl-enforcement",
                    "supabase network-bans remove --db-unban-ip 1.2.3.4",
                    "supabase backups restore --timestamp 1700000000", "supabase encryption update-root-key",
                    "supabase branches update preview --git-branch main", "supabase branches pause preview",
                    "supabase branches unpause preview", "supabase orgs create acme",
                    "supabase notebooks push", "supabase seed buckets --linked"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a hosted Supabase management verb: {command}", reason is not None, "quiet")
    for command in ("supabase config pull", "supabase functions list", "supabase functions download hello",
                    "supabase functions serve", "supabase functions new hello",
                    "supabase storage ls ss:///avatars", "supabase storage cp ss:///avatars/a.png ./a.png",
                    "supabase storage cp -r ss:///bucket/docs .", "supabase storage rm --local ss:///b/a",
                    "supabase storage cp --local ./a.png ss:///b/a.png", "supabase sso list", "supabase sso show 1234",
                    "supabase sso info", "supabase domains get", "supabase postgres-config get",
                    "supabase network-restrictions get", "supabase ssl-enforcement get",
                    "supabase vanity-subdomains check-availability --desired-subdomain acme",
                    "supabase network-bans get", "supabase backups list", "supabase encryption get-root-key",
                    "supabase branches list", "supabase branches get preview", "supabase orgs list",
                    "supabase notebooks pull", "supabase seed buckets"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a Supabase read or local verb: {command}", reason is None, reason or "")
    for command in ("supabase db reset", "supabase migration up", "supabase start",
                    "supabase status", "supabase stop", "supabase db diff",
                    "supabase migration new add_memos",
                    "supabase gen types typescript --local"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a local Supabase command: {command}", reason is None, reason or "")
    # Supabase CLI 3 runs these verbs on the local stack unless a target flag
    # names a hosted project: `--remote`, bare or with a ref, a branch or a
    # URL, or `--project-ref` alone. Catches a target flag or a verb missing
    # from the table; it cannot tell whether the CLI really declares the flag.
    for command in ("supabase db reset --remote", "supabase db reset --remote=abcdefghij",
                    "supabase --project-ref abcdefghij db reset"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a Supabase target flag and says where the command goes: {command}",
              reason is not None and "reaches a hosted project" in reason, reason or "quiet")
    for command in ("supabase migration down --remote", "supabase migration squash --linked",
                    "supabase test db --remote", "supabase db test --remote",
                    "supabase db query --remote", "supabase seed --remote buckets",
                    "supabase -o json db reset --remote"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a Supabase verb sent to a hosted project: {command}", reason is not None, "quiet")
    for command in ("supabase db query", "supabase migration down", "supabase db dump",
                    "supabase migration squash", "supabase test db", "supabase db test"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a Supabase verb with no target flag: {command}", reason is None, reason or "")
    # Supabase CLI 3's hosted-only writes ask whatever the flags; `feedback add`
    # sends a message to the Supabase team. `pull --dry-run` asks too (the
    # guard plan of 2026-11-16, step 5).
    for command in ("supabase bootstrap", "supabase branches disable feature-x", "supabase pull",
                    "supabase pull --dry-run", "supabase compute push", "supabase compute deploy",
                    "supabase compute delete small",
                    "supabase feedback add \"x\"", "supabase feedback delete 1"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a hosted-only Supabase CLI 3 verb: {command}", reason is not None, "quiet")
    # The ask says what the verb does: `feedback add` sends a message and
    # mutates no project, and `pull --dry-run` reads one. Catches a reason
    # that claims a deploy; it cannot check the claim against the CLI.
    reason = guard.verdict("Bash", {"command": 'supabase feedback add "x"'}, ())
    check("the ask for supabase feedback add says it messages the Supabase team",
          reason == "supabase feedback add sends a message to the Supabase team.", reason or "quiet")
    reason = guard.verdict("Bash", {"command": "supabase pull --dry-run"}, ())
    check("the ask for supabase pull --dry-run says it reaches a hosted project",
          reason == "supabase pull reaches a hosted project.", reason or "quiet")
    reason = guard.verdict("Bash", {"command": "supabase db push"}, ())
    check("the ask for supabase db push keeps the deploy sentence",
          reason == "supabase db push deploys or mutates the hosted project.", reason or "quiet")
    # The CLI reads the plural group `migrations` as `migration`, in 2.x and
    # 3.x alike, so every rule for the singular holds for the plural. Catches
    # a rule that knows one spelling only; it misses an alias the guard's
    # table does not list.
    for command in ("supabase migrations repair --status reverted 20240101000000",
                    "supabase migrations up --remote", "supabase migrations down --remote --last 1",
                    "supabase migrations squash --linked", "supabase migrations up --db-url postgres://x"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on the plural Supabase migrations group: {command}", reason is not None, "quiet")
    for command in ("supabase migrations up", "supabase migrations repair --local --status reverted 1"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on the plural Supabase migrations group kept local: {command}",
              reason is None, reason or "")
    # CLI 3 reads the word after a bare `--remote` as its target when the
    # command takes no operands, so `seed --remote staging buckets` is `seed
    # buckets` on the project `staging`; the guard asks when either reading of
    # that word, a target or a verb, names a gated verb. Catches a verb hidden
    # behind the target; it cannot tell which reading the CLI will take.
    for command in ("supabase seed --remote staging buckets",
                    "supabase seed --remote abcdefghijklmnopqrst buckets",
                    "supabase storage --remote abcdefghijklmnopqrst rm ss:///b/a",
                    "supabase --remote db reset"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a Supabase verb beside a bare --remote and its word: {command}",
              reason is not None, "quiet")
    for command in ("supabase seed buckets", "supabase db reset"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a Supabase verb with no --remote: {command}", reason is None, reason or "")
    # CLI 2's `db remote commit` runs `db pull` against the linked project
    # unless `--local` is given: a three-word verb. Catches a verb longer than
    # the phrases the guard builds.
    reason = guard.verdict("Bash", {"command": "supabase db remote commit"}, ())
    check("asks on the three-word Supabase verb: supabase db remote commit", reason is not None, "quiet")
    reason = guard.verdict("Bash", {"command": "supabase db remote commit --local"}, ())
    check("quiet on the three-word Supabase verb kept local: supabase db remote commit --local",
          reason is None, reason or "")
    # The CLI stops reading flags at a bare `--`, so a `--local` or
    # `--read-only` after it is an operand and turns nothing on. Catches a
    # flag counted where the CLI does not read one.
    for command in ("supabase db pull -- --local", "supabase db query --remote -- --read-only"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks when the quieting Supabase flag follows a bare --: {command}",
              reason is not None, "quiet")
    # Supabase CLI 2 runs `migration repair` and `db pull` against the linked
    # project unless `--local` is given, and `storage` likewise; a target flag
    # beside `--local` still sends the command to a hosted project, and so does
    # a `--local` that a false value turns off. Catches a verb missing from the
    # hosted-unless-local table and a `--local` read as local when it is not;
    # it cannot tell which CLI version the command will meet.
    for command in ("supabase migration repair --status reverted 1", "supabase db pull",
                    "supabase db pull --local --remote", "supabase db pull --remote",
                    "supabase db pull --local=false", "supabase db pull --local false",
                    "supabase migration repair --local --linked --status reverted 1",
                    "supabase storage rm --local --remote ss:///b/a",
                    "supabase storage rm --local --project-ref abcdefghij ss:///b/a",
                    "supabase storage rm --local=false ss:///b/a"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a Supabase verb that is hosted unless local: {command}", reason is not None, "quiet")
    for command in ("supabase migration repair --local --status reverted 1", "supabase db pull --local",
                    "supabase db pull --local=true", "supabase storage rm --local ss:///b/a"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a Supabase verb kept local: {command}", reason is None, reason or "")
    # `db query --read-only` runs in a read-only transaction, the one hosted
    # form that stays quiet; a false value turns the flag off and the query
    # writes again. Catches an exemption granted to a `--read-only` that is
    # off; it cannot tell whether the SQL itself would write.
    for command in ("supabase db query --remote --read-only",
                    "supabase db query --remote --read-only=true",
                    "supabase db query --read-only --remote=abcdefghij 'select 1'"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a read-only Supabase query: {command}", reason is None, reason or "")
    for command in ("supabase db query --remote --read-only=false",
                    "supabase db query --remote --read-only no",
                    "supabase db query --remote --read-only false",
                    "supabase db query --remote --read-only --read-only=false",
                    "supabase db reset --remote --read-only"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks when --read-only is off or the verb has no read form: {command}",
              reason is not None, "quiet")
    # The Supabase CLI lets a boolean flag take the next word as its value
    # (`--yes true`), so that word is not the verb. Catches a verb hidden
    # behind such a literal; it misses a flag that takes a value the guard's
    # table does not list.
    for command in ("supabase seed --remote yes buckets", "supabase --yes true db push",
                    "supabase --debug true functions deploy x",
                    "supabase --debug false storage rm ss:///b/a"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"asks on a Supabase verb after a boolean flag's value: {command}", reason is not None, "quiet")
    for command in ("supabase --debug true db reset", "supabase --yes true status"):
        reason = guard.verdict("Bash", {"command": command}, ())
        check(f"quiet on a local Supabase verb after a boolean flag's value: {command}",
              reason is None, reason or "")

    # A JavaScript repository reaches its scripts through a package manager, so
    # a list carrying only `node` leaves the documented invocation ungated.
    # Both shapes matter: the runner as an interpreter, and the manifest alias,
    # which never resolves to a path and so must be listed in its own right.
    js_outward = ["supabase/tests/schema_verification.mjs", "db:verify"]
    for command in ("bun --env-file=.env supabase/tests/schema_verification.mjs",
                    "bun run db:verify", "npm run db:verify", "pnpm run db:verify",
                    "yarn db:verify", "npx tsx supabase/tests/schema_verification.mjs",
                    "deno run -A supabase/tests/schema_verification.mjs",
                    "cd supabase/tests && bun schema_verification.mjs"):
        reason = guard.verdict("Bash", {"command": command}, js_outward)
        check(f"asks on a package-manager invocation: {command}",
              reason is not None and "hosted system" in (reason or ""), reason or "quiet")
    for command in ("cat supabase/tests/schema_verification.mjs",
                    "bun run db:reset", "bun run lint",
                    "bun run db:verify --dry-run"):
        reason = guard.verdict("Bash", {"command": command}, js_outward, ["db:verify"])
        check(f"quiet on a local or read-only script: {command}", reason is None, reason or "")

    # A package.json script runs its command with the arguments appended, so
    # the rules read the command it resolves to, arguments included.
    app = pathlib.Path(tmp) / "app"
    (app / "sub").mkdir(parents=True)
    (app / "package.json").write_text(json.dumps({"scripts": {
        "db:reset": "supabase db reset", "deploy": "wrangler deploy", "release": "bun run deploy",
        "lint": "eslint .", "ship": "echo built", "postship": "git push", "test": "vitest"}}))
    for command in ("bun run db:reset --linked", "npm run db:reset -- --linked", "pnpm db:reset --linked",
                    "yarn db:reset --db-url postgres://x/db", "pnpm run db:reset --linked", "bun run deploy",
                    "npm run release", "npm run ship", "cd sub && bun run db:reset --linked"):
        reason = guard.verdict("Bash", {"command": command}, (), (), str(app))
        check(f"asks on a script alias that resolves to an outward command: {command}", reason is not None, "quiet")
    for command in ("bun run db:reset", "npm run lint", "bun run lint --fix", "pnpm install", "bun test",
                    "npm run missing", "yarn lint"):
        reason = guard.verdict("Bash", {"command": command}, (), (), str(app))
        check(f"quiet on a script alias that resolves to a local command: {command}", reason is None, reason or "")
    # Every manager runs a script's pre- and post- hooks around it.
    (app / "package.json").write_text(json.dumps({"scripts": {
        "db:reset": "supabase db reset", "deploy": "wrangler deploy", "release": "echo tagged",
        "prerelease": "git push origin main", "lint": "eslint .", "ship": "echo built",
        "postship": "git push", "test": "vitest"}}))
    for command in ("bun run release", "pnpm run release", "yarn release"):
        reason = guard.verdict("Bash", {"command": command}, (), (), str(app))
        check(f"asks on a script whose pre- hook is outward: {command}", reason is not None, "quiet")
    # A package.json on this machine says nothing about a script the far host runs.
    reason = guard.verdict("Bash", {"command": f"ssh prod 'cd {app} && npm run ship'"}, (), (), str(app))
    check("a script run over ssh is not resolved against a local package.json", reason is None, reason or "")
    # Editors on Windows save package.json with a byte-order mark; npm reads it.
    bom = pathlib.Path(tmp) / "bom"
    bom.mkdir()
    (bom / "package.json").write_text("\ufeff" + json.dumps({"scripts": {
        "lint": "eslint .", "deploy": "wrangler deploy"}}), encoding="utf-8")
    reason = guard.verdict("Bash", {"command": "npm run lint"}, (), (), str(bom))
    check("quiet on a benign script in a package.json with a byte-order mark", reason is None, reason or "")
    reason = guard.verdict("Bash", {"command": "npm run deploy"}, (), (), str(bom))
    check("asks on a deploy script in a package.json with a byte-order mark", reason is not None, "quiet")
    reason = guard.verdict("Bash", {"command": "bun run deploy --dry-run"}, ["deploy"], ["deploy"], str(app))
    check("a declared alias rehearsal is not undone by resolving the alias", reason is None, reason or "")

    # An operator's config.json extends the repository's list; it cannot
    # replace it, or one local entry would silence every listed deploy.
    (agents / "config.json").write_text(json.dumps({"hooks": {"guard_publish": {
        "outward_commands": ["scripts/my-local.sh"]}}}))
    outward = guard.outward_commands(tmp)
    check("config.json extends the tracked list rather than replacing it",
          "scripts/deploy.sh" in outward and "scripts/my-local.sh" in outward, str(outward))
    check("a listed deploy still asks with a config.json list present",
          guard.verdict("Bash", {"command": "./scripts/deploy.sh"}, outward) is not None)
    # Declaring a rehearsal silences a gate, so only the tracked policy may.
    (agents / "config.json").write_text(json.dumps({"hooks": {"guard_publish": {
        "dry_run_commands": ["switch-on/02-vercel.sh"]}}}))
    check("config.json cannot declare a dry-run rehearsal",
          guard.dry_run_commands(tmp) == ["scripts/deploy.sh"], str(guard.dry_run_commands(tmp)))
    (agents / "config.json").unlink()
    result = subprocess.run([sys.executable, str(policy), tmp],
                            input=json.dumps({"tool_name": "Bash", "permission_mode": "default",
                                              "tool_input": {"command": "./scripts/deploy.sh"}}),
                            capture_output=True, text=True, env=env)
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check("the entry point asks on a listed script",
          out["permissionDecision"] == "ask" and "scripts/deploy.sh" in out["permissionDecisionReason"],
          result.stdout)

# The declarative half. `.claude/settings.json` permissions.ask covers the same
# ground from a tier the hook cannot reach: a settings rule outranks an `allow`
# entry, applies to subagent tool calls, and still holds with guard_publish
# toggled off. It is prefix matching, so it can never express the evasion forms
# the shell parser catches (`git -C dir push`) — the check that means anything
# is that every rule names something this guard also treats as outward.
settings = json.loads((here / "claude" / "settings.json").read_text(encoding="utf-8"))
ask_rules = settings["permissions"]["ask"]
check("permissions.ask gates the Artifact and ArtifactData tools",
      {"Artifact", "ArtifactData"} <= set(ask_rules))

# The direction that protects the operator. With `guard_publish` disabled the
# settings layer stands alone, so every plain form the parser gates must have a
# rule. The parser still catches shapes no prefix can state (`git -C dir push`,
# `npx -p vercel vercel --prod`); those are the parser's alone by design, and
# this list is the subset the settings layer promises to hold without it.
PLAIN_FORMS = [
    "git push",
    "gh pr create", "gh pr merge", "gh pr close", "gh pr reopen", "gh pr edit",
    "gh pr comment", "gh pr review", "gh pr ready", "gh pr lock",
    "gh issue create", "gh issue comment", "gh issue edit", "gh issue close",
    "gh issue delete",
    "gh release create", "gh release upload", "gh release delete", "gh release edit",
    "gh repo create", "gh repo edit", "gh repo delete",
    "gh gist create", "gh gist edit", "gh gist delete",
    "gh workflow run",
    "gh secret set", "gh secret delete", "gh variable set", "gh variable delete",
    "gh run rerun", "gh run cancel", "gh run delete",
    "gh ssh-key add", "gh repo deploy-key add", "gh repo archive", "gh repo rename",
    "gh repo sync", "gh repo fork", "gh cache delete", "gh codespace delete",
    "gh label clone", "gh project item-add",
    "npm publish", "npm unpublish", "pnpm publish", "pnpm unpublish",
    "yarn publish", "yarn unpublish", "yarn npm publish",
    "bun publish", "bun unpublish",
    "docker push",
    "vercel", "vercel deploy", "vercel promote", "vercel rollback",
    "vercel alias", "vercel rm", "vercel remove", "vercel redeploy", "vercel --prod",
    "netlify deploy", "wrangler deploy", "wrangler publish",
    "firebase deploy", "fly deploy", "flyctl deploy",
    "railway up", "railway deploy",
    "npx vercel", "npx wrangler deploy", "npx netlify deploy",
    "npx firebase deploy", "npx fly deploy",
    "gcloud builds approve", "gcloud beta builds approve",
    # Expo's cloud builds, submissions and updates keep a settings rule too, so
    # they still ask with the guard switched off.
    "eas build", "eas submit", "eas update",
    "npx eas-cli build", "npx eas-cli submit", "npx eas-cli update",
    "bunx eas-cli build", "bunx eas-cli submit", "bunx eas-cli update",
]
prefixes = [r[len("Bash("):].rstrip(")").removesuffix(":*")
            for r in ask_rules if r.startswith("Bash(")]
for command in PLAIN_FORMS:
    check(f"the guard gates the plain form: {command}",
          guard.verdict("Bash", {"command": command}) is not None)
    check(f"permissions.ask covers the plain form: {command}",
          any(command == prefix or command.startswith(prefix + " ")
              for prefix in prefixes),
          "guard_publish disabled would leave this command unprompted")
for rule in ask_rules:
    if not rule.startswith("Bash("):
        continue
    command = rule[len("Bash("):].rstrip(")")
    if command.endswith(":*"):
        command = command[: -len(":*")]
    check(f"permissions.ask rule matches the guard: {command}",
          guard.verdict("Bash", {"command": command}) is not None,
          "the settings rule prompts on a command the guard treats as benign")

# Derived from the guard's own table rather than the hand-written list above,
# because the list is what a new vendor gets forgotten in: the hook would gate
# the command while the host's own permission layer stayed blind to it.
# The flag-conditional verbs are deliberately absent -- a static prefix rule
# cannot see `--linked`, and a rule matching the bare verb would prompt on the
# local one.
for vendor, verbs in guard.DEPLOY_VERBS.items():
    for verb in verbs:
        command = f"{vendor} {verb}"
        check(f"permissions.ask covers a gated vendor verb: {command}",
              any(command == prefix or command.startswith(prefix + " ")
                  for prefix in prefixes),
              "the guard gates this but settings.json has no ask rule for it")

expo_spec = importlib.util.spec_from_file_location("expo_cloud", here / "hooks" / "lib" / "expo_cloud.py")
expo_cloud = importlib.util.module_from_spec(expo_spec)
expo_spec.loader.exec_module(expo_cloud)
check("every Expo tool name opens the guard's gate",
      expo_cloud.NAMES == guard.EXPO_NAMES,
      f"only in expo_cloud: {expo_cloud.NAMES - guard.EXPO_NAMES}; "
      f"only in guard-publish: {guard.EXPO_NAMES - expo_cloud.NAMES}")

# One parser reads every package-manager line (pkg_command.py), so an option's
# value is never the command, and a folder or workspace option moves the script
# read to the packages it names (pkg_workspace.py). The fixture is a workspace
# whose root, mobile app and api package define outward commands under one name
# each: the root's `release`, the api's `deploy` and `build`, a deep package's `ship`.
def package(folder, manifest):
    (folder).mkdir(parents=True, exist_ok=True)
    (folder / "package.json").write_text(json.dumps(manifest))


def workspace_verdicts(workspace, asking, quiet, label):
    for command in asking:
        reason = guard.verdict("Bash", {"command": command}, cwd=str(workspace), repo=str(workspace))
        check(f"asks {label}: {command}", reason is not None, "quiet")
    for command in quiet:
        reason = guard.verdict("Bash", {"command": command}, cwd=str(workspace), repo=str(workspace))
        check(f"quiet {label}: {command}", reason is None, reason or "")


with tempfile.TemporaryDirectory() as tmp:
    workspace = pathlib.Path(tmp).resolve()
    package(workspace, {"name": "root", "workspaces": ["apps/*", "libs/**"], "scripts": {
        "release": "vercel deploy --prod", "mobile": "bun run --cwd apps/mobile start",
        "test": "bun run --filter '*' test", "lint": "echo"}})
    package(workspace / "apps/mobile", {"name": "@x/mobile", "scripts": {
        "start": "expo start", "ios": "expo run:ios", "android": "expo run:android", "build": "tsc"}})
    package(workspace / "apps/web", {"name": "@x/web", "scripts": {"test": "jest", "build": "vite build"}})
    package(workspace / "apps/api", {"name": "@x/api", "scripts": {
        "deploy": "vercel deploy", "build": "vercel deploy --prod", "test": "jest"}})
    package(workspace / "libs/deep/ui", {"name": "@x/ui", "scripts": {"ship": "vercel deploy"}})
    package(workspace / "libs/deep/ui/node_modules/dep", {"name": "dep", "scripts": {"ship": "vercel deploy"}})
    workspace_verdicts(workspace, (
        # A directory or workspace option before or after the verb hides no tool.
        "bun run --cwd apps/mobile eas submit", "bunx --cwd apps/mobile eas-cli submit",
        "bun run --filter '@x/mobile' eas submit", "npm --prefix apps/mobile exec eas submit",
        "npm -w apps/mobile exec eas submit", "npx --prefix apps/mobile eas-cli update",
        "pnpm -C apps/mobile exec eas submit", "yarn --cwd apps/mobile eas submit",
        "pnpm --filter x run eas submit", "bun run --cwd apps/mobile expo run:ios --device",
        "bun run --cwd apps/mobile vercel deploy", "yarn workspaces foreach -A exec vercel deploy",
        # A script is read from the folder or package the option names.
        "bun run --cwd apps/mobile ios --device", "bun run --cwd apps/mobile ios -- --device",
        "bun --cwd=apps/mobile run ios --device", "bun run --filter '@x/mobile' ios --device",
        "bun run -b --cwd apps/api deploy", "bun -r preload.ts run --cwd apps/api deploy",
        "pnpm -C apps/api run deploy", "yarn --cwd apps/api run deploy",
        "yarn workspace @x/api deploy", "yarn workspace @x/api run deploy",
        "yarn workspaces run deploy", "yarn workspaces foreach -A run deploy",
        # npm reads its options anywhere before a bare `--`.
        "npm run deploy -w @x/api", "npm run deploy --workspace=@x/api", "npm run deploy -ws",
        "npm run deploy --workspaces", "npm --prefix apps/api run deploy", "npm -C apps/api run deploy",
        "npm run release --prefix .", "npm -- run release",
        # The root counts for --include-workspace-root and for a pnpm selector.
        "npm --workspaces --include-workspace-root run release",
        "pnpm -r --include-workspace-root run release", "pnpm --filter root run release",
        # A selector pnpm reads more widely than a name: without its scope, a path
        # from here, braces, a dependency range (every package), `!`, a deep package.
        "pnpm --filter api run deploy", "pnpm --filter ./apps/api run deploy",
        "pnpm --filter '{apps/api}' run deploy", "pnpm --filter '...@x/web' run deploy",
        "pnpm --filter '!@x/web' run deploy", "pnpm --filter ui run ship",
        # A name no package has reads every package.
        "bun run --filter '@x/missing' deploy",
    ), (
        "bun run --cwd apps/mobile ios", "bun run --cwd apps/mobile android", "bun run mobile",
        "bun run --filter '*' test", "bunx expo install expo-camera", "pnpm -C apps/mobile ios",
        # Another package's outward `build` is not this one's, pnpm skips the root
        # under -r, and an option after a bun script's name is the script's.
        "pnpm --filter web build", "pnpm -r run release", "pnpm -r lint", "bun run test --cwd x",
        "npm run build -w @x/web", "yarn workspace @x/web build",
        "npm run build -ws --if-present --silent -w @x/web",
    ), "through a folder or workspace option")
    # `publish` and `unpublish` behind any option, in every manager's spelling.
    workspace_verdicts(workspace, (
        "pnpm -r publish", "pnpm --filter x publish", "pnpm -C d publish", "npm -w x publish",
        "npm --prefix d publish", "npm --access public publish", "yarn --cwd d publish",
        "yarn workspace x npm publish", "yarn workspaces foreach -A npm publish",
        "bun --cwd d publish", "bun --filter x publish", "npm unpublish -w x"), (),
        "behind an option")
    package(workspace / "libs/broken", {"name": "@x/broken"})
    (workspace / "libs/broken/package.json").write_text("{not json")
    reason = guard.verdict("Bash", {"command": "npm run deploy -w @x/api"}, cwd=str(workspace),
                           repo=str(workspace))
    check("a package.json that does not parse is named in the reason",
          reason is not None and str(workspace / "libs/broken/package.json") in reason, reason or "quiet")

# A pnpm workspace file whose package list cannot be read makes the guard ask.
with tempfile.TemporaryDirectory() as tmp:
    workspace = pathlib.Path(tmp).resolve()
    package(workspace, {"name": "root", "scripts": {"release": "vercel deploy"}})
    package(workspace / "apps/api", {"name": "@x/api", "scripts": {"deploy": "vercel deploy"}})
    (workspace / "pnpm-workspace.yaml").write_text("packages: [apps/*]\n")
    workspace_verdicts(workspace, ("pnpm --filter api run deploy",), (), "an unreadable pnpm list")
    (workspace / "pnpm-workspace.yaml").write_text("packages:\n  - 'apps/*'\n")
    workspace_verdicts(workspace, ("pnpm --filter api run deploy",), ("pnpm --filter nothing lint",),
                       "a readable pnpm list")
    # Comments, blank lines and the list's own indent end nothing, as pnpm reads it.
    (workspace / "pnpm-workspace.yaml").write_text(
        "packages: # ours\n# first\n- 'site'\n\n  # the apps\n- apps/* # all\ncatalog:\n  react: 19\n")
    workspace_verdicts(workspace, ("pnpm --filter api run deploy", "pnpm -r run deploy"),
                       ("pnpm -r test",), "a commented pnpm list")
    # A file of settings alone: pnpm counts the root and nothing else.
    (workspace / "pnpm-workspace.yaml").write_text("onlyBuiltDependencies:\n  - esbuild\n")
    workspace_verdicts(workspace, ("pnpm --filter root run release",), ("pnpm -r test",),
                       "a pnpm file with no list")

# `**` matches a symlinked package, the only one with a `deploy` here, but does
# not descend through a symlink: two links back up would never end.
with tempfile.TemporaryDirectory() as tmp:
    workspace = pathlib.Path(tmp).resolve()
    package(workspace, {"name": "root", "workspaces": ["packages/**"]})
    package(workspace / "ext/api", {"name": "api", "scripts": {"deploy": "vercel deploy"}})
    for name in ("a", "b"):
        package(workspace / "packages" / name, {"name": name})
        (workspace / "packages" / name / "up").symlink_to(workspace / "packages")
    (workspace / "packages/api").symlink_to(workspace / "ext/api")
    result = subprocess.run(
        [sys.executable, str(policy)], capture_output=True, text=True, env=env, timeout=30,
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "npm run deploy -ws"},
                          "permission_mode": "default", "cwd": str(workspace)}))
    check("a `**` workspace with links back up is judged, not walked forever",
          '"ask"' in result.stdout, result.stdout or result.stderr)

# A migration-applying command asks when the database it reaches is hosted and
# stays quiet when it is local. Each case builds a repository on disk and runs
# the entry point from it, with every database-looking variable removed from
# the environment so this machine's shell cannot decide a case.
target_spec = importlib.util.spec_from_file_location(
    "database_target", here / "hooks" / "lib" / "database-target.py")
database = importlib.util.module_from_spec(target_spec)
target_spec.loader.exec_module(database)
check("every migration tool name opens the guard's gate",
      database.NAMES == guard.DATABASE_NAMES,
      f"only in database-target: {database.NAMES - guard.DATABASE_NAMES}; "
      f"only in guard-publish: {guard.DATABASE_NAMES - database.NAMES}")

DB_ENV = {key: value for key, value in os.environ.items()
          if not database.database_variable(key) and key not in ("RAILS_ENV", "ALEMBIC_CONFIG")}
SECRET = "s3cretpw"
HOSTED = f"postgresql://app:{SECRET}@db.prod.example.com:5432/app"
LOCAL = f"postgresql://app:{SECRET}@localhost:5432/app"
PRISMA = 'datasource db {\n  provider = "postgresql"\n  url = env("DATABASE_URL")\n}\n'


def database_repo(files):
    """A temporary repository holding `files` ({relative path: text})."""
    tmp = tempfile.TemporaryDirectory()
    for name, text in files.items():
        path = pathlib.Path(tmp.name) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    return tmp


def database_call(repo, command, cwd=None, extra=None):
    """(decision or None, reason) from the entry point run for `repo`."""
    payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": command},
                          "permission_mode": "default", "cwd": cwd or repo})
    result = subprocess.run([sys.executable, str(policy), repo], input=payload, capture_output=True,
                            text=True, env={**DB_ENV, **(extra or {})})
    out = json.loads(result.stdout or "{}").get("hookSpecificOutput", {})
    return out.get("permissionDecision"), out.get("permissionDecisionReason", "") + result.stderr


def expect(name, files, command, asks, cwd=None, extra=None, mentions=None):
    with database_repo(files) as repo:
        decision, reason = database_call(repo, command, cwd and os.path.join(repo, cwd), extra)
    ok = (decision == "ask") if asks else (decision is None)
    ok = ok and SECRET not in reason and (mentions is None or mentions in reason)
    check(f"{'asks' if asks else 'quiet'}: {name}: {command}", ok, reason or "silence")


# Every tool, against a hosted and a loopback DATABASE_URL in `.env`.
TOOLS = [
    "prisma migrate deploy", "prisma migrate reset --force", "prisma db push",
    "prisma db execute --file seed.sql", "prisma db seed", "prisma migrate dev",
    "prisma migrate dev --name init", "prisma migrate resolve --applied 20240101_init",
    "alembic upgrade head", "alembic downgrade -1", "alembic stamp head",
    "rails db:migrate", "bin/rails db:rollback", "rake db:schema:load", "rails db:seed",
    "rails db:drop", "rails db:reset", "rails db:setup", "rails db:create db:migrate",
    "rails db:create", "rails db:fixtures:load", "rails db:migrate:primary",
    "rails db:schema:load:animals", "rake db:migrate:redo", "rails db:rollback:primary",
    "typeorm migration:run -d src/data-source.ts", "typeorm-ts-node-commonjs migration:revert -d ds.ts",
    "typeorm-ts-node-esm migration:run -d ds.ts",
    "drizzle-kit push", "drizzle-kit migrate", "drizzle-kit push:pg", "drizzle-kit migrate:mysql",
    "knex migrate:latest", "knex migrate:rollback", "knex migrate:up", "knex migrate:down",
    "knex seed:run",
    "sequelize db:migrate", "sequelize db:migrate:undo", "sequelize-cli db:migrate:undo:all",
    "python manage.py migrate", "./manage.py migrate", "django-admin migrate",
    "flask db upgrade", "flask db downgrade", "flask db stamp head",
    "python manage.py flush --no-input", "python manage.py loaddata fixtures.json",
    "django-admin flush",
]
for command in TOOLS:
    files = {"prisma/schema.prisma": PRISMA}
    expect("hosted .env", {**files, ".env": f"DATABASE_URL={HOSTED}\n"}, command, True,
           mentions="db.prod.example.com")
    expect("loopback .env", {**files, ".env": f"DATABASE_URL={LOCAL}\n"}, command, False)

# Verbs that only generate files or read state never reach a database worth an
# ask, so they stay quiet without resolving anything.
for command in ("prisma generate", "prisma migrate status", "prisma validate",
                "alembic revision -m upgrade", "alembic history", "alembic current",
                "rails db:migrate:status", "rails db:migrate:status:primary", "rails db:version",
                "rails db:schema:dump", "rails generate migration AddX", "knex migrate:make x",
                "knex seed:make users", "python manage.py dumpdata",
                "drizzle-kit generate", "sequelize migration:generate --name x",
                "python manage.py makemigrations", "flask db migrate",
                "prisma migrate deploy --help", "rails routes"):
    expect("local-only verb", {".env": f"DATABASE_URL={HOSTED}\n"}, command, False)

# Each wrapper spelling reaches the tool underneath it.
WRAPPED = ["bundle exec rails db:migrate", "bundle exec rake db:migrate", "npx prisma migrate deploy",
           "npx prisma@6 migrate deploy", "pnpm prisma migrate deploy", "pnpm exec prisma migrate deploy",
           "npm exec -- prisma migrate deploy", "yarn prisma migrate deploy", "pnpm dlx prisma db push",
           "bunx prisma migrate deploy", "poetry run alembic upgrade head",
           "pipenv run alembic upgrade head", "python -m alembic upgrade head",
           "python3 -m alembic upgrade head", "python3 -m flask db upgrade", "python -m django migrate",
           "uv run python manage.py migrate", "dotenv -- prisma migrate deploy",
           "cd . && npx prisma migrate deploy", "pnpm --filter api exec prisma migrate deploy",
           "pnpm -F api prisma migrate deploy", "yarn --cwd . prisma migrate deploy",
           "yarn workspace api prisma migrate deploy", "yarn workspace api exec prisma migrate deploy",
           "bun run prisma migrate deploy", "bun prisma migrate deploy", "bun x prisma migrate deploy",
           "npm x prisma migrate deploy", "node node_modules/.bin/prisma migrate deploy",
           "node node_modules/prisma/build/index.js migrate deploy",
           "eval 'npx prisma migrate deploy'", "npx prisma \\\nmigrate deploy",
           "npx prisma \\\n  migrate \\\n  deploy"]
for command in WRAPPED:
    files = {"prisma/schema.prisma": PRISMA}
    expect("wrapped, hosted .env", {**files, ".env": f"DATABASE_URL={HOSTED}\n"}, command, True)
    expect("wrapped, loopback .env", {**files, ".env": f"DATABASE_URL={LOCAL}\n"}, command, False)

# A wrapper or runner that names an env file: the named file decides, ahead of
# the tool's own `.env`.
NAMED = ["npx dotenv -e .env.production -- prisma migrate deploy",
         "pnpm dotenv-cli -e .env.production -- prisma migrate deploy",
         "dotenv -f .env.production,.env prisma migrate deploy",
         "dotenv -c production -- prisma migrate deploy",
         "dotenv -f .env.production run prisma migrate deploy",
         "dotenv --file .env.production run --override prisma migrate deploy",
         "bun --env-file=.env.production prisma migrate deploy",
         "bun --env-file .env.production run prisma migrate deploy",
         "node --env-file=.env.production node_modules/prisma/build/index.js migrate deploy",
         "node --env-file .env.production ./node_modules/.bin/prisma migrate deploy"]
for command in NAMED:
    expect("the named env file is hosted", {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n",
                                            ".env.production": f"DATABASE_URL={HOSTED}\n"}, command, True,
           mentions=".env.production")
    expect("the named env file is loopback", {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={HOSTED}\n",
                                              ".env.production": f"DATABASE_URL={LOCAL}\n"}, command, False)

# dotenv -e names a file the tool then reads first; Prisma's own `.env` does
# not override what is already set.
DOTENV = "dotenv -e .env.production -- prisma migrate deploy"
expect("the dotenv -e file is hosted", {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n",
                                        ".env.production": f"DATABASE_URL={HOSTED}\n"}, DOTENV, True)
expect("the dotenv -e file is loopback", {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={HOSTED}\n",
                                          ".env.production": f"DATABASE_URL={LOCAL}\n"}, DOTENV, False)
expect("dotenv -v sets the variable", {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n"},
       f"dotenv -v DATABASE_URL={HOSTED} -- prisma migrate deploy", True)

# Alembic's env.py is code, so both the literal URL in alembic.ini and
# DATABASE_URL count, and every one must be local.
expect("alembic.ini hosted beside a loopback .env",
       {"alembic.ini": f"[alembic]\nscript_location = migrations\nsqlalchemy.url = {HOSTED}\n",
        ".env": f"DATABASE_URL={LOCAL}\n"}, "alembic upgrade head", True, mentions="alembic.ini")
expect("alembic.ini loopback beside a hosted .env",
       {"alembic.ini": f"[alembic]\nsqlalchemy.url = {LOCAL}\n", ".env": f"DATABASE_URL={HOSTED}\n"},
       "alembic upgrade head", True)
expect("alembic's template URL is a placeholder on localhost",
       {"alembic.ini": "[alembic]\nsqlalchemy.url = driver://user:pass@localhost/dbname\n",
        ".env": f"DATABASE_URL={LOCAL}\n"}, "alembic upgrade head", False)
expect("an interpolated alembic.ini URL is not read as literal",
       {"alembic.ini": "[alembic]\nsqlalchemy.url = %(DB_URL)s\n", ".env": f"DATABASE_URL={LOCAL}\n"},
       "alembic upgrade head", False)
expect("alembic -c names the config file",
       {"deploy.ini": f"[alembic]\nsqlalchemy.url = {HOSTED}\n", ".env": f"DATABASE_URL={LOCAL}\n"},
       "alembic -c deploy.ini upgrade head", True)

# Prisma reads the variables its schema names, for url and directUrl alike.
CUSTOM = ('datasource db {\n  provider = "postgresql"\n  url = env("POSTGRES_PRISMA_URL")\n'
          '  directUrl = env("POSTGRES_URL_NON_POOLING")\n}\n')
expect("the schema's env() names a hosted variable",
       {"prisma/schema.prisma": CUSTOM, ".env": f"DATABASE_URL={LOCAL}\nPOSTGRES_PRISMA_URL={HOSTED}\n"},
       "npx prisma migrate deploy", True, mentions="POSTGRES_PRISMA_URL")
expect("the schema's env() names a loopback variable",
       {"prisma/schema.prisma": CUSTOM, ".env": f"DATABASE_URL={HOSTED}\nPOSTGRES_PRISMA_URL={LOCAL}\n"},
       "npx prisma migrate deploy", False)
expect("a hosted directUrl beside a loopback url",
       {"prisma/schema.prisma": CUSTOM,
        ".env": f"POSTGRES_PRISMA_URL={LOCAL}\nPOSTGRES_URL_NON_POOLING={HOSTED}\n"},
       "npx prisma migrate deploy", True, mentions="POSTGRES_URL_NON_POOLING")
expect("package.json's prisma.schema locates the schema",
       {"package.json": json.dumps({"prisma": {"schema": "db/main.prisma"}}), "db/main.prisma": CUSTOM,
        ".env": f"DATABASE_URL={LOCAL}\nPOSTGRES_PRISMA_URL={HOSTED}\n"},
       "npx prisma migrate deploy", True)
expect("--schema locates the schema",
       {"db/main.prisma": CUSTOM, ".env": f"DATABASE_URL={LOCAL}\nPOSTGRES_PRISMA_URL={HOSTED}\n"},
       "npx prisma migrate deploy --schema db/main.prisma", True)
expect("Prisma does not load .env.local",
       {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={HOSTED}\n",
        ".env.local": f"DATABASE_URL={LOCAL}\n"}, "npx prisma migrate deploy", True)
expect("a literal datasource url is read",
       {"prisma/schema.prisma": PRISMA.replace('env("DATABASE_URL")', f'"{HOSTED}"')},
       "npx prisma migrate deploy", True, mentions="schema.prisma")
expect("the command's directory decides which .env is nearest",
       {"api/prisma/schema.prisma": PRISMA, "api/.env": f"DATABASE_URL={HOSTED}\n",
        ".env": f"DATABASE_URL={LOCAL}\n"}, "cd api && npx prisma migrate deploy", True)
expect("the session's directory decides which .env is nearest",
       {"api/prisma/schema.prisma": PRISMA, "api/.env": f"DATABASE_URL={LOCAL}\n",
        ".env": f"DATABASE_URL={HOSTED}\n"}, "npx prisma migrate deploy", False, cwd="api")

# The command's own assignment beats the environment, which beats the file.
expect("an inline loopback assignment beats a hosted file",
       {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={HOSTED}\n"},
       f"DATABASE_URL={LOCAL} npx prisma migrate deploy", False)
expect("an inline hosted assignment beats a loopback file",
       {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n"},
       f"DATABASE_URL={HOSTED} npx prisma migrate deploy", True, mentions="on the command line")
expect("env NAME=value is an inline assignment",
       {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={HOSTED}\n"},
       f"env DATABASE_URL={LOCAL} npx prisma migrate deploy", False)
expect("the process environment beats the file",
       {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n"},
       "npx prisma migrate deploy", True, extra={"DATABASE_URL": HOSTED}, mentions="environment")
expect("rake reads NAME=value operands as variables",
       {".env": f"DATABASE_URL={HOSTED}\n"}, f"rake db:migrate DATABASE_URL={LOCAL}", False)
expect("RAILS_ENV selects dotenv-rails' environment file",
       {".env": f"DATABASE_URL={LOCAL}\n", ".env.production": f"DATABASE_URL={HOSTED}\n"},
       "RAILS_ENV=production bin/rails db:migrate", True, mentions=".env.production")
expect("knex --connection names the database outright",
       {".env": f"DATABASE_URL={HOSTED}\n"}, f"knex migrate:latest --connection {LOCAL}", False)
expect("prisma db execute --url names the database outright",
       {".env": f"DATABASE_URL={LOCAL}\n"}, f"prisma db execute --url={HOSTED} --file a.sql", True)

# An earlier segment that changes a database variable cannot be followed.
for command in (f"export DATABASE_URL={LOCAL}; npx prisma migrate deploy",
                f"export DATABASE_URL={LOCAL} && npx prisma migrate deploy",
                f"DATABASE_URL={LOCAL}; npx prisma migrate deploy",
                "unset DATABASE_URL && npx prisma migrate deploy",
                "export $(cat .env.production | xargs) && npx prisma migrate deploy",
                "set -a; . ./.env.production; set +a; npx prisma migrate deploy",
                "source .env.production && alembic upgrade head",
                'source "$HOME/prod.env" && alembic upgrade head',
                'eval "$(cat .env.production)" && npx prisma migrate deploy',
                "eval `cat .env.production` && npx prisma migrate deploy",
                "env $(cat .env.production | xargs) npx prisma migrate deploy",
                "DATABASE_URL=$(cat prod-url) npx prisma migrate deploy"):
    expect("an earlier segment touches the target",
           {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n",
            ".env.production": f"DATABASE_URL={HOSTED}\n"}, command, True)
expect("sourcing a file that sets no database variable",
       {".venv/bin/activate": 'VIRTUAL_ENV="/x"\nexport PATH="$VIRTUAL_ENV/bin:$PATH"\n',
        ".env": f"DATABASE_URL={LOCAL}\n"}, "source .venv/bin/activate && alembic upgrade head", False)
expect("an export of an unrelated variable",
       {".env": f"DATABASE_URL={LOCAL}\n"}, "export NODE_ENV=production && npx prisma db push", False)

# Hosts: every host of a multi-host URI is judged; sockets and files are local.
for url, asks in ((f"mongodb://app:{SECRET}@localhost:27017,127.0.0.1:27018/db?replicaSet=rs0", False),
                  (f"mongodb://app:{SECRET}@localhost:27017,db2.example.com:27017/db", True),
                  (f"mongodb+srv://app:{SECRET}@cluster0.abcde.mongodb.net/db", True),
                  ("postgresql:///app", False),
                  ("postgresql:///app?host=/var/run/postgresql", False),
                  ("postgresql:///app?host=db.example.com", True),
                  (f"postgresql:///app?host=app:{SECRET}", True),
                  (f"postgres://app:{SECRET}@[::1]:5432/app", False),
                  (f"postgres://app:{SECRET}@127.0.0.2:5432/app", False),
                  (f"postgres://app:{SECRET}@%2Fvar%2Frun%2Fpostgresql/app", False),
                  ("file:./dev.db", False), ("sqlite:///app.db", False),
                  (f"mysql://app:{SECRET}@10.0.0.5:3306/app", True)):
    expect(f"DATABASE_URL={url.replace(SECRET, '***')}", {".env": f"DATABASE_URL={url}\n"},
           "knex migrate:latest", asks)
expect("a bare IPv6 loopback PGHOST locates a socket-form URL",
       {".env": "DATABASE_URL=postgresql:///app\nPGHOST=::1\n"}, "knex migrate:latest", False)
expect("PGHOST locates a keyword DSN without a host",
       {".env": "DATABASE_URL='dbname=app user=app'\nPGHOST=db.example.com\n"}, "knex migrate:latest", True,
       mentions="db.example.com")
expect("a keyword DSN without a host or PGHOST is the local socket",
       {".env": "DATABASE_URL='dbname=app user=app'\n"}, "knex migrate:latest", False)
expect("PGHOST locates a socket-form URL",
       {".env": "DATABASE_URL=postgresql:///app\nPGHOST=db.example.com\n"}, "knex migrate:latest", True)
expect("a variable reference is expanded",
       {".env": f"DB_PRIMARY={LOCAL}\nDATABASE_URL=${{DB_PRIMARY}}\n"}, "knex migrate:latest", False)
expect("a docker-compose service name is not provably local",
       {".env": f"DATABASE_URL=postgres://app:{SECRET}@db:5432/app\n"}, "knex migrate:latest", True,
       mentions="docker-compose")
for url in ("not a url", f"postgres://app:{SECRET}@host:notaport/app", "${UNSET_DATABASE_URL}",
            f"postgres://app:{SECRET}/with/slash@db.example.com/app"):
    expect("an unparseable URL", {".env": f"DATABASE_URL={url}\n"}, "knex migrate:latest", True,
           mentions="does not parse")
for command, asks in ((f"mongosh mongodb://app:{SECRET}@localhost:27017/db", False),
                      (f"mongosh 'mongodb://app:{SECRET}@localhost,db2.example.com/db'", True),
                      (f"mongo mongodb+srv://app:{SECRET}@cluster0.abcde.mongodb.net/db", True),
                      ("mongosh --host rs0/localhost:27017,[::1]:27018", False),
                      ("mongosh --host db.example.com", True), ("mongosh", False),
                      ("mongosh --eval 'db.stats()'", False),
                      ("mongosh db.example.com/app", True), ("mongosh db.example.com:27017", True),
                      ("mongosh 10.0.0.5/app", True), ("mongosh localhost:27017/app", False),
                      ("mongosh localhost:27017", False), ("mongosh app", False),
                      ("mongosh seed.js", False), ("mongosh localhost/app seed.js", False),
                      (f"mongorestore --uri mongodb+srv://app:{SECRET}@cluster0.abcde.mongodb.net/db", True),
                      (f"mongorestore --uri=mongodb://app:{SECRET}@localhost/db dump/", False),
                      ("mongoimport --host db.example.com -c users --file users.json", True),
                      (f"mongorestore mongodb://app:{SECRET}@db.example.com/db", True),
                      ("mongorestore dump/", False), ("mongorestore -h localhost:27017 dump/", False)):
    expect("mongo shell", {}, command, asks)

# No URL anywhere the tool reads: the repository root's env files and the
# environment decide (operator's ruling, 2026-10-11).
expect("no database variable anywhere", {"prisma/schema.prisma": PRISMA}, "npx prisma migrate deploy", True,
       mentions="no database URL")
expect("only loopback database variables", {"prisma/schema.prisma": PRISMA,
                                            ".env.local": f"DATABASE_URL={LOCAL}\n"},
       "npx prisma migrate deploy", False)
expect("one hosted database variable among loopback ones",
       {"prisma/schema.prisma": PRISMA, ".env.local": f"DATABASE_URL={LOCAL}\n",
        ".env.staging": f"SUPABASE_DB_URL={HOSTED}\n"}, "npx prisma migrate deploy", True,
       mentions="SUPABASE_DB_URL")
expect("example and template env files are not read",
       {"prisma/schema.prisma": PRISMA, ".env.local": f"DATABASE_URL={LOCAL}\n",
        ".env.example": f"DATABASE_URL={HOSTED}\n", ".env.production.template": f"DB_URL={HOSTED}\n"},
       "npx prisma migrate deploy", False)
expect("a loopback database variable in the environment",
       {"prisma/schema.prisma": PRISMA}, "npx prisma migrate deploy", False,
       extra={"PGHOST": "localhost"})
expect("a hosted database variable in the environment",
       {"prisma/schema.prisma": PRISMA, ".env.local": f"DATABASE_URL={LOCAL}\n"},
       "npx prisma migrate deploy", True, extra={"MONGO_URI": f"mongodb+srv://u:{SECRET}@c.example.net/x"})

# A platform or secrets runner supplies the environment, so a migration under
# it reaches the hosted database whatever this checkout's files say.
LOOPBACK = {"prisma/schema.prisma": PRISMA, ".env": f"DATABASE_URL={LOCAL}\n"}
for command, runner in (("heroku run rails db:migrate", "heroku run"),
                        ("heroku run -a myapp python manage.py migrate", "heroku run"),
                        ("railway run npx prisma migrate deploy", "railway run"),
                        ('fly ssh console -C "bin/rails db:migrate"', "fly ssh"),
                        ("flyctl ssh console --command 'npx prisma migrate deploy'", "flyctl ssh"),
                        ("kubectl exec deploy/api -- npx prisma migrate deploy", "kubectl exec"),
                        ("kubectl exec -it api-0 -c app -- bundle exec rake db:migrate", "kubectl exec"),
                        ("doppler run -- npx prisma migrate deploy", "doppler run"),
                        ("doppler run -p api -c prd pnpm prisma db push", "doppler run"),
                        ("infisical run --env=prod -- alembic upgrade head", "infisical run"),
                        ("op run --env-file=.env.tpl -- npx prisma migrate deploy", "op run"),
                        ("aws-vault exec prod -- knex migrate:latest", "aws-vault exec")):
    expect("a platform runner supplies the database", LOOPBACK, command, True, mentions=runner)
for command in ("heroku run bash", "railway run npm start", "doppler run -- npx prisma generate",
                "kubectl exec api-0 -- ls", 'fly ssh console -C "ls /app"', "op run -- npm test"):
    expect("a platform runner running no migration", LOOPBACK, command, False)

# A `cd` the guard cannot follow leaves it not knowing which env files load.
for command in ("cd $APP_DIR && npx prisma migrate deploy", "cd - && npx prisma migrate deploy",
                "cd && npx prisma migrate deploy", "popd && npx prisma migrate deploy",
                "pushd `git rev-parse --show-toplevel` && npx prisma migrate deploy"):
    expect("an unresolvable cd", LOOPBACK, command, True, mentions="cannot follow")

# Nothing is read for a command that runs elsewhere: from outside the
# repository, or on a remote host over ssh.
with database_repo({".env": f"DATABASE_URL={LOCAL}\n"}) as repo, \
        database_repo({".env": f"DATABASE_URL={LOCAL}\n"}) as outside:
    decision, reason = database_call(repo, "knex migrate:latest", outside)
    check("asks from outside the repository, reading none of its files",
          decision == "ask" and "no database URL" in reason, reason or "silence")
    decision, reason = database_call(repo, "ssh prod 'cd /srv/app && npx prisma migrate deploy'")
    check("asks for a migration run over ssh", decision == "ask", reason or "silence")
    decision, reason = database_call(repo, f"ssh prod 'DATABASE_URL={LOCAL} knex migrate:latest'")
    check("over ssh even a loopback assignment is the far machine's database, and asks",
          decision == "ask" and "prod" in reason and SECRET not in reason, reason or "silence")
    decision, reason = database_call(repo, "ssh -p 2222 deploy@db1 mongosh")
    check("a mongo shell over ssh asks, naming the host",
          decision == "ask" and "deploy@db1" in reason, reason or "silence")
    decision, reason = database_call(repo, "dotenv -e .env -- knex migrate:latest", outside)
    check("a dotenv -e file outside the repository is not read, and asks",
          decision == "ask" and "inside the repository" in reason, reason or "silence")

# The push prompt names a critical-path file the push carries without a review
# record covering its content. A scratch repository with a bare remote; the git
# environment is cleared of GIT_DIR and its siblings so only the scratch is touched.
git_env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
git_env.update(GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")


def scratch_git(cwd, *args):
    done = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, text=True, env=git_env)
    if done.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {done.stderr}")
    return done.stdout.strip()


with tempfile.TemporaryDirectory() as tmp:
    tmp = pathlib.Path(tmp)
    remote, work = tmp / "remote.git", tmp / "work"
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(remote)], check=True, env=git_env)
    work.mkdir()
    scratch_git(work, "init", "-q", "-b", "main")
    (work / ".agents").mkdir()
    (work / ".agents" / "policy.json").write_text('{"owed": {"critical_paths": ["AGENTS.md"]}}\n')
    (work / "AGENTS.md").write_text("contract\n")
    scratch_git(work, "add", "-A")
    scratch_git(work, "commit", "-q", "-m", "base")
    scratch_git(work, "remote", "add", "origin", str(remote))
    scratch_git(work, "push", "-q", "-u", "origin", "main")
    base = scratch_git(work, "rev-parse", "HEAD")

    def push_reason():
        return guard.verdict("Bash", {"command": "git push"}, cwd=str(work), repo=str(work))

    check("a push carrying no critical-path file names none",
          "AGENTS.md" not in (push_reason() or "") and push_reason() is not None, push_reason())

    (work / "AGENTS.md").write_text("contract\nnew rule\n")
    scratch_git(work, "commit", "-q", "-am", "critical change")
    tip = scratch_git(work, "rev-parse", "HEAD")
    reason = push_reason()
    check("the push prompt names an unreviewed critical-path file",
          reason and "unreviewed: AGENTS.md" in reason, reason)

    (work / "docs" / "reviews").mkdir(parents=True)
    record = work / "docs" / "reviews" / "2026-11-12-round.md"
    record.write_text(f"Covers: {base}..{tip}\n")
    scratch_git(work, "add", "-A")
    scratch_git(work, "commit", "-q", "-m", "review record")
    reason = push_reason()
    check("a Covers record over the file's content clears the push line",
          reason and "AGENTS.md" not in reason and "could not be computed" not in reason, reason)

    (work / "AGENTS.md").write_text("contract\nnew rule\nfold-in\n")
    scratch_git(work, "commit", "-q", "-am", "fixup after review")
    reason = push_reason()
    check("a fix-up after the record shows changed since review",
          reason and "changed since review: AGENTS.md" in reason, reason)

    record.write_text(f"Covers: {base}..{scratch_git(work, 'rev-parse', 'HEAD')}\n")
    reason = push_reason()
    check("moving the record's tip clears it", reason and "AGENTS.md" not in reason, reason)

    record.write_text(f"Covers: {base}..{tip}\n")
    scratch_git(work, "branch", "--unset-upstream")
    reason = push_reason()
    check("with no upstream the line reads the commits on no remote branch",
          reason and "changed since review: AGENTS.md" in reason, reason)

    # A failure in owed.py leaves the ask in place and says the line could not be computed.
    broken = tmp / "broken"
    shutil.copytree(here / "hooks" / "lib", broken / ".agents" / "hooks" / "lib")
    (broken / ".agents" / "hooks" / "lib" / "owed.py").write_text('raise RuntimeError("boom")\n')
    result = subprocess.run(
        [sys.executable, str(broken / ".agents" / "hooks" / "lib" / "guard-publish.py")],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                          "cwd": str(work), "permission_mode": "default"}),
        capture_output=True, text=True, env=env)
    out = json.loads(result.stdout)["hookSpecificOutput"]
    check("a failing owed.py keeps the ask and names the error",
          out["permissionDecision"] == "ask" and "could not be computed" in out["permissionDecisionReason"]
          and "boom" in out["permissionDecisionReason"], result.stdout + result.stderr)

# colloid-only
# This repository's own server-write commands, gated by its tracked policy.json:
# every typed form that reaches the Contabo server asks (or denies where no
# prompt reaches the user), and only move-conversations' --dry-run passes.
repo_root = here.parent
SERVER_WRITES = [
    ("move-conversations --to", "default", "ask"),
    ("move-conversations --to", "auto", "deny"),
    ("~/.local/bin/move-conversations --both", "default", "ask"),
    (".agents/iterm/connect/move-conversations --to", "default", "ask"),
    ("python3 .agents/iterm/connect/move-conversations --to", "default", "ask"),
    ("move-conversations --both --dry-run", "default", None),
    ("put notes.txt", "default", "ask"),
    (".agents/iterm/connect/put notes.txt", "default", "ask"),
    ("merge-claude-history --check", "default", "ask"),
    (".agents/iterm/server/apply --check", "default", "ask"),
    (f"{repo_root}/.agents/iterm/server/apply --check", "default", "ask"),
    ("cd .agents/iterm/server && ./apply --check", "default", "ask"),
    (f"bash {repo_root}/.agents/iterm/server/apply", "default", "ask"),
    ("cat .agents/iterm/connect/put", "default", None),
    # Accepted false positive: an interpreter operand named `put` is gated too.
    ("bash scripts/x.sh put", "default", "ask"),
    # Today's known misses, pinned quiet so the guard fix shows up as a deliberate
    # change: breadcrumb "The publish guard misses a listed script fed to an
    # interpreter on stdin or through `xargs`".
    ("python3 - < .agents/iterm/server/merge-claude-history", "default", None),
    ("cat .agents/iterm/server/merge-claude-history | python3 -", "default", None),
    ("xargs put < list", "default", None),
]
for command, mode, expected in SERVER_WRITES:
    result = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": command},
                             "permission_mode": mode, "cwd": str(repo_root)}))
    decision = (json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]
                if result.stdout.strip() else None)
    reason = result.stdout if decision else ""
    check(f"server write gate ({mode}): {command} -> {expected or 'quiet'}",
          result.returncode == 0 and decision == expected
          and (expected is None or "writing to a hosted system" in reason),
          result.stdout + result.stderr)
# /colloid-only

for command in (
    "firebase appdistribution:distribute app.apk --app 1:2:android:3",
    "npx firebase-tools deploy --only hosting",
    "gsutil cp build.apk gs://my-bucket/releases/",
    "gsutil cp -I gs://my-bucket/",
    "gsutil cp -Z build.apk gs://my-bucket/",
    "gsutil cp build.apk gs://my-bucket/ -a public-read",
    "gsutil rsync -c dist/ gs://my-bucket/",
    "gsutil -m rsync -r dist/ gs://my-bucket/site",
    "gsutil rm gs://my-bucket/old.apk",
    "xcrun altool --upload-app -f app.ipa -t ios",
    "xcrun notarytool submit app.zip --wait",
    "railway mysql credentials --reset",
    "railway mongo ha",
):
    reason = guard.verdict("Bash", {"command": command}, ())
    check(f"asks on outward command: {command}", reason is not None, "quiet")
for command in (
    "gsutil cp gs://my-bucket/f.txt ./local.txt",
    "xcrun simctl list devices",
    "railway mysql credentials",
):
    reason = guard.verdict("Bash", {"command": command}, ())
    check(f"quiet on local/read command: {command}", reason is None, reason or "")
check("cleaned_entries preserves leading dot-folder",
      guard.cleaned_entries(["./.agents/iterm/server/apply", ".agents/x.sh"]) == [".agents/iterm/server/apply", ".agents/x.sh"])
check("rule_outward matches .agents/x.sh without colliding with agents/x.sh",
      guard.verdict("Bash", {"command": "bash .agents/x.sh"}, (".agents/x.sh",)) is not None
      and guard.verdict("Bash", {"command": "bash agents/x.sh"}, (".agents/x.sh",)) is None)

# push_refs-backed push summary names target refspecs, commit count, and suite status
# in both prompting ("ask") and auto-mode ("deny") push prompts.
with tempfile.TemporaryDirectory() as push_tmp:
    bare = pathlib.Path(push_tmp) / "origin.git"
    work = pathlib.Path(push_tmp) / "work"
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(bare)], check=True)
    subprocess.run(["git", "clone", "-q", str(bare), str(work)], check=True)
    git_cfg = ["-c", "user.name=t", "-c", "user.email=t@t"]
    (work / "a.txt").write_text("1\n", encoding="utf-8")
    subprocess.run(["git", "-C", str(work), "add", "a.txt"], check=True)
    subprocess.run(["git", "-C", str(work), *git_cfg, "commit", "-qm", "init"], check=True)
    subprocess.run(["git", "-C", str(work), "push", "-q", "-u", "origin", "main"], check=True)
    (work / ".agents").mkdir()
    (work / ".agents" / "policy.json").write_text('{"owed":{"suite":"true"}}\n', encoding="utf-8")
    (work / "a.txt").write_text("2\n", encoding="utf-8")
    subprocess.run(["git", "-C", str(work), "add", "a.txt", ".agents/policy.json"], check=True)
    subprocess.run(["git", "-C", str(work), *git_cfg, "commit", "-qm", "change"], check=True)
    for mode, want_dec in (("default", "ask"), ("auto", "deny")):
        res = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": "git push"},
                              "permission_mode": mode, "cwd": str(work)}))
        env_out = json.loads(res.stdout)["hookSpecificOutput"] if res.stdout.strip() else {}
        reason_text = env_out.get("permissionDecisionReason", "")
        check(f"push_refs prompt ({mode}) carries refs, commit count, and suite status",
              env_out.get("permissionDecision") == want_dec
              and "refs: origin:refs/heads/main" in reason_text
              and "1 commit" in reason_text
              and "suite: not recorded" in reason_text,
              reason_text)
    res_c = run(json.dumps({"tool_name": "Bash", "tool_input": {"command": f"git -C {work} push"},
                            "permission_mode": "default", "cwd": push_tmp}))
    reason_c = json.loads(res_c.stdout)["hookSpecificOutput"]["permissionDecisionReason"] if res_c.stdout.strip() else ""
    check("push_refs prompt resolves commit count under `git -C <other-repo> push`",
          "refs: origin:refs/heads/main" in reason_c and "1 commit" in reason_c, reason_c)

print()
print("ALL PASS" if fails == 0 else f"{fails} FAILURE(S)")
sys.exit(1 if fails else 0)
