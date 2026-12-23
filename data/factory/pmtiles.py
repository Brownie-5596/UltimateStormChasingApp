"""Reads PMTiles v3 files: the header, and the tiles with how many features each layer has (to check what tippecanoe
wrote before publishing)."""
from __future__ import annotations

import gzip
import struct
from dataclasses import dataclass
from pathlib import Path
from typing import Iterator

COMPRESSION = {0: "unknown", 1: "none", 2: "gzip", 3: "brotli", 4: "zstd"}
TILE_TYPE = {0: "unknown", 1: "mvt", 2: "png", 3: "jpeg", 4: "webp", 5: "avif"}


@dataclass
class Header:
    version: int
    tile_compression: str
    tile_type: str
    min_zoom: int
    max_zoom: int
    bounds: tuple[float, float, float, float]  # west, south, east, north
    addressed_tiles: int

    @property
    def maplibre_can_read(self) -> bool:
        """MapLibre Native reads gzip or uncompressed tiles only (not brotli or zstd)."""
        return self.tile_compression in ("gzip", "none")


def read_header(path: Path) -> Header:
    with open(path, "rb") as f:
        b = f.read(127)
    if len(b) < 127 or b[:7] != b"PMTiles":
        raise ValueError(f"{path.name} is not a PMTiles file")
    if b[7] != 3:
        raise ValueError(f"{path.name}: PMTiles version {b[7]} (only 3 is supported)")
    addressed = struct.unpack_from("<Q", b, 72)[0]
    tile_comp, tile_type, minz, maxz = b[98], b[99], b[100], b[101]
    w, s, e, n = (v / 10_000_000 for v in struct.unpack_from("<iiii", b, 102))
    return Header(b[7], COMPRESSION.get(tile_comp, "unknown"), TILE_TYPE.get(tile_type, "unknown"), minz, maxz,
                  (w, s, e, n), addressed)


def _varint(b: bytes, i: int) -> tuple[int, int]:
    n = shift = 0
    while True:
        c = b[i]
        i += 1
        n |= (c & 0x7F) << shift
        if c < 0x80:
            return n, i
        shift += 7


def _directory(b: bytes) -> list[tuple[int, int, int, int]]:
    """(tile id, run length, length, offset) of each entry."""
    b = gzip.decompress(b) if b[:2] == b"\x1f\x8b" else b
    n, i = _varint(b, 0)
    cols: list[list[int]] = []
    for _ in range(4):
        col = []
        for _ in range(n):
            v, i = _varint(b, i)
            col.append(v)
        cols.append(col)
    out, tid = [], 0
    for k in range(n):
        tid += cols[0][k]
        off = cols[3][k] - 1 if cols[3][k] else out[-1][3] + out[-1][2]
        out.append((tid, cols[1][k], cols[2][k], off))
    return out


def tile_zxy(tid: int) -> tuple[int, int, int]:
    """PMTiles numbers tiles zoom by zoom along a Hilbert curve."""
    z = 0
    while tid >= 1 << (2 * z):
        tid -= 1 << (2 * z)
        z += 1
    x = y = 0
    s = 1
    while s < 1 << z:
        rx = 1 & (tid // 2)
        ry = 1 & (tid ^ rx)
        if ry == 0:
            if rx == 1:
                x, y = s - 1 - x, s - 1 - y
            x, y = y, x
        x, y = x + s * rx, y + s * ry
        tid //= 4
        s *= 2
    return z, x, y


def tiles(path: Path) -> Iterator[tuple[int, int, int, bytes]]:
    """Every tile: z, x, y and its bytes as stored (usually gzip)."""
    with open(path, "rb") as f:
        head = f.read(127)
        root_off, root_len, _, _, leaf_off, _, data_off, _ = struct.unpack_from("<8Q", head, 8)

        def walk(off: int, length: int):
            f.seek(off)
            for tid, run, size, at in _directory(f.read(length)):
                if run == 0:
                    yield from walk(leaf_off + at, size)
                else:
                    f.seek(data_off + at)
                    data = f.read(size)
                    for k in range(run):
                        yield (*tile_zxy(tid + k), data)
        yield from walk(root_off, root_len)


def feature_counts(tile: bytes) -> dict[str, int]:
    """Layer name → features in a vector tile."""
    b = gzip.decompress(tile) if tile[:2] == b"\x1f\x8b" else tile

    def fields(i: int, end: int):
        while i < end:
            key, i = _varint(b, i)
            wire = key & 7
            if wire == 2:
                n, i = _varint(b, i)
                yield key >> 3, i, i + n
                i += n
            elif wire == 0:
                _, i = _varint(b, i)
            else:
                i += 8 if wire == 1 else 4
    out: dict[str, int] = {}
    for num, a, z in fields(0, len(b)):
        if num != 3:
            continue
        name, count = "", 0
        for k, s, e in fields(a, z):
            if k == 1:
                name = b[s:e].decode()
            elif k == 2:
                count += 1
        out[name] = out.get(name, 0) + count
    return out
