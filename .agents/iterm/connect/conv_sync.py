"""Compare and place Claude conversation files for `move-conversations`.

This file is also the remote half: `move-conversations` sends its source to the
host over `ssh <alias> python3 -`, followed by one `serve(<request JSON>)` line,
and reads one JSON answer. So it is stdlib only, runs on Python 3.9, and only
`slug_of` reads a file beside it (on the Mac, never on the host).

Files compare after normalisation: every occurrence of either projects root
becomes one sentinel, so a transcript whose paths were rewritten for the other
machine compares equal, or as a prefix, instead of as diverged.
"""

from __future__ import annotations

from dataclasses import dataclass
import functools
import hashlib
import importlib.util
import itertools
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import time

SENTINEL = b"\x00__PROJECTS_ROOT__\x00"
CHUNK = 64 * 1024
MERGE_ACCOUNTS = ("personal", "family", "guest")
NOT_MERGED = "server history is not merged; run merge-claude-history first"
UNSAFE_SEGMENT = re.compile(r"[/\x00-\x1f\x7f]")


class SyncError(Exception):
    """A refusal the operator must see: unsafe input, an unmerged host, a bad file."""


@dataclass(frozen=True)
class FileInfo:
    norm_size: int
    norm_sha: str
    mtime_ns: int
    prefix_sha: str | None = None  # sha256 of the first n normalized bytes, when asked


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


def _segment_ok(seg: str) -> bool:
    return bool(seg) and not seg.startswith(".") and not UNSAFE_SEGMENT.search(seg)


def validate_project_rel(rel: object) -> str:
    """A project folder relative to a projects root, as sent by the host."""
    if not isinstance(rel, str) or not all(_segment_ok(p) for p in rel.split("/")):
        raise SyncError(f"unsafe project path from host: {rel!r}")
    return rel


def _named(name: str, suffix: str) -> bool:
    return name.endswith(suffix) and len(name) > len(suffix)


def _rel_kind(parts: list[str]) -> str | None:
    """"transcript" (compared after normalising, may be upgraded), "sidecar" (a
    saved file beside it: copy-only, byte for byte), or None for any other shape."""
    if len(parts) == 1:
        return "transcript" if _named(parts[0], ".jsonl") else None
    if len(parts) != 3 or parts[1] not in ("subagents", "tool-results"):
        return None
    if parts[1] == "subagents" and _named(parts[2], ".jsonl"):
        return "transcript"
    return "sidecar" if parts[1] == "tool-results" or _named(parts[2], ".meta.json") else None


def validate_conv_rel(rel: object) -> str:
    """`<stem>.jsonl`, `<session>/subagents/<stem>.jsonl` or `.meta.json`, or
    `<session>/tool-results/<name>`, as sent by the host."""
    parts = rel.split("/") if isinstance(rel, str) else []
    if not (isinstance(rel, str) and _rel_kind(parts) and all(_segment_ok(p) for p in parts)):
        raise SyncError(f"unsafe conversation path from host: {rel!r}")
    return rel


def is_sidecar(rel: str) -> bool:
    return _rel_kind(rel.split("/")) == "sidecar"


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


def _overlaps(a: bytes, b: bytes) -> bool:
    """Whether an occurrence of `a` and one of `b` (or of `a` itself) can share bytes."""
    if a != b and (a in b or b in a):
        return True
    return any(a.endswith(b[:k]) or b.endswith(a[:k]) for k in range(1, min(len(a), len(b))))


class Roots:
    """The projects roots to normalise, longest first."""

    def __init__(self, roots: list[str]):
        self.roots = sorted({os.fsencode(r) for r in roots if r}, key=len, reverse=True)
        self.hold = max(len(r) for r in self.roots) - 1
        self.pattern = re.compile(b"|".join(re.escape(r) for r in self.roots))
        # Roots that never overlap allow chained C-level replaces; otherwise one
        # longest-first regex pass keeps a shorter root from matching early.
        self.fast = not any(_overlaps(a, b) for a, b in itertools.combinations_with_replacement(self.roots, 2))

    def replace(self, data: bytes) -> bytes:
        if not self.fast:
            return self.pattern.sub(SENTINEL, data)
        for root in self.roots:
            data = data.replace(root, SENTINEL)
        return data

    def split(self, buf: bytes, cut: int) -> tuple[bytes, bytes]:
        """Normalise `buf` up to `cut`, or past it to the end of a root starting before it."""
        if self.fast:
            starts = [(buf.rfind(r, 0, cut - 1 + len(r)), len(r)) for r in self.roots]
            end = max([cut] + [i + n for i, n in starts if i >= 0])
            return self.replace(buf[:end]), buf[end:]
        pos, out = 0, []
        for match in self.pattern.finditer(buf):
            if match.start() >= cut:
                break
            out += [buf[pos:match.start()], SENTINEL]
            pos = match.end()
        end = max(cut, pos)
        out.append(buf[pos:end])
        return b"".join(out), buf[end:]


def normalize_stream(chunks, roots: Roots | None):
    """Yield the normalised bytes of `chunks`; no root is split across two chunks.
    With no roots (a saved file beside a conversation), the bytes pass unchanged."""
    if roots is None:
        yield from chunks
        return
    buf = b""
    for chunk in chunks:
        buf += chunk
        cut = len(buf) - roots.hold
        if cut > 0:
            done, buf = roots.split(buf, cut)
            yield done
    yield roots.replace(buf)


def file_digest(path: Path, rel: str, roots: Roots, prefix_len: int | None = None) -> FileInfo:
    """A transcript's normalised digest, or a saved file's raw one."""
    return normalized_digest(path, None if is_sidecar(rel) else roots, prefix_len)


def bytes_sha(data: bytes, rel: str, roots: Roots) -> str:
    """`file_digest`'s sha for bytes already read, so a check and a write see one read."""
    return hashlib.sha256(b"".join(normalize_stream([data], None if is_sidecar(rel) else roots))).hexdigest()


def normalized_digest(path: Path, roots: Roots | None, prefix_len: int | None = None) -> FileInfo:
    full, head, size = hashlib.sha256(), hashlib.sha256(), 0
    with open(path, "rb") as fh:
        mtime_ns = os.fstat(fh.fileno()).st_mtime_ns
        for piece in normalize_stream(iter(lambda: fh.read(CHUNK), b""), roots):
            if prefix_len is not None and size < prefix_len:
                head.update(piece[: prefix_len - size])
            full.update(piece)
            size += len(piece)
    return FileInfo(size, full.hexdigest(), mtime_ns, head.hexdigest() if prefix_len is not None else None)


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


def discover_projects(root: str) -> list[str]:
    """Every non-hidden, non-symlink folder 1-3 deep, not descending into a checkout."""
    found, stack = [], [(Path(root), "", 0)] if os.path.isdir(root) else []
    while stack:
        folder, prefix, depth = stack.pop()
        with os.scandir(folder) as entries:
            for entry in entries:
                if entry.name.startswith(".") or not entry.is_dir(follow_symlinks=False):
                    continue
                rel = prefix + entry.name
                found.append(rel)
                if depth < 2 and not os.path.lexists(os.path.join(entry.path, ".git")):
                    stack.append((Path(entry.path), rel + "/", depth + 1))
    return sorted(found)


def _files(folder: Path, prefix: str) -> dict[str, str]:
    """Regular non-symlink files directly in `folder` whose rel has a moved shape."""
    found = {}
    if folder.is_dir() and not folder.is_symlink():
        with os.scandir(folder) as entries:
            for entry in entries:
                rel = prefix + entry.name
                if _segment_ok(entry.name) and _rel_kind(rel.split("/")) and entry.is_file(follow_symlinks=False):
                    found[rel] = entry.path
    return found


def scan_project_dir(folder: Path) -> dict[str, str]:
    """`<session>.jsonl`, and `<session>/subagents/` and `<session>/tool-results/`
    files: rel -> path."""
    found = _files(folder, "")
    if folder.is_dir() and not folder.is_symlink():
        for session in sorted(p for p in folder.iterdir() if _segment_ok(p.name) and p.is_dir() and not p.is_symlink()):
            for kind in ("subagents", "tool-results"):
                found.update(_files(session / kind, f"{session.name}/{kind}/"))
    return found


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


def _temp_beside(dst: Path, data: bytes, mtime_ns: int) -> str:
    fd, tmp = tempfile.mkstemp(dir=dst.parent, prefix=f".{dst.name}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
            fh.flush()
            os.fsync(fh.fileno())  # on disk before a link or rename makes it visible
        os.utime(tmp, ns=(mtime_ns, mtime_ns))
    except BaseException:
        os.unlink(tmp)
        raise
    return tmp


def atomic_write_bytes(dst: Path, data: bytes, mtime_ns: int) -> None:
    os.replace(_temp_beside(dst, data, mtime_ns), dst)


def exclusive_write_bytes(dst: Path, data: bytes, mtime_ns: int) -> None:
    """Place a new file; FileExistsError when one appeared at `dst` meanwhile."""
    tmp = _temp_beside(dst, data, mtime_ns)
    try:
        os.link(tmp, dst)
    finally:
        os.unlink(tmp)


def backup_file(src: Path, backup_root: Path, rel: str) -> Path:
    """Copy `src` to `<backup_root>/<YYYYMMDD>[-N]/<rel>`, never over an earlier backup."""
    day, n = time.strftime("%Y%m%d"), 1
    dst = backup_root / day / rel
    while os.path.lexists(dst):
        n += 1
        dst = backup_root / f"{day}-{n}" / rel
    umask = os.umask(0o077)  # every folder makedirs creates here is 0700, not just the last
    try:
        os.makedirs(dst.parent, exist_ok=True)
    finally:
        os.umask(umask)
    os.chmod(backup_root, 0o700)
    exclusive_write_bytes(dst, src.read_bytes(), os.stat(src).st_mtime_ns)
    return dst


def check_merged(home: str) -> None:
    work = Path(home, ".claude-work", "projects")
    if work.is_symlink() or not work.is_dir():
        raise SyncError(NOT_MERGED)
    for account in MERGE_ACCOUNTS:
        other = Path(home, f".claude-{account}", "projects")
        if os.path.lexists(other) and not (other.is_symlink() and os.path.realpath(other) == os.path.realpath(work)):
            raise SyncError(f"{NOT_MERGED} ({other} is not a link to {work})")


def _op_discover(req: dict) -> dict:
    check_merged(req["home"])
    return {"projects": discover_projects(req["projects_root"])}


def _op_inventory(req: dict) -> dict:
    roots, answer = Roots(req["roots"]), {}
    for project, slug in req["dirs"].items():
        infos = {rel: file_digest(Path(path), rel, roots) for rel, path in scan_project_dir(Path(req["claude"], slug)).items()}
        answer[project] = {rel: [i.norm_size, i.norm_sha, i.mtime_ns] for rel, i in infos.items()}
    return answer


def _op_prefix(req: dict) -> list:
    roots = Roots(req["roots"])
    return [normalized_digest(Path(req["claude"], slug, rel), roots, n).prefix_sha for slug, rel, n in req["items"]]


def _op_verify_to(req: dict) -> dict:
    """Keep copy targets still absent and upgrade targets still unchanged; back those up."""
    roots, ok, conflicts = Roots(req["roots"]), [], []
    for slug, rel in req["copies"]:
        (conflicts if os.path.lexists(Path(req["claude"], slug, rel)) else ok).append([slug, rel])
    for slug, rel, sha in req["upgrades"]:
        path = Path(req["claude"], slug, rel)
        if path.is_file() and not path.is_symlink() and normalized_digest(path, roots).norm_sha == sha:
            backup_file(path, Path(req["backup_root"]), f"{slug}/{rel}")
            ok.append([slug, rel])
        else:
            conflicts.append([slug, rel])
    return {"ok": ok, "conflicts": conflicts}


def _op_confirm(req: dict) -> list:
    """The raw sha256 now at each target, or None, so a skipped copy is not reported as copied."""
    paths = [Path(req["claude"], slug, rel) for slug, rel in req["files"]]
    return [normalized_digest(p, None).norm_sha if p.is_file() and not p.is_symlink() else None for p in paths]


def remote_program(request: dict) -> bytes:
    return Path(__file__).read_bytes() + f"\nserve({json.dumps(request)!r})\n".encode()


def serve(request_text: str) -> None:
    """The remote entry point: one request in, one JSON answer on stdout."""
    req = json.loads(request_text)
    ops = {"discover": _op_discover, "inventory": _op_inventory, "prefix": _op_prefix, "verify_to": _op_verify_to,
           "confirm": _op_confirm}
    try:
        answer = ops[req["op"]](req)
    except (SyncError, OSError) as err:
        print(f"move-conversations (remote): {err}", file=sys.stderr)
        sys.exit(1)
    json.dump(answer, sys.stdout)
