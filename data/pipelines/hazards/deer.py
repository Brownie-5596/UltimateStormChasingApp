"""Where deer are more likely to cross a highway: woods, shelterbelts and river corridors next to the road.

Each half mile of highway gets a level from the land cover around it (landcover.py):
  2  15 % or more of the ground within about 500 feet is woods
  1  5 % or more is woods (a shelterbelt or a creek's trees), or 8 % or more within 1,000 feet is water or wetland
     with at least some trees
  0  neither
The cut-offs come from Iowa's public deer-kill records (Iowa DOT, CC0), 24,702 of them since 2012 on 3,500 miles of
central Iowa highways: compared with level 0, level 1 had about 1.8 times as many a mile and level 2 about 2.2 times
(docs/decisions/2A.md). North Dakota and Nebraska publish no such list, so there this is an estimate carried over.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass

import numpy as np
import shapely
import shapely.ops

from pipelines.roads.geo import Flat

from .landcover import LandCover
from .osm import Extract

log = logging.getLogger("pipeline")

HIGHWAYS = {"motorway", "trunk", "primary", "secondary", "tertiary"}
PIECE_M = 800
STEP_M = 100


@dataclass
class Piece:
    coords: list[tuple[float, float]]
    highway: str
    name: str
    woods: float = 0.0
    water: float = 0.0
    way: int = 0

    @property
    def level(self) -> int:
        return level(self.woods, self.water)


def level(woods: float, water: float) -> int:
    if woods >= 0.15:
        return 2
    return 1 if woods >= 0.05 or (water >= 0.08 and woods >= 0.005) else 0


def pieces(data: Extract, flat: Flat) -> list[Piece]:
    out = []
    for r in data.roads:
        if r.tags["highway"] not in HIGHWAYS:
            continue
        line = shapely.linestrings(flat.line(r.coords))
        n = max(1, round(line.length / PIECE_M))
        for k in range(n):
            part = shapely.ops.substring(line, line.length * k / n, line.length * (k + 1) / n)
            if part.length < 1:
                continue
            out.append(Piece([flat.lonlat(x, y) for x, y in part.coords], r.tags["highway"], r.tags.get("ref") or r.tags.get("name") or "", way=r.id))
    return out


def measure(items: list[Piece], cover: LandCover, flat: Flat) -> None:
    lon, lat, owner = [], [], []
    for i, p in enumerate(items):
        line = shapely.linestrings(flat.line(p.coords))
        n = max(1, round(line.length / STEP_M))
        for k in range(n):
            pt = line.interpolate((k + 0.5) / n, normalized=True)
            x, y = flat.lonlat(pt.x, pt.y)
            lon.append(x)
            lat.append(y)
            owner.append(i)
    if not items:
        return
    got = cover.around(np.array(lon), np.array(lat))
    owner = np.array(owner)
    count = np.bincount(owner, minlength=len(items))
    for key, v in got.items():
        mean = np.bincount(owner, weights=v, minlength=len(items)) / count
        for p, m in zip(items, mean):
            setattr(p, key, float(m))


def zones(items: list[Piece], simplify_m: float, flat: Flat) -> list[Piece]:
    """Pieces with a level, joined when the next one along the same road has the same level."""
    out: list[Piece] = []
    for p in items:
        if p.level == 0:
            continue
        last = out[-1] if out else None
        if last and last.way == p.way and last.level == p.level and last.coords[-1] == p.coords[0]:
            out[-1] = Piece(last.coords + p.coords[1:], p.highway, p.name, max(last.woods, p.woods), max(last.water, p.water), p.way)
        else:
            out.append(p)
    for p in out:
        line = shapely.linestrings(flat.line(p.coords)).simplify(simplify_m)
        p.coords = [flat.lonlat(x, y) for x, y in line.coords]
    return out
