"""Where a road may go through water instead of over it.

No state publishes a list of low-water crossings, so there are two kinds:
  ford       mapped as a ford or low-water crossing in OpenStreetMap
  possible   a local road, not known to be paved, that meets a stream where neither OpenStreetMap nor the National
             Bridge Inventory has a bridge. Many of these really are culverts nobody mapped, so the app always says
             "possible".
"""
from __future__ import annotations

import logging

import numpy as np
import shapely

from pipelines.roads import classify as C
from pipelines.roads.geo import Flat

from .osm import NO, Extract, is_ford

log = logging.getLogger("pipeline")

LOCAL = {"unclassified", "residential", "track", "road", "tertiary"}
BRIDGE_M = 75           # a listed bridge this close means the crossing has one (inventory positions are rough)
MERGE_M = 40


HIGHWAYS = {"motorway", "trunk", "primary", "secondary", "tertiary"}


def road_name(tags: dict) -> str:
    return tags.get("name") or tags.get("ref") or ""


def bridge_near(x: np.ndarray, y: np.ndarray, bridges: np.ndarray) -> np.ndarray:
    """Which points have a bridge within BRIDGE_M (`bridges`: flat x, y rows)."""
    if not len(bridges) or not len(x):
        return np.zeros(len(x), bool)
    tree = shapely.STRtree(shapely.points(bridges))
    hit = tree.query(shapely.points(x, y), predicate="dwithin", distance=BRIDGE_M)
    out = np.zeros(len(x), bool)
    out[hit[0]] = True
    return out


def bearing(line, x: float, y: float) -> int:
    """Which way a road runs at a point, 0 to 179 degrees from north."""
    d = line.project(shapely.Point(x, y))
    a, b = line.interpolate(max(0, d - 40)), line.interpolate(min(line.length, d + 40))
    return round(np.degrees(np.arctan2(b.x - a.x, b.y - a.y))) % 180


def paved_highways(data: Extract, flat: Flat, simplify_m: float = 15) -> list[tuple[bool, list]]:
    """(freeway, coords) of every paved highway, so the app can tell you're on one."""
    out = []
    for r in data.roads:
        hw = r.tags["highway"]
        # Ramps too: from one, the line straight ahead points at anything.
        if hw.removesuffix("_link") not in HIGHWAYS or C.osm_surface(r.tags)[0] != C.PAVED:
            continue
        line = shapely.linestrings(flat.line(r.coords)).simplify(simplify_m)
        out.append((hw == "motorway", [flat.lonlat(x, y) for x, y in line.coords]))
    return out


def build(data: Extract, bridges: list[tuple[float, float]], flat: Flat) -> list[dict]:
    """`bridges`: (lon, lat) of every bridge and listed culvert over water."""
    out: list[dict] = []

    def add(x, y, kind, road, line, stream=None):
        lon, lat = flat.lonlat(x, y)
        cls = C.osm_surface(road.tags)[0]
        out.append({"x": x, "y": y, "lon": lon, "lat": lat, "kind": kind, "cls": cls, "road": road_name(road.tags),
                    "stream": stream.name if stream else "", "dry": 1 if stream and stream.intermittent else 0, "bear": bearing(line, x, y)})

    streams = [shapely.linestrings(flat.line(s.coords)) for s in data.streams]
    tree = shapely.STRtree(streams)

    # Fords first: a "possible" one at the same place is dropped below.
    for r in data.roads:
        line = shapely.linestrings(flat.line(r.coords))
        spots = [flat.line([c])[0] for c in r.ford_at]
        if not spots and is_ford(r.tags):
            m = line.interpolate(0.5, normalized=True)
            spots = [(m.x, m.y)]
        for x, y in spots:
            near = tree.query(shapely.points(x, y), predicate="dwithin", distance=60)
            named = sorted((int(i) for i in near), key=lambda i: data.streams[i].name == "")
            add(x, y, "ford", r, line, data.streams[named[0]] if named else None)

    local = [r for r in data.roads if r.tags["highway"] in LOCAL and C.osm_surface(r.tags)[0] != C.PAVED
             and not is_ford(r.tags) and r.tags.get("bridge", "no") in NO and r.tags.get("tunnel", "no") in NO]
    lines = [shapely.linestrings(flat.line(r.coords)) for r in local]
    found = []
    pairs = tree.query(np.array(lines, dtype=object), predicate="intersects") if lines else np.zeros((2, 0), int)
    for a, b in pairs.T:
        meet = shapely.intersection(lines[a], streams[b])
        for p in shapely.get_parts(meet):
            c = p.centroid
            found.append((c.x, c.y, int(a), int(b)))
    if found:
        x, y = np.array([f[0] for f in found]), np.array([f[1] for f in found])
        flat_bridges = np.array(flat.line(bridges)) if bridges else np.zeros((0, 2))
        covered = bridge_near(x, y, flat_bridges)
        # The next piece of the same road may be a bridge that ends right at the stream's line.
        spans = [shapely.linestrings(flat.line(r.coords)) for r in data.roads if r.tags.get("bridge", "no") not in NO and not is_ford(r.tags)]
        if spans:
            hit = shapely.STRtree(spans).query(shapely.points(x, y), predicate="dwithin", distance=25)
            covered[hit[0]] = True
        for i, (px, py, a, b) in enumerate(found):
            if not covered[i]:
                add(px, py, "possible", local[a], lines[a], data.streams[b])
    return merge(out)


def merge(rows: list[dict]) -> list[dict]:
    """One per place: a stream that wiggles over the road, or a ford also found by the search."""
    if not rows:
        return []
    order = sorted(rows, key=lambda r: (r["kind"] != "ford", r["stream"] == "", r["road"] == ""))
    pts = shapely.points([(r["x"], r["y"]) for r in order])
    tree = shapely.STRtree(pts)
    near: dict[int, list[int]] = {}
    for a, b in tree.query(pts, predicate="dwithin", distance=MERGE_M).T:
        near.setdefault(int(a), []).append(int(b))
    gone, keep = set(), []
    for i, r in enumerate(order):
        if i in gone:
            continue
        keep.append(r)
        gone.update(near.get(i, []))
    keep.sort(key=lambda r: (round(r["lat"], 4), r["lon"]))
    return keep
