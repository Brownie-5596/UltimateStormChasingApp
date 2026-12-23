"""A small reader for MRMS GRIB2 files (one field, regular lat/lon grid, PNG-packed), so Windows needs no GRIB library.

The same reader as research/damage-finder (each research folder stands on its own). Anything it does not understand raises instead of guessing.
"""
from __future__ import annotations

import gzip
import io
import struct
from dataclasses import dataclass
from datetime import datetime, timezone

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None  # the national grid is 24.5 million cells


@dataclass
class Grid:
    """values[row, col]; row 0 is the north edge. lat0/lon0 are the center of the first cell (degrees, west negative)."""
    values: np.ndarray
    lat0: float
    lon0: float
    step: float
    time: datetime | None = None

    def crop(self, west: float, south: float, east: float, north: float) -> "Grid":
        s = self.step
        r0 = max(0, int(np.floor((self.lat0 - north) / s)))
        r1 = min(self.values.shape[0], int(np.ceil((self.lat0 - south) / s)) + 1)
        c0 = max(0, int(np.floor((west - self.lon0) / s)))
        c1 = min(self.values.shape[1], int(np.ceil((east - self.lon0) / s)) + 1)
        if r1 <= r0 or c1 <= c0:
            raise ValueError("the box is outside the MRMS grid")
        return Grid(self.values[r0:r1, c0:c1].copy(), self.lat0 - r0 * s, self.lon0 + c0 * s, s, self.time)

    def lat(self, row):
        return self.lat0 - np.asarray(row) * self.step

    def lon(self, col):
        return self.lon0 + np.asarray(col) * self.step

    def cell(self, lat, lon):
        """Nearest row and column (may be outside the grid; check before use)."""
        return (np.rint((self.lat0 - np.asarray(lat)) / self.step).astype(int),
                np.rint((np.asarray(lon) - self.lon0) / self.step).astype(int))


def _signed(b: bytes) -> int:
    """GRIB2 signed integers are sign-and-magnitude, not two's complement."""
    v = int.from_bytes(b, "big")
    top = 1 << (8 * len(b) - 1)
    return -(v - top) if v & top else v


def decode(raw: bytes, box=None) -> Grid:
    """box = (west, south, east, north) keeps only that part, before unpacking (the full grid can need 1 GB)."""
    if raw[:2] == b"\x1f\x8b":
        raw = gzip.decompress(raw)
    if raw[:4] != b"GRIB" or raw[7] != 2:
        raise ValueError("not a GRIB2 file")
    pos, sec = 16, {}
    while raw[pos:pos + 4] != b"7777":
        n = struct.unpack(">I", raw[pos:pos + 4])[0]
        sec[raw[pos + 4]] = raw[pos:pos + n]
        pos += n
    s1, s3, s5, s6, s7 = sec[1], sec[3], sec[5], sec[6], sec[7]
    t = datetime(*struct.unpack(">H5B", s1[12:19]), tzinfo=timezone.utc)
    if struct.unpack(">H", s3[12:14])[0] != 0:
        raise ValueError("not a regular lat/lon grid")
    ni, nj = struct.unpack(">II", s3[30:38])
    lat1, lon1 = _signed(s3[46:50]) / 1e6, struct.unpack(">I", s3[50:54])[0] / 1e6
    di, dj = struct.unpack(">II", s3[63:71])
    if di != dj or s3[71] != 0:
        raise ValueError("unexpected grid spacing or scan order")
    tmpl = struct.unpack(">H", s5[9:11])[0]
    if tmpl != 41:
        raise ValueError(f"packing 5.{tmpl} is not PNG")
    ref = struct.unpack(">f", s5[11:15])[0]
    bscale, dscale, bits = _signed(s5[15:17]), _signed(s5[17:19]), s5[19]
    if s6[5] != 255:
        raise ValueError("bitmaps are not supported")
    if bits == 0:
        x = np.zeros((nj, ni), np.uint8)
    else:
        img = Image.open(io.BytesIO(s7[5:]))
        x = np.asarray(img)
        if x.ndim == 3 and bits in (24, 32):  # wide values are stored as color channels
            x = sum(x[..., k].astype(np.uint32) << (8 * (x.shape[2] - 1 - k)) for k in range(x.shape[2]))
        if x.ndim != 2 or bits not in (8, 16, 24, 32):
            raise ValueError(f"unexpected PNG layout ({bits} bits)")
        if x.shape != (nj, ni):
            raise ValueError("grid size does not match")
    g = Grid(x, lat1, lon1 - 360 if lon1 > 180 else lon1, di / 1e6, t)
    if box:
        g = g.crop(*box)
    g.values = ((ref + g.values.astype(np.float64) * 2.0 ** bscale) / 10.0 ** dscale).astype(np.float32)
    return g
