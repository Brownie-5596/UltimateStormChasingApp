"""Score debris detections against surveyed tornadoes.   python -m verify.score_debris --cache work --split tune"""
from __future__ import annotations

import argparse
import copy
import math
import sys
from bisect import bisect_right
from dataclasses import replace
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import debris  # noqa: E402
from verify.get_data import cases  # noqa: E402
from verify.run_radar import radar_for  # noqa: E402
from verify.run_tracks import tracks_for  # noqa: E402
from verify.tornadoes import Day, to_track_km  # noqa: E402


class MotionField:
    """Storm motion near a place and time, from the closest ProbSevere outline (km/s)."""

    def __init__(self, tk):
        self.tk = tk

    def __call__(self, lat, lon, t):
        x, y = map(float, self.tk.flat.xy(lon, lat))
        best = None
        for o in self.tk.outline:
            i = bisect_right(o.t, t) - 1
            if i < 0 or t - o.t[i] > 600:
                continue
            d = math.hypot(o.x[i] - x, o.y[i] - y)
            if best is None or d < best[0]:
                best = d, o.info[i]
        return (best[1]["u"] / 1000, best[1]["v"] / 1000) if best else (0.0, 0.0)


class DebrisCase:
    def __init__(self, c, cache):
        self.c, self.day = c, Day(c, cache)
        self.motion = MotionField(tracks_for(c, cache))
        self.spots, self.couplets = radar_for(c, cache)
        self.memo = {}

    def paths(self, key, st, freeze_ok=True):
        """Re-check saved spots with these limits, then follow them."""
        out = []
        for s in self.spots[key]:
            if not self.day.start - 900 <= s.time < self.day.end + 900:
                continue
            s = copy.copy(s)
            melt = s.reject.startswith("beam in")
            s.reject = debris.reason(s, st, None) or (s.reject if melt else "")
            if not s.reject and (s.area_km2 < st.area_min_km2 or s.gates < st.gates_min):
                s.reject = "too small"
            out.append(s)
        return debris.follow(out, self.motion, st), out


def judge(day: Day, s) -> str:
    x, y = map(float, day.flat.xy(s.lon, s.lat))
    if any(to_track_km(t, x, y) <= 5 and t["t0"] - 120 <= s.time <= t["t1"] + 900 for t in day.tornadoes):
        return "true"
    if any(to_track_km(t, x, y) <= 10 and t["t0"] - 1800 <= s.time <= t["t1"] + 900 for t in day.tornadoes) or \
            any(math.hypot(r["x"] - x, r["y"] - y) <= 10 and r["t"] - 1800 <= s.time <= r["t"] + 900 for r in day.reports):
        return "near"
    return "false"


ORDER = ["low", "medium", "high"]


def score(cs, key, st, least="medium"):
    """Debris paths rated at least this, judged where they first reached that rating; and which tornadoes were found."""
    n = dict(true=0, near=0, false=0)
    rows, found = [], []
    for case in cs:
        paths, _ = case.paths(key, st)
        firsts = []
        for p in paths:
            s = next((q for q in p.spots if ORDER.index(q.confidence) >= ORDER.index(least)), None)
            if s:
                kind = judge(case.day, s)
                n[kind] += 1
                rows.append((case.c["id"], s, kind, p))
                firsts += [q for q in p.spots if ORDER.index(q.confidence) >= ORDER.index(least)]
        for t in case.day.scored():
            hit = []
            for s in firsts:
                x, y = map(float, case.day.flat.xy(s.lon, s.lat))
                if to_track_km(t, x, y) <= 5 and t["t0"] - 120 <= s.time <= t["t1"] + 900:
                    hit.append(s)
            found.append((case, t, min(hit, key=lambda s: s.ready) if hit else None))
    return n, rows, found


def beam_at(t, case):
    """Lowest beam height above the radar at the middle of the track, km, and range to the closest radar."""
    from stormwatch import level2, radars
    k = len(t["path"]) // 2
    _, d = radars.closest(t["path"][k][1], t["path"][k][0])
    return float(level2.beam_height_km(d, 0.5)), d


def summary(n, found, cs):
    strong = [f for f in found if f[1]["n"] >= 2 and beam_at(f[1], f[0])[0] < 2]
    al = [f for f in found if beam_at(f[1], f[0])[0] < 2]
    j = n["true"] + n["false"]
    return dict(paths=sum(n.values()), **n, share_true=round(n["true"] / max(j, 1), 2),
                share_true_or_near=round((n["true"] + n["near"]) / max(sum(n.values()), 1), 2),
                ef2_found=f"{sum(f[2] is not None for f in strong)}/{len(strong)}",
                all_found=f"{sum(f[2] is not None for f in al)}/{len(al)}",
                ef1_found=f"{sum(f[2] is not None for f in al if f[1]['n'] == 1)}/{sum(f[1]['n'] == 1 for f in al)}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--split", default="tune")
    ap.add_argument("--grid", action="store_true")
    a = ap.parse_args()
    cs = [DebrisCase(c, a.cache) for c in cases() if c["split"] == a.split and (a.cache / "found" / f"{c['id']}.pkl").exists()]
    for c in cs:
        print(c.c["id"], "tornadoes", [(t["ef"], round(beam_at(t, c)[0], 1)) for t in c.day.scored()], "reports", len(c.day.reports))
    base = debris.DebrisSettings()
    for least in ORDER:
        n, rows, found = score(cs, (0.80, 20.0), base, least)
        print("published start values,", least, summary(n, found, cs))
    if a.grid:
        tune(cs)


GRID = dict(key=[(cc, z) for cc in (0.70, 0.75, 0.80, 0.85) for z in (20.0, 30.0)], shear_min=[0.006, 0.008, 0.010, 0.013],
            vrot_min=[8, 10, 12, 15, 18], area_min_km2=[0.4, 0.8, 1.5], ring_low_max=[0.2, 0.35, 0.5],
            rain_min=[0.0, 0.15, 0.25, 0.4], fixed_max=[0.1, 0.2, 0.35], line_max_km2=[15, 40], noise_max=[2, 3, 6],
            turbines_max=[2], range_max=[60, 80, 100, 120])


def worth(cs, q):
    """For tuning: tornadoes found (EF2 or stronger count double) minus false paths, at medium or better."""
    q = dict(q)
    n, _, found = score(cs, q.pop("key"), replace(debris.DebrisSettings(), **q), "medium")
    got = sum((2 if f[1]["n"] >= 2 else 1) for f in found if f[2] is not None)
    return got - n["false"], summary(n, found, cs)


def tune(cs):
    """One setting at a time around the best so far."""
    best, seen = tuple(dict(key=(0.80, 20.0)).items()), {}

    def run(q):
        if q not in seen:
            seen[q] = worth(cs, q)
        return seen[q][0]

    for _ in range(3):
        old = best
        for name, values in GRID.items():
            tries = [tuple(sorted({**dict(best), name: v}.items())) for v in values]
            top = max(tries, key=run)
            if run(top) > run(best):
                best = top
        if best == old:
            break
    for q, r in sorted(seen.items(), key=lambda kv: -kv[1][0])[:20]:
        print(r[0], dict(q), r[1])


if __name__ == "__main__":
    main()
