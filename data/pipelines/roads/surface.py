"""The unpaved-roads lookup the app downloads next to the tiles: `roads-<st>-surface.json`.

The app's surface detection (the iPad's motion while driving) compares what it feels with this file: a smooth
ride on a road listed here as gravel, or a rough ride on a road not listed, becomes a suggested correction.
It holds every road that isn't known to be paved (gravel, dirt, trail, minimum maintenance, and rural roads of
unknown surface), simplified to about 15 m, so straight section-line roads cost two points a mile.

{"format": "ultimate-chase-roads-surface", "version": 1, "state": "ND", "dataVersion": "2026-12-12",
 "classes": ["paved", "gravel", …], "count": lines,
 "cls": [class index per line], "n": [points per line],
 "lat": [Δ int 1e-5 °], "lon": [Δ int 1e-5 °]}      every line's points in turn, each value minus the one before
"""
from __future__ import annotations

import json
from pathlib import Path

from shapely.geometry import LineString

from . import classify as C

FORMAT = "ultimate-chase-roads-surface"
VERSION = 1
# Unknown-surface roads in towns are nearly always paved: leave them out (only rural road types).
RURAL_UNKNOWN = {"unclassified", "track", "tertiary", "tertiary_link", "secondary", "secondary_link", "road"}
# ~15 m in degrees of latitude.
TOLERANCE_DEG = 0.000135


def wanted(cls: str, highway: str) -> bool:
    if cls == C.PAVED:
        return False
    if cls == C.UNKNOWN:
        return highway in RURAL_UNKNOWN
    return True


def encode(edges, state: str, data_version: str) -> dict:
    """`edges`: objects with `.cls`, `.hw` and `.coords` ([(lon, lat), …])."""
    cls_idx, counts, lat, lon = [], [], [], []
    plat = plon = 0
    for e in sorted(edges, key=lambda e: (round(e.coords[0][1], 3), round(e.coords[0][0], 3))):
        if not wanted(e.cls, e.hw) or len(e.coords) < 2:
            continue
        coords = list(LineString(e.coords).simplify(TOLERANCE_DEG, preserve_topology=False).coords)
        pts = []
        for x, y in coords:
            p = (round(y * 1e5), round(x * 1e5))
            if not pts or pts[-1] != p:
                pts.append(p)
        if len(pts) < 2:
            continue
        cls_idx.append(C.CLASSES.index(e.cls))
        counts.append(len(pts))
        for ilat, ilon in pts:
            lat.append(ilat - plat)
            lon.append(ilon - plon)
            plat, plon = ilat, ilon
    return {"format": FORMAT, "version": VERSION, "state": state, "dataVersion": data_version,
            "classes": C.CLASSES, "count": len(counts), "cls": cls_idx, "n": counts, "lat": lat, "lon": lon}


def decode(d: dict) -> list[tuple[str, list[tuple[float, float]]]]:
    """Back to [(class, [(lon, lat), …])] (for tests)."""
    out = []
    i = 0
    alat = alon = 0
    for c, n in zip(d["cls"], d["n"]):
        pts = []
        for _ in range(n):
            alat += d["lat"][i]
            alon += d["lon"][i]
            pts.append((alon / 1e5, alat / 1e5))
            i += 1
        out.append((d["classes"][c], pts))
    return out


def write(path: Path, edges, state: str, data_version: str) -> dict:
    d = encode(edges, state, data_version)
    path.write_text(json.dumps(d, separators=(",", ":")))
    return d
