"""Read the lowest sweeps of a NEXRAD Level II volume (AR2V, message 31), with nothing but numpy.

Reflectivity in dBZ, velocity in m/s (positive = away from the radar), correlation coefficient (CC) 0 to 1.05,
differential reflectivity in dB. Range in km. Times are UTC seconds since 1970.
"""
from __future__ import annotations

import bz2
import math
import struct
from dataclasses import dataclass

import numpy as np

NAMES = {b"REF": "dbz", b"VEL": "vel", b"RHO": "cc", b"ZDR": "zdr"}
EARTH = 6371.0


@dataclass
class Sweep:
    elev: float
    start: float
    end: float
    az: np.ndarray            # center azimuth of each ray, degrees
    fields: dict              # name -> (first gate km, gate km, codes uint16 [ray, gate], scale, offset)
    nyquist: float            # m/s

    def values(self, name):
        first, gate, code, scale, offset = self.fields[name]
        v = (code.astype(np.float32) - offset) / scale
        return np.where(code >= 2, v, np.nan)  # 0 = too weak, 1 = range folded


@dataclass
class Volume:
    site: str
    lat: float
    lon: float
    height_m: float
    start: float
    end: float
    sweeps: list


def _records(raw: bytes):
    pos = 24
    while pos + 4 <= len(raw):
        n = abs(struct.unpack(">i", raw[pos:pos + 4])[0])
        if n == 0 or pos + 4 + n > len(raw):
            break
        yield raw[pos + 4:pos + 4 + n]
        pos += 4 + n


def _radials(rec: bytes):
    pos = 0
    while pos + 28 <= len(rec):
        size, _, kind = struct.unpack(">HBB", rec[pos + 12:pos + 16])
        if kind == 31:
            yield rec[pos + 28:pos + 12 + size * 2]
            pos += 12 + size * 2
        else:
            pos += 2432


def _head(m: bytes):
    _, ms, day, _, az, _, _, _, spacing, status, _, _, el, _, _, n = struct.unpack(">4sIHHfBBHBBBBfBBH", m[:32])
    return (day - 1) * 86400 + ms / 1000, az, spacing, status, el, struct.unpack(f">{n}I", m[32:32 + 4 * n])


def read(raw: bytes, top_elev=1.1) -> Volume:
    """Sweeps at or below top_elev degrees. Higher sweeps are skipped without unpacking all of them."""
    if raw[:4] != b"AR2V":
        raise ValueError("not a Level II file")
    recs = list(_records(raw))
    vol = Volume(raw[20:24].decode("ascii", "replace"), 0, 0, 0, 0, 0, [])
    rays, skip, last = [], 0, None

    def finish():
        if rays:
            sw = _sweep(rays, vol)
            if sw:
                vol.sweeps.append(sw)
            rays.clear()

    for i, rec in enumerate(recs):
        if skip and i < len(recs) - 1:
            skip -= 1
            continue
        try:
            data = bz2.decompress(rec)
        except (OSError, ValueError):
            continue  # a damaged piece: leave it out
        first = True
        for m in _radials(data):
            t, az, spacing, status, el, ptr = _head(m)
            if not vol.start:
                vol.start = t
            last = t
            if status in (0, 3, 5):
                finish()
            if first:
                first = False
                if el > 1.9 and spacing != 1 and status in (0, 3, 5):
                    skip = 2  # one-degree sweeps come in three pieces
                    break
            if el <= top_elev + 0.35:
                rays.append((t, az, el, ptr, m))
    finish()
    vol.end = last or vol.start
    vol.sweeps = [s for s in vol.sweeps if s.elev <= top_elev]
    return vol


def _sweep(rays, vol):
    if len(rays) < 180:
        return None
    nyq, cols = 0.0, {}
    for k, (_, _, _, ptr, m) in enumerate(rays):
        for p in ptr:
            tag = m[p:p + 4]
            if tag == b"RVOL" and not vol.lat:
                vol.lat, vol.lon, h, feed = struct.unpack(">ffhH", m[p + 8:p + 20])
                vol.height_m = h + feed
            elif tag == b"RRAD":
                nyq = max(nyq, struct.unpack(">h", m[p + 16:p + 18])[0] / 100)
            elif tag[:1] == b"D" and tag[1:] in NAMES:
                n, first, gate, _, _, _, bits, scale, offset = struct.unpack(">HhhhhBBff", m[p + 8:p + 28])
                d = np.frombuffer(m, ">u2" if bits == 16 else np.uint8, n, p + 28)
                cols.setdefault(NAMES[tag[1:]], (first / 1000, gate / 1000, scale, offset, {}))[4][k] = d
    fields = {}
    for name, (first, gate, scale, offset, by_ray) in cols.items():
        code = np.zeros((len(rays), max(map(len, by_ray.values()))), np.uint16)
        for k, d in by_ray.items():
            code[k, :len(d)] = d
        fields[name] = (first, gate, code, scale, offset)
    return Sweep(float(np.median([r[2] for r in rays])), rays[0][0], rays[-1][0], np.array([r[1] for r in rays]),
                 fields, nyq)


def beam_height_km(range_km, elev_deg, radar_m=0.0):
    """Middle of the beam above sea level (standard refraction)."""
    r, a = np.asarray(range_km, float), math.radians(elev_deg)
    e = EARTH * 4 / 3
    return np.sqrt(r * r + e * e + 2 * r * e * math.sin(a)) - e + radar_m / 1000


GATES, GATE_KM, RAYS = 520, 0.25, 720  # out to 130 km


@dataclass
class Pair:
    """Dual-pol and velocity of one low tilt on one half-degree by 250 m grid. Rows: azimuth i/2 + 0.25 degrees."""
    site: str
    lat: float
    lon: float
    height_m: float
    elev: float
    time: float       # middle of the dual-pol sweep
    vel_time: float   # middle of the velocity sweep
    ready: float      # when the whole volume was available
    nyquist: float
    dbz: np.ndarray
    cc: np.ndarray
    zdr: np.ndarray
    vel: np.ndarray

    @property
    def range_km(self):
        return (np.arange(GATES) + 0.5) * GATE_KM

    def ground(self, ray, gate):
        """East and north of the radar in km for (fractional) ray and gate numbers."""
        a = np.radians(np.asarray(ray) / 2 + 0.25)
        r = (np.asarray(gate) + 0.5) * GATE_KM * math.cos(math.radians(self.elev))
        return r * np.sin(a), r * np.cos(a)


def _regrid(sw: Sweep, name) -> np.ndarray:
    first, gate, _, _, _ = sw.fields[name]
    v = sw.values(name)
    ray = np.full(RAYS, -1)
    order = np.argsort(sw.az)
    az = sw.az[order]
    want = np.arange(RAYS) / 2 + 0.25
    j = np.searchsorted(az, want)
    for cand in (j - 1, j):
        c = cand % len(az)
        d = np.abs((az[c] - want + 180) % 360 - 180)
        better = (d <= 0.8) & ((ray < 0) | (d < np.abs((sw.az[ray] - want + 180) % 360 - 180)))
        ray[better] = order[c][better]
    col = np.rint(((np.arange(GATES) + 0.5) * GATE_KM - first) / gate).astype(int)
    out = np.full((RAYS, GATES), np.nan, np.float32)
    ok_r, ok_c = ray >= 0, (col >= 0) & (col < v.shape[1])
    out[np.ix_(ok_r, ok_c)] = v[np.ix_(ray[ok_r], col[ok_c])]
    return out


def pairs(vol: Volume, delay_s=60) -> list[Pair]:
    """Match each low dual-pol sweep with the closest velocity sweep at the same tilt, at most 90 seconds apart."""
    out = []
    for a in vol.sweeps:
        if "cc" not in a.fields or "dbz" not in a.fields:
            continue
        ta = (a.start + a.end) / 2
        near = [(abs((b.start + b.end) / 2 - ta), k) for k, b in enumerate(vol.sweeps)
                if "vel" in b.fields and abs(b.elev - a.elev) < 0.25 and b.nyquist > 15]
        if not near or min(near)[0] > 90:
            continue
        b = vol.sweeps[min(near)[1]]
        out.append(Pair(vol.site, vol.lat, vol.lon, vol.height_m, a.elev, ta, (b.start + b.end) / 2, vol.end + delay_s,
                        b.nyquist, _regrid(a, "dbz"), _regrid(a, "cc"),
                        _regrid(a, "zdr") if "zdr" in a.fields else np.full((RAYS, GATES), np.nan, np.float32),
                        _regrid(b, "vel")))
    return out
