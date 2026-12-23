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
    def __init__(self, tk: Tracks):
        self.tk = tk
        self.rot = [p for p in joined(tk.rotation) if p["t"][-1] - p["t"][0] >= 20 * 60]
        self.other = [("echo core", path_of(t)) for t in tk.echo if t.t[-1] - t.t[0] >= 45 * 60] + \
                     [("outline", path_of(t)) for t in tk.outline if t.t[-1] - t.t[0] >= 45 * 60]
        self.memo = {}

    def turn_at(self, k: int, when: float):
        key = k, round(when / 60)
        if key not in self.memo:
            self.memo[key] = real_turn(self.rot[k], when)
        return self.memo[key]

    def backed(self, k: int, when: float, side: int, least=10):
        """Do the echo core or the outline agree?"""
        here = at(self.rot[k], when)
        for name, p in self.other:
            q = at(p, when)
            if q and math.hypot(q[0] - here[0], q[1] - here[1]) <= (12 if name == "echo core" else 20):
                r = real_turn(p, when, 4.0)
                if r and r[0] * side >= least:
                    return True
        return False

    def events(self, degrees=20, start=None, end=None):
        """True turns: the sharpest moment of each, at least 30 minutes apart on a storm."""
        out = []
        for k, p in enumerate(self.rot):
            times = np.arange(p["t"][0] + MIN_SPAN, p["t"][-1] - MIN_SPAN + 1, 120)
            rows = [(abs(r[0]), t, r) for t in times for r in [self.turn_at(k, t)] if r and abs(r[0]) >= degrees]
            rows.sort(key=lambda q: -q[0])
            taken = []
            for _, t, r in rows:
                side = 1 if r[0] > 0 else -1
                if any(abs(t - q) < 1800 for q in taken) or not self.backed(k, t, side):
                    continue
                taken.append(t)
                if (start is None or t >= start) and (end is None or t < end):
                    x, y = at(p, t)
                    out.append(dict(path=k, time=float(t), turn=r[0], x=x, y=y, before=r[1], after=r[2],
                                    val=float(np.median(p["val"]))))
        # the same turn seen by two rotation paths of one storm counts once
        out.sort(key=lambda e: -e["val"])
        keep = []
        for e in out:
            if not any(abs(e["time"] - q["time"]) < 1500 and math.hypot(e["x"] - q["x"], e["y"] - q["y"]) < 15
                       and e["turn"] * q["turn"] > 0 for q in keep):
                keep.append(e)
        return sorted(keep, key=lambda e: e["time"])

    def find_path(self, x, y, when, rot_id=None):
        if rot_id is not None:
            for k, p in enumerate(self.rot):
                if rot_id in p["ids"]:
                    return k
        best = None
        for k, p in enumerate(self.rot):
            q = at(p, when)
            if q:
                d = math.hypot(q[0] - x, q[1] - y)
                if d <= 15 and (best is None or d < best[0]):
                    best = d, k
        return best and best[1]

    def judge(self, call):
        """The strongest true turn, on the called side, of any moment this call could be about."""
        k = self.find_path(call.x, call.y, call.time, call.rotation)
        if k is None:
            return None, None
        side = 1 if call.turn > 0 else -1
        got = [r[0] * side for w in range(-30, 11, 2) for r in [self.turn_at(k, call.time + w * 60)] if r]
        return (max(got) if got else None), k

    def later(self, call, minutes=30):
        """Where this storm was some minutes after the call (rotation path, else outline)."""
        k = self.find_path(call.x, call.y, call.time, call.rotation)
        when = call.time + minutes * 60
        if k is not None and at(self.rot[k], when):
            return at(self.rot[k], when)
        o = next((t for t in self.tk.outline if t.id == call.outline), None)
        return at(path_of(o), when) if o else None
