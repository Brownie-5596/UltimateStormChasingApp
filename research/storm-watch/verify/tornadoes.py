"""The tornadoes of a test day (surveys and reports), and small distance helpers."""
from __future__ import annotations

import math
from datetime import timedelta
from pathlib import Path

import numpy as np

from stormwatch import geo
from verify import truth
from verify.get_data import area


def ef(t) -> int:
    """EF number, or -1 for EFU (unknown)."""
    return int(t["ef"][2]) if t["ef"][2:3].isdigit() else -1


class Day:
    def __init__(self, c, cache: Path):
        sel = cache / "select"
        self.c = c
        s, e = truth.iso(c["start"]), truth.iso(c["end"])
        self.start, self.end = s.timestamp(), e.timestamp()
        w, so, ea, no = self.box = area(c["office"], cache)
        self.flat = geo.Flat((so + no) / 2, (w + ea) / 2)
        a, b = s - timedelta(hours=2), e + timedelta(hours=2)
        rows = truth.dat_tracks(f"stormdate >= TIMESTAMP '{a - timedelta(days=1):%Y-%m-%d %H:%M:%S}' AND "
                                f"stormdate < TIMESTAMP '{b + timedelta(days=1):%Y-%m-%d %H:%M:%S}'", sel, f"day-{c['id']}")
        self.tornadoes = []
        for t in rows:
            if len(t["path"]) < 1:
                continue
            lon, lat = np.array(t["path"], float)[:, 0], np.array(t["path"], float)[:, 1]
            if not (w <= lon[0] <= ea and so <= lat[0] <= no) or not a <= t["start"] <= b:
                continue
            x, y = self.flat.xy(lon, lat)
            t = dict(t, x=x, y=y, t0=t["start"].timestamp(), t1=max(t["end"], t["start"]).timestamp(), n=ef(t))
            # The same track is sometimes in the file twice
            if not any(abs(q["t0"] - t["t0"]) < 60 and math.hypot(q["x"][0] - x[0], q["y"][0] - y[0]) < 1.5
                       for q in self.tornadoes):
                self.tornadoes.append(t)
        self.tornadoes.sort(key=lambda t: t["t0"])
        self.reports = []
        for r in truth.reports(a, b, sel, name="all"):
            if r["kind"] == "tornado" and w <= r["lon"] <= ea and so <= r["lat"] <= no:
                x, y = self.flat.xy(r["lon"], r["lat"])
                self.reports.append(dict(r, x=float(x), y=float(y), t=r["time"].timestamp()))
        self.polys = truth.tornado_versions([p for p in truth.polygons(a, b, sel)
                                             if any(w <= q[0] <= ea and so <= q[1] <= no for r in p["rings"] for q in r)], sel)

    def scored(self):
        """Tornadoes that started inside the test hours."""
        return [t for t in self.tornadoes if self.start <= t["t0"] < self.end]

    def warning(self, t, observed=False):
        """Start of the first tornado warning in force at the tornado's start (or during it) covering its start point.

        observed: the first version tagged OBSERVED or later that covers any part of the track while it was down."""
        best = None
        until = {}
        for p in self.polys:
            k = p["wfo"], p["etn"]
            until[k] = max(until.get(k, 0), p["end"].timestamp())
        for p in self.polys:
            if observed and p["tornadotag"] != "OBSERVED":
                continue
            lo, hi = p["begin"].timestamp(), p["end"].timestamp()
            if not observed:
                # updates trim the area behind the storm and survey times are rough, so any version may cover the point
                hi = until[p["wfo"], p["etn"]]
            if lo > t["t1"] or hi < t["t0"]:
                continue
            pts = t["path"] if observed else t["path"][:1]
            if any(inside(r, *q[:2]) for r in p["rings"] for q in pts):
                when = lo if observed else p["issue"].timestamp()
                best = when if best is None else min(best, when)
        return best


def inside(ring, x, y):
    c = False
    for (x0, y0, *_), (x1, y1, *_) in zip(ring, ring[1:] + ring[:1]):
        if (y0 > y) != (y1 > y) and x < x0 + (y - y0) * (x1 - x0) / (y1 - y0):
            c = not c
    return c


def to_track_km(t, x, y):
    """Distance from a point to the surveyed line."""
    px, py = t["x"], t["y"]
    if len(px) == 1:
        return math.hypot(px[0] - x, py[0] - y)
    ax, ay, dx, dy = px[:-1], py[:-1], np.diff(px), np.diff(py)
    k = np.clip(((x - ax) * dx + (y - ay) * dy) / np.maximum(dx * dx + dy * dy, 1e-12), 0, 1)
    return float(np.hypot(ax + k * dx - x, ay + k * dy - y).min())
