"""Checks past runs against airport visibility (ASOS/AWOS, from the Iowa Environmental Mesonet)."""
from __future__ import annotations

import csv
import io
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np

from .land import download

IEM = "https://mesonet.agron.iastate.edu/cgi-bin/request/asos.py"


def observations(states, start: datetime, end: datetime, work: Path):
    """{hour: [(lon, lat, visibility miles, wind kt)]}: each station's lowest visibility within 30 minutes of the hour.
    Readings with no visibility are dropped, never counted as clear."""
    params = [("data", d) for d in ("vsby", "sknt")] + [("network", f"{s}_ASOS") for s in states] + [
        ("tz", "Etc/UTC"), ("format", "onlycomma"), ("latlon", "yes"), ("missing", "empty"), ("trace", "empty"),
        ("report_type", "3"), ("report_type", "4"),
        ("sts", f"{start - timedelta(hours=1):%Y-%m-%dT%H:%MZ}"), ("ets", f"{end + timedelta(hours=1):%Y-%m-%dT%H:%MZ}")]
    f = download(IEM, work / "asos" / f"{'_'.join(states)}_{start:%Y%m%d%H}_{end:%Y%m%d%H}.csv", params)
    low = {}
    for r in csv.DictReader(io.StringIO(f.read_text())):
        if not r.get("vsby"):
            continue
        t = datetime.strptime(r["valid"], "%Y-%m-%d %H:%M")
        hour = (t + timedelta(minutes=30)).replace(minute=0)
        k = (hour, r["station"])
        v, w = float(r["vsby"]), float(r["sknt"] or "nan")
        old = low.get(k)
        low[k] = (float(r["lon"]), float(r["lat"]), min(v, old[2]) if old else v, np.fmax(w, old[3]) if old else w)
    hours = {}
    for (hour, _), row in low.items():
        if start <= hour <= end:
            hours.setdefault(hour, []).append(row)
    return hours


def pairs(weather, obs):
    """(forecast chance, observed visibility, model wind kt, observed wind kt) at every station and hour."""
    p, v, w, o = [], [], [], []
    for n, t in enumerate(weather.times):
        if not obs.get(t):
            continue
        a = np.array(obs[t])
        r, c = weather.window.index(a[:, 0], a[:, 1])
        k = r >= 0
        p += list(weather.p_half[n, r[k], c[k]])
        w += list(weather.wind[n, r[k], c[k]] * 1.944)
        v += list(a[k, 2])
        o += list(a[k, 3])
    return tuple(np.array(x) for x in (p, v, w, o))


def scores(p, vis, limit=0.5, cut=0.25):
    """Hits, misses and false alarms at a chance cut-off, plus the Brier skill against always saying the average."""
    hit = vis <= limit
    yes = p >= cut
    a, b, c = int((yes & hit).sum()), int((yes & ~hit).sum()), int((~yes & hit).sum())
    base = hit.mean()
    ref = base * (1 - base)
    div = lambda x, y: x / y if y else float("nan")
    return {"n": len(p), "observed": int(hit.sum()), "pod": div(a, a + c), "far": div(b, a + b),
            "csi": div(a, a + b + c), "brier_skill": 1 - div(((p - hit) ** 2).mean(), ref), "mean_chance": float(p.mean()),
            "observed_rate": float(base)}


def reliability(p, vis, limit=0.5, edges=(0, .05, .1, .25, .5, .8, 1.0001)):
    """[(low, high, count, mean chance, how often it really happened)]"""
    out = []
    for lo, hi in zip(edges, edges[1:]):
        k = (p >= lo) & (p < hi)
        if k.any():
            out.append((lo, min(hi, 1.0), int(k.sum()), float(p[k].mean()), float((vis[k] <= limit).mean())))
    return out
