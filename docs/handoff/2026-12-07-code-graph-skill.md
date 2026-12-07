# Handoff: a code-graph skill for the scaffold

Deferred on 7 December 2026 at the operator's word ("we're not doing this rn, just record it as future work").
Nothing is built in colloid-swarm yet.

## Objective

Make a code-graph analysis, first built for one client product (tax-appeals-app), a reusable skill in this
scaffold. One generic engine plus a per-project config file turns any project's served code, git history and
live configuration into:

- a typed graph with several kinds of link;
- a zoom that coarsens it scale by scale;
- findings: hotspots, shared tables, co-change with no nearby code link, dead code, unset vendor settings;
- an offline viewer.

A new project needs a config file, not new code.

## Current state

A working prototype exists in that product's folder on the operator's machine. That folder is not a git
repository; its path is in this machine's breadcrumb. One `run.sh` regenerates everything from live sources in
about 55 seconds. Its modules:

| Module | Does | Generic as written? |
|---|---|---|
| `snapshot.py` | learns each system's served commit, unpacks it with `git archive` | no: the system list in `config.py` is the client's |
| `extract_py.py` | Python imports, uses, launches, URLs, SQL, FastAPI routes, env reads (stdlib `ast`) | yes |
| `extract_ts.mjs` | the same for TS/JS, through the project's own TypeScript 5.x/6.x compiler | yes |
| `extract_history.py` | co-change per commit and per feature branch, following renames | yes |
| `extract_live.py` | hosting variable names; production catalogue, activity, privileges (read-only) | no: project names and credential path |
| `build.py` | joins facts into `graph.json`; liveness; routes; crons; registries; vendors; SQL tables | partly: registries, one client-env variable and hosting routes are hard-coded |
| `flow.py` | the zoom, per kind of link and combined | yes |
| `findings.py`, `render.py`, `viewer/template.html` | numbers, SVGs, offline Cytoscape viewer | yes |
| `services.py`, `routes.py`, `sqlparse.py` | vendor table, route matching, SQL tables via sqlglot | mostly |
| `weights.py` | `link_weight(edge)`, the combined zoom's weighting | per project; still unwritten |

## Research

The full record, with a source mark on every claim, is in this machine's
`.agents/knowledge/research/2026-12-07-code-graph-tooling.md`. That folder is git-ignored, so the substance
is repeated here.

**Brought by the operator, not re-verified:**

- **ops-codegraph-tool** (optave, v3.17.0): 34 languages, a function-level graph with calls, imports, dataflow
  edges and control-flow graphs; git-diff impact with co-change; boundary enforcement; a 34-tool MCP server.
  The strongest candidate for core extraction.
- **@dev.fast/code-graph**: a SQLite graph with calls, symbol imports, reads, writes, extends, implements and
  cross-service RPC calls; no Docker.
- **Synaptiq** (v2.0.4): a knowledge graph queryable in Cypher, git change coupling, and incremental indexing
  of about 0.5 s per changed file in a 790k-line repository.
- **PyGenStability**: Markov-stability multiscale communities (ACM TOMS Algorithm 1044), with automatic
  robust-partition detection; handles weighted, directed and signed graphs.
- **graph-tool**: fast C++ spectral work in Python.
- **pgit**: repository history in PostgreSQL, with a coupling command and raw SQL.
- **codegraph-network**: tree-sitter into SQLite, MCP answers, and a map with Louvain and PageRank lenses.
- **graphify**: Claude subagents build a NetworkX graph clustered with Leiden, plus an audit report.
- Both codegraph-network and graphify tag every link EXTRACTED, INFERRED or AMBIGUOUS.
- **Established indexers:** SCIP is moving to open governance; CodeQL is active (2.27.x); Joern is maintained
  (PLDI 2025); Glean is pre-release.
- **LLM documentation tools:** DeepWiki, GitDiagram and Google Code Wiki expose no typed multi-kind graph.
- **History tools:** CodeScene does change coupling and hotspots; Code Maat is its open-source miner.
- **The operator's advice:** build the principled core first, and treat the LLM's picture as presentation,
  not analysis.

**Checked this session:**

- TypeScript 7.0 (GA July 2026) ships no compiler API; 6.0 is the last release with one.
  https://devblogs.microsoft.com/typescript/announcing-typescript-7-0/
- Beck & Diehl (2012, doi:10.1007/s10664-012-9225-9) found structure beats co-change alone, and the
  combination improves on both. Filtering co-change by confidence works better than filtering by support.
- Code Maat's defaults: a changeset cap of 30, at least 5 shared revisions, coupling of at least 30%.
- The Laplacian renormalization group: Nature Physics 19, 445 (2023), https://arxiv.org/abs/2203.07230; a
  review in Nature Reviews Physics 7, 203 (2025). No published use on software graphs was found.
- Package versions read on PyPI and npm: grimp 3.20, pyan3 2.9.0, sqlglot 30.38.0, networkx 3.7, scipy 1.18.1,
  igraph 1.0.0, leidenalg 0.12.0, dependency-cruiser 18.9.0, ts-morph 28.0.0 and Cytoscape.js 3.35.0.
  PyGenStability 0.2.5 installs through uv.
- stack-graphs and Sourcetrail are archived.

## Evidence the design rests on

- **The renormalization paper's block-cutting rule collapses connected graphs.** It chains merges: the client's
  combined graph put 898 of 1,030 nodes in one block by the 44-block level under every weighting tried, and
  the paper's own iterated scheme collapsed too.
- **So the zoom groups each level's blocks with Leiden instead.** It picks the resolution that halves the
  count, which is linearised Markov stability, and keeps self-loops so blocks keep their strength. Levels nest
  and reproduce across seeds at 0.87–1.0. The renormalization group's specific heat stays as each graph's
  scale signature.
- **Generic extractors miss deployment-specific links.** These are hosting file routes and rewrites, a helper
  that calls another deployment, sandbox job commands, loaders launched from registry files, production
  variables, and SQL matched against the live catalogue. In the prototype they decided liveness, so that layer
  stays ours whichever reader is used. A worthwhile check: run ops-codegraph-tool over the same served commits
  and compare its imports and calls with ours.
- **The feature is the better co-change unit.** Per-commit co-change is thin where every seam is its own commit
  (802 of 1,154 commits in the client's engine change at most one current code file). A feature is one branch
  name merged as pull requests in several repositories.
- **"No code link" must be a graph distance, not a missing direct edge.** Within a system most co-change pairs
  are 1–2 hops apart; across systems most are 3–6.
- **Every link carries `inferred` provenance.** A link is inferred when it was resolved by name fallback, when
  a vendor was deduced from a variable name, or when an engine call was routed by reachability: 75 of 7,995 in
  the prototype.

## Decisions (operator, 7 December 2026)

1. Commit on `main`, no branch.
2. Python dependencies come from PEP 723 inline headers run with `uv run`. The skill's test is registered in
   `.agents/check-all.sh`, accepting a one-time download into uv's cache on each machine.
3. Vendor `cytoscape.min.js` 3.35.0 (MIT) in the skill, with its licence under `.agents/licenses/`.
4. Link weights: declarative per-project config (a multiplier per kind, a count transform, a cross-system
   multiplier) plus an optional Python hook file exposing `link_weight(edge)`.

## The work

`.agents/skills/code-graph/` will hold `SKILL.md`, `AGENTS.md`, `scripts/` and `scripts/test-code-graph.py`,
following the `research-claims` pattern. `SKILL.md` gives the procedure:

1. Write the config.
2. Run.
3. Read the gaps.
4. Draw the overview from `findings.json`, marked as hand-drawn.
5. Write the report.

The client specifics become config:

| Today, in the prototype's code | Config entry |
|---|---|
| system list: health URL, hosting project, or HEAD | `[[system]]`: path, host, served-commit source (`health`, `vercel`, `head`, `ref`, `command`) |
| one env variable marks clients of another system | `client_env = { <VARIABLE> = "<system>" }` |
| registry YAML launching loaders | `[[launch_registry]]`: file glob, key path to the command, the launching file |
| Vercel file routes, FastAPI decorators, Next.js app router | route adapters chosen per system |
| a credential script for read-only production access | `[live.postgres]`: a command printing a DSN, always opened read-only |
| vendor table, ignored hosts | built-in table plus per-project additions |
| Code Maat thresholds, bulk cap | `[history]` |

The test builds two small git repositories in a temporary folder, one Python and one TypeScript. They hold a
known import, use, HTTP call, launch, SQL statement and co-change. The test runs the pipeline offline and
asserts each edge, liveness, level nesting and provenance.

## Not in this handoff

- Plugging in an outside extractor, behind the same facts format.
- PyGenStability's robust-scale selection.
- Exporting to satellites, which the scaffold does only when asked.

## Remaining gates

Run `workflow-build` at Standard stakes:

1. The findings table from `.agents/playbooks/plan-research.md`.
2. A plan with `Acceptance:` and `Lenses:` blocks.
3. A hostile review of the plan, sending `.agents/playbooks/hostile-review.md`'s contract verbatim.
4. Build with one writer.
5. QA on the acceptance below.
6. One code reviewer, with `.agents/redden.py` on the new test.
7. `.agents/check-all.sh` for the changed surface.

Acceptance to carry into the plan: the skill, run with the client's config, rebuilds the prototype's graph
exactly. That means 1,043 live nodes and 7,995 links:

| Kind | Links |
|---|---|
| import | 3,520 |
| use | 3,500 |
| db | 435 |
| http | 247 |
| cochange | 245 |
| subprocess | 35 |
| cron | 13 |

Its zoom levels must match too; uses must read 828 → 375 → 187 → 93 → 46 → 23 → 11 → 8.

## Next action

Write the findings table against this tree and the prototype folder, then the plan. No authorization is needed
until satellites are exported.
