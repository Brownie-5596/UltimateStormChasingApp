"""Reads the pieces of each NOAA file that cover the box: GOES ABI and GLM, MRMS radar, HRRR instability."""
from __future__ import annotations

import gzip
import json
import os
import re
import tempfile
from concurrent.futures import ProcessPoolExecutor
from functools import partial
from multiprocessing import get_context
from datetime import datetime, timedelta, timezone

import h5py
import numpy as np

from . import geo
from . import net
from .net import RangeFile, get, goes_times, list_bucket, mrms_time

BANDS = ("C02", "C05", "C08", "C13", "C16")
HALF_KM = 150.0          # the box pings and events count in: center +- this
DATA_KM = 190.0          # what is read, so storms drifting in are known
REFL = "Reflectivity_-10C_00.50"
LTG = "LightningProbabilityNext30minGrid_scale_1"
GOES19_START = datetime(2025, 4, 7, 15, 10, tzinfo=timezone.utc)


def goes_bucket(t: datetime) -> str:
    """GOES-East was GOES-16 until 2025-04-07 1510 UTC, then GOES-19."""
    return "noaa-goes19" if t >= GOES19_START else "noaa-goes16"


def hours_between(a: datetime, b: datetime):
    t = a.replace(minute=0, second=0, microsecond=0)
    while t <= b:
        yield t
        t += timedelta(hours=1)


def list_goes(product: str, a: datetime, b: datetime, contains: str = "") -> list[tuple[str, str, int]]:
    """[(bucket, key, size)] with scan start in [a, b], in time order."""
    out = []
    for t in hours_between(a, b):
        bucket = goes_bucket(t)
        for key, size in list_bucket(bucket, f"{product}/{t:%Y}/{t.timetuple().tm_yday:03d}/{t:%H}/"):
            if contains in key and a <= goes_times(key)["s"] <= b:
                out.append((bucket, key, size))
    return sorted(out, key=lambda r: goes_times(r[1])["s"])


def _scaled(d: h5py.Dataset, sel) -> np.ndarray:
    raw = d[sel]
    out = raw.astype("float32")
    if "scale_factor" in d.attrs:
        if str(np.ravel(d.attrs.get("_Unsigned", b"false"))[0]).lower().find("true") >= 0:
            out = raw.view(raw.dtype.str.replace("i", "u")).astype("float32")
        fill = d.attrs.get("_FillValue")
        if fill is not None:
            out[raw == np.ravel(fill)[0]] = np.nan
        out = out * np.float32(np.ravel(d.attrs["scale_factor"])[0]) + np.float32(np.ravel(d.attrs["add_offset"])[0])
    return out


class Box:
    """A square around a point, and the block of GOES 2 km pixels that covers it at every cloud height."""

    def __init__(self, lat: float, lon: float, half_km: float = DATA_KM, sat_lon: float = -75.0):
        self.lat, self.lon, self.half_km, self.sat_lon = lat, lon, half_km, sat_lon
        self.inner_km = min(HALF_KM, half_km)
        edge = np.linspace(-half_km, half_km, 21)
        e = np.concatenate([edge, edge, np.full(21, -half_km), np.full(21, half_km)])
        n = np.concatenate([np.full(21, -half_km), np.full(21, half_km), edge, edge])
        la, lo = geo.from_km(e, n, lat, lon)
        xs, ys = zip(*(geo.scan_from_lonlat(lo, la, sat_lon, h) for h in (0.0, 16.0)))
        # Pixel centres sit at half-odd multiples of the pixel size.
        self.i0, self.i1 = (int(np.floor(np.min(xs) / geo.PIXEL)), int(np.ceil(np.max(xs) / geo.PIXEL)))
        self.j0, self.j1 = (int(np.floor(np.min(ys) / geo.PIXEL)), int(np.ceil(np.max(ys) / geo.PIXEL)))
        self.x = (np.arange(self.i0, self.i1) + 0.5) * geo.PIXEL
        self.y = (np.arange(self.j1 - 1, self.j0 - 1, -1) + 0.5) * geo.PIXEL        # north first
        lats, lons = geo.from_km(*np.meshgrid([-half_km, half_km], [-half_km, half_km]), lat, lon)
        self.latlon = (lats.min() - .05, lats.max() + .05, lons.min() - .05, lons.max() + .05)


class NotCovered(Exception):
    """The satellite sector in this file doesn't cover the whole box."""


def read_abi(bucket: str, key: str, size: int, box: Box) -> dict:
    """The five bands over the box. Brightness temperature in K, reflectance 0 to 1."""
    with h5py.File(RangeFile(f"https://{bucket}.s3.amazonaws.com/{key}", size, block=16384, head=65536), "r") as f:
        x0, dx = (float(np.ravel(f["x"].attrs[k])[0]) for k in ("add_offset", "scale_factor"))
        y0, dy = (float(np.ravel(f["y"].attrs[k])[0]) for k in ("add_offset", "scale_factor"))
        sat = float(np.ravel(f["goes_imager_projection"].attrs["longitude_of_projection_origin"])[0])
        if abs(sat - box.sat_lon) > 0.01 or abs(dx - geo.PIXEL) > 1e-9:
            raise ValueError(f"Unexpected satellite grid in {key}: {sat} {dx}")
        ny, nx = f["CMI_C13"].shape
        # The x and y arrays count 0,1,2... so position = offset + index * step.
        c, r = round((box.x[0] - x0) / dx), round((box.y[0] - y0) / dy)
        if c < 0 or r < 0 or c + len(box.x) > nx or r + len(box.y) > ny:
            raise NotCovered(key)
        if abs(x0 + c * dx - box.x[0]) > 0.02 * geo.PIXEL or abs(y0 + r * dy - box.y[0]) > 0.02 * geo.PIXEL:
            raise ValueError(f"The grid in {key} isn't lined up with the 2 km grid")
        sel = np.s_[r:r + len(box.y), c:c + len(box.x)]
        out = {b: _scaled(f["CMI_" + b], sel) for b in BANDS}
    t = goes_times(key)
    return {"bands": out, "time": t["s"] + (t["e"] - t["s"]) / 2, "start": t["s"], "end": t["e"], "created": t["c"]}


def read_glm(bucket: str, key: str, size: int) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    with h5py.File(RangeFile(f"https://{bucket}.s3.amazonaws.com/{key}", size, block=8192, head=16384), "r") as f:
        lat, lon = f["flash_lat"], f["flash_lon"]
        if not lat.shape or lat.shape[0] == 0:
            return np.empty(0), np.empty(0), np.empty(0, int)
        return _scaled(lat, np.s_[:]), _scaled(lon, np.s_[:]), np.asarray(f["flash_quality_flag"][:])


def decode_grib(data: bytes) -> tuple[dict, np.ndarray]:
    """(grid info, values with row 0 as stored)."""
    import eccodes as ec
    h = ec.codes_new_from_message(data)
    try:
        info = {k: ec.codes_get(h, k) for k in ("Ni", "Nj", "gridType", "jScansPositively")} if \
            ec.codes_get(h, "gridType") == "regular_ll" else \
            {"Ni": ec.codes_get(h, "Nx"), "Nj": ec.codes_get(h, "Ny"), "gridType": ec.codes_get(h, "gridType")}
        if info["gridType"] == "regular_ll":
            for k in ("latitudeOfFirstGridPointInDegrees", "longitudeOfFirstGridPointInDegrees",
                      "iDirectionIncrementInDegrees", "jDirectionIncrementInDegrees"):
                info[k] = ec.codes_get(h, k)
        else:
            info["lats"], info["lons"] = ec.codes_get_array(h, "latitudes"), ec.codes_get_array(h, "longitudes")
        return info, ec.codes_get_values(h).reshape(info["Nj"], info["Ni"])
    finally:
        ec.codes_release(h)


def list_mrms(product: str, a: datetime, b: datetime) -> list[str]:
    out = []
    day = a.replace(hour=0, minute=0, second=0, microsecond=0)
    while day <= b:
        out += [k for k, _ in list_bucket("noaa-mrms-pds", f"CONUS/{product}/{day:%Y%m%d}/") if a <= mrms_time(k) <= b]
        day += timedelta(days=1)
    return sorted(out, key=mrms_time)


def thin(keys: list[str], minutes: float) -> list[str]:
    """Every file that's at least `minutes` after the last one kept (small slack for uneven times)."""
    out: list[str] = []
    for k in keys:
        if not out or (mrms_time(k) - mrms_time(out[-1])).total_seconds() >= minutes * 60 - 45:
            out.append(k)
    return out


def read_mrms(data: bytes, box: Box) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """(values, lats, lons) over the box, north first."""
    info, v = decode_grib(gzip.decompress(data))
    lat0, lon0 = info["latitudeOfFirstGridPointInDegrees"], info["longitudeOfFirstGridPointInDegrees"]
    lon0 = lon0 - 360 if lon0 > 180 else lon0
    dlat, dlon = info["jDirectionIncrementInDegrees"], info["iDirectionIncrementInDegrees"]
    if info["jScansPositively"]:
        raise ValueError("Unexpected MRMS grid direction")
    s, n, w, e = box.latlon
    r0, r1 = round((lat0 - n) / dlat), round((lat0 - s) / dlat)
    c0, c1 = round((w - lon0) / dlon), round((e - lon0) / dlon)
    return v[r0:r1, c0:c1].astype("float32"), lat0 - dlat * np.arange(r0, r1), lon0 + dlon * np.arange(c0, c1)


def read_hrrr(valid_hour: datetime, box: Box) -> dict | None:
    """Mixed-layer CAPE and CIN valid at the hour, from the run 2 hours earlier (out about 50 min before the hour)."""
    run = valid_hour - timedelta(hours=2)
    url = f"https://noaa-hrrr-bdp-pds.s3.amazonaws.com/hrrr.{run:%Y%m%d}/conus/hrrr.t{run:%H}z.wrfsfcf02.grib2"
    lines = get(url + ".idx").decode().splitlines()
    out = {}
    for name in ("CAPE", "CIN"):
        i = next(i for i, ln in enumerate(lines) if f":{name}:90-0 mb above ground:" in ln)
        start, stop = int(lines[i].split(":")[1]), int(lines[i + 1].split(":")[1]) - 1
        info, v = decode_grib(get(url, byte_range=(start, stop)))
        lons = np.where(info["lons"] > 180, info["lons"] - 360, info["lons"])
        s, n, w, e = box.latlon
        keep = (info["lats"] > s) & (info["lats"] < n) & (lons > w) & (lons < e)
        out[name.lower()] = v.ravel()[keep].astype("float32")
        out["lat"], out["lon"] = info["lats"][keep].astype("float32"), lons[keep].astype("float32")
    return out


MRMS_URL = "https://noaa-mrms-pds.s3.amazonaws.com/"


def _abi_job(s, box):
    return read_abi(*s, box)


def _glm_job(s):
    return read_glm(*s)


def _mrms_job(key, box):
    return read_mrms(get(MRMS_URL + key), box)


def _safe(fn, item):
    """(result or the error, bytes downloaded). One bad file must not lose the day; it's counted as missing."""
    before = net.downloaded_bytes
    try:
        r = fn(item)
    except Exception as e:
        r = RuntimeError(f"{type(e).__name__}: {e}")
    return r, net.downloaded_bytes - before


def fetch_case(lat: float, lon: float, w: dict[str, datetime], path: str, radar_minutes: float = 4,
               workers: int = 6, log=print) -> dict:
    """Downloads everything one case needs and saves only the box, as one .npz. Nothing raw is kept."""
    box = Box(lat, lon)
    save: dict = {}
    missing = {}
    # Processes, not threads: the HDF5 library lets only one thread read at a time.
    with ProcessPoolExecutor(workers, mp_context=get_context("spawn")) as pool:
        def many(fn, items):
            pairs = list(pool.map(partial(_safe, fn), items, chunksize=max(1, min(16, len(items) // (workers * 4)))))
            net.downloaded_bytes += sum(n for _, n in pairs)
            return [r for r, _ in pairs]

        scans = list_goes("ABI-L2-MCMIPC", w["history"], w["end"] + timedelta(minutes=5))
        got = many(partial(_abi_job, box=box), scans)
        ok = [g for g in got if isinstance(g, dict)]
        bad = [str(g) for g in got if not isinstance(g, dict)]
        want = (w["end"] - w["history"]).total_seconds() / 300
        missing["satellite"] = max(0.0, 1 - len(ok) / want)
        for b in BANDS:
            save[b] = np.stack([g["bands"][b] for g in ok]).astype("float32") if ok else np.empty((0,))
        for k in ("time", "start", "end", "created"):
            save["sat_" + k] = np.array([g[k].timestamp() for g in ok])
        log(f"  satellite {len(ok)} of {want:.0f} scans")

        keys = thin(list_mrms(REFL, w["history"], w["truth_end"]), radar_minutes)
        want = (w["truth_end"] - w["history"]).total_seconds() / 60 / radar_minutes
        frames, la, lo = [], None, None
        for k, r in zip(keys, many(partial(_mrms_job, box=box), keys)):
            if isinstance(r, Exception):
                bad.append(f"{k}: {r}")
            else:
                frames.append((mrms_time(k).timestamp(), r[0]))
                la, lo = r[1], r[2]
        missing["radar"] = max(0.0, 1 - len(frames) / want)
        save["refl"] = np.stack([np.clip(v, -99, 90) for _, v in frames]).astype("float16")
        save["refl_time"], save["refl_lat"], save["refl_lon"] = np.array([t for t, _ in frames]), la, lo
        log(f"  radar {len(frames)} of {want:.0f} files")

        keys = thin(list_mrms(LTG, w["history"], w["end"]), radar_minutes)
        frames = []
        for k, r in zip(keys, many(partial(_mrms_job, box=box), keys)):
            if isinstance(r, Exception):
                bad.append(f"{k}: {r}")
            else:
                frames.append((mrms_time(k).timestamp(), r[0]))
                la, lo = r[1], r[2]
        missing["lightning probability"] = max(0.0, 1 - len(frames) / max(1, (w["end"] - w["history"]).total_seconds()
                                                                          / 60 / radar_minutes))
        save["prob"] = np.stack([np.clip(v, -9, 101) for _, v in frames]).astype("float16") if frames else np.empty((0,))
        save["prob_time"], save["prob_lat"], save["prob_lon"] = np.array([t for t, _ in frames]), la, lo

        files = list_goes("GLM-L2-LCFA", w["history"], w["truth_end"])
        flashes, okn = [], 0
        for f, r in zip(files, many(_glm_job, files)):
            if isinstance(r, Exception):
                bad.append(f"{f[1]}: {r}")
                continue
            okn += 1
            e, n = geo.to_km(r[0], r[1], lat, lon)
            keep = (np.abs(e) < DATA_KM) & (np.abs(n) < DATA_KM) & (r[2] == 0)
            t = goes_times(f[1])["s"].timestamp()
            flashes += [(t, a, b) for a, b in zip(r[0][keep], r[1][keep])]
        want = (w["truth_end"] - w["history"]).total_seconds() / 20
        missing["lightning"] = max(0.0, 1 - okn / want)
        save["flash"] = np.array(flashes, dtype="float64").reshape(-1, 3)
        log(f"  lightning {okn} of {want:.0f} files, {len(flashes)} flashes in the box")

        hours = list(hours_between(w["history"], w["end"]))
        env = many(partial(read_hrrr, box=box), hours)
        save["env_hours"] = []
        for t, e in zip(hours, env):
            if isinstance(e, dict):
                save["env_hours"].append(t.timestamp())
                for k in ("cape", "cin", "lat", "lon"):
                    save[f"env_{k}_{int(t.timestamp())}"] = e[k]
            else:
                bad.append(f"HRRR {t}: {e}")
        missing["HRRR"] = 1 - len(save["env_hours"]) / len(hours)
    meta = {"lat": lat, "lon": lon, "window": {k: v.timestamp() for k, v in w.items()}, "missing": missing,
            "problems": bad[:50]}
    save["meta"] = json.dumps(meta)
    fd, tmp = tempfile.mkstemp(suffix=".npz", dir=os.path.dirname(os.path.abspath(path)))
    os.close(fd)
    np.savez_compressed(tmp, **save)
    os.replace(tmp, path)
    return meta
