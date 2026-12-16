"""Read the dev-host registry, `~/.config/dev-hosts.json`.

The registry is a JSON array of `{"name", "ssh", "home"}` objects; the first
entry is the default host. `dev-sessions`, `exchange-setup`, `put` and
`move-conversations` share this one reader and map `HostRegistryError` to their
own error type. Not linked into `~/.local/bin`: each tool puts its own resolved
folder on `sys.path`, so a symlinked run imports it under `PYTHONSAFEPATH=1`.
"""

from __future__ import annotations

from dataclasses import dataclass
import json
from pathlib import Path
import re
from typing import Any

HOST_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*$")


class HostRegistryError(Exception):
    """The registry is missing, unreadable, malformed, or names no such host."""


@dataclass(frozen=True)
class HostEntry:
    name: str
    ssh: str
    home: str


def load_hosts(
    path: Path,
    *,
    allow_missing: bool = False,
    allow_empty: bool = False,
    reject_local: bool = False,
) -> list[HostEntry]:
    """Every host in the registry at `path`, validated.

    `allow_missing` reads a missing file as no hosts; `allow_empty` accepts
    `[]`; `reject_local` refuses a host named `local`, which `dev-sessions`
    reserves for this machine.
    """
    if not path.is_file():
        if allow_missing and not path.exists():
            return []
        raise HostRegistryError(f"host registry not found: {path}")
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as err:
        raise HostRegistryError(f"cannot read host registry {path}: {err}") from err
    if not isinstance(raw, list) or not (raw or allow_empty):
        raise HostRegistryError(f"host registry {path} must be a non-empty JSON array")
    hosts = [_parse_entry(item, path) for item in raw]
    if reject_local and any(host.name == "local" for host in hosts):
        raise HostRegistryError(f"host name 'local' is reserved for this machine in {path}")
    return hosts


def _parse_entry(item: Any, path: Path) -> HostEntry:
    if not isinstance(item, dict):
        raise HostRegistryError(f"invalid entry in {path}: expected JSON object")
    name, ssh, home = item.get("name"), item.get("ssh"), item.get("home")
    if not (isinstance(name, str) and isinstance(ssh, str) and isinstance(home, str) and name and ssh and home):
        raise HostRegistryError(f"host entry in {path} must have non-empty name, ssh, and home")
    if not HOST_NAME_RE.fullmatch(name):
        raise HostRegistryError(f"invalid host name {name!r} in {path}")
    # The alias reaches ssh and rsync argv; a leading dash would read as an
    # option, and whitespace or a colon would split it into a host and a path.
    if ssh.startswith("-") or ":" in ssh or any(ch.isspace() for ch in ssh):
        raise HostRegistryError(f"invalid ssh alias {ssh!r} for host {name!r} in {path}")
    if not home.startswith("/"):
        raise HostRegistryError(f"home for host {name!r} in {path} must be an absolute path")
    return HostEntry(name=name, ssh=ssh, home=home)


def select_host(hosts: list[HostEntry], name: str | None) -> HostEntry:
    """The host called `name`, or the first host when `name` is None."""
    if not hosts:
        raise HostRegistryError("the host registry lists no hosts")
    if name is None:
        return hosts[0]
    for entry in hosts:
        if entry.name == name:
            return entry
    known = " ".join(entry.name for entry in hosts)
    raise HostRegistryError(f"unknown host {name!r}; known hosts: {known}")
