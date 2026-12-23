"""Radar wind from NEXRAD Level II: the strongest rotation and wind on the lowest sweep near a place.

Only the first few megabytes of each volume are read (the lowest sweeps come first). Speeds are in m/s inside,
mph or knots in text. Folded speeds are unfolded locally; very tight couplets can still come out too weak.
"""
from __future__ import annotations

import bz2
import heapq
import math
import re
import struct
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from . import net
from .area import km

BUCKET = "https://unidata-nexrad-level2.s3.amazonaws.com/"
SITES = "https://mesonet.agron.iastate.edu/geojson/network/NEXRAD.geojson"
FIRST_BYTES = 3_500_000
MAX_RANGE_KM = 150
MIN_DBZ = 10  # weaker echo gives noisy speeds


@dataclass
class Sweep:
    time: datetime
    lat: float
    lon: float
    elev: float             # degrees
    az: np.ndarray          # degrees, one per ray
    vel: np.ndarray         # m/s [ray, gate], NaN = no data
    r0: float               # km to the first gate
    dr: float               # km between gates
    nyquist: float          # m/s


def _records(raw: bytes):
    pos = 24
    while pos + 4 <= len(raw):
        n = abs(struct.unpack(">i", raw[pos:pos + 4])[0])
        if n == 0 or pos + 4 + n > len(raw):
            return
        yield bz2.decompress(raw[pos + 4:pos + 4 + n])
        pos += 4 + n


def parse(raw: bytes) -> Sweep | None:
    """The first complete sweep that has velocity."""
    if raw[:4] not in (b"AR2V", b"ARCH"):
        raise ValueError("not a Level II file")
    rays, cur, meta, done = [], None, {}, False
    for i, rec in enumerate(_records(raw)):
        if i == 0:
            continue  # radar status messages, no rays
        pos = 0
        while pos + 28 <= len(rec) and not done:
            size, _, mtype = struct.unpack(">HBB", rec[pos + 12:pos + 16])
            if mtype != 31:
                pos += 2432
                continue
            b = rec[pos + 28:pos + 12 + size * 2]
            pos += 12 + size * 2
            ms, date = struct.unpack(">IH", b[4:10])
            az, elnum, el, nblk = struct.unpack(">f", b[12:16])[0], b[22], struct.unpack(">f", b[24:28])[0], struct.unpack(">H", b[30:32])[0]
            if cur is not None and elnum != cur and rays:
                done = True
                break
            vel = ref = None
            for p in struct.unpack(f">{nblk}I", b[32:32 + 4 * nblk]):
                if p == 0:
                    continue
                name = b[p + 1:p + 4]
                if name == b"VOL":
                    meta["lat"], meta["lon"] = struct.unpack(">ff", b[p + 8:p + 16])
                elif name == b"RAD":
                    meta["nyq"] = struct.unpack(">h", b[p + 16:p + 18])[0] / 100
                elif name in (b"VEL", b"REF"):
                    ng, r0, dr = struct.unpack(">Hhh", b[p + 8:p + 14])
                    bits, scale, off = b[p + 19], *struct.unpack(">ff", b[p + 20:p + 28])
                    x = np.frombuffer(b, ">u2" if bits == 16 else "u1", ng, p + 28).astype(np.float32)
                    x = np.where(x >= 2, (x - off) / scale, np.nan)  # 0 = too weak, 1 = range folded
                    if name == b"REF":
                        ref = x, r0, dr
                    else:
                        vel, vr0, vdr = x, r0, dr
            if vel is not None:
                if ref is not None and ref[1:] == (vr0, vdr):  # same gates: drop wind where there is hardly any echo
                    k = min(len(vel), len(ref[0]))
                    vel[:k][~(ref[0][:k] >= MIN_DBZ)] = np.nan
                meta["r0"], meta["dr"] = vr0 / 1000, vdr / 1000
                if cur is None:
                    cur = elnum
                    meta["time"] = datetime(1970, 1, 1, tzinfo=timezone.utc) + timedelta(days=date - 1, milliseconds=ms)
                    meta["el"] = el
                rays.append((az, vel))
        if done:
            break
    if not done or len(rays) < 300:
        return None  # cut off before the sweep was complete
    n = min(len(v) for _, v in rays)
    az = np.array([a for a, _ in rays])
    order = np.argsort(az)
    v = np.stack([v[:n] for _, v in rays])[order]
    return Sweep(meta["time"], meta["lat"], meta["lon"], meta["el"], az[order], v, meta["r0"], meta["dr"], meta["nyq"])


def beam_height_km(rng_km: float, elev_deg: float) -> float:
    """Height of the beam center above the radar (standard 4/3 earth)."""
    re43 = 6371 * 4 / 3
    return math.sqrt(rng_km ** 2 + re43 ** 2 + 2 * rng_km * re43 * math.sin(math.radians(elev_deg))) - re43


def unfold(v: np.ndarray, nyq: float, ref: float) -> np.ndarray:
    """Grow out from the gate closest to the surrounding wind, always taking the smoothest next step first, moving each
    gate by whole folds to match its neighbors. Results more than two folds' width from the surroundings are dropped."""
    out = np.full(v.shape, np.nan)
    seen = ~np.isfinite(v)
    fold = 2 * nyq
    while not seen.all():
        d = np.where(seen, np.inf, np.abs(v - ref))
        s = tuple(int(x) for x in np.unravel_index(np.argmin(d), v.shape))
        heap = [(0.0, s, ref)]
        while heap:
            _, (r, c), near = heapq.heappop(heap)
            if seen[r, c]:
                continue
            seen[r, c] = True
            out[r, c] = v[r, c] - fold * round((v[r, c] - near) / fold)
            for a, b in ((r + 1, c), (r - 1, c), (r, c + 1), (r, c - 1)):
                if 0 <= a < v.shape[0] and 0 <= b < v.shape[1] and not seen[a, b]:
                    x = v[a, b] - fold * round((v[a, b] - out[r, c]) / fold)
                    heapq.heappush(heap, (abs(x - out[r, c]), (a, b), out[r, c]))
    out[np.abs(out - ref) > 2.2 * nyq] = np.nan
    return out


def measure(s: Sweep, lat: float, lon: float, radius_km: float = 3.0) -> dict | None:
    """Rotational speed (half the in/out difference between neighboring gates' areas) and the top wind, near a place."""
    d = float(km(s.lat, s.lon, lat, lon))
    if not 5 <= d <= MAX_RANGE_KM:
        return None
    p1, p2, dl = math.radians(s.lat), math.radians(lat), math.radians(lon - s.lon)
    brg = math.degrees(math.atan2(math.sin(dl) * math.cos(p2),
                                  math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl))) % 360

    def patch(rad):
        dazi = (s.az - brg + 180) % 360 - 180
        rows = np.where(np.abs(dazi) <= math.degrees(rad / d))[0]
        rows = rows[np.argsort(dazi[rows])]
        g0, g1 = (int(round((x - s.r0) / s.dr)) for x in (d - rad, d + rad))
        return rows, max(0, g0), min(s.vel.shape[1], g1 + 1)
    rows, g0, g1 = patch(20)
    env = s.vel[rows, g0:g1]
    env = env[np.isfinite(env)]
    # circular mean, so folded gates don't spoil the surrounding wind
    ref = 0.0
    if env.size > 50:
        ph = env / s.nyquist * math.pi
        ref = math.atan2(np.sin(ph).mean(), np.cos(ph).mean()) / math.pi * s.nyquist
    rows, g0, g1 = patch(radius_km)
    if len(rows) < 3 or g1 - g0 < 5:
        return None
    v = s.vel[rows, g0:g1]
    if np.isfinite(v).mean() < 0.3:
        return None
    v = unfold(v, s.nyquist, ref)
    # mean of 3 gates along the ray: one bad gate can't make a couplet
    k = np.stack([v[:, :-2], v[:, 1:-1], v[:, 2:]])
    good = np.isfinite(k).sum(0) >= 2
    k = np.where(good, np.nansum(k, 0) / np.maximum(1, np.isfinite(k).sum(0)), np.nan)
    best = 0.0
    width = max(1, int(math.ceil(math.degrees(2.0 / d) / 0.5)))  # inbound and outbound within 2 km of each other
    for step in range(1, min(width, k.shape[0] - 1) + 1):
        for shift in (-2, 0, 2):
            a, b = k[:-step], k[step:]
            if shift > 0:
                a, b = a[:, :-shift], b[:, shift:]
            elif shift < 0:
                a, b = a[:, -shift:], b[:, :shift]
            diff = b - a  # clockwise side minus the other: positive = counterclockwise spin
            if np.isfinite(diff).any():
                best = max(best, float(np.nanmax(diff)) / 2)
    a = np.sort(np.abs(k[np.isfinite(k)]))
    top = float(a[-6]) if len(a) > 5 else 0.0  # a few bad gates must not set the top wind
    return dict(vrot=best, top=top, range_km=d, beam_km=beam_height_km(d, s.elev), time=s.time)


class Radar:
    def __init__(self, cache: Path | None, log=lambda s: None):
        self.cache, self.log, self.bytes, self._sites, self._sweeps = cache, log, 0, None, {}

    def sites(self):
        if self._sites is None:
            d = net.get_json(SITES, cache=self.cache / "nexrad-sites.json" if self.cache else None)
            self._sites = []
            for f in d["features"]:
                sid = f.get("id") or f["properties"].get("sid")
                if sid and len(sid) == 3:
                    x, y = f["geometry"]["coordinates"][:2]
                    self._sites.append(("K" + sid, y, x))
        return self._sites

    def near(self, lat, lon):
        d = sorted((float(km(y, x, lat, lon)), s) for s, y, x in self.sites())
        return [s for dist, s in d if dist <= MAX_RANGE_KM]

    def volumes(self, site: str, start: datetime, end: datetime) -> list[str]:
        out = []
        for day in sorted({start.date(), end.date()}):
            old = datetime.now(timezone.utc).date() - day > timedelta(days=1)
            body = net.get(BUCKET, {"list-type": "2", "prefix": f"{day:%Y/%m/%d}/{site}/"},
                           self.cache / "l2" / f"list-{site}-{day}.xml" if self.cache and old else None).decode()
            for k in re.findall(r"<Key>([^<]+)</Key>", body):
                m = re.search(r"(\d{8}_\d{6})(?:_V0\d)?(?:\.gz)?$", k)
                if m and start <= datetime.strptime(m[1], "%Y%m%d_%H%M%S").replace(tzinfo=timezone.utc) <= end:
                    out.append(k)
        return sorted(out)

    def sweep(self, key: str) -> Sweep | None:
        if key in self._sweeps:
            return self._sweeps[key]
        c = self.cache / "l2" / (key.rsplit("/", 1)[1] + ".npz") if self.cache else None
        s = None
        if c and c.exists():
            z = np.load(c)
            if z["az"].size:
                s = Sweep(datetime.fromtimestamp(float(z["t"]), timezone.utc), *(float(z[k]) for k in ("lat", "lon", "elev")),
                          z["az"], z["vel"].astype(np.float32), *(float(z[k]) for k in ("r0", "dr", "nyq")))
        else:
            raw = net.get(BUCKET + key, headers={"Range": f"bytes=0-{FIRST_BYTES - 1}"}, missing_ok=True) or b""
            self.bytes += len(raw)
            try:
                s = parse(raw) if raw else None
            except (ValueError, OSError, struct.error, IndexError, KeyError) as e:
                self.log(f"radar volume {key.rsplit('/', 1)[1]} could not be read ({type(e).__name__})")
            if c:
                c.parent.mkdir(parents=True, exist_ok=True)
                np.savez_compressed(c, az=s.az if s else np.zeros(0), **({} if s is None else dict(
                    vel=s.vel.astype(np.float16), t=s.time.timestamp(), lat=s.lat, lon=s.lon, elev=s.elev, r0=s.r0,
                    dr=s.dr, nyq=s.nyquist)))
        if len(self._sweeps) > 60:
            self._sweeps.clear()
        self._sweeps[key] = s
        return s

    def check(self, lat, lon, start: datetime, end: datetime) -> dict | None:
        """The strongest rotation and wind seen from the closest radar with data while the storm passed."""
        for site in self.near(lat, lon)[:2]:
            got = [m for k in self.volumes(site, start, end) if (s := self.sweep(k)) and (m := measure(s, lat, lon))]
            if got:
                best = max(got, key=lambda m: m["vrot"])
                return dict(best, top=max(m["top"] for m in got), radar=site, scans=len(got))
        return None
