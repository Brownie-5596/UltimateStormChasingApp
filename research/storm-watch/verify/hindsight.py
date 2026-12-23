"""What the storms really did, worked out afterward with the whole path known. For scoring only."""
from __future__ import annotations

import math

import numpy as np

from stormwatch import geo
from stormwatch.track import Track, Tracks
from stormwatch.turns import fit

HALF = 30 * 60
MIN_SPAN = 25 * 60


def joined(tracks: list[Track], gap=600, reach=6.0) -> list[dict]:
    """Rotation pieces of one storm put back together across short breaks."""
    tr = sorted((t for t in tracks if len(t.t) >= 4), key=lambda t: t.t[0])
    used, out = set(), []
    for a in tr:
        if id(a) in used:
            continue
        used.add(id(a))
        parts = [a]
        while True:
            e = parts[-1]
            best = None
            for b in tr:
                dt = b.t[0] - e.t[-1]
                if id(b) in used or not 0 < dt <= gap:
                    continue
                px, py = e.predict(b.t[0])
                d = math.hypot(px - b.x[0], py - b.y[0])
                if d <= reach and (best is None or d < best[0]):
                    best = d, b
            if not best:
                break
            used.add(id(best[1])), parts.append(best[1])
        out.append(dict(ids=[p.id for p in parts], t=np.concatenate([p.t for p in parts]),
                        x=np.concatenate([p.x for p in parts]), y=np.concatenate([p.y for p in parts]),
                        val=np.concatenate([p.val for p in parts])))
    return out


def real_turn(p: dict, when: float, rms_max=3.0):
    """Turn at this moment: 30 minutes after against 30 minutes before. None if it cannot be judged."""
    t = p["t"]
    b, a = (t <= when) & (t >= when - HALF), (t >= when) & (t <= when + HALF)
    if b.sum() < 6 or a.sum() < 6 or when - t[b][0] < MIN_SPAN or t[a][-1] - when < MIN_SPAN:
        return None
    m0, m1 = fit(t[b], p["x"][b], p["y"][b]), fit(t[a], p["x"][a], p["y"][a])
    if m0 is None or m1 is None or max(m0.rms, m1.rms) > rms_max:
        return None
    if min(m0.speed, m1.speed) < 5 or max(m0.speed, m1.speed) > 45:
        return None
    return float(geo.turn(m0.toward, m1.toward)), m0, m1


def path_of(tr: Track):
    return dict(ids=[tr.id], t=np.array(tr.t), x=np.array(tr.x), y=np.array(tr.y), val=np.array(tr.val))


def at(p: dict, when: float):
    if not p["t"][0] - 240 <= when <= p["t"][-1] + 240:
        return None
    return float(np.interp(when, p["t"], p["x"])), float(np.interp(when, p["t"], p["y"]))


class Truth:
    """Judged on the rotation path when it is long enough, else the echo core, else the ProbSevere outline."""
    RMS = {"rotation": 3.0, "echo core": 3.5, "outline": 4.0}
    REACH = {"rotation": 15, "echo core": 15, "outline": 20}

    def __init__(self, tk: Tracks):
        self.tk = tk
        self.paths = [dict(p, kind="rotation") for p in joined(tk.rotation)] + \
                     [dict(path_of(t), kind="echo core") for t in tk.echo] + \
                     [dict(path_of(t), kind="outline") for t in tk.outline]
        self.paths = [p for p in self.paths if p["t"][-1] - p["t"][0] >= 2 * MIN_SPAN]
        self.memo = {}

    def turn_at(self, k: int, when: float):
        key = k, round(when / 60)
        if key not in self.memo:
            self.memo[key] = real_turn(self.paths[k], when, self.RMS[self.paths[k]["kind"]])
        return self.memo[key]

    def near(self, x, y, when, kind=None, skip=None):
        """Paths passing close to a place at that time, closest first."""
        out = []
        for k, p in enumerate(self.paths):
            if (kind and p["kind"] != kind) or p["kind"] == skip:
                continue
            q = at(p, when)
            if q:
                d = math.hypot(q[0] - x, q[1] - y)
                if d <= self.REACH[p["kind"]]:
                    out.append((d, k))
        return [k for _, k in sorted(out)]

    def backed(self, k: int, when: float, side: int, least=10):
        """Does a different way of following the storm agree?"""
        x, y = at(self.paths[k], when)
        return any(r and r[0] * side >= least for j in self.near(x, y, when, skip=self.paths[k]["kind"])
                   for r in [self.turn_at(j, when)])

    def events(self, degrees=20, start=None, end=None):
        """True turns: the sharpest moment of each, at least 30 minutes apart on a storm."""
        keep = []
        for k, p in enumerate(self.paths):  # rotation paths come first, so they win over a copy in another kind
            times = np.arange(p["t"][0] + MIN_SPAN, p["t"][-1] - MIN_SPAN + 1, 120)
            rows = [(abs(r[0]), t, r) for t in times for r in [self.turn_at(k, t)] if r and abs(r[0]) >= degrees]
            rows.sort(key=lambda q: -q[0])
            taken = []
            for _, t, r in rows:
                side = 1 if r[0] > 0 else -1
                if any(abs(t - q) < 1800 for q in taken) or not self.backed(k, t, side):
                    continue
                taken.append(t)
                x, y = at(p, t)
                if (start is not None and t < start) or (end is not None and t >= end):
                    continue
                if any(abs(t - q["time"]) < 1800 and q["turn"] * r[0] > 0 and
                       math.hypot(q["x"] + q["after"].u * (t - q["time"]) / 1000 - x,
                                  q["y"] + q["after"].v * (t - q["time"]) / 1000 - y) < 20 for q in keep):
                    continue
                keep.append(dict(path=k, kind=p["kind"], time=float(t), turn=r[0], x=x, y=y, before=r[1], after=r[2]))
        return sorted(keep, key=lambda e: e["time"])

    def judge(self, call):
        """The strongest true turn, on the called side, of any moment this call could be about (30 minutes before it
        to 10 after). Uses the best kind of path that can be judged at all. None = cannot tell."""
        side = 1 if call.turn > 0 else -1
        for kind in ("rotation", "echo core", "outline"):
            ks = self.near(call.x, call.y, call.time, kind)
            if kind == "rotation" and call.rotation is not None:
                ks = [k for k in ks if call.rotation in self.paths[k]["ids"]] or ks
            if kind == "outline":
                ks = [k for k in ks if self.paths[k]["ids"] == [call.outline]] or ks
            for k in ks[:1]:
                got = []
                for w in range(-30, 11, 2):
                    when = call.time + w * 60
                    r = self.turn_at(k, when)
                    if r:  # 20 degrees or more seen by one path only counts as a small turn
                        big = r[0] * side
                        got.append(big if big < 20 or self.backed(k, when, side) else 19.9)
                if len(got) >= 5:
                    return max(got), k
        return None, None

    def later(self, call, minutes=30):
        """Where this storm was some minutes after the call: same feature the call was about."""
        when = call.time + minutes * 60
        for kind in ("rotation", "echo core", "outline"):
            ks = self.near(call.x, call.y, call.time, kind)
            if kind == "rotation" and call.rotation is not None:
                ks = [k for k in ks if call.rotation in self.paths[k]["ids"]]
            for k in ks[:1]:
                if at(self.paths[k], when):
                    # measure from the call's own starting point, so different middles do not matter
                    a, b = at(self.paths[k], call.time), at(self.paths[k], when)
                    return call.x + b[0] - a[0], call.y + b[1] - a[1]
        return None
