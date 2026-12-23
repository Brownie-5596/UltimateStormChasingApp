"""HRRR fields by byte range from NOAA's public archive, cropped to a box. Nothing is ever filled in: a field that
can't be downloaded raises, or is reported missing by the caller."""
from __future__ import annotations

import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
import requests
from pyproj import Transformer

BASE = "https://noaa-hrrr-bdp-pds.s3.amazonaws.com"
AGENT = {"User-Agent": "drift-map-research"}
CRS = "+proj=lcc +lat_1=38.5 +lat_2=38.5 +lat_0=38.5 +lon_0=-97.5 +R=6371229 +units=m +no_defs"
DX, NX, NY = 3000.0, 1799, 1059
_TO_XY = Transformer.from_crs("EPSG:4326", CRS, always_xy=True)
_TO_LL = Transformer.from_crs(CRS, "EPSG:4326", always_xy=True)
X0, Y0 = _TO_XY.transform(-122.719528, 21.138123)

FIELDS = {
    "t2": ("TMP:2 m above ground", None), "u": ("UGRD:10 m above ground", None),
    "v": ("VGRD:10 m above ground", None), "gust": ("GUST:surface", None),
    "snod": ("SNOD:surface", None), "swe": ("WEASD:surface", "inst"),
    "asnow": ("ASNOW:surface", "acc0"), "prate": ("PRATE:surface", None), "csnow": ("CSNOW:surface", None),
}


@dataclass(frozen=True)
class Window:
    """A rectangle of HRRR grid cells (i to the east, j to the north)."""
    i0: int
    i1: int
    j0: int
    j1: int

    @classmethod
    def around(cls, west, south, east, north):
        lon = np.concatenate([np.linspace(west, east, 50)] * 2 + [np.full(50, west), np.full(50, east)])
        lat = np.concatenate([np.full(50, south), np.full(50, north)] + [np.linspace(south, north, 50)] * 2)
        i, j = cell(lon, lat)
        return cls(max(int(i.min()) - 1, 0), min(int(i.max()) + 3, NX), max(int(j.min()) - 1, 0),
                   min(int(j.max()) + 3, NY))

    @property
    def shape(self):
        return self.j1 - self.j0, self.i1 - self.i0

    def lonlat(self):
        i, j = np.meshgrid(np.arange(self.i0, self.i1), np.arange(self.j0, self.j1))
        return _TO_LL.transform(X0 + i * DX, Y0 + j * DX)

    def index(self, lon, lat):
        """Nearest cell of each point, as (row, column) in this window; -1 when outside."""
        i, j = cell(lon, lat)
        c, r = np.rint(i).astype(int) - self.i0, np.rint(j).astype(int) - self.j0
        bad = (r < 0) | (c < 0) | (r >= self.shape[0]) | (c >= self.shape[1])
        return np.where(bad, -1, r), np.where(bad, -1, c)


def cell(lon, lat):
    x, y = _TO_XY.transform(np.asarray(lon, float), np.asarray(lat, float))
    return (x - X0) / DX, (y - Y0) / DX


def url(cycle: datetime, fhour: int) -> str:
    return f"{BASE}/hrrr.{cycle:%Y%m%d}/conus/hrrr.t{cycle:%H}z.wrfsfcf{fhour:02d}.grib2"


def pick(idx_text: str, name: str, fhour: int):
    """(start, end) bytes of a field from an .idx file; end is None for the last message."""
    want, kind = FIELDS[name]
    rows = [line.split(":") for line in idx_text.strip().splitlines()]
    for n, r in enumerate(rows):
        if f"{r[3]}:{r[4]}" != want:
            continue
        accumulated = " acc " in r[5]
        if kind == "inst" and accumulated:
            continue
        if kind == "acc0" and not (accumulated and r[5].startswith("0-")):
            continue
        start = int(r[1])
        end = next((int(q[1]) - 1 for q in rows[n + 1:] if int(q[1]) > start), None)
        return start, end
    raise LookupError(f"{name} is not in this HRRR file (f{fhour:02d})")


def _get(u, headers=None, tries=4):
    for k in range(tries):
        try:
            r = requests.get(u, headers={**AGENT, **(headers or {})}, timeout=60)
            if r.status_code == 404:
                raise FileNotFoundError(u)
            r.raise_for_status()
            return r
        except (requests.RequestException, ConnectionError):
            if k == tries - 1:
                raise
            time.sleep(2 * (k + 1))


def decode(data: bytes, win: Window) -> np.ndarray:
    import eccodes
    h = eccodes.codes_new_from_message(data)
    try:
        if (eccodes.codes_get(h, "Nx"), eccodes.codes_get(h, "Ny")) != (NX, NY):
            raise ValueError("not the HRRR CONUS grid")
        if eccodes.codes_get(h, "jScansPositively") != 1:
            raise ValueError("unexpected scan order")
        eccodes.codes_set(h, "missingValue", 1e20)
        a = eccodes.codes_get_values(h).reshape(NY, NX)
    finally:
        eccodes.codes_release(h)
    a = a[win.j0:win.j1, win.i0:win.i1].astype("f4")
    return np.where(a > 1e19, np.nan, a)


def load(cycle: datetime, fhour: int, names, win: Window, cache: Path) -> dict[str, np.ndarray]:
    """The named fields. Winds stay relative to the grid; use `earth_wind`."""
    f = cache / f"hrrr_{cycle:%Y%m%d%H}_f{fhour:02d}_{win.i0}_{win.j0}_{win.i1}_{win.j1}.npz"
    have = dict(np.load(f)) if f.exists() else {}
    missing = [n for n in names if n not in have]
    if missing:
        u = url(cycle, fhour)
        idx = _get(u + ".idx").text
        for n in missing:
            a, b = pick(idx, n, fhour)
            have[n] = decode(_get(u, {"Range": f"bytes={a}-{'' if b is None else b}"}).content, win)
        f.parent.mkdir(parents=True, exist_ok=True)
        np.savez_compressed(f, **have)
    return {n: have[n] for n in names}


def load_many(jobs, names, win, cache, workers=4):
    """[(cycle, fhour)] -> list of field dicts, in order."""
    with ThreadPoolExecutor(workers) as ex:
        return list(ex.map(lambda j: load(j[0], j[1], names, win, cache), jobs))


def earth_wind(u, v, lon):
    """Grid-relative wind -> (speed m/s, direction the wind comes FROM in degrees true)."""
    ang = np.sin(np.radians(38.5)) * np.radians(np.asarray(lon) + 97.5)
    ue = np.cos(ang) * u + np.sin(ang) * v
    ve = -np.sin(ang) * u + np.cos(ang) * v
    return np.hypot(ue, ve), np.degrees(np.arctan2(-ue, -ve)) % 360


def latest_cycle(now: datetime, need_hours: int) -> datetime:
    """Newest cycle whose hours 1..need_hours are all on the server."""
    c = now.replace(minute=0, second=0, microsecond=0, tzinfo=None)
    for back in range(0, 30):
        cyc = c - timedelta(hours=back)
        if need_hours > 18 and cyc.hour % 6:
            continue
        try:
            for h in sorted({1, need_hours // 2, need_hours - 1, need_hours}):
                _get(url(cyc, max(h, 1)) + ".idx", tries=2)
            return cyc
        except FileNotFoundError:
            continue
    raise RuntimeError("No complete HRRR cycle found in the last 30 hours")
