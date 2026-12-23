"""Ground height and trees for the viewpoint finder and the chaseability map.

- Ground: USGS 3DEP 1 arc-second (about 30 m) elevation, public domain.
- Trees: Meta / World Resources Institute 1 m canopy height (CC BY 4.0), boiled down to about 30 m: the share of each
  square under trees 3 m or taller, and how tall they are. Fine enough to catch most windbreaks.

Everything is put on one lat/lon grid of 1 arc-second covering the state plus 25 miles around it."""
from __future__ import annotations

import logging
import math
import multiprocessing as mp
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from factory import http

log = logging.getLogger("pipeline")

N = 3600                       # cells per degree
PAD = 0.42                     # degrees around the state (25 miles is 0.36° north-south, more east-west)
PAD_LON = 0.55
NODATA = -32768
DEM_URL = "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1/TIFF/current/{t}/USGS_1_{t}.tif"
CHM_URL = "https://dataforgood-fb-data.s3.amazonaws.com/forests/v1/alsgedi_global_v6_float/chm/{q}.tif"
TREE_M = 3
CHM_BLOCK = 32                 # 1.19 m pixels → about 26 to 29 m on the ground here


@dataclass
class Terrain:
    west: float
    north: float
    ground: np.ndarray         # decimeters, int16, NODATA where unknown
    trees: np.ndarray          # tree height in m (0 = open), uint8
    cover: np.ndarray          # share of the square under trees, 0…255

    def index(self, lon, lat):
        """Row and column (clipped to the grid)."""
        i = ((self.north - np.asarray(lat)) * N).astype(np.int64)
        j = ((np.asarray(lon) - self.west) * N).astype(np.int64)
        return np.clip(i, 0, self.ground.shape[0] - 1), np.clip(j, 0, self.ground.shape[1] - 1)


def dem_tiles(w, s, e, n) -> list[str]:
    """Tile names are the north-west corner of each 1° square."""
    return [f"n{lat + 1:02d}w{-lon:03d}" for lat in range(math.floor(s), math.ceil(n)) for lon in range(math.floor(w), math.ceil(e))]


def quadkeys(w, s, e, n, z: int = 9) -> list[tuple[str, int, int]]:
    k = 2 ** z
    x = lambda lon: int((lon + 180) / 360 * k)  # noqa: E731
    y = lambda lat: int((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * k)  # noqa: E731
    return [("".join(str(((i >> b) & 1) + 2 * ((j >> b) & 1)) for b in range(z - 1, -1, -1)), i, j)
            for i in range(x(w), x(e) + 1) for j in range(y(n), y(s) + 1)]


def reduce_canopy(a: np.ndarray, block: int = CHM_BLOCK) -> tuple[np.ndarray, np.ndarray]:
    """(share of each block under trees 0…255, their average height in m) of a 1 m canopy height array."""
    h, w = a.shape
    v = a.reshape(h // block, block, w // block, block)
    m = v >= TREE_M
    c = m.sum((1, 3), dtype=np.uint32)
    t = np.where(m, v, 0).sum((1, 3), dtype=np.uint32)
    return np.minimum(255, c * 255 // (block * block)).astype(np.uint8), (t // np.maximum(c, 1)).astype(np.uint8)


def _canopy_tile(args) -> str:
    q, dest = args
    dest = Path(dest)
    if dest.exists():
        return q
    import rasterio
    from rasterio.windows import Window
    tif = dest.with_suffix(".tif")
    try:
        try:
            http.download(CHM_URL.format(q=q), tif, tries=3)
        except RuntimeError as err:
            if "404" not in str(err):
                raise
            return q                           # open water has no tile
        with rasterio.open(tif) as d:
            size, rows = d.width, CHM_BLOCK * 32
            n = size // CHM_BLOCK
            cover, tall = np.zeros((n, n), np.uint8), np.zeros((n, n), np.uint8)
            for r in range(0, size, rows):
                a = d.read(1, window=Window(0, r, size, rows))
                i = r // CHM_BLOCK
                cover[i:i + 32], tall[i:i + 32] = reduce_canopy(a)
        np.savez_compressed(dest, cover=cover, tall=tall)
        return q
    finally:
        tif.unlink(missing_ok=True)


def load(cache: Path, bbox, workers: int = 4) -> Terrain:
    w, s, e, n = bbox[0] - PAD_LON, bbox[1] - PAD, bbox[2] + PAD_LON, bbox[3] + PAD
    west, north = math.floor(w * N) / N, math.ceil(n * N) / N
    rows, cols = round((north - s) * N), round((e - west) * N)
    ground = np.full((rows, cols), NODATA, np.int16)
    missing = []
    import rasterio
    for t in dem_tiles(w, s, e, n):
        f = cache / f"dem-{t}.tif"
        try:
            http.download(DEM_URL.format(t=t), f, tries=3, max_age_hours=24 * 365)
        except RuntimeError as err:
            if "404" not in str(err):
                raise                          # a server problem must not quietly turn into a hole in the map
            missing.append(t)                  # Canada beyond the border tiles
            continue
        with rasterio.open(f) as d:
            a = d.read(1, masked=True)
            step = round(1 / d.transform.a)
            if step != N:
                raise RuntimeError(f"{t} has {step} cells per degree, expected {N}")
            top = round((north - (d.transform.f)) * N)
            left = round((d.transform.c - west) * N)
        g = np.where(np.ma.getmaskarray(a) | (a.data < -100) | (a.data > 3200), NODATA, np.round(a.filled(0) * 10)).astype(np.int16)
        r0, c0 = max(0, top), max(0, left)
        r1, c1 = min(rows, top + g.shape[0]), min(cols, left + g.shape[1])
        if r1 > r0 and c1 > c0:
            part = g[r0 - top:r1 - top, c0 - left:c1 - left]
            view = ground[r0:r1, c0:c1]
            np.copyto(view, part, where=part != NODATA)
    log.info("Ground: %d × %d cells, %.1f %% known, no tile for %s", rows, cols, 100 * float((ground != NODATA).mean()),
             ", ".join(missing) or "none")

    trees, cover = np.zeros((rows, cols), np.uint8), np.zeros((rows, cols), np.uint8)
    keys = quadkeys(w, s, e, n)
    jobs = [(q, str(cache / f"chm-{q}.npz")) for q, _, _ in keys]
    with mp.get_context("spawn").Pool(workers) as pool:
        for k, q in enumerate(pool.imap_unordered(_canopy_tile, jobs), 1):
            if k % 20 == 0:
                log.info("Trees: %d of %d tiles", k, len(jobs))
    lon = west + (np.arange(cols) + 0.5) / N
    lat = north - (np.arange(rows) + 0.5) / N
    fx = (lon + 180) / 360 * 512
    fy = (1 - np.arcsinh(np.tan(np.radians(lat))) / np.pi) / 2 * 512
    for q, i, j in keys:
        if not (cache / f"chm-{q}.npz").exists():
            # Trees unknown, so nothing is claimed there: no view and no score, as with unknown ground.
            log.warning("No tree heights for tile %s: left out", q)
            hole = np.ix_((fy >= j) & (fy < j + 1), (fx >= i) & (fx < i + 1))
            ground[hole] = NODATA
            continue
        z = np.load(cache / f"chm-{q}.npz")
        n_px = z["cover"].shape[0]
        c = np.nonzero((fx >= i) & (fx < i + 1))[0]
        r = np.nonzero((fy >= j) & (fy < j + 1))[0]
        if not len(c) or not len(r):
            continue
        cc, rr = ((fx[c] - i) * n_px).astype(int), ((fy[r] - j) * n_px).astype(int)
        cv, tl = z["cover"][np.ix_(rr, cc)], z["tall"][np.ix_(rr, cc)]
        block = np.ix_(range(r[0], r[-1] + 1), range(c[0], c[-1] + 1))
        cover[block] = cv
        trees[block] = np.where(cv >= BLOCKS_VIEW, tl, 0)
    log.info("Trees: %.2f %% of the area is under trees", 100 * float(cover.mean()) / 255)
    return Terrain(west, north, ground, trees, cover)


BLOCKS_VIEW = 38               # 15 % of a 30 m square: one row of a windbreak
