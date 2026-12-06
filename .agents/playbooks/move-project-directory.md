# Moving a project directory

Claude Code, Codex, and Kimi key session history by absolute path, so moving a
directory without updating their stores breaks `--resume` and history search.
Back up each store first and rewrite path-valued metadata only, leaving
conversation prose and other projects' transcripts untouched.

| Host | Store | What is keyed by path |
| --- | --- | --- |
| Claude Code | `~/.claude/projects/` (or `CLAUDE_CONFIG_DIR`) | Directory name replaces `/` with `-`. Rename it and any subdirectory session dirs (`…-apps-web`), then update `cwd` in its `*.jsonl` files. |
| Codex | `~/.codex/` | `sessions/YYYY/MM/DD/rollout-*.jsonl` (`payload.cwd`), `config.toml` (`[projects."<path>"]` and `[hooks.state."<path>/.codex/hooks.json:…"]`), and `.codex-global-state.json` / `.bak` (`local-projects.<uuid>.rootPaths[]`). `session_index.jsonl` needs no edit. |
| Kimi | `~/.kimi-code/` | `sessions/wd_<name>_<hash>/`, `workspaces.json`, and `session_index.jsonl` (`root` / `workDir`). Repoint via Kimi CLI, since the directory hash cannot be recomputed by hand. |

Verify zero old-prefix `cwd` values remain in migrated transcripts and parse
`config.toml` with `tomllib`.

Delete `.venv` and rerun `uv sync`: console-script shebangs hardcode the old
path even though `bin/python` still resolves its external interpreter symlink.
