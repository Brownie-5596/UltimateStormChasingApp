"""The chaseability hexagons: how good each ~4 square mile hexagon is to chase in, as separate parts from 0 (bad) to 100
(good). The app weighs them, so the weights can be changed on the iPad."""
from __future__ import annotations

import logging
from collections import defaultdict

import numpy as np
import shapely

from pipelines.roads import classify as C
from pipelines.roads.geo import point_at

from . import hexgrid
from .terrain import N, NODATA, Terrain
from .views import grid_aligned

log = logging.getLogger("pipeline")
MI = 1609.344
STEP_M = 100


def ramp(v: float, bad: float, good: float) -> int:
    """0 at `bad`, 100 at `good`, straight line between."""
    return int(round(100 * min(1.0, max(0.0, (v - bad) / (good - bad)))))


def road_miles(edges) -> dict[int, dict[str, float]]:
    """Miles per hexagon by surface, plus "grid" (north-south or east-west). Freeways and ramps don't count: you can't
    stop or turn around on them. Private roads don't count."""
    lon, lat, ml, kind, grid = [], [], [], [], []
    for e in edges:
        if e.hw.startswith("motorway") or e.hw.endswith("_link") or C.access_note(e.tags) in ("no", "private", "agricultural"):
            continue
        al = grid_aligned(e.coords)
        share = sum(m for m, ok in al if ok) / max(1.0, sum(m for m, _ in al))
        n = max(1, round(e.length / STEP_M))
        for i in range(n):
            o, a = point_at(e.coords, e.length * (i + 0.5) / n)
            lon.append(o)
            lat.append(a)
            ml.append(e.length / n / MI)
            kind.append(e.cls)
            grid.append(share)
    out: dict[int, dict[str, float]] = defaultdict(lambda: defaultdict(float))
    if not lon:
        return out
    for cid, m, k, g in zip(hexgrid.cell(lon, lat).tolist(), ml, kind, grid):
        d = out[cid]
        d[k] += m
        if k not in C.ROUGH:
            d["grid"] += m * g
    return out


def rivers_near(pieces, flat) -> tuple[shapely.STRtree, list] | None:
    if not pieces:
        return None
    geoms = [shapely.linestrings(flat.line(c)) for c, _ in pieces]
    return shapely.STRtree(geoms), pieces


def parts(cid: int, miles: dict[str, float], land: float, river, flat, t: Terrain | None) -> dict:
    """One hexagon's properties: the parts (rd gr sf mm tr te rv, 0…100) and the facts behind them."""
    lon, lat = hexgrid.center(cid)
    area = hexgrid.area_sq_mi(cid) * land
    usable = sum(v for k, v in miles.items() if k in (C.PAVED, C.GRAVEL, C.DIRT, C.UNKNOWN))
    rough = miles.get(C.MINMAINT, 0) + miles.get(C.TRAIL, 0)
    p: dict = {"dens": round(usable / area, 1), "rd": ramp(usable / area, 0.2, 2.0)}
    if usable >= 0.5:
        share = lambda k: round(100 * miles.get(k, 0) / usable)  # noqa: E731
        p["gr"] = ramp(miles.get("grid", 0) / usable, 0.3, 0.95)
        p["pv"], p["gv"], p["dt"], p["un"] = share(C.PAVED), share(C.GRAVEL), share(C.DIRT), share(C.UNKNOWN)
        known = usable - miles.get(C.UNKNOWN, 0)
        if known / usable >= 0.5:          # else the surface part is left out: not enough is known
            p["sf"] = round(100 * (miles.get(C.PAVED, 0) + 0.6 * miles.get(C.GRAVEL, 0) + 0.15 * miles.get(C.DIRT, 0)) / known)
    if usable + rough >= 0.5:
        p["mn"] = round(100 * rough / (usable + rough))
        p["mm"] = 100 - ramp(p["mn"], 0, 60)
    if river:
        tree, pieces = river
        x, y = flat.xy((lon, lat))
        hit = tree.query_nearest(shapely.points(x, y), max_distance=6000)
        if len(hit):
            pr = pieces[int(hit[0])][1]
            up, down = pr.get("up_mi"), pr.get("down_mi")
            p["rvn"] = pr["name"]
            known = [v for v in (up, down) if v is not None]
            if known:                      # no crossing known either way: no river part at all, never a made-up number
                gap = sum(known)
                p["rv"], p["rvg"] = ramp(gap, 20, 3), round(gap)
                if len(known) == 1:
                    p["rva"] = 1           # "at least": the crossing the other way isn't in the data
        else:
            p["rv"] = 100
    if t is not None:
        i, j = t.index(lon, lat)
        ry, rx = int(1.7 / 110.6 * N), int(1.5 / 79 * N)
        sl = np.s_[max(0, i - ry):i + ry, max(0, j - rx):j + rx]
        g = t.ground[sl][::4, ::4].astype(float) / 10
        bad = t.ground[sl][::4, ::4] == NODATA
        tree_pct = float(t.cover[sl].mean()) / 2.55
        p["trp"], p["tr"] = round(tree_pct), 100 - ramp(tree_pct, 0, 40)
        if bad.mean() < 0.2 and min(g.shape) > 2:
            g[bad] = np.nan
            dy, dx = 4 * 110_900 / N, 4 * 111_320 * np.cos(np.radians(lat)) / N
            gy, gx = np.gradient(g, dy, dx)
            slope = float(np.degrees(np.arctan(np.nanmean(np.hypot(gx, gy)))))
            lo, hi = np.nanpercentile(g, [2, 98])
            p["rel"], p["te"] = round((hi - lo) * 3.28084), 100 - ramp(slope, 0.8, 7)
    return p


def build(edges, river_pieces, flat, outline, t: Terrain | None) -> list[tuple[int, dict]]:
    miles = road_miles(edges)
    w, s, e, n = outline.bounds
    lon, lat = np.meshgrid(np.arange(w, e, 0.02), np.arange(s, n, 0.012))
    ids = np.unique(hexgrid.cell(lon.ravel(), lat.ravel())).tolist()
    river = rivers_near(river_pieces, flat)
    shapely.prepare(outline)
    out = []
    for cid in ids:
        hexa = shapely.polygons(hexgrid.ring(cid))
        land = 1.0 if outline.contains(hexa) else outline.intersection(hexa).area / hexa.area
        if land < 0.35:                    # mostly in the next state: that state's file has it
            continue
        out.append((cid, parts(cid, miles.get(cid, {}), land, river, flat, t)))
    log.info("Chaseability: %d hexagons", len(out))
    return out
