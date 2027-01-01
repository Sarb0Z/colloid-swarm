# Colloid Swarm

A portable agent scaffold for Claude Code and Antigravity (`agy`), with root
`AGENTS.md` and `.agents/HOSTS.md` pointing other hosts (Codex, Kimi Code,
OpenCode, GitHub Copilot) to the canonical sources.
Canonical instructions, skills, hook policies, personas, and MCP definitions
live under `.agents/`; host directories contain direct links or thin adapters.

This repository also carries an experimental genome layer. Exports remove it.

## Install

Requirements are Bash, Python 3, and Node.js 22+ for the two repository-owned
MCP servers.

```sh
git clone https://github.com/Sarb0Z/colloid-swarm.git
cd colloid-swarm
.agents/export-scaffold.py /tmp/scaffold-kit
```

The exporter reads the current Git commit and refuses a non-empty destination.
Review the kit, then follow `export/README.md` to merge it into a target. It
includes `.agents/`, static `.claude/` integration, root instructions,
`.agents/HOSTS.md`, and the transplant guide. Dirty or ignored
local state does not travel.

## Architecture

- `AGENTS.md`: operating contract and delegation policy.
- `.agents/HOSTS.md`: active host map and revival pointers for retired hosts.
- `.agents/personas/`: canonical cached roles; `.claude/agents/` links here and `mcp_agy.py` renders them for `agy`.
- `.agents/skills/`: reusable, progressively disclosed workflows.
- `.agents/rules/`: scoped codebase and framework guidance.
- `.agents/hooks/`: engine-neutral policies plus Claude's payload adapter.
- `.agents/mcp.json`: server definitions and project on/off state.
- `.agents/plugins/agy/`: generated Antigravity (`agy`) workspace plugin
  rendering MCP servers, personas, and output style (`.agents/agy/README.md`).
- `.agents/playbooks/`: focused review, QA, wrap, and reporting procedures.

Run `python3 .agents/check-layout.py` after changing scaffold inventory. It
checks committed links without generating or pruning files.

## Delegation defaults

| Work | Claude | `agy` |
| --- | --- | --- |
| Mechanical or bounded exploration | `haiku` | `flash_lite` |
| Implementation, QA, research | `sonnet` | `flash` / medium |
| Well-specified work too broad for medium; the lead | `opus` | `inherit` / high |
| Complex or critical work | `fable` | `pro` |

The cached personas cover common work but do not restrict generic delegation.
The Opus lead sends well-specified work to the cheapest tier that can solve and
verify it and complex work up to Fable, and grants only the capabilities that
task needs.

## Native security scanning & MCP capabilities

Security scanning is a first-class native capability of this harness — always
discoverable through the `pentesting`, `dynamic-security-scan` (Nuclei + Katana
+ 40 custom templates + 46 attack classes), `security-audit`, and `security-scan`
skills with no MCP server toggle required.

For external MCP servers, the tracked registry directly owns state. Defaults
are Context7, Playwright, and the repository-owned research server; mobile
automation, issue trackers, and keyed search services remain off until
requested.

```sh
python3 .agents/mcp.py
python3 .agents/mcp.py enable appium-mcp
python3 .agents/mcp.py disable appium-mcp
```

The command writes `.mcp.json`, `.agents/plugins/agy/` (plus
`.agents/plugins/agy-keyed/` when a keyed server is enabled), Claude's
enabled-server list, and the reader and default browser configs. Restart the
session after a state change.

| Server | Default | Purpose |
| --- | --- | --- |
| `context7` | on | current library documentation |
| `playwright` | on | browser QA; optional synced site cookies and proxy (see `.agents/README.md`) |
| `research-mcp` | on | readable web/PDF research |
| `playwright-reader` | off | browser reading with an installed blocker |
| `appium-mcp` | off | mobile device/simulator QA |
| `linear`, `atlassian` | off | issue and knowledge systems |
| `greptile`, `exa` | off | keyed external services |

User- and plugin-level host configuration may still add unknown capabilities.
Project records mask only the same server names; this is not a machine-wide
allowlist.

## Hooks

Policies under `.agents/hooks/policy/` receive normalized JSON on stdin. The
active set covers destructive-command refusal, focused post-edit checks,
research/source context, compaction recovery, session start/wrap, and stop
inspection. Claude's adapter translates payloads; policies own behavior.

## Verification

```sh
python3 .agents/check-layout.py
.agents/lint-skills.sh
.agents/test-session-start.sh
python3 .agents/test-guard-destructive.py
python3 .agents/test-guard-publish.py
.agents/test-mcp.sh
.agents/test-agy.sh
.agents/test-export.sh
```

Each repository-owned MCP server also runs `npm run check`. CI runs the static
and focused behavior suites via `.agents/check-all.sh`.

## Deferred work and evidence

- `.agents/breadcrumbs.md`: deferred work. SessionStart shows the open decisions and counts the rest.
- `.agents/debt-log.md`: standing tradeoffs referenced as `debt: <id>`.
- `.agents/knowledge/`: dated external observations indexed on demand.

## Experimental genome layer

Colloid alone carries `genomes.md`, `.agents/genome.sh`, the mutagen, and the
`panspermia-mutation` skill. The export removes those files, their hooks, config
keys, and links. Run `bash demo/demo.sh` for the offline scaffold demonstration.

## License

No repository-wide license has been selected. Third-party text carries its
own notice under `.agents/licenses/`, one file for each source.
