#!/usr/bin/env bash
set -euo pipefail
# A caller such as `git rebase -x` exports these; the git calls below must
# reach only their own temporary repositories.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/scaffold-export.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "test-export: $*" >&2; exit 1; }

git clone --quiet --no-hardlinks "$repo" "$work/source"
python3 - "$work/source/.agents/debt-log.md" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
text = path.read_text()
needle = "### colloid-wrap-concurrent-attribution\n"
if needle not in text:
    raise SystemExit("test-export: referenced debt fixture is absent")
path.write_text(text.replace(needle, needle + "\nDIRTY_EXPORT_CANARY\n", 1))
PY
"$work/source/.agents/export-scaffold.py" "$work/kit" >/dev/null
kit="$work/kit"
# The kit names the carrier commit it was exported from, so a later sync finds
# its base without ranking.
[[ -f "$kit/export/base" ]] || fail "the kit carries no export/base stamp"
[[ "$(cat "$kit/export/base")" == "$(git -C "$work/source" rev-parse HEAD)" ]] \
  || fail "export/base is not the full commit the kit was exported from"
[[ "$(wc -l <"$kit/export/base" | tr -d ' ')" == 1 ]] || fail "export/base is not one line"
if grep -rq 'DIRTY_EXPORT_CANARY' "$kit"; then
  fail "export mixed live debt text into the committed snapshot"
fi

# Each satellite writes its own policy.json; the carrier's would conflict with
# it or silently add the carrier's systems.
[[ ! -e "$kit/.agents/policy.json" ]] || fail "the kit carries the carrier's policy.json"

# A seeded entry that cites another entry by id carries that entry too, or the
# target's debt log holds a dangling reference.
python3 - "$work/source/.agents/debt-log.md" "$kit/export/debt-log-entry.md" <<'PY' || fail "seeded debt entries cite an entry the export omits"
import re, sys
from pathlib import Path
heading = re.compile(r"^### (\S+)", re.M)
known = set(heading.findall(Path(sys.argv[1]).read_text()))
seeded = Path(sys.argv[2]).read_text()
missing = {i for i in re.findall(r"`([a-z0-9][a-z0-9-]*)`", seeded) if i in known} - set(heading.findall(seeded))
if missing:
    raise SystemExit(f"test-export: cited but not seeded: {sorted(missing)}")
PY

leaked="$(grep -rniE 'genome|mutagen|panspermia|\bswarm\b' "$kit" \
  --exclude-dir=mcp-servers --exclude-dir=node_modules --exclude-dir=export \
  2>/dev/null | grep -v '^Binary' || true)"
[[ -z "$leaked" ]] || { printf '%s\n' "$leaked" >&2; fail "export leaked source-only behavior"; }

# The README's verification list and tables are read in the target, which has
# no demo/ or review fixtures; a row or command naming them dangles there.
if grep -nE 'demo/|fixtures/review-episodes|\.\./demo' "$kit/.agents/README.md" >&2; then
  fail "exported .agents/README.md names a path the export drops"
fi

for path in \
  .agents/genome.sh .agents/mutagen.sh .agents/skills/panspermia-mutation \
  .agents/eval .agents/fixtures .agents/breadcrumbs.md .agents/debt-log.md \
  .agents/decisions.md \
  .agents/export .agents/export-scaffold.py .agents/test-export.sh \
  .agents/leak_gate.py .agents/test-leak-gate.sh .githooks/pre-commit .githooks/pre-push \
  .agents/test-stack-packs.sh .agents/test-showcase.sh \
  .agents/claude/device .agents/claude/install-device-policy.sh .agents/test-device-policy.sh; do
  [[ ! -e "$kit/$path" ]] || fail "export retained $path"
done

# Only the carrier builds or installs the machine-wide policy, so no exported
# line names its kit, and every check the kit lists is a file the kit holds.
if grep -rnE 'install-device-policy|claude/device|test-device-policy' "$kit" \
  --exclude-dir=node_modules --exclude-dir=export >&2; then
  fail "the export names the device-policy kit it dropped"
fi
while IFS= read -r entry; do
  entry="${entry#python3 }"
  [[ -e "$kit/$entry" ]] || fail "check-all.sh lists $entry, which the kit does not hold"
done < <(awk "/<<'LIST'/{f=1;next} /^LIST/{f=0} f" "$kit/.agents/check-all.sh" | grep -vE '^[[:space:]]*(#|$)')

# The kit carries the check schedule rewritten to what it ships: every mapped
# check is a line of its check-all.sh, every literal glob names a shipped path or a file every satellite holds,
# and a change to product code alone selects none of the scaffold's checks
# but those the carrier maps to every path.
python3 - "$kit" "$work/source/.agents/export-scaffold.py" <<'PY' || fail "the exported check schedule maps checks or paths the kit does not ship"
import importlib.util, json, sys
from pathlib import Path
kit = Path(sys.argv[1])
exporter_spec = importlib.util.spec_from_file_location("export_scaffold", Path(sys.argv[2]))
exporter = importlib.util.module_from_spec(exporter_spec)
exporter_spec.loader.exec_module(exporter)
sys.path.insert(0, str(kit / ".agents/hooks/lib"))
import owed, quarantine
schedule = json.loads((kit / ".agents/check-schedule.json").read_text())
listed = quarantine.check_lines((kit / ".agents/check-all.sh").read_text())
names = schedule["serial"] + list(schedule["depends"])
missing = [name for name in names if name not in listed]
if missing:
    raise SystemExit(f"test-export: schedule names checks the kit does not list: {missing}")
literals = [glob for globs in [*schedule["depends"].values(), *schedule["groups"].values()] for glob in globs
            if not glob.startswith("@") and not any(mark in glob for mark in "*?[") and not (kit / glob).exists()
            and glob not in exporter.SATELLITE_HELD]
if literals:
    raise SystemExit(f"test-export: schedule globs name paths the kit does not ship: {sorted(set(literals))}")
spec = importlib.util.spec_from_file_location("run_checks", kit / ".agents/run-checks.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
depends = runner.read_schedule(kit / ".agents/check-schedule.json", listed, False)[1]
chosen = [line for line in runner.select_checks(listed, depends, ["src/product.ts", "README.md"], owed.glob_regex)
          if "**" not in depends.get(line, [])]
if chosen:
    raise SystemExit(f"test-export: a product-only change selects scaffold checks: {chosen}")
if not runner.select_checks(listed, depends, [".agents/workloop.py"], owed.glob_regex):
    raise SystemExit("test-export: a scaffold change selects no check")
# A satellite holds its own .gitignore, which carries the scaffold fragment some checks read;
# its own workflows are not the scaffold's.
if not runner.select_checks(listed, depends, [".gitignore"], owed.glob_regex):
    raise SystemExit("test-export: a change to the satellite's .gitignore selects no check")
product_ci = [line for line in runner.select_checks(listed, depends, [".github/workflows/product.yml"], owed.glob_regex)
              if "**" not in depends.get(line, [])]
if product_ci:
    raise SystemExit(f"test-export: a change to a satellite workflow selects scaffold checks: {product_ci}")
PY

retained=(
  .agents/AGENTS.md .agents/HOSTS.md .agents/check-layout.py .agents/lenses.md .agents/mcp.py .agents/mcp_agy.py \
  .agents/agy/README.md .agents/test-agy.sh \
  .agents/skills/diagnosing-bugs/SKILL.md .agents/licenses/mattpocock-skills-MIT.md \
  .agents/workloop.py .agents/skills/workloop/SKILL.md \
  .claude/agents/implementer.md \
  CLAUDE.md export/README.md export/drop-server.py \
  .worktreeinclude .claude/skills/colloid-publish-approval/hooks/register.ts \
  .claude/skills/colloid-code-intelligence/.claude-plugin/plugin.json \
  .claude/skills/colloid-code-intelligence/scripts/typescript-server \
  .agents/hooks/lib/lsp-missing.py .agents/check-clean-tree.sh
  .agents/lint-contract.py .agents/test-lint-contract.py .agents/contract-pins.txt export/renames.tsv
)
for path in "${retained[@]}"; do
  [[ -e "$kit/$path" ]] || fail "export omitted $path"
done

# The export strips no pinned phrase: the kit's contract lint exits as the
# carrier's own does, fails on exactly what it fails on, and says the pins hold
# when it does. A lint that crashes in the kit differs on all three counts.
lint_result() { # tree: the lint's exit status, then its FAIL and pins-hold lines
  local out rc=0
  out="$(python3 "$1/.agents/lint-contract.py" 2>&1)" || rc=$?
  printf 'exit %s\n' "$rc"
  grep -E 'FAIL|pinned phrases hold' <<<"$out" || true
}
[[ "$(lint_result "$kit")" == "$(lint_result "$work/source")" ]] \
  || fail "the kit's contract lint differs from the carrier's: $(lint_result "$kit")"

# Every satellite runs the scaffold's verification list as written; a check it
# names but the export drops fails there with "No such file".
while read -r path; do
  [[ -e "$kit/$path" ]] || fail "exported .agents/AGENTS.md names $path, which the export drops"
done < <(grep -oE '\.agents/[A-Za-z0-9_./-]+\.(sh|py)' "$kit/.agents/AGENTS.md" | sort -u)

# A hook that starts writing a new runtime state file leaves the kit's
# gitignore fragment behind, and every target then commits that state. The
# repository's own ignore rules are the source of truth for what is transient.
# Both sides come from the clone, which is HEAD: the kit is built by
# `git archive HEAD`, so comparing it against the working tree would fail the
# very edit that fixes the drift, until it was committed.
python3 - "$work/source/.gitignore" "$kit/export/gitignore-fragment" <<'PY'
import sys

# Paths the export drops along with the state they leave behind.
COLLOID_ONLY = {
    ".agents/.genome-ledger", ".agents/.mutagen-ledger", ".agents/eval/*/runs.tsv",
    # This repository's own records: a target keeps its records tracked.
    ".agents/decisions.md", ".agents/breadcrumbs.md", ".agents/debt-log.private.md",
    ".agents/knowledge/index.md", ".agents/knowledge/research/*", ".agents/knowledge/transcripts/",
    ".agents/fixtures/", ".agents/eval/review-harness/fixtures-extra/",
    ".agents/eval/review-harness/intents/", ".agents/eval/review-harness/ref/",
    ".agents/eval/review-harness/results/", ".agents/eval/review-harness/judgements.tsv",
    ".agents/eval/review-harness/sources.tsv",
}
# Host configuration `mcp.py` generates at the root, with absolute paths in it.
GENERATED_HOST_CONFIG = ("/.mcp.json",)


def transient(path):
    return {
        line.strip()
        for line in open(path, encoding="utf-8")
        if line.strip().startswith((".agents/",) + GENERATED_HOST_CONFIG)
    }


missing = transient(sys.argv[1]) - transient(sys.argv[2]) - COLLOID_ONLY
if missing:
    raise SystemExit(
        "export: gitignore-fragment does not ignore "
        + ", ".join(sorted(missing))
        + " — a target would commit that runtime state"
    )
PY

# Parity: every transient .agents/ entry in gitignore-fragment must match
# session-wrap.sh's `markers` in Python re, grep -E, and BSD awk, while real
# tracked .agents/ files must NOT match.
python3 - "$repo/.agents/export/gitignore-fragment" "$repo/.agents/hooks/policy/session-wrap.sh" <<'PY'
import re, subprocess, sys
frag, wrap = sys.argv[1:3]
# Evaluate the exact shell assignment lines that build `markers` in session-wrap.sh.
src = open(wrap, encoding="utf-8").read()
lines = []
for line in src.splitlines():
    if line.startswith(("ledgers=", "prefixes=", "dirs=", "mods=", "markers=")):
        lines.append(line)
markers = subprocess.check_output(
    ["bash", "-c", "\n".join(lines) + "\nprintf '%s' \"$markers\""], text=True
)
assert markers, "could not extract markers from session-wrap.sh"
py_re = re.compile(markers)

samples = []
for raw in open(frag, encoding="utf-8"):
    line = raw.strip()
    if not line or line.startswith("#") or not line.startswith(".agents/"):
        continue
    sample = line.replace("*", "sample")
    if sample.endswith("/"):
        sample += "sample"
    samples.append((line, sample))

assert samples, "no .agents/ entries found in gitignore-fragment"
for entry, sample in samples:
    if not py_re.search(sample):
        raise SystemExit(f"session-wrap markers (Python re) missed gitignore-fragment entry {entry!r} ({sample!r})")
    if subprocess.run(["grep", "-Eq", markers], input=sample + "\n", text=True).returncode != 0:
        raise SystemExit(f"session-wrap markers (grep -E) missed gitignore-fragment entry {entry!r} ({sample!r})")
    awk_out = subprocess.check_output(
        ["awk", 'BEGIN { m = ENVIRON["MARKERS"] } $0 ~ m { print "OK" }'],
        input=sample + "\n", text=True, env={"MARKERS": markers, "PATH": "/usr/bin:/bin"},
    ).strip()
    if awk_out != "OK":
        raise SystemExit(f"session-wrap markers (awk) missed gitignore-fragment entry {entry!r} ({sample!r})")

for real_file in (".agents/policy.json", ".agents/hooks/policy/session-wrap.sh",
                  ".agents/claude/mods/publish-approval/hooks/register.ts",
                  ".agents/decisions.md", "sub/.agents/.sources-ledger"):
    if py_re.search(real_file):
        raise SystemExit(f"session-wrap markers falsely matched tracked path {real_file!r}")
PY

python3 - "$kit/.claude/settings.json" <<'PY'
import json, sys
for path in sys.argv[1:]:
    hooks = json.load(open(path, encoding="utf-8")).get("hooks", {})
    for event, groups in hooks.items():
        if not groups:
            raise SystemExit(f"export left {path} event {event} with no matcher groups")
        for group in groups:
            if not group.get("hooks"):
                raise SystemExit(f"export left {path} event {event} a matcher group with no commands: {group}")
PY

# The kit's own hook-lookup test passes against the kit's own settings.
HOOK_LOOKUP_SETTINGS="$kit/.claude/settings.json" "$kit/.agents/test-hook-lookup.sh" >/dev/null \
  || fail "the kit's test-hook-lookup.sh fails against the kit's settings"

[[ -L "$kit/CLAUDE.md" ]] || fail "exported CLAUDE.md is not a link"
[[ "$(readlink "$kit/CLAUDE.md")" == "AGENTS.md" ]] \
  || fail "exported CLAUDE.md does not target AGENTS.md"
cmp -s "$kit/CLAUDE.md" "$kit/AGENTS.md" \
  || fail "exported Claude root authority differs from AGENTS.md"

# The CI tree-cleanliness gate passes on a clean checkout and names the stray
# file on a dirty one, from any working directory inside the repository.
tree="$work/source"
git -C "$tree" checkout --quiet -- .agents/debt-log.md
(cd "$tree/.agents" && "$tree/.agents/check-clean-tree.sh" >/dev/null) \
  || fail "check-clean-tree.sh failed on a clean checkout"
touch "$tree/stray-file"
out="$(cd "$tree/.agents" && "$tree/.agents/check-clean-tree.sh" 2>&1)" \
  && fail "check-clean-tree.sh passed on a dirty tree"
grep -q 'stray-file' <<<"$out" || fail "check-clean-tree.sh did not list the stray file"
rm "$tree/stray-file"

# decisions.md is dropped from the kit, so the shipped lint passes on its
# absence; on the source it rejects an entry that lost a required line.
python3 "$kit/.agents/lint-decisions.py" >/dev/null || fail "lint-decisions.py failed in a kit with no decisions.md"
python3 "$tree/.agents/lint-decisions.py" >/dev/null || fail "lint-decisions.py rejects the committed decisions.md"
printf '### sample\n\n- **Decision** — d.\n- **Because** — w.\n- **Reopens when** — r.\n' >"$work/broken-decisions.md"
if python3 "$tree/.agents/lint-decisions.py" "$work/broken-decisions.md" >/dev/null 2>&1; then
  fail "lint-decisions.py accepted an entry with no Why line"
fi

python3 "$kit/.agents/check-layout.py" >/dev/null
mkdir -p "$kit/apps/example"
touch "$kit/apps/example/AGENTS.md"
ln -s ../../apps/example/AGENTS.md "$kit/.claude/rules/example.md"
python3 "$kit/.agents/check-layout.py" >/dev/null
ln -s ../../.agents/rules/removed.md "$kit/.claude/rules/removed.md"
if python3 "$kit/.agents/check-layout.py" >/dev/null 2>&1; then
  fail "layout accepted a stale scaffold-owned link"
fi
rm "$kit/.claude/rules/removed.md"
"$kit/.agents/lint-skills.sh" >/dev/null
"$kit/.agents/test-mcp.sh" >/dev/null

packs="$(find "$kit/.agents/rules" -name 'stack-*.md' | wc -l | tr -d ' ')"
[[ "$packs" -gt 0 ]] || fail "export carries no stack packs"
python3 - "$kit/.agents/config.json.example" <<'PY'
import json, sys
if "stack_packs" in json.load(open(sys.argv[1], encoding="utf-8")):
    raise SystemExit("export retained source-only stack_packs.carrier")
PY

cp -R "$kit" "$work/lean"
rm -rf "$work/lean/.agents/mcp-servers/security-mcp"
python3 "$work/lean/export/drop-server.py" "$work/lean" security-mcp >/dev/null
python3 "$work/lean/.agents/mcp.py" >/dev/null

# Dropping a server that declares `sources` (exa ships no bundle) regenerates the
# hook matchers, so the copy's own check still passes.
python3 "$work/lean/export/drop-server.py" "$work/lean" exa >/dev/null
python3 "$work/lean/.agents/sources-matcher.py" --check >/dev/null \
  || fail "dropping exa left the sources matchers stale"
! grep -q 'exa' "$work/lean/.agents/claude/settings.json" || fail "dropping exa left it in a host matcher"

# merge-kit applies only the carrier's change, keeps the satellite's edits and
# deletions, and leaves a same-line edit on both sides to a hand merge.
base="$work/base-kit" sat="$work/satellite"
cp -R "$kit" "$base"
printf 'old line\n' >"$base/.agents/README.md"
printf 'one\ntwo\nthree\nfour\nfive\n' >"$base/.agents/playbooks/hostile-review.md"
printf 'skill base\n' >"$base/.agents/skills/qa-verifier/AGENTS.md"
printf 'persona base\n' >"$base/.agents/personas/mechanic.md"
rm "$base/.agents/test-agy.sh"
mkdir -p "$base/.codex" "$base/.github/instructions"
printf '{"hooks":{}}\n' >"$base/.codex/hooks.json"
ln -s ../../.agents/rules/code.md "$base/.github/instructions/01-code.instructions.md"
mkdir -p "$base/.agents/hooks/lib/__pycache__"
printf 'bytecode\n' >"$base/.agents/hooks/lib/__pycache__/config.pyc"
cp -R "$base" "$sat"
rm -rf "$sat/export"
printf 'ONE\ntwo\nthree\nfour\nfive\n' >"$sat/.agents/playbooks/hostile-review.md"
rm "$sat/.agents/skills/qa-verifier/AGENTS.md"
printf 'persona satellite\n' >"$sat/.agents/personas/mechanic.md"
printf 'persona kit\n' >"$kit/.agents/personas/mechanic.md"
printf 'one\ntwo\nthree\nfour\nFIVE\n' >"$kit/.agents/playbooks/hostile-review.md"
# A carrier file added under a skill or MCP bundle the satellite pruned stays out.
rm -rf "$sat/.agents/skills/perf-budget" "$sat/.agents/mcp-servers/security-mcp"
printf 'new\n' >"$kit/.agents/skills/perf-budget/new.md"
printf 'new\n' >"$kit/.agents/mcp-servers/security-mcp/new.js"
# A mode-only carrier change is a change.
chmod +x "$kit/.agents/rules/documentation.md"
# Line endings survive a three-way merge.
printf 'a\r\nb\r\nc\r\nd\r\ne\r\n' >"$base/.agents/playbooks/crlf.md"
printf 'A\r\nb\r\nc\r\nd\r\ne\r\n' >"$sat/.agents/playbooks/crlf.md"
printf 'a\r\nb\r\nc\r\nd\r\nE\r\n' >"$kit/.agents/playbooks/crlf.md"
# A new kit directory where the satellite holds a file is a conflict, found
# before anything is written.
printf 'satellite file\n' >"$sat/.agents/blocked"
mkdir -p "$kit/.agents/blocked"
printf 'kit file\n' >"$kit/.agents/blocked/inner.md"
# A CLAUDE.md of the satellite's own needs no hand merge while the kit's root is unchanged.
rm "$sat/CLAUDE.md"
printf '# The satellite'"'"'s own CLAUDE.md\n' >"$sat/CLAUDE.md"
# A satellite is the root of a repository that has committed its scaffold.
git -C "$sat" init -q
git -C "$sat" add -A
git -C "$sat" -c user.name=t -c user.email=t@example.invalid commit -qm sync
before="$(cd "$sat" && find . -type f -exec cksum {} + | sort)"
python3 "$kit/export/merge-kit.py" "$sat" "$base" "$kit" >/dev/null && fail "merge-kit hid a conflict"
[[ "$(cd "$sat" && find . -type f -exec cksum {} + | sort)" == "$before" ]] \
  || fail "merge-kit wrote without --apply"
out="$(python3 "$kit/export/merge-kit.py" "$sat" "$base" "$kit" --apply 2>&1)" && fail "merge-kit hid a conflict"
grep -q Traceback <<<"$out" && fail "merge-kit crashed mid-apply: $out"
cmp -s "$sat/.agents/README.md" "$kit/.agents/README.md" || fail "merge-kit skipped a carrier update"
[[ "$(cat "$sat/.agents/playbooks/hostile-review.md")" == $'ONE\ntwo\nthree\nfour\nFIVE' ]] \
  || fail "merge-kit lost one side of a clean merge"
[[ ! -e "$sat/.agents/skills/qa-verifier/AGENTS.md" ]] || fail "merge-kit restored a satellite deletion"
[[ -e "$sat/.agents/test-agy.sh" ]] || fail "merge-kit skipped a carrier addition"
[[ ! -e "$sat/.codex/hooks.json" ]] || fail "merge-kit did not unlink retired .codex/hooks.json"
[[ ! -L "$sat/.github/instructions/01-code.instructions.md" && ! -e "$sat/.github/instructions/01-code.instructions.md" ]] \
  || fail "merge-kit did not unlink retired .github/instructions symlink"
grep -q '^<<<<<<< satellite' "$sat/.agents/personas/mechanic.md" || fail "merge-kit hid a same-line conflict"
grep -q 'conflict: 2' <<<"$out" || fail "merge-kit miscounted conflicts: $out"
! grep -q 'hand-merge' <<<"$out" || fail "merge-kit asked a hand merge of CLAUDE.md though the kit's root is unchanged: $out"
grep -q '\.agents/blocked/inner\.md' <<<"$out" || fail "merge-kit did not report a file blocking a kit directory"
[[ "$(cat "$sat/.agents/blocked")" == 'satellite file' ]] || fail "merge-kit overwrote a satellite file blocking a kit directory"
[[ ! -e "$sat/.agents/skills/perf-budget" ]] || fail "merge-kit restored a pruned skill"
[[ ! -e "$sat/.agents/mcp-servers/security-mcp" ]] || fail "merge-kit restored a pruned MCP bundle"
grep -q 'kept-deleted' <<<"$out" || fail "merge-kit did not report a pruned addition: $out"
[[ -x "$sat/.agents/rules/documentation.md" ]] || fail "merge-kit skipped a mode-only carrier change"
cmp -s "$sat/.agents/playbooks/crlf.md" <(printf 'A\r\nb\r\nc\r\nd\r\nE\r\n') \
  || fail "merge-kit lost CRLF line endings in a three-way merge"
[[ -L "$sat/.claude/skills/workloop" ]] || fail "merge-kit wrote through a linked directory"
[[ -e "$sat/.agents/hooks/lib/__pycache__/config.pyc" ]] || fail "merge-kit treated bytecode as kit content"

# The root merges three ways, a playbook the kit moved carries the satellite's
# edits to its new path, and CLAUDE.md is never written. One base kit and one
# new kit; satellite A changes only what the kit left alone, satellite B the
# same lines the kit changed; neither edits the verify playbook, which moves
# as the kit's file. The moves come from the kit's own renames.tsv.
rbase="$work/root-base" rkit="$work/root-kit"
mkdir -p "$rbase/.agents/playbooks" "$rkit/.agents/skills/workflow-spec" "$rkit/.agents/skills/workflow-verify" "$rkit/export"
printf 'Verify, as the playbook had it.\n' >"$rbase/.agents/playbooks/workflow-verify.md"
printf 'Verify, as the skill has it.\n' >"$rkit/.agents/skills/workflow-verify/SKILL.md"
cp "$kit/export/renames.tsv" "$rkit/export/renames.tsv"
grep -q $'^\.agents/playbooks/workflow-spec\.md\t\.agents/skills/workflow-spec/SKILL\.md$' "$rkit/export/renames.tsv" \
  || fail "the kit's renames.tsv does not map the spec playbook to its skill"
root_lines=('# Contract' '- First kept rule.' '- Sentence one, which the kit leaves alone.' '- Second kept rule.'
  '- Third kept rule.' '- Sentence two, which the kit edits.' '- Fourth kept rule.')
printf '%s\n' "${root_lines[@]}" >"$rbase/AGENTS.md"
printf '%s\n' "${root_lines[@]/which the kit edits/as the kit now words it}" >"$rkit/AGENTS.md"
printf '%s\n' '# Spec workflow' 'Step one stays.' 'Step two stays.' 'Step three stays.' 'Step four stays.' \
  'Step five, which the move reformats.' 'Step six stays.' >"$rbase/.agents/playbooks/workflow-spec.md"
printf '%s\n' '---' 'name: workflow-spec' '---' '# Spec workflow' 'Step one stays.' 'Step two stays.' \
  'Step three stays.' 'Step four stays.' '- Step five, reformatted by the move.' 'Step six stays.' \
  >"$rkit/.agents/skills/workflow-spec/SKILL.md"
ln -s AGENTS.md "$rbase/CLAUDE.md"
ln -s AGENTS.md "$rkit/CLAUDE.md"
root_satellite() { # name: a satellite holding the base kit, committed
  local dir="$work/$1"
  cp -R "$rbase" "$dir"
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=t -c user.email=t@example.invalid commit -qm sync
  printf '%s\n' "$dir"
}
spec_old=.agents/playbooks/workflow-spec.md spec_new=.agents/skills/workflow-spec/SKILL.md

rsa="$(root_satellite root-satellite-a)"
grep -v 'Sentence one' "$rbase/AGENTS.md" >"$rsa/AGENTS.md"
sed 's/^Step two stays\.$/Step two, as the satellite words it./' "$rbase/$spec_old" >"$rsa/$spec_old"
out="$(python3 "$kit/export/merge-kit.py" "$rsa" "$rbase" "$rkit" --apply 2>&1)" \
  || fail "merge-kit reported a conflict where satellite A changed only what the kit left alone: $out"
! grep -q 'Sentence one' "$rsa/AGENTS.md" || fail "the root merge restored a sentence the satellite deleted"
grep -qx -- '- Sentence two, as the kit now words it.' "$rsa/AGENTS.md" || fail "the root merge lost the kit's edit: $(cat "$rsa/AGENTS.md")"
! grep -q '^<<<<<<<' "$rsa/AGENTS.md" || fail "the root merge wrote markers without a conflict"
grep -qx -- '  AGENTS.md' <<<"$out" && grep -q '^merged: ' <<<"$out" || fail "merge-kit did not report the root as merged: $out"
grep -qx 'Step two, as the satellite words it.' "$rsa/$spec_new" || fail "the move lost the satellite's edit: $(cat "$rsa/$spec_new")"
grep -qx -- '- Step five, reformatted by the move.' "$rsa/$spec_new" && grep -qx 'name: workflow-spec' "$rsa/$spec_new" \
  || fail "the move lost the kit's reformat: $(cat "$rsa/$spec_new")"
[[ ! -e "$rsa/$spec_old" ]] || fail "the move left the old playbook path"
grep -q '^moved: 2$' <<<"$out" && grep -qx "  $spec_old -> $spec_new" <<<"$out" || fail "merge-kit did not report the move: $out"
cmp -s "$rsa/.agents/skills/workflow-verify/SKILL.md" "$rkit/.agents/skills/workflow-verify/SKILL.md" \
  && [[ ! -e "$rsa/.agents/playbooks/workflow-verify.md" ]] \
  && grep -qx '  .agents/playbooks/workflow-verify.md -> .agents/skills/workflow-verify/SKILL.md' <<<"$out" \
  || fail "an unedited playbook did not move as the kit's file: $out"
[[ -L "$rsa/CLAUDE.md" && "$(readlink "$rsa/CLAUDE.md")" == AGENTS.md ]] || fail "merge-kit touched a CLAUDE.md that links to AGENTS.md"
! grep -q 'hand-merge' <<<"$out" || fail "merge-kit asked a hand merge of a CLAUDE.md that links to AGENTS.md: $out"

rsb="$(root_satellite root-satellite-b)"
grep -v 'Sentence two' "$rbase/AGENTS.md" >"$rsb/AGENTS.md"
sed 's/^Step five, which the move reformats\.$/Step five, as the satellite words it./' "$rbase/$spec_old" >"$rsb/$spec_old"
rm "$rsb/CLAUDE.md"
printf '# The satellite'"'"'s own CLAUDE.md\n' >"$rsb/CLAUDE.md"
out="$(python3 "$kit/export/merge-kit.py" "$rsb" "$rbase" "$rkit" --apply 2>&1)" && fail "merge-kit hid satellite B's conflicts: $out"
grep -q '^conflict: 2$' <<<"$out" || fail "merge-kit miscounted satellite B's conflicts: $out"
grep -qx -- '  AGENTS.md' <<<"$out" || fail "merge-kit did not report the root's conflict: $out"
grep -q '^<<<<<<< satellite' "$rsb/AGENTS.md" && grep -qx -- '- Sentence two, as the kit now words it.' "$rsb/AGENTS.md" \
  || fail "the root conflict carries no markers around the kit's edit: $(cat "$rsb/AGENTS.md")"
grep -qx "  $spec_new  (moved from $spec_old; merge markers at this path)" <<<"$out" \
  || fail "merge-kit did not report the moved playbook's conflict at its new path: $out"
grep -q '^<<<<<<< satellite' "$rsb/$spec_new" && grep -qx 'Step five, as the satellite words it.' "$rsb/$spec_new" \
  && grep -qx -- '- Step five, reformatted by the move.' "$rsb/$spec_new" \
  || fail "the moved conflict does not hold both sides at the new path: $(cat "$rsb/$spec_new")"
[[ ! -e "$rsb/$spec_old" ]] || fail "a conflicted move left the old playbook path"
grep -qx -- '  CLAUDE.md  (not a link to AGENTS.md: carry the kit root'"'"'s change into it by hand)' <<<"$out" \
  || fail "merge-kit did not ask a hand merge of a CLAUDE.md of its own: $out"
[[ ! -L "$rsb/CLAUDE.md" && "$(cat "$rsb/CLAUDE.md")" == "# The satellite's own CLAUDE.md" ]] \
  || fail "merge-kit wrote a CLAUDE.md of its own"

# --find-base reads the satellite's committed .agents/scaffold-base; without it
# the ranking puts the oldest of equally good commits first.
carrier="$work/find-carrier" ; satrepo="$work/find-satellite"
gitc() { git -c user.name=t -c user.email=t@example.invalid "$@"; }
mkdir -p "$carrier/.agents" "$satrepo/.agents"
gitc -C "$carrier" init -q
printf 'one\n' >"$carrier/.agents/held.md"
gitc -C "$carrier" add .agents && gitc -C "$carrier" commit -qm older
older="$(git -C "$carrier" rev-parse HEAD)"
printf 'later\n' >"$carrier/.agents/added-later.md"
gitc -C "$carrier" add .agents && gitc -C "$carrier" commit -qm newer
newer="$(git -C "$carrier" rev-parse HEAD)"
gitc -C "$satrepo" init -q
printf 'one\n' >"$satrepo/.agents/held.md"
gitc -C "$satrepo" add .agents && gitc -C "$satrepo" commit -qm sync
mergekit="$kit/export/merge-kit.py"

out="$(cd "$carrier" && python3 "$mergekit" --find-base "$satrepo")"
first="$(grep -E '^ +[0-9]+ ' <<<"$out" | head -1)"
grep -q " ${older:0:7} " <<<"$first" || fail "--find-base ranked a tie newest first: $out"

# An uncommitted stamp is not the satellite's: the committed HEAD decides.
printf '%s\n' "$newer" >"$satrepo/.agents/scaffold-base"
out="$(cd "$carrier" && python3 "$mergekit" --find-base "$satrepo")"
[[ "$out" != *"$newer"* ]] || fail "--find-base trusted an uncommitted stamp: $out"
gitc -C "$satrepo" add .agents/scaffold-base && gitc -C "$satrepo" commit -qm stamp
out="$(cd "$carrier" && python3 "$mergekit" --find-base "$satrepo")"
[[ "$out" == *"$newer"* ]] || fail "--find-base ignored the committed scaffold-base: $out"
grep -qi 'scaffold-base' <<<"$out" || fail "--find-base did not say the base came from the stamp: $out"
[[ "$(wc -l <<<"$out" | tr -d ' ')" == 1 ]] || fail "--find-base ranked after naming the stamp: $out"

printf '%s\n' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa >"$satrepo/.agents/scaffold-base"
gitc -C "$satrepo" commit -qam badstamp
out="$(cd "$carrier" && python3 "$mergekit" --find-base "$satrepo")"
grep -q 'not in the carrier' <<<"$out" || fail "--find-base did not report a stamp the carrier lacks: $out"
grep -qE '^ +[0-9]+ ' <<<"$out" || fail "--find-base did not fall back to the ranking: $out"

# Only a full lowercase hash counts as a stamp: a revision name, a prefix or
# any other text is said so and the ranking decides.
for bad in HEAD "${newer:0:7}" not-a-hash "${newer^^}"; do
  printf '%s\n' "$bad" >"$satrepo/.agents/scaffold-base"
  gitc -C "$satrepo" commit -qam "stamp $bad"
  out="$(cd "$carrier" && python3 "$mergekit" --find-base "$satrepo")"
  grep -q 'not a full commit hash' <<<"$out" || fail "--find-base took '$bad' as a stamp: $out"
  grep -qE '^ +[0-9]+ ' <<<"$out" || fail "--find-base did not rank after the stamp '$bad': $out"
done

# A path that is not a repository root, a repository without commits and a
# directory outside the carrier each get their own error, never a traceback.
mkdir -p "$satrepo/sub"
out="$(cd "$carrier" && python3 "$mergekit" --find-base "$satrepo/sub" 2>&1)" && fail "--find-base accepted a subdirectory"
grep -q 'not the root' <<<"$out" && ! grep -q Traceback <<<"$out" || fail "--find-base on a subdirectory: $out"
empty="$work/find-empty"; mkdir -p "$empty"; gitc -C "$empty" init -q
out="$(cd "$carrier" && python3 "$mergekit" --find-base "$empty" 2>&1)" && fail "--find-base accepted a satellite with no commits"
grep -q 'no commits' <<<"$out" && ! grep -q Traceback <<<"$out" || fail "--find-base on an empty repository: $out"
out="$(cd "$work" && python3 "$mergekit" --find-base "$satrepo" 2>&1)" && fail "--find-base ran outside the carrier"
grep -q 'not inside a git repository' <<<"$out" && ! grep -q Traceback <<<"$out" || fail "--find-base outside the carrier: $out"

# The merge reports the new kit's export/base in both modes; only --apply writes
# it to the satellite's .agents/scaffold-base, and a kit without one leaves it.
sat2="$work/satellite-stamped"
cp -R "$sat" "$sat2"
printf '%s\n' "$older" >"$sat2/.agents/scaffold-base"
printf '%s\n' "$newer" >"$kit/export/base"
out="$(python3 "$mergekit" "$sat2" "$base" "$kit" 2>&1 || true)"
grep -q "would write .agents/scaffold-base: $newer" <<<"$out" || fail "merge-kit dry run did not report the stamp: $out"
[[ "$(cat "$sat2/.agents/scaffold-base")" == "$older" ]] || fail "merge-kit dry run changed the stamp"
out="$(python3 "$mergekit" "$sat2" "$base" "$kit" --apply 2>&1 || true)"
[[ "$(cat "$sat2/.agents/scaffold-base")" == "$newer" ]] || fail "merge-kit --apply did not write the new kit's base: $out"
rm "$kit/export/base"
printf '%s\n' "$older" >"$sat2/.agents/scaffold-base"
out="$(python3 "$mergekit" "$sat2" "$base" "$kit" --apply 2>&1 || true)"
grep -q 'no export/base' <<<"$out" || fail "merge-kit did not say the new kit has no export/base: $out"
[[ "$(cat "$sat2/.agents/scaffold-base")" == "$older" ]] || fail "merge-kit changed the stamp without a new base"

# A satellite path below its repository root is refused before anything is
# written, since the kit's paths would land one level down.
out="$(python3 "$mergekit" "$sat2/.agents" "$base" "$kit" --apply 2>&1)" && fail "merge-kit merged into a subdirectory"
grep -q 'not the root' <<<"$out" && [[ ! -e "$sat2/.agents/.agents" ]] \
  || fail "merge-kit on a subdirectory: $out"

echo "Export checks passed."
