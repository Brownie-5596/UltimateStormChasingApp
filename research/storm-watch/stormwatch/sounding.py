"""Closest weather balloon: Bunkers storm motions and the freezing level."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from . import geo, net

SITES = {"KBIS": (46.77, -100.75), "KABR": (45.45, -98.41), "KMPX": (44.85, -93.56), "KINL": (48.57, -93.40),
         "KUNR": (44.07, -103.21), "KLBF": (41.13, -100.68), "KOAX": (41.32, -96.37), "KTOP": (39.07, -95.63),
         "KDDC": (37.76, -99.97), "KDVN": (41.61, -90.58), "KGRB": (44.48, -88.13), "KILX": (40.15, -89.34),
         "KSGF": (37.24, -93.40), "KOUN": (35.18, -97.44), "KDNR": (39.75, -104.87)}
READY = timedelta(hours=2)


def _winds(profile, z0):
    rows = [(p["hght"] - z0, p["drct"], p["sknt"]) for p in profile
            if None not in (p["hght"], p["drct"], p["sknt"]) and p["hght"] >= z0]
    if len(rows) < 6:
        return None
    z, d, s = np.array(sorted(rows), float).T
    return z, -s * geo.KT * np.sin(np.radians(d)), -s * geo.KT * np.cos(np.radians(d))


def bunkers(profile):
    """(right mover, left mover, mean wind) as (east, north) m/s: the 0-6 km mean wind and 7.5 m/s off the shear."""
    lows = [p for p in profile if p["tmpc"] is not None and p["hght"] is not None]
    if not lows:
        return None
    w = _winds(profile, lows[0]["hght"])
    if w is None or w[0][-1] < 6000:
        return None
    z, u, v = w
    g = np.arange(0, 6001, 250.0)
    u, v = np.interp(g, z, u), np.interp(g, z, v)
    mean = np.array([u.mean(), v.mean()])
    shear = np.array([u[22:].mean() - u[:3].mean(), v[22:].mean() - v[:3].mean()])
    n = np.hypot(*shear)
    if n < 1:
        return None
    off = 7.5 * np.array([shear[1], -shear[0]]) / n
    return mean + off, mean - off, mean


def freezing_km(profile):
    """Lowest height above sea level where it drops below 0 C, or None."""
    rows = sorted((p["hght"], p["tmpc"]) for p in profile if p["hght"] is not None and p["tmpc"] is not None)
    for (z0, t0), (z1, t1) in zip(rows, rows[1:]):
        if t0 > 0 >= t1:
            return (z0 + (z1 - z0) * t0 / (t0 - t1)) / 1000
    return None


def nearest(lat, lon, now: datetime, cache: Path | None = None) -> dict | None:
    """The newest usable sounding from the closest sites (launch time plus two hours must have passed)."""
    t = now - READY
    t = t.replace(hour=t.hour // 12 * 12, minute=0, second=0, microsecond=0)
    order = sorted(SITES, key=lambda s: float(geo.km(lat, lon, *SITES[s])))[:3]
    for when in (t, t - timedelta(hours=12)):
        for s in order:
            d = net.get_json("https://mesonet.agron.iastate.edu/json/raob.py", {"ts": f"{when:%Y%m%d%H%M}", "station": s},
                             cache / "raob" / f"{s}-{when:%Y%m%d%H}.json" if cache else None)
            if not d.get("profiles"):
                continue
            p = d["profiles"][0]["profile"]
            b = bunkers(p)
            if b is not None:
                return dict(site=s, time=when.replace(tzinfo=timezone.utc), right=b[0], left=b[1], mean=b[2],
                            freezing_km=freezing_km(p), right_toward=float(geo.toward(*b[0])))
    return None
