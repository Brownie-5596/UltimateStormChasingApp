"""A made-up day for the tests: warm ground, drifting towers that cool at set times, and their radar echoes."""
import math

import numpy as np
import pytest

from initdet import geo
from initdet.detect import Environment, Frame, RadarFrame
from initdet.sources import Box

LAT, LON = 47.92, -97.03
T0 = 1_752_000_000.0


class Made:
    """towers: (east km at T0, north km at T0, minute it starts cooling, coldest K, minute of 35 dBZ or None)."""

    def __init__(self, towers, minutes=150, wind=(0.010, 0.004), step=300):
        self.box = Box(LAT, LON, 100)
        self.box.inner_km = 80
        self.wind = wind
        rng = np.random.default_rng(1)
        gx, gy = np.meshgrid(self.box.x, self.box.y)
        self.frames, self.radar = [], []
        for t in np.arange(0, minutes * 60, step):
            bt = 300 + rng.normal(0, 0.15, gx.shape)
            for e0, n0, start, cold, _ in towers:
                top = 285 - max(0, min(1, (t / 60 - start) / 30)) * (285 - cold)
                h = max(0.5, min(16, (295 - top) / 7)) + 0.4
                la, lo = geo.from_km(e0 + wind[0] * t, n0 + wind[1] * t, LAT, LON)
                x, y = geo.scan_from_lonlat(lo, la, -75.0, h)
                r = np.hypot((gx - x) / geo.PIXEL, (gy - y) / geo.PIXEL)
                bt = np.minimum(bt, top + (300 - top) * np.clip((r - 1.5) / 3, 0, 1))
            bands = {"C13": bt, "C08": np.minimum(bt, 240.0), "C16": bt - 10, "C02": np.where(bt < 290, .6, .1),
                     "C05": np.where(bt < 290, .4, .2)}
            self.frames.append(Frame(T0 + t, T0 + t + 200, bands))
        grid = np.arange(-100, 100.1, 1.0)
        pts = np.stack(np.meshgrid(grid, grid[::-1]), axis=-1)
        for t in np.arange(0, minutes * 60, 240):
            dbz = np.full(pts.shape[:2], -99.0, "float32")
            for e0, n0, _, _, echo in towers:
                if echo is not None and t / 60 >= echo:
                    d = np.hypot(pts[..., 0] - e0 - wind[0] * t, pts[..., 1] - n0 - wind[1] * t)
                    dbz[d < 4] = 45
            self.radar.append(RadarFrame(T0 + t, dbz, pts))
        self.env = Environment({})
        self.window = {"history": T0, "start": T0 + 1200, "end": T0 + minutes * 60, "truth_end": T0 + minutes * 60}


def simple_score(row):
    """A stand-in: cooling fast and getting cold."""
    c = row["cool15"]
    return 0.0 if math.isnan(c) else float(c > 12 and row["top_k"] < 273)


@pytest.fixture
def made():
    return Made([(-40, -20, 40, 225, 75), (30, 30, 1000, 225, None), (0, 50, 1000, 225, None)])
