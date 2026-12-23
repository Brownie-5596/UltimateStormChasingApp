"""Hail: where the biggest stones probably fell (whole day), and where some may still be on the ground (right now).

Radar hail size (MESH) is an estimate of the largest stone and often runs too big. How long hail lasts on the ground
has no data source: that part is a rough guess and is labeled so.
"""
from __future__ import annotations

from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
from shapely import contains_xy

from . import area as ar
from . import mrms, net
from .rank import _max3
from .roads import Roads

INCH = 25.4
MIN_IN = 1.25               # smaller is not worth a list entry
SPACING_KM = 8
MELT = 0.02                 # mm of diameter lost per minute per degree C above freezing. A guess, never measured here.
NOW_MINUTES = 90
NOW_MIN_IN = 1.0


def _spots(g: mrms.Grid, score, area, roads: Roads | None, n: int, road_km: float):
    rows, cols = np.nonzero((score > 0) & (score >= _max3(score, 2)))
    lat, lon = g.lat(rows), g.lon(cols)
    keep = contains_xy(area, lon, lat)
    rows, cols = rows[keep], cols[keep]
    out = []
    for i in np.argsort(-score[rows, cols], kind="stable"):
        if len(out) >= n:
            break
        la, lo = float(g.lat(rows[i])), float(g.lon(cols[i]))
        if any(ar.km(o["_at"][0], o["_at"][1], la, lo) < SPACING_KM for o in out):
            continue
        rd = roads.nearest(la, lo, road_km) if roads else dict(lat=la, lon=lo, name="", kind="", km=0.0)
        if rd:
            out.append(dict(_at=(la, lo), _cell=(int(rows[i]), int(cols[i])), lat=rd["lat"], lon=rd["lon"], road=rd["name"],
                            kmFromRadarPeak=round(rd["km"], 2)))
    return out


def _clean(rows):
    return [dict(rank=i, **{k: v for k, v in r.items() if not k.startswith("_")}) for i, r in enumerate(rows, 1)]


def biggest(peak: mrms.Peak, area, roads: Roads | None, n: int = 10, road_km: float = 3.0) -> list[dict]:
    """Places with the largest radar-estimated hail over the window, for looking at damage afterward."""
    v = np.where(peak.grid.values >= MIN_IN * INCH, peak.grid.values, 0)
    out = _spots(peak.grid, v, area, roads, n, road_km)
    for r in out:
        rc = r["_cell"]
        r |= dict(radarHailInches=round(float(peak.grid.values[rc]) / INCH, 2), time=f"{peak.time_at(*rc):%Y-%m-%dT%H:%M:%SZ}",
                  timeWithinMinutes=15)
    return _clean(out)


def left_mm(size_mm, minutes, temp_c):
    """Guess at the diameter left after lying on the ground this long."""
    return np.maximum(0, size_mm - MELT * np.maximum(temp_c, 0) * minutes)


def on_the_ground(area, as_of: datetime, cache: Path | None, roads: Roads | None, n: int = 5, log=lambda s: None):
    """Where the biggest stones may still be lying at as_of. Returns the list and notes."""
    box, notes = ar.bounds(area, 5), ["How much is left is a rough guess: nothing measures hail on the ground."]
    size = when = ref = None
    got = 0
    for back in range(NOW_MINUTES, -1, -6):
        t = as_of - timedelta(minutes=back)
        g = mrms.fetch(mrms.HAIL_NOW, t, cache, box)
        if g is None:
            continue
        got += 1
        if size is None:
            size, when, ref = np.zeros_like(g.values), np.zeros(g.values.shape, np.float32), g
        m = g.values > size
        size[m], when[m] = g.values[m], (as_of - g.time).total_seconds() / 60
    if size is None:
        raise net.SourceDown(f"MRMS hail: no files in the {NOW_MINUTES} minutes before {as_of:%Y-%m-%d %H:%M} UTC")
    if got < NOW_MINUTES // 6:
        notes.append(f"Only {got} of {NOW_MINUTES // 6 + 1} radar hail files were there.")
    temp = None
    try:
        temp = mrms.fetch(mrms.TEMP, as_of, cache, box, timedelta(hours=3))
    except net.SourceDown as e:
        log(str(e))
    if temp is None or temp.values.shape != size.shape:
        notes.append("No surface temperature, so 20 C was assumed for melting.")
        tc = np.full(size.shape, 20.0, np.float32)
    else:
        tc = np.where(temp.values < -90, 20.0, temp.values)
        notes.append(f"Surface temperature from {temp.time:%H:%M} UTC.")
    left = np.where(size >= NOW_MIN_IN * INCH, left_mm(size, when, tc), 0)
    left[left < 0.5 * INCH] = 0
    out = _spots(ref, left, area, roads, n, 3.0)
    for r in out:
        rc = r["_cell"]
        r |= dict(radarHailInches=round(float(size[rc]) / INCH, 2), minutesSincePeak=int(when[rc]),
                  surfaceTempF=round(float(tc[rc]) * 9 / 5 + 32), roughGuessInchesLeft=round(float(left[rc]) / INCH, 2))
    return _clean(out), notes
