"""The viewpoint finder: hilltops and rises along roads, and how far you can see from each in 16 directions.

For each spot, rays go out to 25 miles in 48 directions over the ground and the trees, with the earth's curve and normal
refraction, from 2 m above the road (eye height standing by the truck). A direction's number is:
- the distance to the first thing that sticks up more than 1° above level (a treeline, a hill), if there is one; else
- the farthest ground you can see.
The middle of three rays per direction is used, so one tree doesn't decide it."""
from __future__ import annotations

import logging
from collections import defaultdict

import numpy as np

from pipelines.roads.geo import R, bearing, meters, point_at

from .terrain import N, NODATA, Terrain

log = logging.getLogger("pipeline")

EYE_M = 2.0
SPACING_M = 200
RISE_M = 8.0                   # at least this far above the average ground within 2 km
MAX_MI = 25
BLOCK = np.tan(np.radians(1.0))
REFRACTION = 0.13
DIST = np.concatenate([np.arange(45, 1000, 30), np.arange(1000, 5000, 100), np.arange(5000, 40_250, 250)]).astype(np.float32)
AZ = np.arange(48) * 7.5       # rays; direction k (22.5° steps) uses rays 3k-1, 3k, 3k+1
MI = 1609.344


def mean_ground(t: Terrain, radius_m: float = 2000, shrink: int = 4) -> tuple[np.ndarray, int]:
    """Average ground height (m) within a box of ±radius, on a grid `shrink` times coarser."""
    h, w = (t.ground.shape[0] // shrink) * shrink, (t.ground.shape[1] // shrink) * shrink
    g = t.ground[:h, :w]
    ok = g != NODATA
    f = lambda a: a.reshape(h // shrink, shrink, w // shrink, shrink).sum((1, 3), dtype=np.float32)  # noqa: E731
    total, count = f(np.where(ok, g, 0)) / 10, f(ok)
    lat = t.north - h / 2 / N
    ry = max(1, round(radius_m / (110_574 / N * shrink)))
    rx = max(1, round(radius_m / (111_320 * np.cos(np.radians(lat)) / N * shrink)))

    def box(a, r, axis):
        c = np.cumsum(np.insert(a.astype(np.float64), 0, 0, axis=axis), axis=axis)
        n = a.shape[axis]
        hi, lo = np.minimum(np.arange(n) + r + 1, n), np.maximum(np.arange(n) - r, 0)
        return np.take(c, hi, axis) - np.take(c, lo, axis)
    s, c = box(box(total, ry, 0), rx, 1), box(box(count, ry, 0), rx, 1)
    return (s / np.maximum(c, 1)).astype(np.float32), shrink


def candidates(edges, t: Terrain, state_box) -> list[dict]:
    """Points every 200 m along roads you can stop on that stand above their surroundings; the best four per 5 km square."""
    lon, lat, who = [], [], []
    for k, e in enumerate(edges):
        n = max(1, int(e.length // SPACING_M))
        for i in range(n):
            o, a = point_at(e.coords, e.length * (i + 0.5) / n)
            lon.append(o)
            lat.append(a)
            who.append(k)
    if not lon:
        return []
    lon, lat, who = np.array(lon), np.array(lat), np.array(who)
    w, s, e_, n_ = state_box
    keep = (lon >= w) & (lon <= e_) & (lat >= s) & (lat <= n_)
    lon, lat, who = lon[keep], lat[keep], who[keep]
    mean, sh = mean_ground(t)
    i, j = t.index(lon, lat)
    g = t.ground[i, j]
    rise = g / 10 - mean[np.minimum(i // sh, mean.shape[0] - 1), np.minimum(j // sh, mean.shape[1] - 1)]
    ok = (g != NODATA) & (rise >= RISE_M) & (t.cover[i, j] < 102)          # not in the woods (40 %)
    lon, lat, who, rise = lon[ok], lat[ok], who[ok], rise[ok]
    order = np.argsort(-rise)
    taken: dict[tuple, list] = defaultdict(list)
    out = []
    for m in order:
        c = (int(lon[m] // 0.0625), int(lat[m] // 0.045))
        p = (float(lon[m]), float(lat[m]))
        if len(taken[c]) >= 4 or any(meters(p, q) < 700 for q in taken[c]):
            continue
        taken[c].append(p)
        out.append({"lon": p[0], "lat": p[1], "rise": float(rise[m]), "edge": edges[int(who[m])]})
    log.info("Viewpoints: %d road points checked, %d on a rise, %d kept for the view check", len(keep), int(ok.sum()), len(out))
    return out


def look(t: Terrain, lon, lat, chunk: int = 400) -> np.ndarray:
    """Miles you can see from each point in 16 directions (N, NNE, NE, …), 0…25."""
    lon, lat = np.asarray(lon, float), np.asarray(lat, float)
    out = np.zeros((len(lon), 16), np.float32)
    drop = DIST ** 2 * (1 - REFRACTION) / (2 * R)
    az = np.radians(AZ)
    dn, de = np.cos(az)[:, None] * DIST, np.sin(az)[:, None] * DIST        # (48, D) meters
    for s in range(0, len(lon), chunk):
        o, a = lon[s:s + chunk], lat[s:s + chunk]
        la = a[:, None, None] + dn[None] / 110_900
        lo = o[:, None, None] + de[None] / (111_320 * np.cos(np.radians(a))[:, None, None])
        inside = (la > t.north - t.ground.shape[0] / N) & (la < t.north) & (lo > t.west) & (lo < t.west + t.ground.shape[1] / N)
        i, j = t.index(lo, la)
        g = t.ground[i, j]
        known = (g != NODATA) & inside
        i0, j0 = t.index(o, a)
        eye = t.ground[i0, j0] / 10 + EYE_M
        base = g / np.float32(10) - eye[:, None, None].astype(np.float32) - drop
        ground = np.where(known, base / DIST, -9)
        top = np.where(known, (base + t.trees[i, j]) / DIST, -9)
        before = np.maximum.accumulate(top, axis=2)
        before = np.concatenate([np.full_like(before[..., :1], -9), before[..., :-1]], axis=2)
        seen = (ground >= before) & known
        far = np.where(seen, DIST, 0).max(axis=2)
        wall = top > BLOCK
        first = np.where(wall.any(axis=2), DIST[wall.argmax(axis=2)], np.inf)
        ray = np.minimum(far, first) / MI                                   # (n, 48)
        three = np.stack([np.roll(ray, 1, axis=1)[:, ::3], ray[:, ::3], np.roll(ray, -1, axis=1)[:, ::3]])
        out[s:s + chunk] = np.median(three, axis=0)
    return np.minimum(out, MAX_MI)


def best(cands: list[dict], views: np.ndarray, per_cell: int = 2) -> list[dict]:
    """Keeps the two best spots per 5 km square (all-around view), if they see at least 5 miles some way."""
    cells = defaultdict(list)
    for c, v in zip(cands, views):
        if v.max() < 5:
            continue
        c["view"] = [int(x) for x in np.floor(v + 0.5)]
        c["mean"] = float(v.mean())
        cells[(int(c["lon"] // 0.0625), int(c["lat"] // 0.045))].append(c)
    out = []
    for group in cells.values():
        out += sorted(group, key=lambda c: -c["mean"])[:per_cell]
    return sorted(out, key=lambda c: (c["lat"], c["lon"]))


def grid_aligned(coords) -> list[tuple[float, bool]]:
    """(meters, runs north-south or east-west within 10°) for each piece of a road."""
    out = []
    for a, b in zip(coords, coords[1:]):
        d = bearing(a, b) % 90
        out.append((meters(a, b), min(d, 90 - d) <= 10))
    return out
