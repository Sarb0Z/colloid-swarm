"""The Mac-only half of `move-conversations`: classify, rewrite and validate.

The half that also runs on the host, and so is sent to it, is `conv_remote.py`;
`remote_program` builds that request.
"""

from __future__ import annotations

from dataclasses import dataclass
import functools
import importlib.util
import json
from pathlib import Path
import re

from conv_remote import FileInfo, SyncError, is_sidecar, rel_kind, segment_ok


@dataclass(frozen=True)
class Item:
    """One conversation file of a shared project, as each side has it."""
    project: str
    slugs: tuple  # (Mac transcript folder, host transcript folder)
    rel: str
    local: FileInfo | None
    remote: FileInfo | None


@dataclass(frozen=True)
class ClassifyContext:
    mode: str  # "to" (Mac to host), "from" (host to Mac) or "both"
    live_ids: frozenset


def validate_project_rel(rel: object) -> str:
    """A project folder relative to a projects root, as sent by the host."""
    if not isinstance(rel, str) or not all(segment_ok(p) for p in rel.split("/")):
        raise SyncError(f"unsafe project path from host: {rel!r}")
    return rel


def validate_conv_rel(rel: object) -> str:
    """`<stem>.jsonl`, `<session>/subagents/<stem>.jsonl` or `.meta.json`, or
    `<session>/tool-results/<name>`, as sent by the host."""
    parts = rel.split("/") if isinstance(rel, str) else []
    if not (isinstance(rel, str) and rel_kind(parts) and all(segment_ok(p) for p in parts)):
        raise SyncError(f"unsafe conversation path from host: {rel!r}")
    return rel


def session_of(rel: str) -> str:
    parts = rel.split("/")
    return parts[0] if len(parts) == 3 else parts[0][: -len(".jsonl")]


@functools.lru_cache(maxsize=1)
def _worktree_sessions():
    source = Path(__file__).resolve().parents[2] / "hooks" / "lib" / "worktree-sessions.py"
    spec = importlib.util.spec_from_file_location("worktree_sessions", source)
    if spec is None or spec.loader is None:
        raise SyncError(f"cannot load Claude Code's folder rule from {source}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def slug_of(path: str) -> str:
    """Claude Code's transcript folder name for `path`; ValueError past SLUG_LIMIT."""
    return _worktree_sessions().slug(path)


def _json_path(path: str) -> bytes:
    return json.dumps(path, ensure_ascii=False)[1:-1].encode("utf-8", "surrogateescape")


def rewrite_cwd_bytes(data: bytes, src_dir: str, dst_dir: str) -> bytes:
    """Point every `"cwd"` at or under `src_dir` to `dst_dir`; nothing else changes."""
    pattern = re.compile(rb'("cwd"\s*:\s*")' + re.escape(_json_path(src_dir)) + rb'(?=["/])')
    target = _json_path(dst_dir)
    return pattern.sub(lambda m: m.group(1) + target, data)


def carry_bytes(data: bytes, rel: str, src_dir: str, dst_dir: str) -> bytes:
    """What the receiver gets: a transcript with its cwd re-pointed, a saved file as it is."""
    return data if is_sidecar(rel) else rewrite_cwd_bytes(data, src_dir, dst_dir)


def answer_of(raw: bytes, source: str, shape: str, fits):
    """A host's or dev-sessions' JSON answer, refused unless `fits` holds for it."""
    try:
        data = json.loads(raw)
    except ValueError as err:
        raise SyncError(f"bad answer from {source}: not JSON ({err})") from err
    if not fits(data):
        raise SyncError(f"bad answer from {source}: expected {shape}")
    return data


def file_info(value: object, source: str) -> FileInfo:
    """A host's `[size, sha256, mtime_ns]` inventory entry, checked."""
    if not (isinstance(value, list) and [type(v) for v in value] == [int, str, int]):
        raise SyncError(f"bad answer from {source}: file entry {value!r}")
    return FileInfo(*value)


def _ahead(local: FileInfo, remote: FileInfo) -> str | None:
    if local.norm_size > remote.norm_size and local.prefix_sha == remote.norm_sha:
        return "to"
    if remote.norm_size > local.norm_size and remote.prefix_sha == local.norm_sha:
        return "from"
    return None


def classify_pair(rel: str, local: FileInfo | None, remote: FileInfo | None,
                  ctx: ClassifyContext) -> tuple[str, str | None]:
    """(action, direction): direction "to" is Mac to host, "from" host to Mac."""
    if session_of(rel) in ctx.live_ids:
        return "skipped-live", None
    if local is None or remote is None:
        direction = "to" if remote is None else "from"
        return ("copied", direction) if ctx.mode in ("both", direction) else ("absent", None)
    if local.norm_sha == remote.norm_sha:
        return "equal", None
    ahead = None if is_sidecar(rel) else _ahead(local, remote)
    if ahead is None:
        return "diverged", None
    if ctx.mode in ("both", ahead):
        return "upgraded", ahead
    return "skipped-receiver-ahead", None


def remote_program(request: dict) -> bytes:
    """The host's program: `conv_remote.py` and one `serve` call, nothing of this file."""
    source = Path(__file__).with_name("conv_remote.py").read_bytes()
    return source + f"\nserve({json.dumps(request)!r})\n".encode()
