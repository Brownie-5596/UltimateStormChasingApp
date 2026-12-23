"""Open fetch: how far the wind runs over open ground before it reaches a road, for 16 wind directions."""
from __future__ import annotations

import numpy as np
from scipy import ndimage

DIRECTIONS = 16
MAX_FETCH_M = 5000.0
TREE_FRACTION = 0.25   # share of a 30 m cell under trees of 3 m or more that makes it a windbreak

# NLCD classes that stop blowing snow.
TREES = (41, 42, 43, 90)
BUILT = (22, 23, 24)   # 21 "developed, open space" is mostly road right-of-way, so it counts as open


def obstacles(nlcd: np.ndarray, tree_fraction: np.ndarray | None = None) -> np.ndarray:
    """True where a 30 m cell stops blowing snow. NLCD paints highways as "developed" too, one or two cells wide; a
    road is no windbreak, so only built-up patches at least three cells (90 m) across count."""
    built = ndimage.binary_opening(np.isin(nlcd, BUILT), np.ones((3, 3), bool))
    ob = built | np.isin(nlcd, TREES)
    if tree_fraction is not None:
        ob |= tree_fraction >= TREE_FRACTION
    return ob


def open_fetch(blocked: np.ndarray, x0: float, y0: float, cell: float, x, y, convergence=0.0,
               max_fetch=MAX_FETCH_M, skip=60.0) -> np.ndarray:
    """Metres of open ground upwind of each point, shape (points, 16). Direction k is wind FROM k * 22.5 degrees.

    `blocked[row, col]` has row 0 at the north edge; (x0, y0) is its top-left corner in metres. `convergence` (degrees)
    turns true bearings into map-grid bearings at each point. The first `skip` metres are ignored: they are the road.
    Points whose ray leaves the raster while still open get the distance to the edge (never more than was checked).
    """
    x, y = np.asarray(x, float), np.asarray(y, float)
    out = np.empty((len(x), DIRECTIONS), "f4")
    steps = np.arange(skip, max_fetch + cell / 2, cell)
    h, w = blocked.shape
    for k in range(DIRECTIONS):
        b = np.radians(k * 360.0 / DIRECTIONS - np.asarray(convergence, float))
        sx, sy = np.broadcast_to(np.sin(b), x.shape), np.broadcast_to(np.cos(b), x.shape)
        dist = np.full(len(x), max_fetch, "f4")
        live = np.arange(len(x))
        for s in steps:
            c = np.floor((x[live] + sx[live] * s - x0) / cell).astype(int)
            r = np.floor((y0 - y[live] - sy[live] * s) / cell).astype(int)
            inside = (r >= 0) & (c >= 0) & (r < h) & (c < w)
            hit = ~inside
            hit[inside] = blocked[r[inside], c[inside]]
            dist[live[hit]] = s if s > skip else 0.0
            live = live[~hit]
            if not len(live):
                break
        out[:, k] = dist
    return out


def at_direction(fetch: np.ndarray, wind_from_deg) -> np.ndarray:
    """Fetch for a wind direction, interpolated between the two nearest precomputed ones. NaN winds give NaN."""
    p = np.asarray(wind_from_deg, float) / (360.0 / DIRECTIONS)
    ok = np.isfinite(p)
    p = np.where(ok, p, 0.0)
    k = np.floor(p).astype(int)
    f = p - k
    n = np.arange(len(fetch))
    v = fetch[n, k % DIRECTIONS] * (1 - f) + fetch[n, (k + 1) % DIRECTIONS] * f
    return np.where(ok, v, np.nan)
