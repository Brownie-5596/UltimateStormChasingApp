"""Score the turn calls against hindsight.   python -m verify.score_turns --cache work --split tune [--grid]"""
from __future__ import annotations

import argparse
import json
import math
import sys
from collections import Counter
from dataclasses import asdict, replace
from datetime import timedelta
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import geo, sounding  # noqa: E402
from stormwatch.turns import Motions, TurnSettings, detect, simple_calls  # noqa: E402
from verify import truth  # noqa: E402
from verify.get_data import cases  # noqa: E402
from verify.hindsight import Truth  # noqa: E402
from verify.run_tracks import tracks_for  # noqa: E402


class Case:
    def __init__(self, c, cache: Path):
        self.c, self.cache = c, cache
        self.tk = tracks_for(c, cache)
        self.start, self.end = truth.iso(c["start"]).timestamp(), truth.iso(c["end"]).timestamp()
        self.truth = Truth(self.tk)
        self.events = self.truth.events(20, self.start, self.end)
        self.hours = sum(max(0, min(o.t[-1], self.end) - max(o.t[0], self.start)) for o in self.tk.outline
                         if o.t[-1] - o.t[0] >= 1800) / 3600
        self.memo = {}

    def calls(self, s: TurnSettings, sound=False):
        mo = self.memo.setdefault((s.recent_min, s.before_min, s.label_guard_min), Motions(s))
        return detect(self.tk, s, self.start, self.end + 1800, mo, self.right_mover if sound else None)

    def right_mover(self, now):
        from datetime import datetime, timezone
        hour = datetime.fromtimestamp(now, timezone.utc).replace(minute=0, second=0)
        if hour not in self.memo:
            self.memo[hour] = sounding.nearest(self.tk.flat.lat0, self.tk.flat.lon0, hour, self.cache)
        return self.memo[hour] and self.memo[hour]["right_toward"]


def match(case: Case, calls, side=1, small=10, full=20):
    """hits: {event: call}; calls sorted into true / small / false / cannot tell."""
    ev = [e for e in case.events if e["turn"] * side > 0]
    calls = [c for c in calls if c.turn * side > 0]
    found, rows = {}, []
    for c in calls:
        real, k = case.truth.judge(c)
        kind = ("cannot tell" if real is None else "true" if real >= full else "small" if real >= small else "false")
        for i, e in enumerate(ev):
            same = e["path"] == k or math.hypot(e["x"] + e["after"].u * (c.time - e["time"]) / 1000 - c.x,
                                                e["y"] + e["after"].v * (c.time - e["time"]) / 1000 - c.y) < 15
            if same and -600 <= c.time - e["time"] <= 1800:
                kind = "true"
                if i not in found or c.time < found[i].time:
                    found[i] = c
        rows.append((c, kind, real))
    return ev, found, rows


def total(cs, make, side=1):
    n, delays = Counter(), []
    for case in cs:
        ev, found, rows = match(case, make(case), side)
        n["turns"] += len(ev)
        n["caught"] += len(found)
        delays += [(c.time - ev[i]["time"]) / 60 for i, c in found.items()]
        n.update(k for _, k, _ in rows)
    judged = n["true"] + n["small"] + n["false"]
    return dict(turns=n["turns"], caught=n["caught"], calls=judged + n["cannot tell"], true=n["true"], small=n["small"],
                false=n["false"], cannot_tell=n["cannot tell"], share_caught=round(n["caught"] / max(n["turns"], 1), 2),
                share_true=round(n["true"] / max(judged, 1), 2),
                delay_min=round(float(np.median(delays)), 1) if delays else None,
                false_per_100_storm_hours=round(100 * n["false"] / max(sum(c.hours for c in cs), 1), 1))


def forecast_check(cs, make):
    """Was the storm, 30 minutes after a right or left call, closer to the new motion's forecast or the old one's?"""
    rows = []
    for case in cs:
        for c in make(case):
            q = case.truth.later(c)
            if q is None:
                continue
            miss = [math.hypot(c.x + m.u * 1.8 - q[0], c.y + m.v * 1.8 - q[1]) for m in (c.before, c.after)]
            rows.append((case.c["id"], c, *miss))
    return rows


def typed_check(case: Case, calls):
    """The forecasters' own typed motion before and after each call, when both exist."""
    s, e = truth.iso(case.c["start"]) - timedelta(hours=1), truth.iso(case.c["end"]) + timedelta(hours=1)
    w, so, ea, no = _box(case)
    cache = case.cache / "select"
    polys = [p for p in truth.polygons(s, e, cache) if any(w <= x <= ea and so <= y <= no for r in p["rings"] for x, y in r)]
    ms = truth.motions(polys, cache)
    out = []
    for c in calls:
        def near(m):
            x, y = case.tk.flat.xy(m["lon"], m["lat"])
            dt = m["time"].timestamp() - c.time
            v = c.before if dt < 0 else c.after
            return math.hypot(x - c.x - v.u * dt / 1000, y - c.y - v.v * dt / 1000) <= 15 and m["kt"] >= 8
        old = [m for m in ms if -3600 <= m["time"].timestamp() - c.time <= -600 and near(m)]
        new = [m for m in ms if -300 <= m["time"].timestamp() - c.time <= 3000 and near(m)]
        if old and new:
            out.append((c, float(geo.turn(old[0]["toward"], new[-1]["toward"]))))
    return out


def _box(case):
    from verify.get_data import area
    return area(case.c["office"], case.cache)


# Tried one at a time around the best so far, on the tuning days only
GRID = dict(degrees=[15, 18, 20, 25, 30], hold=[1, 2, 3, 5], recent_min=[10, 12, 16, 20], before_min=[25, 30, 40],
            sure=[0.5, 1.0, 1.5, 2.0], peers=[0, 5, 10], methods=[1, 2, 3], each=[5, 10, 15], fit_km=[1.5, 2.5, 4.0],
            label_guard_min=[0, 15, 25], quiet_min=[30])


def worth(r):
    """One number for tuning: catching a turn is worth as much as avoiding a false alarm; small turns cost a little."""
    return r["caught"] - r["false"] - 0.3 * r["small"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--split", default="tune")
    ap.add_argument("--grid", type=Path)
    a = ap.parse_args()
    cs = [Case(c, a.cache) for c in cases() if c["split"] == a.split and (a.cache / "tracks" / f"{c['id']}.pkl").exists()]
    for c in cs:
        print(c.c["id"], "true right", sum(e["turn"] > 0 for e in c.events), "left", sum(e["turn"] < 0 for e in c.events),
              "storm hours", round(c.hours))
    print("yardstick", total(cs, lambda c: simple_calls(c.tk, c.start, c.end + 1800)))
    print("default", total(cs, lambda c: c.calls(TurnSettings())))
    print("default, left", total(cs, lambda c: c.calls(TurnSettings()), -1))
    if a.grid:
        rows, best, seen = [], TurnSettings(), {}

        def run(q):
            if q not in seen:
                seen[q] = total(cs, lambda c: c.calls(q))
                rows.append(dict(asdict(q), **seen[q], worth=round(worth(seen[q]), 1)))
            return worth(seen[q])

        for _ in range(3):
            old = best
            for name, values in GRID.items():
                best = max((replace(best, **{name: v}) for v in values), key=lambda q: (run(q), q == best))
            if best == old:
                break
        print("best", best, seen[best])
        a.grid.write_text(json.dumps(rows, indent=0))
        print(len(rows), "settings")


if __name__ == "__main__":
    main()
