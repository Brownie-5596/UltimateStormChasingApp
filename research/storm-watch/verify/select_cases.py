"""Pick the test days by the rule in PROTOCOL.md. Never runs or reads a detector.

    python -m verify.select_cases --cache work > results/cases.json
"""
from __future__ import annotations

import argparse
import json
import random
import sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import geo, net  # noqa: E402
from verify import truth  # noqa: E402

UTC = timezone.utc
OFFICES = "FGF BIS ABR FSD MPX DLH OAX LBF GID DMX ARX DVN TOP ICT EAX".split()
YEARS = range(2021, 2027)
SEED = 25  # the spec's number
V3 = "2025-08-06"
SPLIT = ["score", "tune", "score", "tune", "score"]


def day_of(t):
    return (t - timedelta(hours=12)).strftime("%Y-%m-%d")


def window(day):
    s = datetime.strptime(day, "%Y-%m-%d").replace(hour=12, tzinfo=UTC)
    return s, s + timedelta(days=1)


def swing(chain, minutes=90):
    """Largest right and left change of typed direction within the time, both ends at 10 knots or more."""
    r = l = 0.0
    for i, a in enumerate(chain):
        for b in chain[i + 1:]:
            if (b["time"] - a["time"]).total_seconds() <= minutes * 60 and min(a["kt"], b["kt"]) >= 10:
                d = float(geo.turn(a["toward"], b["toward"]))
                r, l = max(r, d), min(l, d)
    return r, l


def turned(ch):
    return any(any(m["kind"] == "TO" for m in c) and swing(c)[0] >= 25 for c in ch)


def straight(ch):
    long = [c for c in ch if len(c) >= 3 and (c[-1]["time"] - c[0]["time"]).total_seconds() >= 45 * 60]
    return len(long) >= 2 and all(swing(c)[0] < 20 and swing(c)[1] > -20 for c in ch)


def split(ms):
    for i, a in enumerate(ms):
        for b in ms[i + 1:]:
            if (b["time"] - a["time"]).total_seconds() > 900:
                break
            if (a["kind"], a["etn"]) != (b["kind"], b["etn"]) and min(a["kt"], b["kt"]) >= 10 \
                    and abs(geo.turn(a["toward"], b["toward"])) >= 40 and geo.km(a["lat"], a["lon"], b["lat"], b["lon"]) <= 60:
                return True
    return False


def busiest(polys, day):
    s, _ = window(day)
    first = {(p["kind"], p["etn"]): p["issue"] for p in polys}
    n = [sum(1 for t in first.values() if s + timedelta(hours=h) <= t < s + timedelta(hours=h + 6)) for h in range(19)]
    h = int(np.argmax(n))
    return s + timedelta(hours=h), s + timedelta(hours=h + 6), int(max(n))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    cache = ap.parse_args().cache / "select"
    count = defaultdict(lambda: dict(hail=0, wind=0, tornado=0))
    tracks = defaultdict(int)
    for o in OFFICES:
        for t in truth.dat_tracks(f"wfo='{o}' AND stormdate >= DATE '2021-01-01'", cache, o, geometry=False):
            tracks[o, day_of(t["start"])] += 1
        for y in YEARS:
            for m in (3, 5, 7, 9):  # long spans can hit the server's row limit
                for r in truth.reports(datetime(y, m, 1, 12), datetime(y, m + 2, 1, 12), cache, o):
                    if r["kind"] != "hail" or r["mag"] >= 1.75:
                        count[o, day_of(r["time"])][r["kind"]] += 1
    season = [k for k in set(count) | set(tracks) if k[1][:4] in map(str, YEARS) and "03" <= k[1][5:7] <= "10"]
    none = dict(hail=0, wind=0, tornado=0)
    c = {k: count.get(k, none) for k in season}

    def warned(k):
        polys = [p for p in truth.polygons(*window(k[1]), cache, k[0]) if day_of(p["issue"]) == k[1]]
        return polys, truth.motions(polys, cache)

    groups = [
        ("tornado-turned", 5, [k for k in season if tracks.get(k, 0) >= 1], lambda p, m: turned(truth.chains(m))),
        ("tornado-straight", 4, [k for k in season if tracks.get(k, 0) >= 3], lambda p, m: straight(truth.chains(m))),
        ("split", 3, [k for k in season if c[k]["hail"] or c[k]["wind"] or c[k]["tornado"]], lambda p, m: split(m)),
        ("squall-line", 3, [k for k in season if c[k]["wind"] >= 20 and c[k]["hail"] <= 3],
         lambda p, m: bool(m) and np.median([x["kt"] for x in m]) >= 35),
        ("hail-no-tornado", 3, [k for k in season if c[k]["hail"] >= 5 and not c[k]["tornado"] and not tracks.get(k)],
         lambda p, m: bool(m)),
    ]
    rng, dates, out = random.Random(SEED), set(), []
    for name, n, pool, test in groups:
        pool = sorted(pool)
        rng.shuffle(pool)
        got, used, tried = [], set(), 0

        def walk(keys, want):
            nonlocal tried
            for k in keys:
                if len(got) >= want:
                    return
                if k[0] in used or k[1] in dates:
                    continue
                tried += 1
                polys, ms = warned(k)
                if not polys or not test(polys, ms):
                    continue
                s, e, w = busiest(polys, k[1])
                used.add(k[0]), dates.add(k[1])
                got.append(dict(id=f"{k[1]}-{k[0]}", office=k[0], day=k[1], group=name, split=SPLIT[len(got)],
                                start=f"{s:%Y-%m-%dT%H:%MZ}", end=f"{e:%Y-%m-%dT%H:%MZ}", warnings=w,
                                survey_tracks=tracks.get(k, 0), **{r + "_reports": v for r, v in c[k].items()}))

        walk([k for k in pool if k[1] >= V3], 1)
        walk(pool, n)
        print(f"{name}: {len(pool)} days in the pool, {tried} checked, {len(got)} taken", file=sys.stderr)
        out += got
    json.dump(out, sys.stdout, indent=1)
    print()


if __name__ == "__main__":
    main()
