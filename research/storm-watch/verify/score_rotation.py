"""Does anything beat ProbTor alone?   python -m verify.score_rotation --cache work --split tune"""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch.rotation import Rule, alerts, series  # noqa: E402
from stormwatch.turns import TurnSettings, detect  # noqa: E402
from verify.get_data import cases  # noqa: E402
from verify.run_radar import radar_for  # noqa: E402
from verify.run_tracks import tracks_for  # noqa: E402
from verify.tornadoes import Day, to_track_km  # noqa: E402


class RotCase:
    def __init__(self, c, cache, turn: TurnSettings = TurnSettings()):
        self.c, self.day, self.tk = c, Day(c, cache), tracks_for(c, cache)
        calls = detect(self.tk, turn, self.day.start - 1800, self.day.end)
        self.series = series(self.tk, radar_for(c, cache)[1], calls)


def position(s, t):
    """Storm middle at time t, or carried on up to 10 minutes past its last fix."""
    if t < s.seen[0] - 300 or t > s.seen[-1] + 600:
        return None
    return float(np.interp(t, s.seen, s.x)), float(np.interp(t, s.seen, s.y))


def near_start(s, t, x, y, km=15):
    p = position(s, t)
    if p is None:
        return False
    if math.hypot(p[0] - x, p[1] - y) <= km:
        return True
    return False


def score(cs, rule: Rule):
    found, out, false, n = [], [], 0, 0
    for case in cs:
        day = case.day
        al = [a for a in alerts(case.series, rule) if day.start <= a.start < day.end]
        for t in day.scored():
            x, y = t["x"][0], t["y"][0]
            hit = [a for a in al if a.start <= t["t0"] and a.end >= t["t0"] - 3600 and near_start(a.series, t["t0"], x, y)]
            # an alert older than an hour counts from one hour before
            lead = max((min(t["t0"] - a.start, 3600) for a in hit), default=None)
            w = day.warning(t)
            found.append(dict(case=case.c["id"], t=t, lead=None if lead is None else lead / 60,
                              warn=None if w is None else (t["t0"] - w) / 60))
        for a in al:
            n += 1
            good = any(a.start - 300 <= t["t0"] <= max(a.end, a.start + 3600) and near_start(a.series, t["t0"], t["x"][0], t["y"][0])
                       for t in day.tornadoes) or \
                any(a.start - 300 <= t["t1"] and t["t0"] <= a.start and to_track_km(t, a.x, a.y) <= 15 for t in day.tornadoes) or \
                any(a.start - 300 <= r["t"] <= max(a.end, a.start + 3600) and near_start(a.series, r["t"], r["x"], r["y"])
                    for r in day.reports)
            false += not good
            out.append((case, a, good))
    return found, out, false


def summary(cs, rule: Rule):
    found, out, false = score(cs, rule)
    lead = [f["lead"] for f in found if f["lead"] is not None]
    both = [f["lead"] - f["warn"] for f in found if f["lead"] is not None and f["warn"] is not None]
    # a tornado with no alert before it has a lead of zero in the "over all" number
    allv = [f["lead"] or 0 for f in found]
    return dict(tornadoes=len(found), found=len(lead), alerts=len(out), false=false,
                false_share=round(false / max(len(out), 1), 2), lead_min=round(float(np.median(lead)), 1) if lead else None,
                mean_lead_all=round(float(np.mean(allv)), 1) if allv else None,
                warned=sum(f["warn"] is not None and f["warn"] >= 0 for f in found),
                warn_lead_min=round(float(np.median([f["warn"] for f in found if f["warn"] is not None])), 1)
                if any(f["warn"] is not None for f in found) else None,
                before_warning_min=round(float(np.median(both)), 1) if both else None)


ALONE = [3, 5, 8, 10, 15, 20, 25, 30, 40, 50, 60]


# One rule of each kind, picked on the tuning days before any scoring day was run
BASE = Rule(40)
CHOSEN = {"with rising low-level rotation": Rule(60, 10, "shear", 1.0), "with a tight Level II couplet": Rule(20, 8, "couplet", 25),
          "with a right turn": Rule(40, 10, "turn")}


def verdict(cs, rule):
    """The pass mark: against ProbTor alone at the tightest limit that has at least as many false alerts."""
    mine = summary(cs, rule)
    line = sorted(((x, summary(cs, Rule(x))) for x in ALONE), key=lambda q: q[1]["false"])
    x, base = next((q for q in line if q[1]["false"] >= mine["false"]), line[-1])
    more = mine["found"] - base["found"]
    lead = (mine["lead_min"] or 0) - (base["lead_min"] or 0)
    return dict(probtor_limit=x, base=base, more_found=more, more_median_lead=round(lead, 1),
                passed=lead >= 5 or more >= 0.1 * max(base["found"], 1))


def variants():
    for x in ALONE:
        yield Rule(x)
        for f in [q for q in (2, 3, 5, 8, 10, 15, 20) if q < x]:
            for amt in (0.5, 1.0, 1.5, 2.0):
                yield Rule(x, f, "shear", amt)
            for amt in (15, 18, 21, 25):
                yield Rule(x, f, "couplet", amt)
            yield Rule(x, f, "turn")


def frontier(cs, extra):
    """Best rules of one kind: most tornadoes, then most lead, for each number of false alarms."""
    rows = [(r, summary(cs, r)) for r in variants() if r.extra == extra]
    rows.sort(key=lambda q: (q[1]["false"], -q[1]["found"], -(q[1]["mean_lead_all"] or 0)))
    out, best = [], -1
    for r, s in rows:
        v = s["mean_lead_all"] or 0
        if v > best:
            best = v
            out.append((r, s))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--split", default="tune")
    a = ap.parse_args()
    cs = [RotCase(c, a.cache) for c in cases() if c["split"] == a.split and (a.cache / "found" / f"{c['id']}.pkl").exists()]
    for extra in ("", "shear", "couplet", "turn"):
        print("==", extra or "ProbTor alone")
        for r, s in frontier(cs, extra):
            print(json.dumps(dict(alone=r.alone, floor=r.floor, amount=r.amount)), json.dumps(s))


if __name__ == "__main__":
    main()
