"""MRMS files from NOAA's open archive: the strongest value over a window, and when it happened.

Units: rotation (azimuthal shear) files are in 0.001 per second; hail size (MESH) in millimeters. Times are UTC.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from . import net
from .grib import Grid, decode

BUCKET = "https://noaa-mrms-pds.s3.amazonaws.com/"
ROT_LOW = "RotationTrack30min_00.50"     # 0-2 km above ground
ROT_MID = "RotationTrackML30min_00.50"   # 3-6 km above ground
HAIL = "MESH_Max_30min_00.50"
HAIL_NOW = "MESH_00.50"
TEMP = "Model_SurfaceTemp_00.50"
STEP = timedelta(minutes=30)


def list_day(product: str, day: datetime, cache: Path | None) -> list[tuple[datetime, str]]:
    prefix = f"CONUS/{product}/{day:%Y%m%d}/"
    # A day still being written must not be cached, or later runs would miss its newer files.
    done = datetime.now(timezone.utc) > day.replace(hour=0, minute=0, second=0, microsecond=0) + timedelta(hours=26)
    body = net.get(BUCKET, {"list-type": "2", "prefix": prefix},
                   cache / "mrms" / f"{product}-{day:%Y%m%d}.xml" if cache and done else None).decode()
    out = []
    for key in re.findall(r"<Key>([^<]+)</Key>", body):
        m = re.search(r"_(\d{8}-\d{6})\.grib2\.gz$", key)
        if m:
            out.append((datetime.strptime(m[1], "%Y%m%d-%H%M%S").replace(tzinfo=timezone.utc), key))
    return sorted(out)


def fetch(product: str, t: datetime, cache: Path | None, box, max_age=timedelta(minutes=6)) -> Grid | None:
    """The newest file at or before t (never after: no peeking), cut to box. None if there is none within max_age."""
    days = {(t - max_age).date(), t.date()}
    found = [x for d in sorted(days) for x in list_day(product, datetime(d.year, d.month, d.day, tzinfo=timezone.utc), cache)
             if t - max_age <= x[0] <= t]
    if not found:
        return None
    key = found[-1][1]
    raw = net.get(BUCKET + key, cache=cache / "mrms" / key.rsplit("/", 1)[1] if cache else None, missing_ok=True)
    if raw is None:
        return None
    g = decode(raw, box)
    g.time = found[-1][0]
    return g


@dataclass
class Peak:
    """The strongest value in each cell over the window, and the end time of the half hour it fell in."""
    grid: Grid
    when: np.ndarray            # index into times, -1 where nothing was seen
    times: list[datetime]
    missing: list[datetime] = field(default_factory=list)

    def time_at(self, r: int, c: int) -> datetime | None:
        """Middle of the half hour of the peak: right to within 15 minutes."""
        i = self.when[r, c]
        return None if i < 0 else self.times[i] - STEP / 2


def half_hours(start: datetime, end: datetime) -> list[datetime]:
    n = max(1, int(np.ceil((end - start) / STEP)))
    return [min(start + STEP * (i + 1), end) for i in range(n)]


def peak(product: str, start: datetime, end: datetime, box, cache: Path | None, log=lambda s: None) -> Peak:
    times, missing, best, when, ref = half_hours(start, end), [], None, None, None
    for i, t in enumerate(times):
        g = fetch(product, t, cache, box)
        if g is None:
            missing.append(t)
            continue
        v = np.where(g.values > 0, g.values, 0)  # negative numbers mean "no data" or "no coverage"
        if best is None:
            best, when, ref = np.zeros_like(v), np.full(v.shape, -1, np.int16), g
        m = v > best
        best[m], when[m] = v[m], i
    if best is None:
        raise net.SourceDown(f"MRMS {product}: no files between {start:%Y-%m-%d %H:%M} and {end:%Y-%m-%d %H:%M} UTC")
    log(f"{product}: {len(times) - len(missing)} of {len(times)} files")
    return Peak(Grid(best, ref.lat0, ref.lon0, ref.step), when, times, missing)
