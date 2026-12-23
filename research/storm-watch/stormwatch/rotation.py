"""Rotation trend: ProbTor, low-level shear and Level II couplets for each storm, and rules that turn them into an alert.

The wording is always "Rotation increasing". It is never called a tornado warning; only the N W S issues those.
"""
from __future__ import annotations

import math
from bisect import bisect_right
from dataclasses import dataclass

import numpy as np

from .track import Tracks
from .turns import _pick, last_seen


@dataclass(frozen=True)
class Rule:
    """An alert is on when ProbTor >= alone, or ProbTor >= floor together with the named extra."""
    alone: float = 30.0
    floor: float | None = None
    extra: str = ""          # "shear", "couplet", "turn"
    amount: float = 0.0      # shear: rise in MRMS rotation (0.001 per second); couplet: rotational velocity m/s
    hold: int = 2            # looks in a row
    off_min: float = 10.0    # stays on this long after the last time the rule was met
    again_min: float = 30.0  # a new alert on the same storm only after this long off


@dataclass
class Series:
    """What was known about one storm (ProbSevere outline chain) at each of its updates."""
    outline: int
    seen: np.ndarray
    x: np.ndarray
    y: np.ndarray
    probtor: np.ndarray
    maxll: np.ndarray
    p98ll: np.ndarray
    shear: np.ndarray       # smoothed MRMS rotation at the storm's rotation center
    rise: np.ndarray        # shear now (6 min average) minus 10 to 20 minutes earlier
    vrot: np.ndarray        # latest Level II rotational velocity, NaN if no recent close sweep
    couplet: np.ndarray     # latest Level II azimuthal shear
    turned: np.ndarray      # a right turn was called in the last 30 minutes


def _trend(t, v):
    """Mean of the last 6 minutes minus the mean of 10 to 20 minutes ago."""
    out = np.full(len(t), np.nan)
    for i in range(len(t)):
        a, b = (t <= t[i]) & (t >= t[i] - 360), (t <= t[i] - 600) & (t >= t[i] - 1200)
        if np.isfinite(v[a]).sum() >= 2 and np.isfinite(v[b]).sum() >= 3:
            out[i] = np.nanmean(v[a]) - np.nanmean(v[b])
    return out


def series(tk: Tracks, couplets=(), calls=(), min_minutes=6) -> list[Series]:
    by_ready = sorted(couplets, key=lambda c: c.ready)
    ready = [c.ready for c in by_ready]
    cx = [tuple(map(float, tk.flat.xy(c.lon, c.lat))) for c in by_ready]
    out = []
    for o in tk.outline:
        if o.t[-1] - o.t[0] < min_minutes * 60:
            continue
        n = len(o.t)
        seen, x, y = np.array(o.seen), np.array(o.x), np.array(o.y)
        shear, vrot, cpl, turned = np.full(n, np.nan), np.full(n, np.nan), np.full(n, np.nan), np.zeros(n, bool)
        for i in range(n):
            if (o.info[i]["probtor"] or 0) < 1 and (o.info[i]["maxll"] or 0) < 0.004:
                continue
            got = _pick(tk.rotation, o.info[i], x[i], y[i], seen[i])
            if got:
                shear[i] = got[0].val[got[1]]
            u, v = o.info[i]["u"] / 1000, o.info[i]["v"] / 1000
            hi = bisect_right(ready, seen[i])
            lo = bisect_right(ready, seen[i] - 480)
            best = (0.0, 0.0)
            hit = False
            for j in range(lo, hi):
                c = by_ready[j]
                dt = o.t[i] - c.time
                px, py = cx[j][0] + u * dt, cx[j][1] + v * dt
                ring = o.info[i]["ring"]
                if np.hypot(ring[:, 0] - px, ring[:, 1] - py).min() <= 6 or math.hypot(px - x[i], py - y[i]) <= 8:
                    hit = True
                    if c.vrot * c.shear > best[0] * best[1]:
                        best = c.vrot, c.shear
            if hit:
                vrot[i], cpl[i] = best
            turned[i] = any(c.turn > 0 and c.outline == o.id and 0 <= seen[i] - c.time <= 1800 for c in calls)
        t = np.array(o.t)
        out.append(Series(o.id, seen, x, y, np.array([q["probtor"] or 0 for q in o.info], float),
                          np.array([q["maxll"] for q in o.info], float), np.array([q["p98ll"] for q in o.info], float),
                          shear, _trend(t, shear), vrot, cpl, turned))
    return out


def met(s: Series, r: Rule) -> np.ndarray:
    on = s.probtor >= r.alone
    if r.floor is not None:
        if r.extra == "shear":
            add = np.nan_to_num(s.rise, nan=-9) >= r.amount
        elif r.extra == "couplet":
            add = np.nan_to_num(s.vrot, nan=0) >= r.amount
        elif r.extra == "turn":
            add = s.turned
        else:
            raise ValueError(r.extra)
        on = on | ((s.probtor >= r.floor) & add)
    return on


@dataclass
class Alert:
    outline: int
    start: float
    end: float
    x: float
    y: float
    probtor: float
    index: int
    series: Series


def alerts(all_series: list[Series], r: Rule) -> list[Alert]:
    out = []
    for s in all_series:
        on, run, cur = met(s, r), 0, None
        for i, t in enumerate(s.seen):
            run = run + 1 if on[i] else 0
            if run >= r.hold:
                if cur and t - cur.end <= r.again_min * 60:
                    cur.end = t + r.off_min * 60
                else:
                    cur = Alert(s.outline, float(t), float(t + r.off_min * 60), s.x[i], s.y[i], s.probtor[i], i, s)
                    out.append(cur)
    return sorted(out, key=lambda a: a.start)


def arrow(s: Series, i: int) -> str:
    """Plain words for the trend of ProbTor over the last 10 minutes."""
    old = s.probtor[(s.seen <= s.seen[i] - 480) & (s.seen >= s.seen[i] - 900)]
    if not len(old):
        return "new storm"
    d = s.probtor[i] - old.mean()
    return "rising" if d >= 5 else "falling" if d <= -5 else "steady"


def current(tk: Tracks, sr: list[Series], now: float):
    """The latest line for each storm at this moment."""
    out = []
    by = {o.id: o for o in tk.outline}
    for s in sr:
        i = last_seen(by[s.outline], now)
        if i >= 0 and now - s.seen[i] <= 420:
            out.append((s, i))
    return out
