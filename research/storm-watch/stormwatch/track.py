"""Follow storms three ways, each on its own: the rotation, the echo core and the ProbSevere outline.

A track is a list of positions of one feature through time (local kilometers). Tracks only ever look backward.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np
from scipy import ndimage
from scipy.optimize import linear_sum_assignment

from .geo import Flat


@dataclass
class Track:
    kind: str
    id: int
    t: list = field(default_factory=list)       # seconds since 1970, the data's own time
    seen: list = field(default_factory=list)    # when it could be used
    x: list = field(default_factory=list)
    y: list = field(default_factory=list)
    val: list = field(default_factory=list)     # strength (rotation in 0.001 per second, echo in dBZ)
    info: list = field(default_factory=list)
    events: list = field(default_factory=list)  # (time, "split" / "merge" / "jump")
    parent: int | None = None

    def add(self, t, seen, x, y, val, info=None):
        self.t.append(t), self.seen.append(seen), self.x.append(x), self.y.append(y), self.val.append(val)
        self.info.append(info)

    def arrays(self):
        return np.array(self.t), np.array(self.x), np.array(self.y)

    def predict(self, t, guess=(0.0, 0.0)):
        """Where it should be at t: from the last 12 minutes of its own motion, or the guess while it is young."""
        ts = np.array(self.t[-7:])
        k = ts >= ts[-1] - 720
        dt = t - self.t[-1]
        if k.sum() >= 4 and ts[-1] - ts[k][0] >= 360:
            xs, ys, tt = np.array(self.x[-7:])[k], np.array(self.y[-7:])[k], ts[k] - ts[-1]
            u, v = np.polyfit(tt, xs, 1)[0], np.polyfit(tt, ys, 1)[0]
            if np.hypot(u, v) > 0.045:  # over 45 m/s is a bad link, not a storm
                u, v = guess
        else:
            u, v = guess
        return self.x[-1] + u * dt, self.y[-1] + v * dt


def peaks(field2d, x_km, y_km, threshold, apart_km, spread_km):
    """Local maxima and the weighted middle around each. Returns [(x, y, value)]."""
    if field2d.max(initial=0) < threshold:
        return []
    dy, dx = abs(y_km[1] - y_km[0]), abs(x_km[1] - x_km[0])
    size = (2 * int(round(apart_km / 2 / dy)) + 1, 2 * int(round(apart_km / 2 / dx)) + 1)
    top = (ndimage.maximum_filter(field2d, size=size, mode="constant") == field2d) & (field2d >= threshold)
    lab, n = ndimage.label(top, structure=np.ones((3, 3)))
    out = []
    ry, rx = int(np.ceil(spread_km / dy)), int(np.ceil(spread_km / dx))
    for r, c in ndimage.center_of_mass(top, lab, range(1, n + 1)):
        r, c = int(round(r)), int(round(c))
        r0, c0 = max(0, r - ry), max(0, c - rx)
        w = field2d[r0:r + ry + 1, c0:c + rx + 1]
        yy, xx = y_km[r0:r + ry + 1, None], x_km[None, c0:c + rx + 1]
        near = np.hypot(yy - y_km[r], xx - x_km[c]) <= spread_km
        m = np.where(near, np.maximum(w - 0.5 * field2d[r, c], 0), 0)
        if m.sum() > 0:
            out.append((float((m * xx).sum() / m.sum()), float((m * yy).sum() / m.sum()), float(field2d[r, c])))
    return out


def rotation_centers(step, flat: Flat, threshold=1.2):
    """Centers of low-level plus mid-level rotation, smoothed over about 1.5 km. Value: smoothed mean of the two."""
    g = step.grid.get("low") or step.grid.get("mid")
    if g is None:
        return []
    layers = [step.grid[k].values for k in ("low", "mid") if k in step.grid]
    f = sum(layers) / len(layers)
    x, y = flat.xy(g.lon(np.arange(f.shape[1])), g.lat(np.arange(f.shape[0])))
    s = ndimage.gaussian_filter(f, (1.5 / abs(y[1] - y[0]), 1.5 / (x[1] - x[0])))
    return peaks(s, x, y, threshold, 10, 4)


def echo_cores(step, flat: Flat, threshold=47.0):
    g = step.grid.get("dbz")
    if g is None:
        return []
    f = g.values
    x, y = flat.xy(g.lon(np.arange(f.shape[1])), g.lat(np.arange(f.shape[0])))
    s = ndimage.gaussian_filter(f, (2.0 / abs(y[1] - y[0]), 2.0 / (x[1] - x[0])))
    out = []
    for px, py, v in peaks(s, x, y, threshold, 14, 1.0):
        near = np.hypot(y[:, None] - py, x[None, :] - px) <= 9
        w = np.where(near, np.maximum(f - (v - 8), 0), 0)  # weighted middle of the strongest echo
        if w.sum() > 0:
            px, py = float((w * x[None, :]).sum() / w.sum()), float((w * y[:, None]).sum() / w.sum())
        out.append((px, py, v))
    return out


class Follower:
    """Links peaks from step to step by where each track should be next."""

    def __init__(self, kind, reach_km=5.0, reach_per_min=0.25, forget_min=9):
        self.kind, self.reach, self.per_min, self.forget = kind, reach_km, reach_per_min, forget_min * 60
        self.live: list[Track] = []
        self.done: list[Track] = []
        self.n = 0

    def step(self, t, seen, found, guess):
        """guess(x, y) gives the usual storm motion there in km/s, used for tracks too young to have their own."""
        for tr in [a for a in self.live if t - a.t[-1] > self.forget]:
            self.live.remove(tr), self.done.append(tr)
        if found and self.live:
            pred = np.array([tr.predict(t, guess(tr.x[-1], tr.y[-1])) for tr in self.live])
            pts = np.array([p[:2] for p in found])
            d = np.hypot(pred[:, None, 0] - pts[None, :, 0], pred[:, None, 1] - pts[None, :, 1])
            reach = np.array([self.reach + self.per_min * (t - tr.t[-1]) / 60 for tr in self.live])
            cost = np.where(d <= reach[:, None], d, 1e6)
            pairs = [(i, j) for i, j in zip(*linear_sum_assignment(cost)) if cost[i, j] < 1e6]
        else:
            pairs = []
        used = set()
        for i, j in pairs:
            if t > self.live[i].t[-1]:
                self.live[i].add(t, seen, *found[j])
            used.add(j)
        for j, p in enumerate(found):
            if j not in used:
                self.n += 1
                tr = Track(self.kind, self.n)
                tr.add(t, seen, *p)
                self.live.append(tr)

    def all(self):
        return self.done + self.live


def _inside(ring, x, y):
    a = np.asarray(ring)
    x0, y0, x1, y1 = a[:-1, 0], a[:-1, 1], a[1:, 0], a[1:, 1]
    cross = (y0 > y) != (y1 > y)
    with np.errstate(divide="ignore", invalid="ignore"):
        xi = x0 + (y - y0) * (x1 - x0) / (y1 - y0)
    return bool(np.count_nonzero(cross & (x < xi)) % 2)


class Outlines:
    """ProbSevere objects by their own ID, joined across relabeling, with splits, merges and jumps written down."""

    def __init__(self, forget_min=9):
        self.live: dict[int, Track] = {}   # ProbSevere ID -> track
        self.done: list[Track] = []
        self.forget, self.n = forget_min * 60, 0

    @staticmethod
    def _held(a: Track, t, o) -> bool:
        """Was this new piece inside that storm's outline at the step before?"""
        k = -1 if a.t[-1] < t else -2
        if len(a.t) < -k or t - a.t[k] > 300:
            return False
        dt = (t - a.t[k]) / 1000
        return _inside(a.info[k]["ring"], o["x"] - o["u"] * dt, o["y"] - o["v"] * dt)

    def step(self, t, seen, objs, flat: Flat):
        here = {}
        for o in objs:
            x, y = flat.xy(o["lon"], o["lat"])
            ring = np.column_stack(flat.xy(*np.array(o["ring"], float).T))
            here[o["id"]] = dict(o, x=float(x), y=float(y), ring=ring)
        gone = {i: tr for i, tr in self.live.items() if i not in here}
        for i, o in here.items():
            tr = self.live.get(i)
            if tr is None:
                # New ID: the same storm relabeled, a piece split off, or a really new storm?
                old = [(np.hypot(p[0] - o["x"], p[1] - o["y"]), j, a) for j, a in gone.items()
                       if t - a.t[-1] <= 300 for p in [a.predict(t)] if a.t[-1] < t]
                old = [q for q in old if q[0] <= 10]
                host = next((a for j, a in self.live.items() if j in here and self._held(a, t, o)), None)
                if old:
                    _, j, tr = min(old, key=lambda q: q[0])
                    self.live.pop(j), gone.pop(j)
                    tr.events.append((t, "new label"))
                    self.live[i] = tr
                else:
                    self.n += 1
                    tr = self.live[i] = Track("outline", self.n)
                    if host is not None:
                        host.events.append((t, "split")), tr.events.append((t, "split"))
                        tr.parent = host.id
            elif tr.t[-1] < t:
                a0, a1 = tr.info[-1]["size"], o["size"]
                px, py = tr.predict(t, (o["u"] / 1000, o["v"] / 1000))
                if max(a0, a1) > 1.6 * max(min(a0, a1), 1) and max(a0, a1) > 60 \
                        and np.hypot(px - o["x"], py - o["y"]) > 4:
                    tr.events.append((t, "jump"))
            if not tr.t or tr.t[-1] < t:
                tr.add(t, seen, o["x"], o["y"], o["probtor"], o)
        for i, tr in gone.items():
            if t - tr.t[-1] > 0 and not any(e[1] == "ended" for e in tr.events[-1:]):
                into = next((self.live[j] for j, o in here.items() if j in self.live
                             and _inside(o["ring"], *tr.predict(t))), None)
                if into is not None and into is not tr and t - tr.t[-1] <= 300:
                    if not any(e[1] == "merge" and t - e[0] < 300 for e in into.events):
                        into.events.append((t, "merge"))
                    tr.events.append((t, "ended"))
            if t - tr.t[-1] > self.forget:
                self.done.append(self.live.pop(i))

    def all(self):
        return self.done + list(self.live.values())


def usual_motion(objs, flat: Flat):
    """The typical ProbSevere motion near a point, weighted to close objects."""
    if not objs:
        return lambda x, y: (0.0, 0.0)
    p = np.array([[*flat.xy(o["lon"], o["lat"]), o["u"], o["v"]] for o in objs], float)
    p = p[np.isfinite(p).all(1) & (np.hypot(p[:, 2], p[:, 3]) < 45)]
    if not len(p):
        return lambda x, y: (0.0, 0.0)

    def at(x, y):
        d = np.hypot(p[:, 0] - x, p[:, 1] - y)
        k = np.argsort(d)[:7]
        return float(np.median(p[k, 2])) / 1000, float(np.median(p[k, 3])) / 1000

    return at


@dataclass
class Tracks:
    flat: Flat
    rotation: list
    echo: list
    outline: list
    product: str
    missing: dict


def follow(steps, flat: Flat, delays) -> Tracks:
    """Run all three followers over saved steps, oldest first."""
    rot, echo, out = Follower("rotation"), Follower("echo", 6.0, 0.3), Outlines()
    guess, product, missing, n = (lambda x, y: (0.0, 0.0)), "", dict(low=0, mid=0, dbz=0, probsevere=0), 0
    for s in steps:
        n += 1
        for k in missing:
            missing[k] += k not in s.time
        if s.objects:
            guess = usual_motion(s.objects, flat)
            product = s.product
        if "low" in s.time or "mid" in s.time:
            t = max(s.time[k] for k in ("low", "mid") if k in s.time)
            rot.step(t.timestamp(), (t + delays["low"]).timestamp(), rotation_centers(s, flat), guess)
        if "dbz" in s.time:
            t = s.time["dbz"]
            echo.step(t.timestamp(), (t + delays["dbz"]).timestamp(), echo_cores(s, flat), guess)
        if "probsevere" in s.time:
            t = s.time["probsevere"]
            out.step(t.timestamp(), (t + delays["probsevere"]).timestamp(), s.objects, flat)
    return Tracks(flat, rot.all(), echo.all(), out.all(), product, missing)
