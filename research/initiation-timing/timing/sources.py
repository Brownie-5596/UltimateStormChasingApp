"""Reads model fields and radar from the public archives (NOAA Open Data on Amazon, no key needed).

Only the records needed are downloaded, and only the piece around the target is kept.
"""
from __future__ import annotations

import gzip
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from functools import lru_cache
from pathlib import Path
from threading import Lock
from typing import Callable

import eccodes
import numpy as np

from .geo import NX, NY, ModelWindow, RadarWindow
from .net import NotThere, fetch, list_keys

HOUR = timedelta(hours=1)
_decode_lock = Lock()       # one decode at a time: keeps the load to one processor core


@dataclass(frozen=True)
class Model:
    name: str
    path: Callable[[datetime, int], str]            # (run, forecast hour) -> address of the hourly file
    long_hours: int                                 # length of the 00, 06, 12, 18Z runs
    short_hours: int = 0                            # length of the other runs, 0 = there are none
    quarter: Callable[[datetime, int], str] | None = None   # the file with 15-minute steps
    ready_minutes: int = 120                        # usual wait until a run is worth asking for

    def length(self, run: datetime) -> int:
        return self.long_hours if run.hour % 6 == 0 else self.short_hours


def _s3(bucket: str, text: str) -> Callable[[datetime, int], str]:
    return lambda run, fh: f"https://{bucket}.s3.amazonaws.com/" + text.format(d=run, f=fh)


HRRR = Model("HRRR", _s3("noaa-hrrr-bdp-pds", "hrrr.{d:%Y%m%d}/conus/hrrr.t{d:%H}z.wrfsfcf{f:02d}.grib2"), 48, 18,
             _s3("noaa-hrrr-bdp-pds", "hrrr.{d:%Y%m%d}/conus/hrrr.t{d:%H}z.wrfsubhf{f:02d}.grib2"), 60)
RRFS = Model("RRFS", _s3("noaa-rrfs-ops-pds", "rrfs.{d:%Y%m%d}/{d:%H}/rrfs.t{d:%H}z.2dfld.3km.f{f:03d}.conus.grib2"), 84, 18,
             _s3("noaa-rrfs-ops-pds", "rrfs.{d:%Y%m%d}/{d:%H}/rrfs.t{d:%H}z.2dfld.3km.subh.f{f:03d}.conus.grib2"), 95)
MEMBERS = [Model(f"RRFS member {m}", _s3("noaa-rrfs-ops-pds", "rrfsens.{d:%Y%m%d}/{d:%H}/m00" + str(m) + "/rrfs.t{d:%H}z.m00"
                 + str(m) + ".2dfldnomads.3km.f{f:03d}.conus.grib2"), 60) for m in range(1, 6)]
NAM = Model("NAM 3 km", _s3("noaa-nam-pds", "nam.{d:%Y%m%d}/nam.t{d:%H}z.conusnest.hiresf{f:02d}.tm00.grib2"), 60)
REFS = Model("REFS chance", _s3("noaa-rrfs-ops-pds",
             "refs.{d:%Y%m%d}/{d:%H}/ensprod/refs.t{d:%H}z.prob.f{f:02d}.conus.grib2"), 60)

# What each field is called in the files' index. Several patterns: the first one found is used.
FIELDS = {
    "refc": [r":REFC:entire atmosphere[^:]*:(\d+ hour|\d+ min) fcst:(ENS=\S+)?$"],
    "ref10c": [r":REFD:263 K level:\d+-\d+ hour max fcst:", r":REFD:263 K level:\d+ hour fcst:"],
    "uh": [r":MXUPHL:5000-2000 m above ground:\d+-\d+ hour max fcst:"],
    "cape": [r":CAPE:90-0 mb above ground:"],
    "cin": [r":CIN:90-0 mb above ground:"],
    "chance40": [r":REFC:[^:]*:[^:]*:prob >40:"],
}


@lru_cache(maxsize=512)
def _index_file(url: str) -> tuple[bytes, datetime | None]:
    return fetch(url + ".idx")


@lru_cache(maxsize=512)
def index(url: str) -> list[tuple[int, int | None, str]]:
    """The file's records as (first byte, last byte, description)."""
    lines = [ln for ln in _index_file(url)[0].decode().splitlines() if ln.count(":") >= 3]
    starts = [int(ln.split(":")[1]) for ln in lines]
    out = []
    for k, ln in enumerate(lines):
        nxt = next((s for s in starts[k + 1:] if s > starts[k]), None)
        out.append((starts[k], None if nxt is None else nxt - 1, ln))
    return out


def find_record(records, field: str, minutes: int | None = None):
    for pattern in FIELDS[field]:
        for first, last, line in records:
            wanted = f":{minutes} min fcst:" in line if minutes else " min fcst:" not in line
            if wanted and re.search(pattern, line):
                return first, last
    return None


def _values(data: bytes, shape: tuple[int, int], valid: datetime | None = None) -> np.ndarray:
    """Unpacks one record. With `valid` given, refuses a record that is for another time."""
    with _decode_lock:
        h = eccodes.codes_new_from_message(data)
        try:
            eccodes.codes_set(h, "missingValue", -9999)
            if (eccodes.codes_get(h, "Nj"), eccodes.codes_get(h, "Ni")) != shape:
                raise ValueError("The file's grid isn't the one expected.")
            if valid:
                stamp = f"{eccodes.codes_get(h, 'validityDate')}{eccodes.codes_get(h, 'validityTime'):04d}"
                if stamp != f"{valid:%Y%m%d%H%M}":
                    raise ValueError(f"The record is for {stamp}, expected {valid:%Y%m%d%H%M}")
            return eccodes.codes_get_values(h).reshape(shape)
        finally:
            eccodes.codes_release(h)


class ModelData:
    """Fields around one target, kept on disk so nothing is downloaded twice."""

    def __init__(self, window: ModelWindow, cache: Path | None = None, deadline: datetime | None = None):
        self.window, self.cache, self.deadline = window, cache, deadline
        self.late: list[str] = []       # files not used because they were uploaded after the deadline

    def field(self, model: Model, run: datetime, valid: datetime, field: str) -> np.ndarray:
        """The field at a valid time. Raises NotThere if the archive doesn't have it (or didn't yet, by the deadline)."""
        minutes = round((valid - run).total_seconds() / 60)
        fh = -(-minutes // 60)
        quarter = minutes % 60 != 0
        if fh < 1 or fh > model.length(run) or (quarter and not model.quarter):
            raise NotThere(f"{model.name} {run:%d %HZ} has nothing for {valid:%H:%MZ}")
        w = self.window
        path = self.cache and self.cache / f"{model.name.replace(' ', '')}-{run:%Y%m%d%H}-{minutes}-{field}-{w.i}-{w.j}-{w.half}.npz"
        if path and path.exists():
            with np.load(path) as z:
                part, uploaded = z["part"], float(z["uploaded"])
        else:
            url = (model.quarter if quarter else model.path)(run, fh)
            try:
                records = index(url)
            except NotThere:
                if quarter or not model.quarter:
                    raise
                url = model.quarter(run, fh)    # RRFS runs outside 00, 03, 06... Z only have the 15-minute files
                records = index(url)
            rec = find_record(records, field, minutes if quarter else None)
            if rec is None:
                raise NotThere(f"{url} has no {field}")
            data, stamp = fetch(url, start=rec[0], end=rec[1])
            values = _values(data, (NY, NX), valid)
            part, uploaded = w.cut(values).astype(np.float32), stamp.timestamp() if stamp else np.nan
            if path:
                path.parent.mkdir(parents=True, exist_ok=True)
                np.savez_compressed(path, part=part, uploaded=uploaded)
        if self.deadline and uploaded > self.deadline.timestamp():
            self.late.append(f"{model.name} {run:%Y-%m-%d %HZ} {field} for {valid:%H:%MZ}")
            raise NotThere("uploaded after the deadline")
        return part

    def has(self, model: Model, run: datetime, valid: datetime) -> bool:
        """Is the run's file for this hour up (and was it, by the deadline)?"""
        for path in (model.path, model.quarter):
            try:
                stamp = path and _index_file(path(run, round((valid - run) / HOUR)))[1]
            except NotThere:
                continue
            if path:
                return not (self.deadline and stamp and stamp > self.deadline)
        return False


class Radar:
    """MRMS reflectivity at the -10 C level."""
    BUCKET = "noaa-mrms-pds"
    PRODUCT = "Reflectivity_-10C_00.50"

    def __init__(self, lat: float, lon: float, keep_km: float = 200, cache: Path | None = None):
        self.window = RadarWindow(lat, lon, keep_km)
        self.keep_km, self.cache, self.tag = keep_km, cache, f"{lat:.3f}{lon:.3f}-{keep_km:g}"
        self._keys: dict[str, dict[datetime, str]] = {}

    def _times(self, day: str) -> dict[datetime, str]:
        if day not in self._keys:
            keys = list_keys(self.BUCKET, f"CONUS/{self.PRODUCT}/{day}/")
            self._keys[day] = {datetime.strptime(m[1], "%Y%m%d-%H%M%S").replace(tzinfo=timezone.utc): k
                               for k in keys if (m := re.search(r"_(\d{8}-\d{6})\.grib2\.gz$", k))}
        return self._keys[day]

    def at(self, when: datetime) -> np.ndarray:
        """The scan nearest to `when`, at most 4 minutes away. Raises NotThere if there is none."""
        path = self.cache and self.cache / f"MRMS-{when:%Y%m%d%H%M}-{self.tag}.npz"
        if path and path.exists():
            with np.load(path) as z:
                return z["part"]
        times = self._times(f"{when:%Y%m%d}")
        near = min(times, key=lambda t: abs(t - when), default=None)
        if near is None or abs(near - when) > timedelta(minutes=4):
            raise NotThere(f"No radar file near {when:%Y-%m-%d %H:%MZ}")
        raw = gzip.decompress(fetch(f"https://{self.BUCKET}.s3.amazonaws.com/{times[near]}")[0])
        values = _values(raw, (3500, 7000))
        part = values[self.window.rows, self.window.cols].astype(np.float32)
        if path:
            path.parent.mkdir(parents=True, exist_ok=True)
            np.savez_compressed(path, part=part)
        return part
