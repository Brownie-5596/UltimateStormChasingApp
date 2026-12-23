"""What a pipeline gets and returns. Each pipeline is `data/pipelines/<module>/pipeline.py` with:

    PACKAGE = "roads"                  # release layers-roads, app download folder "roads"
    TITLE = "Roads"
    def build(ctx: BuildContext) -> list[Output]: ...

See data/README.md.
"""
from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable

from .states import State


@dataclass
class BuildContext:
    state: State
    work: Path          # scratch + download cache for this state (safe to delete)
    out: Path           # finished files go here
    data_version: str   # e.g. "2026-12-12"
    options: dict = field(default_factory=dict)  # --set key=value from the command line (e.g. osm=/path/x.osm.pbf)
    log: logging.Logger = field(default_factory=lambda: logging.getLogger("pipeline"))

    def cache(self, name: str) -> Path:
        p = self.work / "cache" / name
        p.parent.mkdir(parents=True, exist_ok=True)
        return p

    def tmp(self, name: str) -> Path:
        p = self.work / "tmp" / name
        p.parent.mkdir(parents=True, exist_ok=True)
        return p


@dataclass
class Output:
    path: Path
    title: str
    kind: str = "vector"            # "vector" (PMTiles) or "json"
    minzoom: int | None = None
    maxzoom: int | None = None
    bounds: list[float] | None = None
    layers: list[str] | None = None
    notes: str | None = None


MINZOOM_KEY = "_minz"      # property holding a feature's first zoom, until tiles.build has used it


class GeoJSONLines:
    """Writes features one per line (what tippecanoe reads fastest), counting them."""

    def __init__(self, path: Path):
        path.parent.mkdir(parents=True, exist_ok=True)
        self.path = path
        self.count = 0
        self._f = open(path, "w")

    def add(self, geometry: dict, properties: dict, *, minzoom: int | None = None, maxzoom: int | None = None,
            fid: int | None = None) -> None:
        feat: dict = {"type": "Feature", "geometry": geometry,
                      "properties": {k: v for k, v in properties.items() if v is not None and v != ""}}
        if fid is not None:
            feat["id"] = fid
        if minzoom is not None:
            # Not tippecanoe's own per-feature "minzoom": version 2.49 (Ubuntu's) then keeps one feature per tile.
            # tiles.build turns this into a filter and takes the property out again.
            feat["properties"][MINZOOM_KEY] = minzoom
        tc = {}
        if maxzoom is not None:
            tc["maxzoom"] = maxzoom
        if tc:
            feat["tippecanoe"] = tc
        self._f.write(json.dumps(feat, separators=(",", ":")) + "\n")
        self.count += 1

    def close(self) -> None:
        self._f.close()

    def __enter__(self) -> "GeoJSONLines":
        return self

    def __exit__(self, *exc) -> None:
        self.close()


def point(lon: float, lat: float) -> dict:
    return {"type": "Point", "coordinates": [round(lon, 6), round(lat, 6)]}


def line(coords: Iterable[tuple[float, float]]) -> dict:
    return {"type": "LineString", "coordinates": [[round(x, 6), round(y, 6)] for x, y in coords]}
