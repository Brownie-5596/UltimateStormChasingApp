"""Which radar to use, and small saved copies of its lowest sweeps near storms."""
from __future__ import annotations

import json
import re
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np
from scipy import ndimage

from . import geo, level2, net

BUCKET = "https://unidata-nexrad-level2.s3.amazonaws.com/"  # the noaa- bucket refuses anonymous reads
UTC = timezone.utc
REACH_KM, NEAR_KM = 130, 10
SITES = {  # latitude, longitude; checked against the position inside each file when read
    "KMVX": (47.528, -97.325), "KBIS": (46.771, -100.760), "KMBX": (48.393, -100.864), "KABR": (45.456, -98.413),
    "KFSD": (43.588, -96.729), "KUDX": (44.125, -102.830), "KMPX": (44.849, -93.566), "KDLH": (46.837, -92.210),
    "KOAX": (41.320, -96.367), "KUEX": (40.321, -98.442), "KLNX": (41.958, -100.576), "KDMX": (41.731, -93.723),
    "KDVN": (41.612, -90.581), "KARX": (43.823, -91.191), "KTWX": (38.997, -96.232), "KICT": (37.654, -97.443),
    "KDDC": (37.761, -99.969), "KGLD": (39.367, -101.700), "KEAX": (38.810, -94.264), "KLSX": (38.699, -90.683),
    "KILX": (40.151, -89.337), "KMKX": (42.968, -88.551), "KGRB": (44.499, -88.111), "KINX": (36.175, -95.564),
    "KVNX": (36.741, -98.128), "KSGF": (37.235, -93.400), "KCYS": (41.152, -104.806), "KMQT": (46.531, -87.548),
    "KLOT": (41.604, -88.085), "KFTG": (39.787, -104.546), "KPUX": (38.460, -104.181), "KAMA": (35.233, -101.709),
}


def closest(lat, lon):
    d = {s: float(geo.km(lat, lon, *p)) for s, p in SITES.items()}
    s = min(d, key=d.get)
    return s, d[s]


def interesting(o) -> bool:
    """Storm objects worth a close look: some tornado chance, some low-level rotation, or hail."""
    return (o["probtor"] or 0) >= 3 or (o["maxll"] or 0) >= 0.006 or (o["mesh"] or 0) >= 1.0


def wanted(steps_objects) -> dict[str, list[tuple[float, float, float]]]:
    """{radar: [(time, lat, lon)]} for interesting storms, each given to its closest radar only."""
    out: dict[str, list] = {}
    for t, objs in steps_objects:
        for o in objs:
            if interesting(o):
                s, d = closest(o["lat"], o["lon"])
                if NEAR_KM <= d <= REACH_KM - 10:
                    out.setdefault(s, []).append((t, o["lat"], o["lon"]))
    return out


def volumes(site: str, start: datetime, end: datetime) -> list[tuple[datetime, str]]:
    out, day = [], start.date()
    while day <= end.date():
        body = net.get(BUCKET, {"list-type": "2", "prefix": f"{day:%Y/%m/%d}/{site}/"}).decode()
        for k in re.findall(r"<Key>([^<]+)</Key>", body):
            m = re.search(r"(\d{8}_\d{6})(?:_V\d\d)?(?:\.gz)?$", k)
            if m:
                t = datetime.strptime(m[1], "%Y%m%d_%H%M%S").replace(tzinfo=UTC)
                if start <= t < end:
                    out.append((t, k))
        day += timedelta(days=1)
    return sorted(out)


SCALE = {"dbz": (2, 66), "cc": (200, 2), "zdr": (10, 130), "vel": (2, 257)}


def pack(p: level2.Pair, keep: np.ndarray) -> dict:
    d = {}
    for k, (s, o) in SCALE.items():
        v = getattr(p, k)
        c = np.where(np.isfinite(v) & keep, np.clip(np.rint(np.nan_to_num(v) * s + o), 1, 65535), 0)
        d[k] = c.astype(np.uint16 if k == "vel" else np.uint8)
    d["meta"] = json.dumps(dict(site=p.site, lat=p.lat, lon=p.lon, height_m=p.height_m, elev=p.elev, time=p.time,
                                vel_time=p.vel_time, ready=p.ready, nyquist=p.nyquist))
    return d


def unpack(path: Path) -> level2.Pair:
    with np.load(path) as z:
        f = {k: np.where(z[k] > 0, (z[k].astype(np.float32) - o) / s, np.nan) for k, (s, o) in SCALE.items()}
        return level2.Pair(**json.loads(str(z["meta"])), **f)


def near_storms(p: level2.Pair, spots, reach_km=30) -> np.ndarray:
    """True within reach of the storm middles seen within six minutes of this sweep."""
    flat = geo.Flat(p.lat, p.lon)
    ray, gate = np.meshgrid(np.arange(0, level2.RAYS, 4), np.arange(0, level2.GATES, 4), indexing="ij")
    x, y = p.ground(ray, gate)
    keep = np.zeros(x.shape, bool)
    for t, lat, lon in spots:
        if abs(t - p.time) <= 360:
            sx, sy = flat.xy(lon, lat)
            keep |= np.hypot(x - sx, y - sy) <= reach_km
    keep = ndimage.binary_dilation(keep)
    return np.repeat(np.repeat(keep, 4, 0), 4, 1)


def save_volume(raw: bytes, key: str, spots, folder: Path) -> int:
    vol = level2.read(raw)
    n = 0
    site = key.rsplit("/", 1)[1][:4]
    if geo.km(vol.lat, vol.lon, *SITES[site]) > 5:
        raise ValueError(f"{site}: position in the file does not match the list")
    for p in level2.pairs(vol):
        p.site = site
        keep = near_storms(p, spots)
        if keep.any():
            n += 1
            dest = folder / f"{site}-{int(p.time)}-{p.elev:.1f}.npz"
            with open(dest.with_suffix(".part"), "wb") as f:
                np.savez_compressed(f, **pack(p, keep))
            dest.with_suffix(".part").replace(dest)
    return n


def saved(folder: Path):
    """Saved sweeps in the order they became available."""
    ps = sorted(folder.glob("K*.npz"), key=lambda p: (int(p.stem.split("-")[1]), p.stem))
    for p in ps:
        yield p
