"""The product repository's audit folder: kept out of git, its keys file, and the project profile.

collect.py and gsc.py load this by path. Every write stays inside <repo>/seo-audit/ and the
repository's own .git/info/exclude.
"""
import json
import os
import re
import subprocess
from pathlib import Path

KEY_NAMES = ("PSI_API_KEY", "CRUX_API_KEY", "BING_WEBMASTER_API_KEY", "POSTHOG_PERSONAL_API_KEY",
             "POSTHOG_PROJECT_ID", "POSTHOG_HOST", "GSC_SERVICE_ACCOUNT_JSON")
PROFILES = ("docs/discoverability-profile.md", "seo-audit/profile.draft.md")
PROFILE_BLOCK = re.compile(r"```json site-audit\s*\n(.*?)\n```", re.S)


def git(repo, *args):
    """git's trimmed stdout, or None when it failed (no repository there)."""
    done = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    return done.stdout.strip() if done.returncode == 0 else None


def prepare(repo):
    """Keep seo-audit/ in .git/info/exclude and create seo-audit/.env (mode 0600) when absent.

    Returns the keys the file holds; a commented line or an empty value is no key."""
    exclude = git(repo, "rev-parse", "--git-path", "info/exclude")
    if exclude:
        path = Path(exclude) if os.path.isabs(exclude) else repo / exclude
        path.parent.mkdir(parents=True, exist_ok=True)
        text = path.read_text() if path.exists() else ""
        if "/seo-audit/" not in text.split():
            path.write_text(text + ("\n" if text and not text.endswith("\n") else "") + "/seo-audit/\n")
    env_file = repo / "seo-audit" / ".env"
    env_file.parent.mkdir(exist_ok=True)
    if not env_file.exists():
        fd = os.open(str(env_file), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as handle:
            handle.write("# Keys for site audits; this folder stays out of git. One NAME=value a line.\n")
            handle.write("".join("# %s=\n" % name for name in KEY_NAMES))
    keys = {}
    for line in env_file.read_text().splitlines():
        name, sep, value = line.strip().partition("=")
        if sep and name in KEY_NAMES and value.strip():
            keys[name] = value.strip().strip('"').strip("'")
    return keys


def read_profile(repo):
    """(the profile's path, its `json site-audit` block as a dict) from the approved profile or the
    draft; (None, {}) with neither, and {} for a profile with no block."""
    for rel in PROFILES:
        path = repo / rel
        if path.exists():
            block = PROFILE_BLOCK.search(path.read_text())
            if not block:
                return rel, {}
            data = json.loads(block.group(1))
            if not isinstance(data, dict):
                raise ValueError("%s: the json site-audit block is not an object" % rel)
            return rel, data
    return None, {}


def settings_for(profile):
    """The run's settings.json, which the engine reads beside its crawl file."""
    keep = {k: profile[k] for k in ("banned", "verify", "brand", "trailingSlash") if k in profile}
    checks = profile.get("checks") if isinstance(profile.get("checks"), dict) else {}
    return {"profile": keep, "checks": checks, "outsideChecks": True}
