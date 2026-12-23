"""Plays a saved day back scan by scan, giving the detector only what had been published by each moment."""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np

from . import geo
from .detect import RADAR_DELAY_S, SAT_DELAY_S, Detector, Environment, Frame, Pinger, RadarFrame
from .sources import BANDS, Box


class Day:
    def __init__(self, path: str | Path):
        with np.load(path) as z:
            d = {k: z[k] for k in z.files}
        self.meta = json.loads(str(d["meta"]))
        self.box = Box(self.meta["lat"], self.meta["lon"])
        self.window = self.meta["window"]
        self.frames = [Frame(float(t), float(c) + SAT_DELAY_S, {b: d[b][i] for b in BANDS})
                       for i, (t, c) in enumerate(zip(d["sat_time"], d["sat_created"]))]
        self.radar = self._grids(d, "refl")
        self.prob = self._grids(d, "prob")
        e, n = geo.to_km(d["flash"][:, 1], d["flash"][:, 2], self.box.lat, self.box.lon)
        self.flashes = np.c_[d["flash"][:, 0], e, n]
        self.env = Environment({float(t): {k: d[f"env_{k}_{int(t)}"] for k in ("cape", "cin", "lat", "lon")}
                                for t in np.atleast_1d(d["env_hours"])})

    def _grids(self, d, name) -> list[RadarFrame]:
        if not len(d[name + "_time"]):
            return []
        lon, lat = np.meshgrid(d[name + "_lon"], d[name + "_lat"])
        points = np.stack(geo.to_km(lat, lon, self.box.lat, self.box.lon), axis=-1)
        return [RadarFrame(float(t), v.astype("float32"), points) for t, v in zip(d[name + "_time"], d[name])]


def play(day: Day, scorer=None, threshold: float = 1.1, use_visible: bool = True, delay_s: float = 0.0):
    """(every tower row, the detector). `delay_s` adds extra waiting time, for testing."""
    det = Detector(day.box, scorer, threshold, use_visible)
    rows = []
    for f in sorted(day.frames, key=lambda f: f.in_hand):
        f = Frame(f.time, f.in_hand + delay_s, f.bands)
        ready = [r for r in day.radar if r.time + RADAR_DELAY_S <= f.in_hand and f.in_hand - r.time <= 45 * 60]
        det.live = day.window["start"] <= f.in_hand <= day.window["end"]
        rows += det.step(f, ready, day.env)
    return rows, det


def rescore(day: Day, rows: list[dict], scorer, threshold: float) -> list[dict]:
    """The pings a different score or threshold would have sent, without following every tower again."""
    pinger = Pinger(threshold)
    for r in rows:
        if day.window["start"] <= r["in_hand"] <= day.window["end"]:
            pinger.decide({**r, "score": scorer(r)})
    return pinger.pings
