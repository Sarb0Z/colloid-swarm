#!/usr/bin/env bash
# Engine-agnostic policy: lint / format / typecheck edited files.
#
# Input  (stdin JSON): {"project_dir": "...", "files": ["...", ...]}
# Scoped strictly to the provided file list — never sweeps the repo. An
# external tool is optional unless the repository configures it: a missing binary
# is skipped silently when no config asks for it, and reported once per session
# and workspace when one does (../lib/checkers.py). The hosts
# wire this to their editor tools only, so a file written through a shell
# redirect is not linted. debt: colloid-shell-writes-skip-post-edit
#
# Two modes, wired as two hook entries, split by whether the work rewrites the
# tree. $POST_EDIT_MODE selects one:
#
#   write  — every fixer and formatter (ruff --fix, ruff format, prettier
#            --write, eslint --fix, dart format), then the advisory scans on the added
#            lines. Exits 0 always and reports through additionalContext, so an
#            advisory never rides the channel that carries type failures.
#            This entry MUST stay synchronous: a formatter running in the
#            background can read a file, be overtaken by the agent's next edit,
#            and write the pre-edit content back over it.
#   check  — gates that only report: ruff check, eslint, tsc --noEmit per workspace,
#            pyright per environment, dart or flutter analyze per package, and the skill-format linter. Exits 2 with
#            the findings on stderr. Nothing here rewrites a file the agent
#            edited, so this is the entry that runs in the background under
#            asyncRewake, where the slow typecheckers cost the session nothing.
#            Nothing caps how many run at once. debt: colloid-post-edit-no-process-cap
#
# Default is `check`: an engine that wires one entry gets the gate, not the
# formatter.
#
# The two entries run concurrently, so `check` can read a file `write` is still
# formatting. Nothing is lost, because `check` rewrites nothing — but a file
# caught mid-rewrite can be reported as a syntax error that does not exist. The
# next edit clears it, and the alternative (serialising the entries) is not
# something a hook can ask the host for.

set -euo pipefail

mode="${POST_EDIT_MODE:-check}"
if [[ "$mode" != "write" && "$mode" != "check" ]]; then
  echo "post-edit-check: POST_EDIT_MODE must be 'write' or 'check', got '$mode'" >&2
  exit 1
fi

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
lib="$repo/.agents/hooks/lib"
cfg="$(python3 "$lib/config.py" "$repo/.agents/config.json" \
  hooks.post_edit_check.enabled=true \
  hooks.post_edit_check.tombstone_check=true \
  hooks.post_edit_check.nullsafety_check=true \
  hooks.post_edit_check.suppression_check=true)"
enabled="$(printf '%s\n' "$cfg" | sed -n '1p')"
tombstone_check="$(printf '%s\n' "$cfg" | sed -n '2p')"
nullsafety_check="$(printf '%s\n' "$cfg" | sed -n '3p')"
suppression_check="$(printf '%s\n' "$cfg" | sed -n '4p')"
[[ "$enabled" == "no" ]] && exit 0

# The payload is read once and piped onward. A single edit can carry hundreds of
# kilobytes, and an environment past ARG_MAX aborts the hook with E2BIG — which
# turns the gate off on exactly the largest changes.
input="$(cat)"

# The session id is read in check mode only: write mode keeps no per-session state.
if [[ "$mode" == "check" ]]; then
  { IFS= read -r proj || true; IFS= read -r session || true; } < <(printf '%s' "$input" | python3 "$lib/payload.py" project_dir session_id)
else
  proj="$(printf '%s' "$input" | python3 "$lib/payload.py" project_dir)"
  session=""
fi

[[ -z "$proj" ]] && proj="$PWD"
cd "$proj"
proj="$(pwd -P)"

# A lane worktree links its node_modules to the main worktree of the same
# repository, and a binary found there counts as inside the repository. The main
# worktree is the first entry of `git worktree list`; outside a repository the
# project stands in. For a bare repository the first entry is the bare directory,
# which holds no checkout, so nothing beside it is trusted.
# Asked on first use only, since most edits never need it.
main_root=""
main_root_of() {
  local first
  [[ -n "$main_root" ]] && return 0
  first="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_PREFIX -u GIT_COMMON_DIR \
             git -C "$proj" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p' || true)"
  main_root="$proj"
  [[ -n "$first" ]] && main_root="$(cd "$first" 2>/dev/null && pwd -P || printf '%s' "$proj")"
  return 0
}

# One place decides what counts as a file this hook checks, so the groupers
# below never re-answer the question and never disagree about it. The rule and
# its reasoning are in ../lib/edited-files.py.
files="$(printf '%s' "$input" | python3 "$lib/edited-files.py" "$proj")"

[[ -z "$files" ]] && exit 0

# The walk resolves a directory, but what runs is a binary, and once a symlink
# is involved those are different questions: a directory inside the repository
# can point anywhere. Judge the directory the binary sits in, after following
# directory links; a binary symlinked out of the tree is trusted, as a
# virtualenv interpreter must be. Failing this is
# not a reason to stop climbing — a workspace symlinked out of the tree should
# still be checked, by the nearest binary the repository does own, which the
# caller finds by continuing upward.
in_repo() {
  local resolved
  resolved="$(cd "${1%/*}" 2>/dev/null && pwd -P)" || return 1
  [[ "$resolved" == "$proj" || "$resolved" == "$proj"/* ]] && return 0
  main_root_of
  [[ "$resolved" == "$main_root" || "$resolved" == "$main_root"/* ]]
}

# A checker the repository configures but this run could not resolve is a
# finding, and one that resolved leaves the missing list. Check mode only: the
# write entry reports nothing. Paths arrive newline-delimited.
#
# checkers.py runs behind one wrapper so that a crash of its own is a finding too,
# not a `set -e` abort that ends the hook without a word. Sets checkers_out.
checkers_py() {  # <checkers.py arguments> (report text on stdin when it takes any)
  local rc=0
  checkers_out="$(python3 "$lib/checkers.py" "$@" 2>&1)" || rc=$?
  if [[ $rc -ne 0 ]]; then
    issues+=$'\n'"[post-edit-check] checkers.py $1 exited $rc, so that check did not run: $(printf '%s' "$checkers_out" | tail -n 3)"$'\n'
    checkers_out=""
  fi
  return 0
}
# Run `tool-errors.py <tool>` on the report in stdin. The parsed errors land in
# parsed_errs; a parser that exits non-zero lands in parse_note instead, with the
# last lines of its own stderr, so a crash is a finding and the hook goes on.
# Parser stderr on a successful run is not part of the errors.
parsed_errs=""
parse_note=""
parse_report() {  # <tool> <label> <project dir>, report on stdin
  local errfile parser_rc=0
  errfile="$(mktemp)"
  parsed_errs="$(python3 "$lib/tool-errors.py" "$1" "$3" 2>"$errfile")" || parser_rc=$?
  parse_note=""
  if [[ $parser_rc -ne 0 ]]; then
    parsed_errs=""
    parse_note="[post-edit-check] tool-errors.py $1 exited $parser_rc, so the $2 report was not read: $(tail -n 3 "$errfile")"
  fi
  rm -f "$errfile"
}
# Write mode runs fixers whose own failure the agent never saw: a Prettier that
# cannot load its configuration leaves the file unformatted without a word. A fixer
# that exits at or above its floor is reported as an advisory in fixer_failures.
fixer_failures=""
fixer() {  # <lowest failing exit status> <label> <command...>
  local floor="$1" label="$2" out rc=0
  shift 2
  out="$("$@" 2>&1)" || rc=$?
  [[ $rc -ge $floor ]] && fixer_failures+="[$label] exited $rc: ${out%%$'\n'*}"$'\n'
  return 0
}
# A project may keep a baseline of old violations. ESLint exits 2 once an edit has fixed one that
# the baseline still lists, so the fix takes it off the list.
eslint_fix() {  # <folder> <eslint> <file>...
  local prune=()
  [[ -f "$1/eslint-suppressions.json" ]] && prune=(--prune-suppressions)
  (cd "$1" && "$2" --fix ${prune[@]+"${prune[@]}"} "${@:3}")
}

# The missing and ran requests are collected and answered by one checkers.py
# process at the end (checker_flush), since starting Python is most of their cost.
checker_requests=""
checker_request() {  # <missing|ran> <checker> <paths>
  local p
  [[ "$mode" == "check" ]] || return 0
  while IFS= read -r p; do
    [[ -n "$p" ]] && checker_requests+="$1"$'\t'"$2"$'\t'"$p"$'\n'
  done <<< "$3"
  return 0
}
checker_missing() { checker_request missing "$1" "$2"; }
checker_ran() { checker_request ran "$1" "$2"; }
checker_flush() {
  [[ -n "$checker_requests" ]] || return 0
  checkers_py batch "$proj" "$session" <<< "${checker_requests%$'\n'}"
  [[ -n "$checkers_out" ]] && issues+=$'\n'"$checkers_out"$'\n'
  return 0
}

# A Python repository usually keeps its tools in a virtualenv rather than on
# PATH, and a session that has not activated it would otherwise get a gate that
# reports success having run nothing. Resolve repo-local first, like tsc — and
# like tsc, walk up from the edited file, because a monorepo puts the environment
# beside the package it serves (apps/api/.venv) rather than at the root. Every
# path arriving here is already absolute and already in scope.
#
# Sets PY_TOOL_DIR and PY_TOOL_BIN rather than printing them: this runs once per
# edited file, and a command substitution per call costs a fork the answer almost
# never changes across. PY_TOOL_DIR is the working directory the tool must run
# in — pyright reads its interpreter and config from there, so a batch spanning
# two packages needs one run per environment.
#
# The cache is one `<key>\t<dir>\t<bin>` row per resolved key in a plain string,
# not an associative array: stock macOS ships bash 3.2, which has neither. A
# miss is cached too, as an empty binary — the walk that produced it is the
# expensive part. Every lookup is parameter expansion, so it costs no fork.
py_tool_cache=""
resolve_py_tool() {
  local name="$1" dir="$2" candidate key rest row
  PY_TOOL_DIR=""; PY_TOOL_BIN=""
  key="$name:$dir"
  rest="${py_tool_cache#*$'\n'"$key"$'\t'}"
  if [[ "$rest" != "$py_tool_cache" ]]; then
    row="${rest%%$'\n'*}"
    PY_TOOL_DIR="${row%%$'\t'*}"
    PY_TOOL_BIN="${row#*$'\t'}"
    [[ -z "$PY_TOOL_BIN" ]] && return 1
    return 0
  fi
  while :; do
    # node_modules/.bin too: pyright ships as an npm package, and a workspace
    # install of it is as invisible from the root as a nested virtualenv.
    for candidate in .venv/bin venv/bin node_modules/.bin; do
      if [[ -x "$dir/$candidate/$name" ]] && in_repo "$dir/$candidate/$name"; then
        PY_TOOL_DIR="$dir"; PY_TOOL_BIN="$dir/$candidate/$name"
        py_tool_cache+=$'\n'"$key"$'\t'"$PY_TOOL_DIR"$'\t'"$PY_TOOL_BIN"
        return 0
      fi
    done
    [[ "$dir" == "$proj" ]] && break
    dir="${dir%/*}"
    [[ -z "$dir" ]] && dir="$proj"
  done
  # Only once the repository has nothing to offer: an activated environment, then
  # PATH. Proximity outranks $VIRTUAL_ENV rather than the reverse, because a
  # short-circuit here would collapse a batch spanning two packages onto one
  # interpreter — and an activated environment is a developer's normal state, so
  # that collapse would be the common case rather than the corner.
  if [[ -n "${VIRTUAL_ENV:-}" && -x "$VIRTUAL_ENV/bin/$name" ]]; then
    PY_TOOL_DIR="$proj"; PY_TOOL_BIN="$VIRTUAL_ENV/bin/$name"
  elif command -v "$name" >/dev/null 2>&1; then
    PY_TOOL_DIR="$proj"; PY_TOOL_BIN="$name"
  else
    py_tool_cache+=$'\n'"$key"$'\t'$'\t'
    return 1
  fi
  py_tool_cache+=$'\n'"$key"$'\t'"$PY_TOOL_DIR"$'\t'"$PY_TOOL_BIN"
  return 0
}

issues=""
ts_edited=""      # .ts/.tsx — typechecked by tsc, per workspace
js_ts_edited=""   # all JS/TS — linted by eslint, formatted by prettier
reformatted=""    # files a fixer rewrote beyond the agent's own edit
ruff_found=""     # .py files ruff resolved for / could not resolve for
ruff_absent=""
py_edited=""      # .py — type-checked by pyright (ruff runs inline below)
dart_edited=""    # .dart — formatted by dart format, analyzed per package
skills_edited=""  # skills/<name>/*.md — frontmatter and layout, per skill
breadcrumbs_edited=""  # .agents/breadcrumbs.md — entry shape and word cap

# Every fixer rewrites files, and the agent's next Edit carries an old_string
# that predates the rewrite. Checksum around the whole pass rather than asking
# each tool what it changed: ruff, prettier and eslint report that differently
# or not at all, and one measurement cannot disagree with itself.
sums() {
  local f
  while IFS= read -r f; do
    [[ -f "$f" ]] && printf '%s\t%s\n' "$(cksum < "$f")" "$f"
  done <<< "$1"
}
before_sums=""
[[ "$mode" == "write" ]] && before_sums="$(sums "$files")"

while IFS= read -r f; do
  [[ -z "$f" ]] && continue

  # edited-files.py emits absolute paths, and marks a path it cannot express on
  # a newline-delimited list with a leading "!" instead. Refuse it the same way
  # a tab is refused below, because the alternative is the silent drop.
  if [[ "$f" != /* ]]; then
    [[ "$mode" == "check" ]] &&
      issues+=$'\n'"[skipped] no checker can run on this path — a newline in a filename splits the list this hook reads. Rename it: ${f#!}"$'\n'
    continue
  fi

  [[ -f "$f" ]] || continue
  rel="${f#$proj/}"

  # Every per-workspace grouping below is tab-delimited, so a tab inside a path
  # would split into two names that do not exist — every tool would fail, the
  # failure would be swallowed, and the gate would pass having checked nothing.
  # Refuse the file loudly instead; a silent skip is the bug being avoided.
  if [[ "$f" == *$'\t'* ]]; then
    [[ "$mode" == "check" ]] &&
      issues+=$'\n'"[skipped] no checker can run on this path — a tab in a filename splits every per-workspace grouping below. Rename it: $rel"$'\n'
    continue
  fi

  case "$f" in
    *.py)
      if resolve_py_tool ruff "${f%/*}"; then
        ruff_found+=$'\n'"$f"
        ruff_bin="$PY_TOOL_BIN"
        if [[ "$mode" == "write" ]]; then
          # ruff check exits 1 when violations remain, which check mode reports;
          # 2 and above is ruff failing to run.
          fixer 2 "ruff check --fix $rel" "$ruff_bin" check --fix --force-exclude --quiet "$f"
          fixer 1 "ruff format $rel" "$ruff_bin" format --force-exclude --quiet "$f"
        elif ! check_out="$("$ruff_bin" check --force-exclude --quiet --output-format=concise "$f" 2>&1)"; then
          issues+=$'\n'"[ruff] $rel"$'\n'"$check_out"$'\n'
        fi
      else
        ruff_absent+=$'\n'"$f"
      fi
      py_edited+=$'\n'"$f"
      ;;
    *.ts|*.tsx)
      ts_edited+=$'\n'"$f"
      js_ts_edited+=$'\n'"$f"
      ;;
    *.js|*.jsx|*.mjs|*.cjs)
      js_ts_edited+=$'\n'"$f"
      ;;
    *.dart)
      dart_edited+=$'\n'"$f"
      ;;
    */.agents/skills/*/*.md)
      # Any file in a skill can break that skill's layout rules. The linter
      # resolves each path to its owning SKILL.md, so no derivation here.
      skills_edited+=$'\n'"$f"
      ;;
    */.agents/breadcrumbs.md)
      breadcrumbs_edited="$f"
      ;;
  esac
done <<< "$files"

checker_ran ruff "$ruff_found"
checker_missing ruff "$ruff_absent"

# Agent Skills format: frontmatter validation plus reference-layout rules.
# Paths travel newline-delimited in the environment so spaces survive.
# Unlike the external toolchain above, a missing linter is NOT skipped: it is
# repo-internal, so its absence means the gate did not run, which is a
# different thing from the gate passing.
if [[ "$mode" == "check" && -n "$skills_edited" ]]; then
  linter="$proj/.agents/lint-skills.sh"
  if [[ ! -x "$linter" ]]; then
    issues+=$'\n'"[lint-skills] cannot run: $linter is missing or not executable."$'\n'"Skill format went unchecked; restore the linter (chmod +x) before proceeding."$'\n'
  elif ! lint_out="$(LINT_SKILLS_PATHS="$skills_edited" "$linter" 2>&1)"; then
    issues+=$'\n'"[lint-skills]"$'\n'"$lint_out"$'\n'
  fi
fi

# Breadcrumbs queue shape: one-line `- **subject** — ...` entries under the word cap.
if [[ "$mode" == "check" && -n "$breadcrumbs_edited" && -f "$proj/.agents/lint-breadcrumbs.py" ]]; then
  if ! bc_out="$(python3 "$proj/.agents/lint-breadcrumbs.py" "$breadcrumbs_edited" 2>&1)"; then
    issues+=$'\n'"[lint-breadcrumbs]"$'\n'"$bc_out"$'\n'
  fi
fi

# TypeScript: each edited file is typechecked by its OWN workspace — the nearest
# ancestor holding a tsconfig.json (apps/*, packages/*), never a single hardcoded
# one. One tsc run per distinct workspace, errors scoped to the edited files.
# A workspace without a resolvable tsc is skipped silently unless a tsconfig
# configures it, which checkers.py reports once per session.
if [[ "$mode" == "check" && -n "$ts_edited" ]]; then
  workspaces="$(printf '%s' "$ts_edited" | python3 "$lib/ts-workspaces.py" "$proj")"

  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    ws="${line%%$'\t'*}"
    rest="${line#*$'\t'}"
    ws_config="${rest%%$'\t'*}"
    ws_rels="${rest#*$'\t'}"

    if [[ -x "$ws/node_modules/.bin/tsc" ]]; then
      tsc_bin="$ws/node_modules/.bin/tsc"
    elif [[ -x "$proj/node_modules/.bin/tsc" ]]; then
      tsc_bin="$proj/node_modules/.bin/tsc"
    else
      checker_missing tsc "$ws"
      continue
    fi
    checker_ran tsc "$ws"

    # No --incremental: two background checks from consecutive edits would
    # write one build-info file concurrently, and a torn one makes the next run
    # report errors that are not there. This entry is off the critical path, so
    # a cold typecheck costs the session nothing.
    tsc_rc=0
    tsc_raw="$(cd "$ws" && "$tsc_bin" --noEmit -p "$ws_config" 2>&1)" || tsc_rc=$?

    # tsc reports paths relative to the tsconfig dir, which is also its cwd here.
    # checkers.py reads the run: edited-file errors, a tsconfig that is itself
    # broken, a non-zero exit with nothing parsable, and errors that are new
    # outside the edited files that this session's earlier runs did not have.
    IFS=$'\t' read -r -a ts_rel_list <<< "$ws_rels"
    checkers_py tsc "$proj" "$session" "$ws" "$ws_config" "$tsc_rc" "${ts_rel_list[@]}" <<< "$tsc_raw"
    [[ -n "$checkers_out" ]] && issues+=$'\n'"$checkers_out"$'\n'
  done <<< "$workspaces"
fi

# Prettier + ESLint: the JS/TS analogue of the ruff pass above. Both fix in
# `write` mode and both report in `check` mode, which is the same rule ruff
# follows — one policy for every tool, so no reader has to remember which of
# them rewrites files. eslint --fix reaches past formatting (import pruning,
# let->const, plugin rewrites), which is precisely why it belongs in the
# synchronous entry rather than the background one. Config resolution is
# eslint/prettier's own job; this only has to find a binary that can run.
if [[ -n "$js_ts_edited" ]]; then
  # bun and npm both install a workspace's own devDependencies inside that
  # workspace, so a monorepo holds one eslint per app and a root that holds
  # none. Resolving from the root alone gives a gate that reports success
  # having run nothing. Group the edited files by the nearest
  # node_modules/.bin holding the tool, and run one pass per binary; a file
  # with no binary above it is skipped, as before.
  main_root_of
  js_groups() {
    printf '%s' "$js_ts_edited" | python3 "$lib/js-groups.py" "$proj" "$main_root" "$1"
  }

  # A file no group claims has no resolvable binary; a config that asks for the
  # tool turns that into a finding, and a resolved group leaves the missing list.
  js_report() {  # <tool>
    local row
    checker_missing "$1" "$(printf '%s' "$js_ts_edited" | python3 "$lib/js-groups.py" "$proj" "$main_root" "$1" --missing)"
    while IFS= read -r row; do
      [[ -z "$row" ]] && continue
      row="${row#*$'\t'}"
      checker_ran "$1" "$(printf '%s' "${row#*$'\t'}" | tr '\t' '\n')"
    done <<< "$(js_groups "$1")"
  }
  if [[ "$mode" == "check" ]]; then
    js_report eslint
    js_report prettier
  fi

  if [[ "$mode" == "write" ]]; then
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      IFS=$'\t' read -r prettier_bin _ rest <<< "$line"
      IFS=$'\t' read -r -a jsfiles <<< "$rest"
      # Stay in $proj: prettier finds its config from each file's own path, so
      # the workspace's .prettierrc applies either way.
      fixer 1 "prettier --write" "$prettier_bin" --write --log-level silent "${jsfiles[@]}"
    done <<< "$(js_groups prettier)"

    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      IFS=$'\t' read -r eslint_bin eslint_cwd rest <<< "$line"
      IFS=$'\t' read -r -a jsfiles <<< "$rest"
      # eslint exits 1 when lint errors remain; 2 is eslint failing to run.
      fixer 2 "eslint --fix" eslint_fix "$eslint_cwd" "$eslint_bin" "${jsfiles[@]}"
    done <<< "$(js_groups eslint)"
  else
    # --format json, not unix: ESLint 9 moved `unix` out of core, so asking for
    # it exits 2 with an empty stdout — indistinguishable from "no errors found"
    # to a reader that only greps stdout. json is core and stable across both
    # majors.
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      IFS=$'\t' read -r eslint_bin eslint_cwd rest <<< "$line"
      IFS=$'\t' read -r -a jsfiles <<< "$rest"
      # Keep the exit status. ESLint exits 2 with empty stdout when it cannot
      # resolve a config, which a stdout-only reader cannot tell apart from a
      # clean run — the same trap the --format note above describes, one level up.
      eslint_rc=0
      eslint_raw="$(cd "$eslint_cwd" && "$eslint_bin" --format json "${jsfiles[@]}" 2>/dev/null)" || eslint_rc=$?
      if [[ "$eslint_rc" -ne 0 && -z "$eslint_raw" ]]; then
        issues+=$'\n'"[eslint] exited $eslint_rc with no report — ${eslint_bin#$proj/} could not run (most often no resolvable config). Nothing was linted."$'\n'
        continue
      fi
      parse_report eslint ESLint "$proj" <<< "$eslint_raw"
      if [[ -n "$parse_note" ]]; then
        issues+=$'\n'"$parse_note"$'\n'
      elif [[ -n "$parsed_errs" ]]; then
        issues+=$'\n'"[eslint] (scoped to edited files; errors only)"$'\n'"$parsed_errs"$'\n'
      elif [[ "$eslint_rc" -ne 0 ]]; then
        # A failing run whose report names no error (a report that is not JSON,
        # say) would otherwise read as clean.
        issues+=$'\n'"[post-edit-check] eslint exited $eslint_rc and its report named no error: ${eslint_raw%%$'\n'*}"$'\n'
      fi
    done <<< "$(js_groups eslint)"
  fi
fi

# Python type gate: ruff is lint/format only — it does no type inference, so
# None-flow, wrong-arg-type, and missing-return bugs pass it. Pyright fills that.
if [[ "$mode" == "check" && -n "$py_edited" ]]; then
  # pyright takes its interpreter from the environment it runs in, so one binary
  # cannot serve a batch that spans two packages: run it against the wrong
  # virtualenv and every third-party import is reportMissingImports at error
  # severity — a blocking false positive, which is worse than no gate. Group the
  # files by resolved environment and run one pass per group, from that
  # environment's own directory so its pyproject/pyrightconfig is the one read.
  #
  # The interpreter is resolved on its own walk from the edited file, not beside
  # the pyright binary: with no pythonPath configured pyright takes `python` from
  # PATH and ignores $VIRTUAL_ENV by design, so a service that keeps its packages
  # in services/api/.venv while pyright comes from PATH or the root would have
  # every third-party import reported missing — a gate that blocks on nothing.
  # pyright runs from whichever of the two directories is nearer the file, so
  # that package's pyproject/pyrightconfig is the one read.
  py_pairs=""
  pyright_found=""
  pyright_absent=""
  while IFS= read -r pf; do
    [[ -z "$pf" ]] && continue
    if ! resolve_py_tool pyright "${pf%/*}"; then
      pyright_absent+=$'\n'"$pf"
      continue
    fi
    pyright_found+=$'\n'"$pf"
    py_ws="$PY_TOOL_DIR"
    pyright_bin="$PY_TOOL_BIN"
    py_interp=""
    # A bare name is PATH's python, which pyright would pick by itself.
    if resolve_py_tool python "${pf%/*}" && [[ "$PY_TOOL_BIN" == /* ]]; then
      py_interp="$PY_TOOL_BIN"
      # Both directories are ancestors of the file, so the longer is the nearer.
      (( ${#PY_TOOL_DIR} > ${#py_ws} )) && py_ws="$PY_TOOL_DIR"
    fi
    # The interpreter goes last because it can be empty: tab is whitespace to
    # `read`, so an empty middle field would collapse and shift the path into it.
    py_pairs+="$py_ws"$'\t'"$pyright_bin"$'\t'"$pf"$'\t'"$py_interp"$'\n'
  done <<< "$py_edited"

  while IFS=$'\t' read -r py_ws pyright_bin py_interp; do
    [[ -z "$pyright_bin" ]] && continue
    pyfiles=()
    while IFS=$'\t' read -r w b pf i; do
      [[ "$w" == "$py_ws" && "$b" == "$pyright_bin" && "$i" == "$py_interp" ]] && pyfiles+=("$pf")
    done <<< "$py_pairs"
    [[ ${#pyfiles[@]} -eq 0 ]] && continue

    # stderr is kept: a pyright that cannot start says why there and prints
    # nothing on stdout. Exit 1 is the ordinary "found errors"; the JSON report
    # is what says whether the run could be read.
    pyright_err="$(mktemp)"
    pyright_rc=0
    if [[ -n "$py_interp" ]]; then
      pyright_raw="$(cd "$py_ws" && "$pyright_bin" --pythonpath "$py_interp" --outputjson "${pyfiles[@]}" 2>"$pyright_err")" || pyright_rc=$?
    else
      pyright_raw="$(cd "$py_ws" && "$pyright_bin" --outputjson "${pyfiles[@]}" 2>"$pyright_err")" || pyright_rc=$?
    fi
    scoped=""
    if [[ -n "$pyright_raw" ]]; then
      parse_report pyright pyright "$proj" <<< "$pyright_raw"
      scoped="$parsed_errs"
      [[ -n "$parse_note" ]] && issues+=$'\n'"$parse_note"$'\n'
    fi
    has_scoped=0
    if [[ -n "$scoped" ]]; then
      has_scoped=1
      issues+=$'\n'"[pyright] (scoped to edited files)"$'\n'"$scoped"$'\n'
    fi
    # A pyrightconfig.json pyright cannot parse exits 3 with an empty report and
    # the reason on stderr, which would otherwise read as a clean run.
    checkers_py pyright "$proj" "$py_ws" "$pyright_rc" "$pyright_err" "$has_scoped" <<< "$pyright_raw"
    [[ -n "$checkers_out" ]] && issues+=$'\n'"$checkers_out"$'\n'
    rm -f "$pyright_err"
  done <<< "$(printf '%s' "$py_pairs" | cut -f1,2,4 | sort -u)"
  checker_ran pyright "$pyright_found"
  checker_missing pyright "$pyright_absent"
fi

# Dart: one format pass over every edited file, and one analyze run per package.
# The analyzer resolves pubspec.yaml and analysis_options.yaml from its working
# directory, so each file is analyzed from the nearest ancestor that holds a
# pubspec.yaml. A package that depends on the Flutter SDK is analyzed by
# `flutter analyze`: plain `dart analyze` cannot resolve `package:flutter`, and
# reports every import as missing. A missing binary is skipped silently.
if [[ -n "$dart_edited" ]]; then
  dart_files=()
  while IFS= read -r df; do
    [[ -n "$df" ]] && dart_files+=("$df")
  done <<< "$dart_edited"

  if [[ "$mode" == "write" ]]; then
    if command -v dart >/dev/null 2>&1; then
      fixer 1 "dart format" dart format "${dart_files[@]}"
    fi
  else
    dart_pairs=""
    for df in "${dart_files[@]}"; do
      pkg="${df%/*}"
      while [[ "$pkg" != "$proj" && ! -f "$pkg/pubspec.yaml" ]]; do pkg="${pkg%/*}"; done
      dart_pairs+="$pkg"$'\t'"$df"$'\n'
    done
    while IFS= read -r pkg; do
      [[ -z "$pkg" ]] && continue
      no_pub=()
      if [[ -f "$pkg/pubspec.yaml" ]] && grep -Eq '^[[:space:]]+sdk:[[:space:]]*flutter[[:space:]]*$' "$pkg/pubspec.yaml" &&
         command -v flutter >/dev/null 2>&1; then
        analyzer=flutter
        no_pub=(--no-pub)    # flutter analyze runs `pub get` by default
      elif command -v dart >/dev/null 2>&1; then
        analyzer=dart
      else
        checker_missing dart "$pkg"
        continue
      fi
      checker_ran dart "$pkg"
      # Both analyzers need a resolved package. Resolving here would reach the
      # network and write pubspec.lock and .dart_tool/, which a report-only hook
      # must not do, so a package never fetched is skipped with a note instead.
      if [[ ! -f "$pkg/.dart_tool/package_config.json" ]]; then
        echo "post-edit-check: skipped $analyzer analyze for ${pkg#$proj}/ — its dependencies are unresolved; run \`$analyzer pub get\` there." >&2
        continue
      fi
      pkg_files=()
      while IFS=$'\t' read -r w df; do
        [[ "$w" == "$pkg" ]] && pkg_files+=("$df")
      done <<< "$dart_pairs"
      # A nonzero exit is the report. Only the analyzer's own output is shown,
      # so a run that failed without saying why still names the tool.
      if ! dart_out="$(cd "$pkg" && "$analyzer" analyze ${no_pub[@]+"${no_pub[@]}"} "${pkg_files[@]}" 2>&1)"; then
        issues+=$'\n'"[$analyzer analyze] ${pkg#$proj}/ (scoped to edited files)"$'\n'"$dart_out"$'\n'
      fi
    done <<< "$(printf '%s' "$dart_pairs" | cut -f1 | sort -u)"
  fi
fi

if [[ "$mode" == "write" ]]; then
  after_sums="$(sums "$files")"
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    case $'\n'"$before_sums"$'\n' in
      *$'\n'"$line"$'\n'*) ;;                       # unchanged
      *) reformatted+="${line#*$'\t'}"$'\n' ;;
    esac
  done <<< "$after_sums"
  reformatted="${reformatted%$'\n'}"
fi

added_file=""
added_args=()
if [[ "$mode" == "write" ]]; then
  added_file="$(mktemp)"
  trap 'rm -f "$added_file"' EXIT
  if printf '%s' "$input" | python3 -c '
import json, sys
p = json.loads(sys.stdin.read() or "{}")
a = p.get("added_text")
if isinstance(a, dict) and a:
    open(sys.argv[1], "w", encoding="utf-8").write(json.dumps(a))
    sys.exit(0)
sys.exit(1)
' "$added_file" 2>/dev/null; then
    added_args=(--added-file "$added_file")
  fi
fi

# Tombstones: diary/changelog narration added in this edit. Advisory only —
# the standing rationale belongs in .agents/debt-log.md, not inline. Scoped to
# this edit's added lines when present, else additions vs HEAD.
tombstones=""
if [[ "$mode" == "write" && "$tombstone_check" == "yes" ]]; then
  tombstones="$(printf '%s' "$files" | python3 "$lib/added-scan.py" ${added_args[@]+"${added_args[@]}"} tombstones "$proj" || true)"
fi

# Null-safety: high-signal patterns tsc is blind to by construction — a cast
# silences strictNullChecks, and parsed JSON is typed `any`. Advisory, scoped to
# the lines this edit added, so legit pre-existing casts don't nag.
nullsafety=""
if [[ "$mode" == "write" && "$nullsafety_check" == "yes" && -n "$js_ts_edited" ]]; then
  nullsafety="$(printf '%s' "$js_ts_edited" | python3 "$lib/added-scan.py" ${added_args[@]+"${added_args[@]}"} nullsafety "$proj" || true)"
fi

suppressions=""
if [[ "$mode" == "write" && "$suppression_check" == "yes" ]]; then
  suppressions="$(printf '%s' "$files" | python3 "$lib/added-scan.py" ${added_args[@]+"${added_args[@]}"} suppressions "$proj" || true)"
fi

if [[ "$mode" == "check" ]]; then
  checker_flush
  [[ -z "$issues" ]] && exit 0
  cat >&2 <<EOF
Post-edit checks failed — fix them before moving on. Each is scoped to the files you just edited; pre-existing failures elsewhere are suppressed.
$issues
EOF
  exit 2
fi

# write mode from here. Advisories never block: they leave through
# additionalContext at exit 0, so the exit-2 channel carries type and lint
# failures alone and keeps meaning what it says.
advisories=""

if [[ -n "$tombstones" ]]; then
  advisories+="Advisory — your additions may narrate history (tombstone comments). Comments and docs describe the code as it is; the diff already records the change. Move any standing rationale to .agents/debt-log.md, cite it inline as \`debt: <id>\`, and delete the narration. If a flagged line is legitimate present-tense prose, leave it and continue.
$tombstones
"
fi

if [[ -n "$nullsafety" ]]; then
  advisories+="
Advisory — possible null-safety gaps in your additions, invisible to tsc (a cast silences it; parsed JSON is \`any\`). Prefer validating the shape or narrowing the type to asserting it. If a flagged line is a deliberate, proven-safe assertion, leave it and continue.
$nullsafety
"
fi

if [[ -n "$suppressions" ]]; then
  advisories+="
Advisory — blanket suppression comments in your additions (AGENTS.md production bar forbids silencing lint/type rules instead of fixing them). Fix the underlying issue, or if a specific rule genuinely does not apply, scope the directive to that rule code with a reason.
$suppressions
"
fi

if [[ -n "$fixer_failures" ]]; then
  advisories+="
Advisory — a fixer could not run to completion, so these files may be left unfixed or unformatted. The post-edit check does not block on this; fix the tool or its configuration.
$fixer_failures
"
fi

if [[ -n "$reformatted" ]]; then
  advisories+="
Advisory — a formatter (ruff, prettier, dart format or eslint --fix) rewrote these files after your edit, so an Edit whose old_string predates the rewrite fails. Re-read the file before your next edit, read the diff before you describe it, and say so if the reformatting outweighs your own change.
$reformatted
"
fi

# Write mode only: a Python edit that drops a definition other files still use
# is reported by no per-file checker.
callers=""
if [[ -n "$py_edited" ]]; then
  callers_check="$(python3 "$lib/config.py" "$repo/.agents/config.json" hooks.post_edit_check.callers_check=true)"
  if [[ "$callers_check" == "yes" ]]; then
    callers="$(printf '%s' "$py_edited" | python3 "$lib/removed-callers.py" "$proj" || true)"
  fi
fi
if [[ -n "$callers" ]]; then
  advisories+="
Advisory — you removed or renamed these Python definitions, and other files still call or import them; pyright here checks only the files you edit. Update each place, or restore the name. If you are editing them next, or a listed place uses a different function of the same name, leave it and continue.
$callers
"
fi

[[ -z "$advisories" ]] && exit 0
printf '%s' "$advisories" | python3 "$lib/emit-context.py" PostToolUse
exit 0
