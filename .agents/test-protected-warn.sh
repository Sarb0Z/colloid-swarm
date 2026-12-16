#!/usr/bin/env bash
# Firing tests for the protected-warn PostToolUse policy through the Claude
# adapter: it adds context when a tool call changes a sanctioned test or
# something one depends on, and never asks, denies or blocks.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok    %s\n' "$*"; }

# A hook run inside `git rebase -x` inherits GIT_DIR and friends.
for var in $(env | sed -n 's/^\(GIT_[A-Z_]*\)=.*/\1/p'); do unset "$var"; done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

dir="$scratch/fixture"
mkdir -p "$dir/.agents/hooks/policy" "$dir/.agents/hooks/lib" "$dir/.agents/claude" "$dir/t"
cp "$repo/.agents/hooks/policy/protected-warn.sh" "$dir/.agents/hooks/policy/"
cp "$repo"/.agents/hooks/lib/{config,payload,emit-context,write_targets,tests_policy,guard-destructive}.py "$repo/.agents/hooks/lib/python-floor.sh" "$dir/.agents/hooks/lib/"
cp "$repo/.agents/claude/adapter.sh" "$repo/.agents/claude/normalize-hook.py" "$dir/.agents/claude/"

policy_with() {  # <path of policy.json> <sanctioned entries JSON array>
  printf '{"tests":{"files":["**/test-*.sh","t/*.sh"],"sanctioned":%s,"quarantine":[]}}\n' "$2" > "$1"
}
entry='[{"tests":["t/a.sh"],"depends_on":["t/conftest.py"]}]'
policy_with "$dir/.agents/policy.json" "$entry"
printf 'echo a\n' > "$dir/t/a.sh"; printf 'echo b\n' > "$dir/t/b.sh"; printf 'x\n' > "$dir/t/conftest.py"
git -C "$dir" init -q
git -C "$dir" add -A
git -C "$dir" commit -q -m base

json_string() { python3 -c 'import json,sys;print(json.dumps(sys.stdin.read()))'; }
fire() {  # <tool_name> <tool_input JSON> [agent flag: main|subagent] [cwd] -> stdout; exit code to $scratch/rc
  local agent="${3:-main}" cwd="${4:-$dir}" extra=""
  [[ "$agent" == subagent ]] && extra=',"agent_id":"a1","agent_type":"general-purpose"'
  set +e
  printf '{"hook_event_name":"PostToolUse","cwd":"%s","session_id":"c","tool_name":"%s","tool_input":%s%s}' \
    "$cwd" "$1" "$2" "$extra" \
    | CLAUDE_PROJECT_DIR="$dir" bash "$dir/.agents/claude/adapter.sh" protected-warn.sh 2>"$scratch/err"
  printf '%s' "$?" > "$scratch/rc"
  set -e
}
context_of() {
  OUTPUT="$1" python3 -c 'import json,os
p=json.loads(os.environ["OUTPUT"])
assert set(p)=={"hookSpecificOutput"}, p
p=p["hookSpecificOutput"]
assert p["hookEventName"]=="PostToolUse"; print(p["additionalContext"])'
}
expect_warn() {  # <label> <needle> <tool> <tool_input> [agent] [cwd]
  local out
  out="$(fire "$3" "$4" "${5:-main}" "${6:-$dir}")"
  [[ $(cat "$scratch/rc") -eq 0 ]] || fail "$1: exit $(cat "$scratch/rc"): $(cat "$scratch/err")"
  [[ -n "$out" ]] || fail "$1: no context added"
  [[ "$(context_of "$out")" == *"$2"* ]] || fail "$1: context must name $2: $out"
  ok "$1"
}
expect_quiet() {  # <label> <tool> <tool_input> [agent] [cwd]
  local out
  out="$(fire "$2" "$3" "${4:-main}" "${5:-$dir}")"
  [[ $(cat "$scratch/rc") -eq 0 && -z "$out" ]] || fail "$1: must print nothing (rc=$(cat "$scratch/rc")): $out $(cat "$scratch/err")"
  ok "$1"
}
bash_in() { python3 -c 'import json,sys;print(json.dumps({"command":sys.argv[1]}))' "$1"; }
file_in() { python3 -c 'import json,sys;print(json.dumps({"file_path":sys.argv[1]}))' "$1"; }

# --- editor tools -----------------------------------------------------------
expect_warn "Edit of a sanctioned test names it" "t/a.sh" Edit "$(file_in "$dir/t/a.sh")"
expect_warn "the warning tells the agent to name the change and its reason" "Tell the operator what you changed and why" Edit "$(file_in "$dir/t/a.sh")"
expect_warn "Write of a dependency names it" "t/conftest.py" Write "$(file_in "$dir/t/conftest.py")"
expect_warn "MultiEdit names a protected file among its edits" "t/a.sh" MultiEdit \
  "{\"file_path\":\"$dir/t/b.sh\",\"edits\":[{\"file_path\":\"$dir/t/a.sh\",\"old_string\":\"a\",\"new_string\":\"b\"}]}"
expect_warn "NotebookEdit of a protected notebook path names it" "t/conftest.py" NotebookEdit "{\"notebook_path\":\"$dir/t/conftest.py\"}"
expect_quiet "Edit of an unprotected test adds nothing" Edit "$(file_in "$dir/t/b.sh")"
expect_warn "a subagent's Edit warns in the subagent's context" "t/a.sh" Edit "$(file_in "$dir/t/a.sh")" subagent

# --- Bash and PowerShell -----------------------------------------------------
expect_warn "Bash rm" "t/a.sh" Bash "$(bash_in "rm t/a.sh")"
expect_warn "Bash git mv" "t/a.sh" Bash "$(bash_in "git mv t/a.sh t/b.sh")"
expect_warn "Bash sed -i" "t/a.sh" Bash "$(bash_in "sed -i s/x/y/ t/a.sh")"
expect_warn "Bash redirection" "t/a.sh" Bash "$(bash_in "echo x > t/a.sh")"
expect_warn "Bash cp onto the test" "t/a.sh" Bash "$(bash_in "cp x t/a.sh")"
expect_warn "Bash git restore" "t/a.sh" Bash "$(bash_in "git restore t/a.sh")"
expect_warn "Bash git checkout <ref> -- <path>" "t/a.sh" Bash "$(bash_in "git checkout HEAD~1 -- t/a.sh")"
expect_warn "PowerShell Remove-Item" "t/a.sh" PowerShell "$(bash_in "Remove-Item t/a.sh")"
expect_warn "a command line chained after a harmless one" "t/a.sh" Bash "$(bash_in "ls && tee t/a.sh < /dev/null")"
expect_warn "a shell -c body is read" "t/a.sh" Bash "$(bash_in "bash -c 'rm t/a.sh'")"
expect_quiet "Bash reading a protected test adds nothing" Bash "$(bash_in "cat t/a.sh && git diff -- t/a.sh && cp t/a.sh t/b.sh")"
expect_quiet "Bash rm of an unprotected file adds nothing" Bash "$(bash_in "rm t/b.sh")"

# A folder, a git pathspec or a wildcard stands for the sanctioned files under it.
mkdir -p "$dir/u"; printf 'x\n' > "$dir/u/f.sh"; git -C "$dir" add -A; git -C "$dir" commit -q -m u
expect_warn "rm -rf of the folder holding a sanctioned test" "t/a.sh" Bash "$(bash_in "rm -rf t")"
expect_warn "git rm -r of the folder" "t/a.sh" Bash "$(bash_in "git rm -r t")"
expect_warn "mv of the folder" "t/a.sh" Bash "$(bash_in "mv t t2")"
expect_warn "rm with a wildcard" "t/a.sh" Bash "$(bash_in "rm t/*.sh")"
expect_warn "git checkout <ref> -- <folder>" "t/a.sh" Bash "$(bash_in "git checkout HEAD~1 -- t")"
expect_warn "git checkout <ref> <path> with no --" "t/a.sh" Bash "$(bash_in "git checkout HEAD~1 t/a.sh")"
expect_warn "git restore with a pathspec" "t/a.sh" Bash "$(bash_in "git restore ':(glob)t/*.sh'")"
mv "$dir/t" "$dir/t_moved"
expect_warn "a folder already moved away is judged by HEAD's tree" "t/a.sh" Bash "$(bash_in "mv t t_moved")"
mv "$dir/t_moved" "$dir/t"
expect_quiet "rm -rf of a folder with no protected file" Bash "$(bash_in "rm -rf u")"
expect_quiet "a wildcard over unprotected files" Bash "$(bash_in "rm u/*.sh")"

# The directory the command runs in is read: cd and git -C.
expect_warn "cd into the folder, then rm" "t/a.sh" Bash "$(bash_in "cd t && rm a.sh")"
expect_warn "git -C <dir> rm" "t/a.sh" Bash "$(bash_in "git -C t rm a.sh")"
expect_quiet "cd into an unprotected folder, then rm" Bash "$(bash_in "cd u && rm f.sh")"

# git reset --hard <ref> names no file and has already run: ORIG_HEAD..HEAD says what it reverted.
printf 'echo second\n' >> "$dir/t/a.sh"; git -C "$dir" commit -q -am second
git -C "$dir" reset -q --hard HEAD~1
expect_warn "git reset --hard <ref> that reverted a sanctioned test" "t/a.sh" Bash "$(bash_in "git reset --hard HEAD~1")"
git -C "$dir" reset -q --hard ORIG_HEAD

# git reset --hard and git stash name no file: they warn when git status shows
# a protected path changed.
expect_quiet "git stash on a clean tree adds nothing" Bash "$(bash_in "git stash")"
printf 'echo changed\n' >> "$dir/t/a.sh"
expect_warn "git reset --hard with a protected path changed" "t/a.sh" Bash "$(bash_in "git reset --hard")"
expect_warn "git stash with a protected path changed" "t/a.sh" Bash "$(bash_in "git stash push")"
expect_warn "git stash pop with a protected path changed" "t/a.sh" Bash "$(bash_in "git stash pop")"
git -C "$dir" checkout -q -- t/a.sh

# --- configuration states ------------------------------------------------------
policy_with "$dir/.agents/policy.json" '[]'
git -C "$dir" add -A; git -C "$dir" commit -q -m none
expect_quiet "with no entry an Edit of an ordinary file adds nothing" Edit "$(file_in "$dir/.agents/check-all.sh")"
expect_quiet "with no entry an Edit of t/a.sh adds nothing" Edit "$(file_in "$dir/t/a.sh")"

# A quarantine entry changes the tests key against HEAD, so policy.json warns
# although no sanctioned entry exists.
printf '{"tests":{"files":["t/*.sh"],"sanctioned":[],"quarantine":[{"path":"t/a.sh","expires":"2027-01-01","why":"x"}]}}\n' > "$dir/.agents/policy.json"
expect_warn "an Edit adding a quarantine entry to policy.json warns" "policy.json" Edit "$(file_in "$dir/.agents/policy.json")"
git -C "$dir" checkout -q -- .agents/policy.json
expect_quiet "an unchanged policy.json adds nothing" Edit "$(file_in "$dir/.agents/policy.json")"

printf 'not json\n' > "$dir/.agents/policy.json"
expect_warn "an unparseable policy.json warns on any Edit" "policy.json is unreadable; protected paths unknown" Edit "$(file_in "$dir/t/b.sh")"
git -C "$dir" checkout -q -- .agents/policy.json

# --- lane worktree: its own policy.json decides -----------------------------------
policy_with "$dir/.agents/policy.json" "$entry"
git -C "$dir" add -A; git -C "$dir" commit -q -m entry
lane="$dir/.agents/worktrees/run/lane"
git -C "$dir" worktree add -q -b lane "$lane"
expect_warn "the same Edit in a lane worktree warns" "t/a.sh" Edit "$(file_in "$lane/t/a.sh")"
expect_warn "a Bash rm run from the lane worktree warns" "t/a.sh" Bash "$(bash_in "rm t/a.sh")" main "$lane"
policy_with "$lane/.agents/policy.json" '[]'
expect_quiet "a lane whose own policy.json has no entry adds nothing, whatever the main tree says" Edit "$(file_in "$lane/t/a.sh")"
git -C "$dir" worktree remove --force "$lane"

# --- toggle ------------------------------------------------------------------------
mkdir -p "$dir/.agents"
printf '{"hooks":{"protected_warn":{"enabled":false}}}\n' > "$dir/.agents/config.json"
expect_quiet "with hooks.protected_warn.enabled false nothing warns" Edit "$(file_in "$dir/t/a.sh")"
printf '{"hooks":{"protected_warn":{"enabled":true}}}\n' > "$dir/.agents/config.json"
expect_warn "enabled true warns" "t/a.sh" Edit "$(file_in "$dir/t/a.sh")"
rm "$dir/.agents/config.json"

# --- never asks or denies ------------------------------------------------------------
out="$(fire Bash "$(bash_in "rm t/a.sh")")"
OUTPUT="$out" python3 -c 'import json,os
p=json.loads(os.environ["OUTPUT"])
assert "permissionDecision" not in json.dumps(p) and "decision" not in p, p' || fail "the warning must carry no decision"
ok "the output carries context only, no decision"
