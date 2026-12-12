"""Reads the fixed 127-byte PMTiles v3 header (to check what tippecanoe wrote before publishing)."""
from __future__ import annotations

import struct
from dataclasses import dataclass
from pathlib import Path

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
