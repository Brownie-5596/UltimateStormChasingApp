"""Call a turn only when at least two ways of following the storm agree and it holds for several scans.

Directions are "toward", in degrees. Speeds in m/s. Positive turn = to the right.
"""
from __future__ import annotations

import math
from bisect import bisect_right
from dataclasses import dataclass, field
from datetime import datetime, timezone

import numpy as np

from . import geo
from .track import Track, Tracks, _inside


@dataclass(frozen=True)
class TurnSettings:
    degrees: float = 20.0        # average turn of the methods that agree
    each: float = 10.0           # every agreeing method must show at least this much
    methods: int = 2
    recent_min: float = 12.0
    before_min: float = 30.0
    hold: int = 3                # looks in a row (one every two minutes)
    speed_min: float = 5.0       # m/s, before and after
    sure: float = 1.0            # each turn must be this many times its own uncertainty
    fit_km: float = 2.5          # positions may scatter this much around the straight line
    quiet_min: float = 30.0      # one call per storm in this time
    label_guard_min: float = 25  # an outline that split, merged, jumped or was relabeled this recently gets no vote
    peers: float = 0.0           # must also have turned this much more than its neighbors (0 = not used)


@dataclass
class Motion:
    u: float
    v: float
    rms: float
    dir_err: float  # one-sigma uncertainty of the direction, degrees

    @property
    def speed(self):
        return math.hypot(self.u, self.v)

    @property
    def toward(self):
        return float(geo.toward(self.u, self.v))


def fit(t, x, y, min_points=4, min_span=360) -> Motion | None:
    """Straight-line motion through positions (seconds, km). One bad position is thrown out."""
    if len(t) < min_points or t[-1] - t[0] < min_span:
        return None
    for turn in range(2):
        c = t - t.mean()
        s2 = (c * c).sum()
        u, v = (c * x).sum() / s2, (c * y).sum() / s2
        ex, ey = x - x.mean() - u * c, y - y.mean() - v * c
        e = np.hypot(ex, ey)
        if turn == 0 and len(t) > 5 and e.max() > 3 * np.median(e) + 0.5:
            k = e < e.max()
            t, x, y = t[k], x[k], y[k]
        else:
            break
    rms = math.sqrt((e * e).sum() / max(len(t) - 2, 1))
    speed = math.hypot(u, v)
    # One axis has rms / sqrt(2); positions repeat between radar scans, so only half of them count as independent.
    err = rms / math.sqrt(s2)
    return Motion(u * 1000, v * 1000, rms, math.degrees(math.atan2(err, max(speed, 1e-6))))


@dataclass
class Vote:
    method: str
    track: int
    before: Motion
    after: Motion
    turn: float


class Motions:
    """Before and after motion of a track at each of its own times, worked out once."""

    def __init__(self, s: TurnSettings):
        self.s, self.memo, self.votes = s, {}, {}

    def at(self, tr: Track, i: int):
        k = (tr.kind, tr.id, i)
        if k not in self.memo:
            t = np.array(tr.t[: i + 1])
            x, y = np.array(tr.x[: i + 1]), np.array(tr.y[: i + 1])
            cut = t[-1] - self.s.recent_min * 60
            a, b = t >= cut, (t < cut + 60) & (t >= cut - self.s.before_min * 60)
            after = fit(t[a], x[a], y[a], 4, self.s.recent_min * 30)
            before = fit(t[b], x[b], y[b], 5, self.s.before_min * 30)
            self.memo[k] = (before, after)
        return self.memo[k]


@dataclass
class Call:
    time: float                  # when it could be called
    lat: float
    lon: float
    x: float
    y: float
    turn: float
    before: Motion
    after: Motion
    methods: list
    rotation: int | None
    outline: int
    storm_id: int
    probtor: float
    confidence: str = "low"
    neighbors: float | None = None
    from_right_mover: float | None = None
    note: str = ""
    extra: dict = field(default_factory=dict)

    def message(self, here=None) -> str:
        """here = (lat, lon) of the listener."""
        side = "right" if self.turn > 0 else "left"
        where = "Storm"
        if here:
            f = geo.Flat(*here)
            x, y = f.xy(self.lon, self.lat)
            where = f"Storm {max(1, round(math.hypot(x, y) / 1.609344))} mi {geo.compass(float(geo.toward(x, y)))} of you"

        def says(m):
            return f"{geo.compass(m.toward)} at {int(5 * round(m.speed / geo.MPH / 5))}"

        return (f"{where} turned {side}: was moving {says(self.before)}, now {says(self.after)}. "
                f"Confidence {self.confidence}. {datetime.fromtimestamp(self.time, timezone.utc):%H:%M} UTC. Experimental.")


def last_seen(tr: Track, now: float) -> int:
    """Index of the newest position usable at this moment, or -1."""
    return bisect_right(tr.seen, now) - 1


def _pick(tracks, outline_info, ox, oy, now, reach=10.0):
    """The track that belongs to this storm: inside or near the outline, oldest first, then strongest."""
    best = None
    for tr in tracks:
        i = last_seen(tr, now)
        if i < 0 or now - tr.seen[i] > 420:
            continue
        d = math.hypot(tr.x[i] - ox, tr.y[i] - oy)
        if d > 40:
            continue
        ring = outline_info["ring"]
        if not _inside(ring, tr.x[i], tr.y[i]):
            if np.hypot(ring[:, 0] - tr.x[i], ring[:, 1] - tr.y[i]).min() > min(reach, 5):
                continue
        age = min(tr.t[i] - tr.t[0], 2700) / 2700
        score = age + 0.15 * float(np.mean(tr.val[max(0, i - 5): i + 1])) / (1 if tr.kind == "rotation" else 25)
        if best is None or score > best[0]:
            best = score, tr, i
    return best and best[1:]


def votes_for(o: Track, i: int, tk: Tracks, now: float, mo: Motions) -> list[Vote]:
    s, out = mo.s, []
    info = o.info[i]
    cand = [("rotation", *(_pick(tk.rotation, info, o.x[i], o.y[i], now) or (None, 0))),
            ("echo core", *(_pick(tk.echo, info, o.x[i], o.y[i], now) or (None, 0))), ("outline", o, i)]
    for name, tr, j in cand:
        if tr is None:
            continue
        if name == "outline" and any(o.t[i] - s.label_guard_min * 60 <= e[0] <= o.t[i] for e in o.events):
            continue
        before, after = mo.at(tr, j)
        if before is None or after is None:
            continue
        out.append(Vote(name, tr.id, before, after, float(geo.turn(before.toward, after.toward))))
    return out


def good(v: Vote, s: TurnSettings) -> bool:
    return (min(v.before.speed, v.after.speed) >= s.speed_min and max(v.before.rms, v.after.rms) <= s.fit_km
            and abs(v.turn) >= s.each and abs(v.turn) >= s.sure * math.hypot(v.before.dir_err, v.after.dir_err)
            and max(v.before.speed, v.after.speed) < 45 and abs(v.turn) <= 100)


def _mean(ms: list[Motion]) -> Motion:
    return Motion(float(np.mean([m.u for m in ms])), float(np.mean([m.v for m in ms])),
                  float(np.mean([m.rms for m in ms])), float(np.mean([m.dir_err for m in ms])))


def detect(tk: Tracks, s: TurnSettings, start: float, end: float, mo: Motions | None = None, right_mover=None,
           every=120) -> list[Call]:
    """Walk through time and call turns. right_mover(now) gives the Bunkers right-mover direction, or None."""
    mo = mo or Motions(s)
    mo.s = s
    held: dict[tuple, int] = {}
    calls: list[Call] = []
    now = start
    while now < end:
        live = [(o, i) for o in tk.outline for i in [last_seen(o, now)] if i >= 0 and now - o.seen[i] <= 420]
        turns = {}
        for o, i in live:
            if o.t[i] - o.t[0] < 600 and o.parent is None and not o.events:
                continue
            if (o.id, now) not in mo.votes:
                mo.votes[o.id, now] = votes_for(o, i, tk, now, mo)
            vs = [v for v in mo.votes[o.id, now] if good(v, s)]
            for side in (1, -1):
                agree = [v for v in vs if v.turn * side > 0]
                key = (o.id, side)
                if len(agree) >= s.methods and abs(np.mean([v.turn for v in agree])) >= s.degrees:
                    held[key] = held.get(key, 0) + 1
                    turns[key] = agree
                else:
                    held[key] = 0
        for (oid, side), agree in turns.items():
            if held[oid, side] < s.hold:
                continue
            o, i = next(q for q in live if q[0].id == oid)
            rot = next((v.track for v in agree if v.method == "rotation"), None)
            near = [c for c in calls if now - c.time <= s.quiet_min * 60 and c.turn * side > 0 and
                    (c.outline == oid or (rot is not None and c.rotation == rot) or
                     math.hypot(o.x[i] - c.x - c.after.u * (now - c.time) / 1000,
                                o.y[i] - c.y - c.after.v * (now - c.time) / 1000) < 12)]
            if near:
                continue
            before, after = _mean([v.before for v in agree]), _mean([v.after for v in agree])
            turn = float(np.mean([v.turn for v in agree]))
            others = []
            for q, j in live:
                if q.id != oid and math.hypot(q.x[j] - o.x[i], q.y[j] - o.y[i]) <= 150:
                    b, a = mo.at(q, j)
                    if b and a and min(a.speed, b.speed) >= s.speed_min and max(a.rms, b.rms) <= s.fit_km:
                        others.append(float(geo.turn(b.toward, a.toward)))
            peers = float(np.median(others)) if len(others) >= 3 else None
            if s.peers and peers is not None and (turn - peers) * side < s.peers:
                continue
            x, y = o.x[i], o.y[i]
            tr = next((r for r in tk.rotation if r.id == rot), None)
            if tr is not None:
                j = last_seen(tr, now)
                x, y = tr.x[j], tr.y[j]
            lon, lat = tk.flat.lonlat(x, y)
            rm = right_mover(now) if right_mover else None
            c = Call(now, float(lat), float(lon), x, y, turn, before, after, [v.method for v in agree], rot, oid,
                     o.info[i]["id"], o.info[i]["probtor"], neighbors=peers,
                     from_right_mover=None if rm is None else float(geo.turn(rm, after.toward)))
            points = (len(agree) == 3) + (abs(turn) >= s.degrees + 10) + (rot is not None) + \
                     (peers is not None and (turn - peers) * side >= 15)
            c.confidence = "high" if points >= 3 else "medium" if points == 2 else "low"
            if o.parent is not None or any(e[1] == "split" and now - e[0] <= 3600 for e in o.events):
                c.note = "This storm split in the last hour."
            calls.append(c)
        now += every
    return calls


def simple_calls(tk: Tracks, start, end, degrees=20.0, quiet_min=30.0):
    """The yardstick: ProbSevere's own motion now against 20 minutes ago, nothing else."""
    calls = []
    for o in tk.outline:
        quiet = 0
        for i, seen in enumerate(o.seen):
            if not start <= seen < end or seen < quiet:
                continue
            j = bisect_right(o.t, o.t[i] - 1200) - 1
            if j < 0:
                continue
            a, b = o.info[j], o.info[i]
            m0, m1 = Motion(a["u"], a["v"], 0, 0), Motion(b["u"], b["v"], 0, 0)
            d = float(geo.turn(m0.toward, m1.toward))
            if abs(d) >= degrees and min(m0.speed, m1.speed) >= 5:
                lon, lat = tk.flat.lonlat(o.x[i], o.y[i])
                calls.append(Call(seen, float(lat), float(lon), o.x[i], o.y[i], d, m0, m1, ["ProbSevere motion"], None,
                                  o.id, b["id"], b["probtor"]))
                quiet = seen + quiet_min * 60
    return sorted(calls, key=lambda c: c.time)
