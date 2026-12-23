"""Woods, water and wetlands near a road, from ESA WorldCover 2021 (10 m satellite land cover, CC BY 4.0).

The files are cloud-optimized GeoTIFFs: only the parts and the coarser copy (about 40 m) we need are read, one
square degree at a time.
"""
from __future__ import annotations

import logging
import math
from pathlib import Path

import numpy as np

log = logging.getLogger("pipeline")

URL = ("https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/2021/map/"
       "ESA_WorldCover_10m_2021_v200_{name}_Map.tif")
ATTRIBUTION = "© ESA WorldCover project 2021 / Contains modified Copernicus Sentinel data (2021)"
TREE, WATER, WETLAND = 10, 80, 90
CELLS = 3000               # cells per degree (about 37 m north to south)
MARGIN = 20                # cells read past each block's edge, so its edge sees its neighbors' woods


def tile_name(lon: float, lat: float) -> str:
    """The 3-degree tile holding a point, named by its southwest corner: N45W099."""
    la, lo = math.floor(lat / 3) * 3, math.floor(lon / 3) * 3
    return f"{'N' if la >= 0 else 'S'}{abs(la):02d}{'E' if lo >= 0 else 'W'}{abs(lo):03d}"


def read_block(lon0: int, lat0: int, cache: Path) -> np.ndarray:
    """The classes of one square degree plus the margin, north row first. A tile that can't be read is an error: a
    hole would look like open country with no deer."""
    f = cache / f"lc-{lat0}_{lon0}.npy"
    if f.exists():
        return np.load(f)
    import rasterio
    from rasterio.windows import from_bounds
    n = CELLS + 2 * MARGIN
    out = np.zeros((n, n), np.uint8)
    m = MARGIN / CELLS
    west, south, east, north = lon0 - m, lat0 - m, lon0 + 1 + m, lat0 + 1 + m
    names = {tile_name(x, y): (math.floor(x / 3) * 3, math.floor(y / 3) * 3) for x in (west, east) for y in (south, north)}
    for name, (tw, ts) in names.items():
        w, s, e, nn = max(west, tw), max(south, ts), min(east, tw + 3), min(north, ts + 3)
        c0, c1 = round((w - west) * CELLS), round((e - west) * CELLS)
        r0, r1 = round((north - nn) * CELLS), round((north - s) * CELLS)
        if c1 <= c0 or r1 <= r0:
            continue
        for attempt in range(4):
            try:
                with rasterio.open(URL.format(name=name)) as d:
                    out[r0:r1, c0:c1] = d.read(1, window=from_bounds(w, s, e, nn, d.transform), out_shape=(r1 - r0, c1 - c0))
                break
            except rasterio.errors.RasterioIOError as err:
                if attempt == 3:
                    raise RuntimeError(f"Land cover {name} can't be read: {err}") from err
    f.parent.mkdir(parents=True, exist_ok=True)
    np.save(f, out)
    return out


def share(mask: np.ndarray, ry: int, rx: int) -> np.ndarray:
    """The share of True cells in the box within `ry` rows and `rx` columns of each cell."""
    h, w = mask.shape
    c = np.zeros((h + 1, w + 1), np.int32)
    c[1:, 1:] = mask.cumsum(0, dtype=np.int32).cumsum(1, dtype=np.int32)
    y0, y1 = np.clip(np.arange(h) - ry, 0, h), np.clip(np.arange(h) + ry + 1, 0, h)
    x0, x1 = np.clip(np.arange(w) - rx, 0, w), np.clip(np.arange(w) + rx + 1, 0, w)
    total = c[np.ix_(y1, x1)] - c[np.ix_(y0, x1)] - c[np.ix_(y1, x0)] + c[np.ix_(y0, x0)]
    return total / ((y1 - y0)[:, None] * (x1 - x0)[None, :])


class LandCover:
    """Answers "how much woods and water is around these points", loading blocks as needed."""

    def __init__(self, cache: Path, read=read_block):
        self.cache, self.read = cache, read

    def around(self, lon: np.ndarray, lat: np.ndarray) -> dict[str, np.ndarray]:
        out = {k: np.zeros(len(lon), np.float32) for k in ("woods", "water")}
        bx, by = np.floor(lon).astype(int), np.floor(lat).astype(int)
        blocks = sorted(set(zip(bx.tolist(), by.tolist())))
        for i, (x, y) in enumerate(blocks):
            here = np.nonzero((bx == x) & (by == y))[0]
            a = self.read(x, y, self.cache)
            cols = np.clip(((lon[here] - x) * CELLS).astype(int) + MARGIN, 0, a.shape[1] - 1)
            rows = np.clip(((y + 1 - lat[here]) * CELLS).astype(int) + MARGIN, 0, a.shape[0] - 1)
            k = 1 / math.cos(math.radians(y + 0.5))
            for key, mask, r in (("woods", a == TREE, 4), ("water", (a == WATER) | (a == WETLAND), 8)):
                out[key][here] = share(mask, r, round(r * k))[rows, cols]
            log.info("Land cover %d of %d", i + 1, len(blocks))
        return out
