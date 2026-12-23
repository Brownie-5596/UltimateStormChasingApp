"""Finds and follows cumulus towers, one satellite scan at a time.

`Detector.step` only ever gets what was in hand at that moment. Tests check that adding later data changes nothing.
"""
from __future__ import annotations

import math
from collections import deque
from dataclasses import dataclass, field

import numpy as np
from scipy import ndimage
from scipy.optimize import linear_sum_assignment
from scipy.spatial import cKDTree

from . import geo

SAT_DELAY_S = 60          # after the file's own creation time: upload and download
RADAR_DELAY_S = 100       # after the radar's valid time: seen on AWS about 70 s after it
STORM_DBZ = 35.0
NEAR_KM = 20.0            # "already a storm here" and "already pinged here"
QUIET_S = 30 * 60
MIN_BUMP_K = 4.0          # how much colder than its surroundings a tower must be
WARMEST_K = 288.0         # tops warmer than this are ground or flat cumulus
LINK_KM = 7.0             # how far from the expected place a tower may turn up in 5 minutes
ELEVATION_KM = 0.4        # typical ground height in the area, for the parallax fix


@dataclass
class Frame:
    time: float               # middle of the scan, UTC seconds
    in_hand: float            # when a live run could have had it
    bands: dict[str, np.ndarray]


def big_enough(mask: np.ndarray, pixels: int = 4) -> np.ndarray:
    """Only the parts of the mask with at least this many touching pixels."""
    labels, count = ndimage.label(mask, structure=np.ones((3, 3)))
    size = np.bincount(labels.ravel(), minlength=count + 1)
    size[0] = 0
    return size[labels] >= pixels


@dataclass
class RadarFrame:
    time: float
    dbz: np.ndarray           # row 0 = north
    points: np.ndarray        # east/north km of every pixel, rows x cols x 2

    def storm_points(self) -> np.ndarray:
        if not hasattr(self, "_storm"):
            self._storm = self.points[big_enough(self.dbz >= STORM_DBZ)]
        return self._storm


@dataclass
class Tower:
    id: int
    first: float
    pos: tuple[float, float]                    # east/north km, parallax corrected
    raw: tuple[float, float]                    # the same without the parallax fix, used for following it
    motion: tuple[float, float] = (0.0, 0.0)    # km/s
    seen: int = 1
    last: float = 0.0
    path: list = field(default_factory=list)    # [(time, east, north)]


def minus(a: tuple, b: tuple) -> float:
    return math.hypot(a[0] - b[0], a[1] - b[1])


class Detector:
    def __init__(self, box, scorer=None, threshold: float = 1.1, use_visible: bool = True):
        self.box, self.scorer, self.use_visible = box, scorer, use_visible
        gx, gy = np.meshgrid(box.x, box.y)
        lon, lat = geo.lonlat_from_scan(gx, gy, box.sat_lon, 0.0)
        self.raw_e, self.raw_n = geo.to_km(lat, lon, box.lat, box.lon)
        self.frames: deque = deque(maxlen=60)            # (time, smoothed C13, C08-C13, C16-C13)
        self.towers: list[Tower] = []
        self.flow = (0.0, 0.0)                            # typical motion of all towers, km/s
        self.next_id = 1
        self.pinger = Pinger(threshold)
        self.live = True                                  # False while only building up history

    @property
    def pings(self) -> list[dict]:
        return self.pinger.pings

    # Finding

    def _place(self, r: int, c: int, top_k: float, ground_k: float) -> tuple[float, float, float, float, float]:
        """Parallax-corrected (east, north, lat, lon) and the cloud-top height used."""
        h = float(np.clip((ground_k - 5 - top_k) / 7.0, 0.5, 16.0)) + ELEVATION_KM
        lon, lat = geo.lonlat_from_scan(self.box.x[c], self.box.y[r], self.box.sat_lon, h)
        e, n = geo.to_km(lat, lon, self.box.lat, self.box.lon)
        return float(e), float(n), float(lat), float(lon), h

    def _cores(self, smooth: np.ndarray) -> list[tuple[int, int, float]]:
        lowest = ndimage.minimum_filter(smooth, size=7, mode="nearest")
        # A ring about 10 to 16 km out says how cold the surroundings are.
        wide = ndimage.uniform_filter(smooth, 17, mode="nearest") * 289
        inner = ndimage.uniform_filter(smooth, 9, mode="nearest") * 81
        bump = (wide - inner) / 208 - smooth
        rows, cols = np.nonzero((smooth <= lowest) & (bump >= MIN_BUMP_K) & (smooth < WARMEST_K))
        edge = 9
        keep = (rows >= edge) & (cols >= edge) & (rows < smooth.shape[0] - edge) & (cols < smooth.shape[1] - edge)
        return [(int(r), int(c), float(bump[r, c])) for r, c in zip(rows[keep], cols[keep])]

    def _past(self, minutes: float, now: float):
        want = now - minutes * 60
        best = min(self.frames, key=lambda f: abs(f[0] - want), default=None)
        return best if best and abs(best[0] - want) <= 160 else None

    def _before(self, minutes: float, now: float, raw, motion):
        """Coldest top, and its two band differences, within 6 km of where this tower was then."""
        f = self._past(minutes, now)
        if f is None:
            return None
        dt = now - f[0]
        d2 = (self.raw_e - raw[0] + motion[0] * dt) ** 2 + (self.raw_n - raw[1] + motion[1] * dt) ** 2
        r0, c0 = np.unravel_index(np.argmin(d2), d2.shape)
        sl = np.s_[max(0, r0 - 4):r0 + 5, max(0, c0 - 4):c0 + 5]
        near = np.where(d2[sl] <= 36.0, f[1][sl], np.inf)
        i = np.unravel_index(np.argmin(near), near.shape)
        if not np.isfinite(near[i]):
            return None
        return float(near[i]), float(f[2][sl][i]), float(f[3][sl][i])

    # One scan

    def step(self, frame: Frame, radar: list[RadarFrame], env=None) -> list[dict]:
        """Follows every tower into this scan. `radar` is whatever was in hand at frame.in_hand, oldest first.

        Returns one row per tower seen in this scan, with its score, and "ping": True on the rows that ping.
        """
        assert all(r.time + RADAR_DELAY_S <= frame.in_hand for r in radar), "radar from the future"
        b13 = frame.bands["C13"]
        if np.isnan(b13).mean() > 0.02 or (self.frames and frame.time <= self.frames[-1][0]):
            return []
        fill = np.nanmedian(b13)
        smooth = ndimage.uniform_filter(np.where(np.isnan(b13), fill, b13), 3, mode="nearest")
        wv = ndimage.uniform_filter(np.nan_to_num(frame.bands["C08"] - b13), 3, mode="nearest")
        co2 = ndimage.uniform_filter(np.nan_to_num(frame.bands["C16"] - b13), 3, mode="nearest")
        ground = float(np.nanpercentile(b13, 98))
        cores = self._cores(smooth)
        raws = [(float(self.raw_e[r, c]), float(self.raw_n[r, c])) for r, c, _ in cores]
        matched = self._link(raws, frame.time)
        storms = self._storm_tree(radar, frame.in_hand)
        latest = radar[-1] if radar and frame.in_hand - radar[-1].time <= 900 else None
        sun = geo.cos_sun(self.box.lat, self.box.lon, self._dt(frame.time))
        rows = []
        for (r, c, bump), raw, tower in zip(cores, raws, matched):
            top = float(smooth[r, c])
            e, n, lat, lon, height = self._place(r, c, top, ground)
            if tower is None:
                tower = Tower(self.next_id, frame.time, (e, n), raw, self.flow, last=frame.time)
                self.next_id += 1
                self.towers.append(tower)
            else:
                dt = frame.time - tower.last
                new = ((raw[0] - tower.raw[0]) / dt, (raw[1] - tower.raw[1]) / dt)
                w = 0.5 if tower.seen == 1 else 0.3
                tower.motion = (tower.motion[0] * (1 - w) + new[0] * w, tower.motion[1] * (1 - w) + new[1] * w)
                tower.pos, tower.raw, tower.last = (e, n), raw, frame.time
                tower.seen += 1
            tower.path.append((frame.time, e, n))
            motion = tower.motion if tower.seen >= 4 else self.flow
            f = {"top_k": top, "bump": bump, "wv": float(wv[r, c]), "co2": float(co2[r, c]),
                 "age_min": (frame.time - tower.first) / 60}
            for m in (5, 10, 15):
                was = self._before(m, frame.time, raw, motion)
                f[f"cool{m}"] = was[0] - top if was else math.nan
                if m == 15:
                    f["wv_rise15"] = f["wv"] - was[1] if was else math.nan
                    f["co2_rise15"] = f["co2"] - was[2] if was else math.nan
            if self.use_visible and sun > 0.2:
                sl = np.s_[r - 1:r + 2, c - 1:c + 2]
                vis = float(np.nanmean(frame.bands["C02"][sl])) / sun
                f["bright"] = vis
                f["ice"] = float(np.nanmean(frame.bands["C05"][sl])) / sun / max(vis, 0.05)
            else:
                f["bright"] = f["ice"] = math.nan
            f["dbz"] = self._near_dbz(latest, e, n)
            f["cape"], f["cin"] = env.at(frame.in_hand, lat, lon) if env else (math.nan, math.nan)
            row = {"tower": tower.id, "time": frame.time, "in_hand": frame.in_hand, "east": e, "north": n, "lat": lat,
                   "lon": lon, "height_km": height, "motion_e": tower.motion[0], "motion_n": tower.motion[1], **f}
            row["storm_near"] = bool(storms is not None and storms.query((e, n))[0] <= NEAR_KM)
            row["score"] = self.scorer(row) if self.scorer else math.nan
            row["inside"] = abs(e) <= self.box.inner_km and abs(n) <= self.box.inner_km
            row["ping"] = self.live and self.pinger.decide(row)
            rows.append(row)
        self.towers = [t for t in self.towers if frame.time - t.last <= 660]
        self._update_flow()
        self.frames.append((frame.time, smooth, wv, co2))
        while self.frames and frame.time - self.frames[0][0] > 20 * 60:
            self.frames.popleft()
        return rows

    @staticmethod
    def _dt(t: float):
        from datetime import datetime, timezone
        return datetime.fromtimestamp(t, timezone.utc)

    def _link(self, raws, now) -> list[Tower | None]:
        out: list[Tower | None] = [None] * len(raws)
        if not raws or not self.towers:
            return out
        at = np.array([[t.raw[0] + t.motion[0] * (now - t.last), t.raw[1] + t.motion[1] * (now - t.last)]
                       for t in self.towers])
        limit = np.array([LINK_KM * min(2.0, max(1.0, (now - t.last) / 300)) for t in self.towers])
        d = np.hypot(np.subtract.outer([p[0] for p in raws], at[:, 0]), np.subtract.outer([p[1] for p in raws], at[:, 1]))
        cost = np.where(d <= limit, d, 1e4)
        for i, j in zip(*linear_sum_assignment(cost)):
            if cost[i, j] < 1e4:
                out[i] = self.towers[j]
        return out

    def _update_flow(self) -> None:
        v = [t.motion for t in self.towers if t.seen >= 3]
        if len(v) >= 5:
            m = np.median(np.array(v), axis=0)
            self.flow = (0.7 * self.flow[0] + 0.3 * float(m[0]), 0.7 * self.flow[1] + 0.3 * float(m[1]))

    @staticmethod
    def _storm_tree(radar: list[RadarFrame], now: float):
        pts = [r.storm_points() for r in radar if now - r.time <= QUIET_S]
        pts = np.concatenate(pts) if pts else np.empty((0, 2))
        return cKDTree(pts) if len(pts) else None

    @staticmethod
    def _near_dbz(radar: RadarFrame | None, e: float, n: float) -> float:
        """Strongest -10 C echo within 8 km in the newest radar file. 0 = no echo, NaN = no radar."""
        if radar is None:
            return math.nan
        p, k = radar.points, None
        r0 = int(np.argmin(np.abs(p[:, p.shape[1] // 2, 1] - n)))
        c0 = int(np.argmin(np.abs(p[r0, :, 0] - e)))
        k = np.s_[max(0, r0 - 9):r0 + 10, max(0, c0 - 13):c0 + 14]
        near = np.hypot(p[k][..., 0] - e, p[k][..., 1] - n) <= 8
        return max(0.0, float(radar.dbz[k][near].max())) if near.any() else math.nan


class Pinger:
    """Decides which rows ping: over the threshold, inside the box, one per tower, nothing near an existing storm or a
    recent ping."""

    def __init__(self, threshold: float):
        self.threshold = threshold
        self.pings: list[dict] = []
        self.done: set[int] = set()

    def decide(self, row: dict) -> bool:
        if row["tower"] in self.done or not row["inside"] or row["storm_near"] or not row["score"] >= self.threshold:
            return False
        for p in self.pings:
            if row["in_hand"] - p["in_hand"] <= QUIET_S and math.hypot(row["east"] - p["east"],
                                                                       row["north"] - p["north"]) <= NEAR_KM:
                return False
        self.done.add(row["tower"])
        self.pings.append(row)
        return True


class Environment:
    """HRRR mixed-layer CAPE and CIN by valid hour."""

    def __init__(self, hours: dict[float, dict]):
        self.hours = {t: (cKDTree(np.c_[h["lat"], h["lon"] * np.cos(np.radians(h["lat"].mean()))]),
                          float(np.cos(np.radians(h["lat"].mean()))), h) for t, h in hours.items()}

    def at(self, now: float, lat: float, lon: float) -> tuple[float, float]:
        """Highest CAPE and weakest CIN within about 15 km, from the last hour that has started."""
        past = [t for t in self.hours if t <= now and now - t < 2 * 3600]
        if not past:
            return math.nan, math.nan
        tree, k, h = self.hours[max(past)]
        i = tree.query_ball_point((lat, lon * k), 0.135)
        if not i:
            return math.nan, math.nan
        return float(h["cape"][i].max()), float(h["cin"][i].max())
