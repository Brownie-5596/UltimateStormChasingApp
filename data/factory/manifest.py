"""`manifest.json` of a `layers-<package>` release (format read by the app's download manager, spec 01).

{"format": "ultimate-chase-layers", "version": 1, "package": "roads", "title": "Roads",
 "built": "2026-12-01T06:00:00Z", "dataVersion": "2026-12-01",
 "files": [{"name": "roads-nd.pmtiles", "region": "ND", "states": ["ND"], "title": "North Dakota roads",
            "bytes": 48213990, "sha256": "…", "kind": "vector", "minzoom": 5, "maxzoom": 14,
            "bounds": [-104.05, 45.93, -96.55, 49.0], "version": "2026-12-01"}]}
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path

FORMAT = "ultimate-chase-layers"
VERSION = 1
# GitHub refuses release files of 2 GiB or more.
MAX_BYTES = 2 * 1024 ** 3 - 1


@dataclass
class FileEntry:
    name: str
    region: str
    bytes: int
    sha256: str
    title: str = ""
    states: list[str] = field(default_factory=list)
    kind: str = "vector"
    minzoom: int | None = None
    maxzoom: int | None = None
    bounds: list[float] | None = None
    version: str | None = None
    # Extra facts shown to people reading the manifest (ignored by the app).
    layers: list[str] | None = None
    notes: str | None = None

    def to_json(self) -> dict:
        return {k: v for k, v in asdict(self).items() if v not in (None, "", [])}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def entry_for(path: Path, region: str, *, title: str, kind: str = "vector", minzoom: int | None = None,
              maxzoom: int | None = None, bounds: list[float] | None = None, version: str | None = None,
              layers: list[str] | None = None, notes: str | None = None) -> FileEntry:
    size = path.stat().st_size
    if size > MAX_BYTES:
        raise ValueError(f"{path.name} is {size} bytes; GitHub release files must be under 2 GiB")
    return FileEntry(name=path.name, region=region.upper(), states=[region.upper()], bytes=size, sha256=sha256(path),
                     title=title, kind=kind, minzoom=minzoom, maxzoom=maxzoom,
                     bounds=[round(b, 4) for b in bounds] if bounds else None, version=version, layers=layers, notes=notes)


def now_iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def merge(existing: dict | None, package: str, title: str, new_files: list[FileEntry], *, data_version: str,
          built: str | None = None) -> dict:
    """The new manifest: the existing one's files, with the rebuilt ones replaced (states not rebuilt are kept)."""
    files: dict[str, dict] = {}
    if existing and existing.get("format") == FORMAT and existing.get("package") == package:
        for f in existing.get("files", []):
            files[f["name"]] = f
    for e in new_files:
        files[e.name] = e.to_json()
    return {
        "format": FORMAT, "version": VERSION, "package": package, "title": title,
        "built": built or now_iso(), "dataVersion": data_version,
        "files": sorted(files.values(), key=lambda f: (f.get("region", ""), f["name"])),
    }


def validate(m: dict) -> list[str]:
    """Problems that would make the app refuse or mis-handle the manifest."""
    problems = []
    if m.get("format") != FORMAT:
        problems.append("format must be ultimate-chase-layers")
    if m.get("version") != VERSION:
        problems.append("version must be 1")
    for f in m.get("files", []):
        name = f.get("name", "")
        if "/" in name or name.startswith(".") or not name.endswith((".pmtiles", ".json", ".geojson")):
            problems.append(f"bad file name {name!r} (the app only keeps .pmtiles, .json and .geojson)")
        if not f.get("region"):
            problems.append(f"{name}: no region")
        if not isinstance(f.get("bytes"), int) or f["bytes"] <= 0:
            problems.append(f"{name}: bad size")
        if len(f.get("sha256", "")) != 64:
            problems.append(f"{name}: bad sha256")
    return problems


def write(m: dict, path: Path) -> None:
    path.write_text(json.dumps(m, indent=1, sort_keys=True) + "\n")
