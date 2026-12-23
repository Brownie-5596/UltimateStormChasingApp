"""What really happened (first 35 dBZ at -10 C, first lightning), and how the pings compare. Rules: cases/PROTOCOL.md."""
from __future__ import annotations

import math
from collections import defaultdict

import numpy as np
from scipy import ndimage
from scipy.spatial import cKDTree

from .detect import NEAR_KM, QUIET_S, STORM_DBZ, RadarFrame, big_enough
from .sources import HALF_KM

AHEAD_S = 3600
LATE_S = 1800
EVENT_START_S = 1800


def radar_events(radar: list[RadarFrame], level: float = STORM_DBZ, min_pixels: int = 4, persist: bool = True):
    """[(time, east, north)] of every new storm.

    A cell is at least min_pixels touching pixels, still there within 10 km in the next file. It's a new storm when no
    cell was within 20 km in the 30 minutes before.
    """
    trees = [cKDTree(p) if len(p) else None for p in (r.points[big_enough(r.dbz >= level, min_pixels)] for r in radar)]
    cells: list[list] = []                      # per file: [(size, centre, pixels)]
    for i, r in enumerate(radar):
        labels, _ = ndimage.label(r.dbz >= level, structure=np.ones((3, 3)))
        found = []
        for k, sl in enumerate(ndimage.find_objects(labels), 1):
            mask = labels[sl] == k
            if mask.sum() < min_pixels:
                continue
            pts = r.points[sl][mask]
            if persist and (i + 1 >= len(radar) or trees[i + 1] is None or
                            not np.isfinite(trees[i + 1].query(pts, distance_upper_bound=10)[0]).any()):
                continue
            found.append((int(mask.sum()), pts.mean(axis=0), pts))
        cells.append(found)
    seen = [cKDTree(np.concatenate([c[2] for c in found])) if found else None for found in cells]
    events = []
    for i, r in enumerate(radar):
        before = [seen[j] for j in range(i) if r.time - radar[j].time <= QUIET_S and seen[j] is not None]
        kept: list = []             # two new cells close together in one file are one start: the biggest
        for _, (e, n), pts in sorted(cells[i], key=lambda c: -c[0]):
            if any(np.isfinite(t.query(pts, distance_upper_bound=NEAR_KM)[0]).any() for t in before):
                continue
            if all(math.hypot(e - a, n - b) > NEAR_KM for a, b in kept):
                kept.append((e, n))
        events += [(r.time, float(e), float(n)) for e, n in kept]
    return events


def flash_events(flashes: np.ndarray):
    """[(time, east, north)] of first lightning. A lone flash (no other within 20 km and 10 minutes) doesn't count."""
    if not len(flashes):
        return []
    f = flashes[np.argsort(flashes[:, 0], kind="stable")]
    real = np.array([((np.hypot(f[:, 1] - e, f[:, 2] - n) <= NEAR_KM) & (np.abs(f[:, 0] - t) <= 600)).sum() > 1
                     for t, e, n in f])
    f = f[real]
    events = []
    for i, (t, e, n) in enumerate(f):
        if not ((np.hypot(f[:i, 1] - e, f[:i, 2] - n) <= NEAR_KM) & (t - f[:i, 0] <= QUIET_S)).any():
            events.append((float(t), float(e), float(n)))
    return events


def countable(events, window):
    return [ev for ev in events if window["start"] + EVENT_START_S <= ev[0] <= window["end"]
            and abs(ev[1]) <= HALF_KM and abs(ev[2]) <= HALF_KM]


def place_at(path: list, motion: tuple[float, float], t: float) -> tuple[float, float]:
    """Where a tower was at time t. After its last sighting it's carried forward by its motion."""
    if t >= path[-1][0]:
        dt = t - path[-1][0]
        return path[-1][1] + motion[0] * dt, path[-1][2] + motion[1] * dt
    times = [p[0] for p in path]
    return float(np.interp(t, times, [p[1] for p in path])), float(np.interp(t, times, [p[2] for p in path]))


def paths_of(rows: list[dict]) -> dict[int, tuple[list, tuple[float, float]]]:
    out: dict[int, list] = defaultdict(list)
    motion = {}
    for r in rows:
        out[r["tower"]].append((r["time"], r["east"], r["north"]))
        motion[r["tower"]] = (r["motion_e"], r["motion_n"])
    return {k: (v, motion[k]) for k, v in out.items()}


def first_event(ping_time: float, path, motion, events, lo: float = 0.0, hi: float = AHEAD_S):
    """Index and lead (s) of the soonest event within NEAR_KM of the tower, lo < lead <= hi. None if none."""
    best = None
    for i, (t, e, n) in enumerate(events):
        lead = t - ping_time
        if lo < lead <= hi:
            pe, pn = place_at(path, motion, t)
            if math.hypot(pe - e, pn - n) <= NEAR_KM and (best is None or lead < best[1]):
                best = (i, lead)
    return best


def compare(pings: list[dict], all_events: list, window: dict) -> dict:
    """pings need in_hand, path, motion. Events outside the counted hours or box can still clear a ping,
    but only counted events make hits and misses."""
    counted = {ev for ev in countable(all_events, window)}
    caught: dict[tuple, float] = {}
    good = false = late = 0
    details = []
    for p in pings:
        all_hits = [i for i, (t, e, n) in enumerate(all_events) if 0 < t - p["in_hand"] <= AHEAD_S
                    and math.hypot(*(a - b for a, b in zip(place_at(p["path"], p["motion"], t), (e, n)))) <= NEAR_KM]
        if all_hits:
            good += 1
            for i in all_hits:
                ev = all_events[i]
                caught[ev] = max(caught.get(ev, 0), ev[0] - p["in_hand"])
            details.append(("good", min(all_events[i][0] for i in all_hits) - p["in_hand"]))
        elif first_event(p["in_hand"], p["path"], p["motion"], all_events, -LATE_S, 0):
            late += 1
            details.append(("late", None))
        else:
            false += 1
            details.append(("false", None))
    hits = {ev: lead for ev, lead in caught.items() if ev in counted}
    return {"events": len(counted), "hits": len(hits), "misses": len(counted) - len(hits), "pings": len(pings),
            "good": good, "false": false, "late": late, "leads": sorted(round(v / 60, 1) for v in hits.values()),
            "details": details}


def totals(results: list[dict]) -> dict:
    t = {k: sum(r[k] for r in results) for k in ("events", "hits", "misses", "pings", "good", "false", "late")}
    leads = sorted(x for r in results for x in r["leads"])
    pod = t["hits"] / t["events"] if t["events"] else math.nan
    judged = t["good"] + t["false"]
    far = t["false"] / judged if judged else math.nan
    # CSI from POD and FAR, because one ping can catch two starts and two pings one start.
    csi = 1 / (1 / pod + 1 / (1 - far) - 1) if pod > 0 and far < 1 else 0.0
    return {**t, "pod": pod, "far": far, "csi": csi, "leads": leads,
            "median_lead": float(np.median(leads)) if leads else math.nan}


def spread(results: list[dict], n: int = 2000, seed: int = 14) -> dict[str, tuple[float, float]]:
    """5 to 95% range of POD, FAR, CSI and median lead when whole days are redrawn at random."""
    rng = np.random.default_rng(seed)
    got = defaultdict(list)
    for _ in range(n):
        t = totals([results[i] for i in rng.integers(0, len(results), len(results))])
        for k in ("pod", "far", "csi", "median_lead"):
            if not math.isnan(t[k]):
                got[k].append(t[k])
    return {k: (float(np.percentile(v, 5)), float(np.percentile(v, 95))) for k, v in got.items()}


# Things to compare with

def detector_pings(rows: list[dict], pinged: list[dict]) -> list[dict]:
    paths = paths_of(rows)
    return [{**p, "path": paths[p["tower"]][0], "motion": paths[p["tower"]][1]} for p in pinged]


def cold_top_pings(rows: list[dict], window: dict, limit_k: float = 253.15) -> list[dict]:
    """The plain rule: a tower's first scan with a top colder than -20 C, with the same no-repeat rules."""
    done, kept = set(), []
    for r in rows:
        if r["top_k"] >= limit_k or r["tower"] in done:
            continue
        ok = r["inside"] and not r["storm_near"] and window["start"] <= r["in_hand"] <= window["end"]
        if ok and not any(r["in_hand"] - k["in_hand"] <= QUIET_S and
                          math.hypot(r["east"] - k["east"], r["north"] - k["north"]) <= NEAR_KM for k in kept):
            kept.append(r)
            done.add(r["tower"])
    return detector_pings(rows, kept)


def probability_pings(prob: list[RadarFrame], radar: list[RadarFrame], window: dict, percent: float,
                      flow: tuple[float, float], delay_s: float = 180, near_storms: bool = False) -> list[dict]:
    """NSSL's lightning probability first reaching `percent`, made into pings with the same no-repeat rules.

    Its files show up on AWS about 3 to 4 minutes after their valid time, hence the delay. It mostly reacts to storms radar already
    sees, so `near_storms` turns off the rule that keeps pings away from those.
    """
    out = []
    for ev in radar_events(prob, percent, 4, persist=False):
        now = ev[0] + delay_s
        if not (window["start"] <= now <= window["end"]) or max(abs(ev[1]), abs(ev[2])) > HALF_KM:
            continue
        if not near_storms and any(len(s) and np.hypot(s[:, 0] - ev[1], s[:, 1] - ev[2]).min() <= NEAR_KM
               for s in (r.storm_points() for r in radar if r.time + 100 <= now and now - r.time <= QUIET_S)):
            continue
        out.append({"in_hand": now, "time": ev[0], "east": ev[1], "north": ev[2],
                    "path": [ev], "motion": flow})
    return out


def chance(rows: list[dict], pings: list[dict], events: list, window: dict, tries: int = 20, seed: int = 14):
    """The same number of pings at the same times, on random other towers that weren't already near a storm."""
    rng = np.random.default_rng(seed)
    paths = paths_of(rows)
    by_time = defaultdict(list)
    for r in rows:
        if r["inside"] and not r["storm_near"]:
            by_time[r["in_hand"]].append(r)
    out = []
    for _ in range(tries):
        picked = []
        for p in pings:
            pool = by_time[p["in_hand"]]
            if pool:
                r = pool[int(rng.integers(len(pool)))]
                picked.append({**r, "path": paths[r["tower"]][0], "motion": paths[r["tower"]][1]})
        out.append(compare(picked, events, window))
    return out
