"""MRMS grids and ProbSevere storm objects: find, download, cut to the area, keep small copies, drop the big files.

Rotation (azimuthal shear) is in 0.001 per second, reflectivity in dBZ. Times are UTC. Motions are in m/s.
"""
from __future__ import annotations

import json
import re
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from . import net
from .grib import Grid, decode

BUCKET = "https://noaa-mrms-pds.s3.amazonaws.com/"
GRIDS = {"low": "MergedAzShear_0-2kmAGL_00.50", "mid": "MergedAzShear_3-6kmAGL_00.50",
         "dbz": "MergedReflectivityQCComposite_00.50"}
# How long after its own time each source can really be used (measured on the live archive, rounded up).
DELAY = {"probsevere": timedelta(minutes=3.5), "low": timedelta(minutes=1.5), "mid": timedelta(minutes=1.5),
         "dbz": timedelta(minutes=1.5)}
STEP = timedelta(minutes=2)
UTC = timezone.utc


def _list(prefix: str, start_after: str = "") -> list[str]:
    q = {"list-type": "2", "prefix": prefix}
    if start_after:
        q["start-after"] = start_after
    return re.findall(r"<Key>([^<]+)</Key>", net.get(BUCKET, q).decode())


def _stamp(key: str) -> datetime | None:
    m = re.search(r"_(\d{8})[-_](\d{6})\.(?:grib2\.gz|json)$", key)
    return datetime.strptime(m[1] + m[2], "%Y%m%d%H%M%S").replace(tzinfo=UTC) if m else None


def files(source: str, start: datetime, end: datetime) -> dict[datetime, str]:
    """One file for each two-minute slot (slot = time rounded down), first file wins."""
    out, day = {}, start.date()
    while day <= end.date():
        prefix = (f"ProbSevere/{day:%Y%m%d}/" if source == "probsevere" else f"CONUS/{GRIDS[source]}/{day:%Y%m%d}/")
        for k in _list(prefix):
            t = _stamp(k)
            if t and start <= t < end:
                slot = t.replace(second=0, minute=t.minute // 2 * 2)
                out.setdefault(slot, k)
        day += timedelta(days=1)
    return out


NUM = re.compile(r"-?\d+(?:\.\d+)?")


def _num(p: dict, k: str) -> float:
    m = NUM.match(str(p.get(k, "")).strip())
    return float(m[0]) if m else float("nan")


def objects(raw: bytes, box) -> tuple[str, list[dict]]:
    """Storm objects whose middle is inside box. Works for ProbSevere 2 and 3."""
    d = json.loads(raw)
    w, s, e, n = box
    out = []
    for f in d["features"]:
        ring = f["geometry"]["coordinates"][0]
        a = np.array(ring, float)
        x, y = a[:-1, 0], a[:-1, 1]
        x2, y2 = a[1:, 0], a[1:, 1]
        cr = (x - x[0]) * (y2 - y[0]) - (x2 - x[0]) * (y - y[0])
        if abs(cr.sum()) < 1e-9:
            lon, lat = x.mean(), y.mean()
        else:
            lon = x[0] + ((x + x2 - 2 * x[0]) * cr).sum() / (3 * cr.sum())
            lat = y[0] + ((y + y2 - 2 * y[0]) * cr).sum() / (3 * cr.sum())
        if not (w <= lon <= e and s <= lat <= n):
            continue
        p = f["properties"]
        tor = f.get("models", {}).get("probtor", {}).get("PROB")
        prob = float(tor) if tor not in (None, "", "N/A") else _num(p, "ProbTor")
        beam = re.search(r"([\d.]+) km", str(p.get("AVG_BEAM_HGT", "")))
        out.append(dict(id=int(p["ID"]), lat=round(float(lat), 4), lon=round(float(lon), 4), probtor=prob,
                        u=_num(p, "MOTION_EAST"), v=-_num(p, "MOTION_SOUTH"), size=_num(p, "SIZE"), mesh=_num(p, "MESH"),
                        maxll=_num(p, "MAXLLAZ"), p98ll=_num(p, "P98LLAZ"), p98ml=_num(p, "P98MLAZ"),
                        beam_km=float(beam[1]) if beam else None, ring=ring))
    return str(d.get("product", "ProbSevere")), out


def fetch_step(slot: datetime, keys: dict[str, str], box, folder: Path) -> list[str]:
    """Save one time step as a small file. Returns the sources that were missing."""
    dest = folder / f"{slot:%Y%m%d%H%M}.npz"
    if dest.exists():
        return []
    save, missing = {}, []
    for src in (*GRIDS, "probsevere"):
        key = keys.get(src)
        raw = net.get(BUCKET + key, missing_ok=True) if key else None
        if raw is None:
            missing.append(src)
            continue
        save[src + "_time"] = _stamp(key).timestamp()
        if src == "probsevere":
            product, obj = objects(raw, box)
            save["objects"] = json.dumps(dict(product=product, objects=obj))
        else:
            g = decode(raw, box)
            v = np.where(g.values < -90, 0, g.values)
            if src == "dbz":  # 0.5 dBZ steps
                save[src] = np.clip(np.rint(v * 2), 0, 255).astype(np.uint8)
            else:  # kept in steps of a tenth of 0.001 per second; only the turning-left (cyclonic) side is needed, weak values dropped
                save[src] = np.where(v >= 2, np.rint(v * 10), 0).astype(np.uint16)
            save[src + "_geo"] = [g.lat0, g.lon0, g.step]
    save["missing"] = json.dumps(missing)
    tmp = dest.with_suffix(".part")
    with open(tmp, "wb") as f:
        np.savez_compressed(f, **save)
    tmp.replace(dest)
    return missing


def even(t: datetime) -> datetime:
    """Down to the even minute the files are sorted by."""
    return t.replace(minute=t.minute - t.minute % 2, second=0, microsecond=0)


def fetch(start: datetime, end: datetime, box, folder: Path, threads=3, log=print) -> dict:
    folder.mkdir(parents=True, exist_ok=True)
    start = even(start)
    keys = {s: files(s, start, end) for s in (*GRIDS, "probsevere")}
    slots = [start + STEP * i for i in range(int((end - start) / STEP))]
    with ThreadPoolExecutor(threads) as ex:
        list(ex.map(lambda t: fetch_step(t, {s: keys[s][t] for s in keys if t in keys[s]}, box, folder), slots))
    share = {s: round(sum(t in keys[s] for t in slots) / len(slots), 3) for s in keys}
    log(f"{folder.name}: {len(slots)} steps, files present {share}")
    return share


class Step:
    """One saved time step."""

    def __init__(self, path: Path):
        self.slot = datetime.strptime(path.stem, "%Y%m%d%H%M").replace(tzinfo=UTC)
        with np.load(path) as z:
            self.grid, self.time = {}, {}
            for s, scale in (("low", 0.1), ("mid", 0.1), ("dbz", 0.5)):
                if s in z.files:
                    la, lo, st = z[s + "_geo"]
                    self.grid[s] = Grid(z[s].astype(np.float32) * scale, float(la), float(lo), float(st))
                    self.time[s] = datetime.fromtimestamp(float(z[s + "_time"]), UTC)
            self.objects, self.product = [], None
            if "objects" in z.files:
                d = json.loads(str(z["objects"]))
                self.objects, self.product = d["objects"], d["product"]
                self.time["probsevere"] = datetime.fromtimestamp(float(z["probsevere_time"]), UTC)


def steps(folder: Path):
    for p in sorted(folder.glob("2*.npz")):
        yield Step(p)
