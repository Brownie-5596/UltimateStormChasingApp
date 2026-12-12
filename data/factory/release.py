"""Publishing to the GitHub release `layers-<package>` with the `gh` CLI (works in Actions and on the PC)."""
from __future__ import annotations

import json
import logging
import os
import subprocess
from pathlib import Path

from . import http

log = logging.getLogger("factory")

REPOSITORY = os.environ.get("GITHUB_REPOSITORY", "Brownie-5596/UltimateStormChasingApp")


def tag(package: str) -> str:
    return f"layers-{package}"


def manifest_url(package: str, repo: str = REPOSITORY) -> str:
    return f"https://github.com/{repo}/releases/download/{tag(package)}/manifest.json"


def current_manifest(package: str, repo: str = REPOSITORY) -> dict | None:
    """The published manifest, or None when there is no release yet."""
    try:
        r = http.get(manifest_url(package, repo), tries=2, timeout=60)
    except RuntimeError:
        return None
    try:
        return json.loads(r.content)
    except ValueError:
        return None


def _gh(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["gh", *args, "--repo", REPOSITORY], check=check, capture_output=True, text=True)


def ensure_release(package: str, title: str, notes: str) -> None:
    if _gh("release", "view", tag(package), check=False).returncode == 0:
        _gh("release", "edit", tag(package), "--prerelease", "--title", f"Map layers: {title}", "--notes", notes)
        return
    log.info("Creating release %s", tag(package))
    _gh("release", "create", tag(package), "--prerelease", "--title", f"Map layers: {title}", "--notes", notes)


def upload(package: str, files: list[Path]) -> None:
    """Uploads (replacing) files; the manifest should go last so the app never sees it before its files."""
    for f in files:
        log.info("Uploading %s (%.1f MB)", f.name, f.stat().st_size / 1e6)
        _gh("release", "upload", tag(package), str(f), "--clobber")
