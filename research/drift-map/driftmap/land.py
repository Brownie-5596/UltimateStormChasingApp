"""Land cover (NLCD), tree cover (Meta/WRI canopy height) and roads (Census TIGER), downloaded once and kept in work/."""
from __future__ import annotations

import logging
import math
import os
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import requests
from scipy.spatial import cKDTree

log = logging.getLogger("driftmap")
AGENT = {"User-Agent": "drift-map-research"}
CELL = 30.0
CRS = "EPSG:5070"   # NLCD's own grid (Albers, metres)
NLCD = "NLCD_2021_Land_Cover_L48"
WCS = "https://www.mrlc.gov/geoserver/mrlc_download/wcs"
CANOPY = "https://dataforgood-fb-data.s3.amazonaws.com/forests/v1/alsgedi_global_v6_float/chm/{}.tif"
TIGER = "https://www2.census.gov/geo/tiger/TIGER2025/PRISECROADS/tl_2025_{}_prisecroads.zip"
FIPS = {"ND": "38", "SD": "46", "NE": "31", "MN": "27", "IA": "19", "KS": "20"}


@dataclass(frozen=True)
class Grid:
    """A 30 m raster lined up with NLCD. x0, y0 is the top-left corner."""
    x0: float
    y0: float
    width: int
    height: int

    @classmethod
    def around(cls, west, south, east, north, margin=6000.0):
        from rasterio.warp import transform_bounds
        l, b, r, t = transform_bounds("EPSG:4326", CRS, west, south, east, north, densify_pts=51)
        # NLCD cell edges sit at 15 m past multiples of 30.
        snap = lambda v, f: f((v - 15) / CELL) * CELL + 15
        l, b = snap(l - margin, math.floor), snap(b - margin, math.floor)
        r, t = snap(r + margin, math.ceil), snap(t + margin, math.ceil)
        return cls(l, t, round((r - l) / CELL), round((t - b) / CELL))

    @property
    def transform(self):
        from rasterio.transform import from_origin
        return from_origin(self.x0, self.y0, CELL, CELL)

    @property
    def key(self):
        return f"{int(self.x0)}_{int(self.y0)}_{self.width}x{self.height}"


def download(url, path: Path, params=None, tries=4) -> Path:
    if path.exists() and path.stat().st_size:
        return path
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_suffix(path.suffix + f".{os.getpid()}.part")
    for k in range(tries):
        try:
            with requests.get(url, params=params, headers=AGENT, stream=True, timeout=180) as r:
                r.raise_for_status()
                with open(part, "wb") as f:
                    for c in r.iter_content(1 << 20):
                        f.write(c)
            part.replace(path)
            return path
        except requests.RequestException as e:
            log.warning("%s: %s", url, e)
            if k == tries - 1:
                raise
            time.sleep(5 * (k + 1))


def nlcd(grid: Grid, work: Path, tile=4000) -> np.ndarray:
    import rasterio
    out = work / f"nlcd2021_{grid.key}.npy"
    if out.exists():
        return np.load(out, mmap_mode="r")
    for f in work.glob("nlcd2021_*.npy"):   # a bigger area already downloaded will do
        x0, y0, size = f.stem.removeprefix("nlcd2021_").split("_")
        w, h = map(int, size.split("x"))
        c, r = round((grid.x0 - int(x0)) / CELL), round((int(y0) - grid.y0) / CELL)
        if c >= 0 and r >= 0 and c + grid.width <= w and r + grid.height <= h:
            return np.load(f, mmap_mode="r")[r:r + grid.height, c:c + grid.width]
    a = np.zeros((grid.height, grid.width), "u1")
    for r in range(0, grid.height, tile):
        for c in range(0, grid.width, tile):
            h, w = min(tile, grid.height - r), min(tile, grid.width - c)
            l, t = grid.x0 + c * CELL, grid.y0 - r * CELL
            f = download(WCS, work / "nlcd" / f"{int(l)}_{int(t)}_{w}x{h}.tif", params=[
                ("service", "WCS"), ("version", "2.0.1"), ("request", "GetCoverage"),
                ("coverageid", f"mrlc_download__{NLCD}"), ("format", "image/tiff"),
                ("subset", f"X({l},{l + w * CELL})"), ("subset", f"Y({t - h * CELL},{t})")])
            with rasterio.open(f) as d:
                b = d.read(1)
                if b.shape != (h, w) or abs(d.transform.c - l) > 1 or abs(d.transform.f - t) > 1:
                    raise ValueError(f"NLCD tile came back as {b.shape} at {d.transform.c, d.transform.f}, "
                                     f"wanted {(h, w)} at {(l, t)}")
            a[r:r + h, c:c + w] = b
            log.info("NLCD %d,%d", r, c)
    if (a == 0).mean() > 0.05:
        raise ValueError("NLCD came back mostly empty")
    np.save(out, a)
    return a


def quadkeys(west, south, east, north, zoom=9):
    n = 2 ** zoom
    tx = lambda lon: int((lon + 180) / 360 * n)
    ty = lambda lat: int((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n)
    for y in range(ty(north), ty(south) + 1):
        for x in range(tx(west), tx(east) + 1):
            yield "".join(str(((x >> i) & 1) | (((y >> i) & 1) << 1)) for i in range(zoom - 1, -1, -1))


def tree_tile(key: str, work: Path) -> Path:
    """Share of each ~19 m block that has canopy of 3 m or more (0-255), made from one 1.2 m canopy tile. The big
    source file (~70 MB) is deleted afterwards."""
    import rasterio
    out = work / "trees" / f"{key}.tif"
    if out.exists():
        return out
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        src = download(CANOPY.format(key), Path(tmp) / "chm.tif")
        with rasterio.open(src) as d:
            f = 16
            res = np.empty((d.height // f, d.width // f), "u1")
            for r in range(0, d.height, 1024):
                b = d.read(1, window=((r, r + 1024), (0, d.width)))
                tall = ((b >= 3) & (b < 255)).reshape(1024 // f, f, -1, f)
                res[r // f:(r + 1024) // f] = np.rint(tall.mean((1, 3)) * 255)
            tr = d.transform * d.transform.scale(f)
            prof = dict(driver="GTiff", dtype="uint8", count=1, height=res.shape[0], width=res.shape[1], crs=d.crs,
                        transform=tr, compress="deflate")
        with rasterio.open(Path(tmp) / "o.tif", "w", **prof) as o:
            o.write(res, 1)
        (Path(tmp) / "o.tif").replace(out)
    return out


def tree_fraction(grid: Grid, keys, work: Path):
    """0-1 share of each cell under trees of 3 m or more, and which cells had canopy data."""
    import rasterio
    from rasterio.warp import Resampling, reproject
    frac = np.zeros((grid.height, grid.width), "u1")
    seen = np.zeros((grid.height, grid.width), "u1")
    for k in keys:
        f = work / "trees" / f"{k}.tif"
        if not f.exists():
            continue
        with rasterio.open(f) as d:
            a = d.read(1)
            for src, dst in ((a, frac), (np.ones_like(a), seen)):
                tmp = np.zeros_like(dst)
                reproject(src, tmp, src_transform=d.transform, src_crs=d.crs, dst_transform=grid.transform,
                          dst_crs=CRS, resampling=Resampling.bilinear if src is a else Resampling.nearest)
                np.maximum(dst, tmp, out=dst)
    return frac.astype("f4") / 255, seen.astype(bool)


# Census route types: I interstate, U US, S state. The rest (county, common name, other) are kept as "other".
def road_lines(states, work: Path):
    """[(name, route type, [(lon, lat), ...])] of primary and secondary roads."""
    import shapefile
    seen = set()
    out = []
    for s in states:
        z = download(TIGER.format(FIPS[s]), work / "tiger" / f"{s}.zip")
        with shapefile.Reader(str(z)) as r:
            for sr in r.iterShapeRecords():
                rec = sr.record.as_dict()
                pts = sr.shape.points
                parts = list(sr.shape.parts) + [len(pts)]
                for a, b in zip(parts, parts[1:]):
                    line = pts[a:b]
                    # Census repeats a road once per name it carries; keep the numbered one.
                    key = (line[0], line[-1], len(line))
                    out.append((key, {"I": 0, "U": 1, "S": 2}.get(rec["RTTYP"], 3), rec["FULLNAME"], s, line))
    out.sort(key=lambda t: t[1])
    for key, rank, name, state, line in out:
        if key in seen or (key[1], key[0], key[2]) in seen:
            continue
        seen.add(key)
        yield name, rank, state, line


@dataclass
class Roads:
    name: np.ndarray
    rank: np.ndarray
    state: np.ndarray
    x: np.ndarray          # midpoint, grid metres
    y: np.ndarray
    lon: np.ndarray
    lat: np.ndarray
    bearing: np.ndarray    # true bearing along the road, 0-180
    length: np.ndarray
    miles: np.ndarray      # miles of road, with the two sides of a divided highway counted once
    convergence: np.ndarray
    lines: list            # [(lon, lat), ...] per piece

    def __len__(self):
        return len(self.x)


def segment(lines, box, step=500.0) -> Roads:
    """Cuts roads into pieces of about `step` metres and works out each piece's midpoint and true bearing."""
    from pyproj import Proj, Transformer
    fwd = Transformer.from_crs("EPSG:4326", CRS, always_xy=True)
    back = Transformer.from_crs(CRS, "EPSG:4326", always_xy=True)
    w, s, e, n = box
    rows = []
    for name, rank, state, line in lines:
        lon, lat = np.array(line, float).T
        if lon.max() < w or lon.min() > e or lat.max() < s or lat.min() > n:
            continue
        x, y = map(np.asarray, fwd.transform(lon, lat))
        d = np.concatenate([[0], np.cumsum(np.hypot(np.diff(x), np.diff(y)))])
        if d[-1] < 60:
            continue
        cuts = np.linspace(0, d[-1], max(1, round(d[-1] / step)) + 1)
        for a, b in zip(cuts, cuts[1:]):
            inner = (d > a) & (d < b)
            px = np.concatenate([[np.interp(a, d, x)], x[inner], [np.interp(b, d, x)]])
            py = np.concatenate([[np.interp(a, d, y)], y[inner], [np.interp(b, d, y)]])
            m = (a + b) / 2
            rows.append((name, rank, state, np.interp(m, d, x), np.interp(m, d, y), px[-1] - px[0], py[-1] - py[0],
                         b - a, px, py))
    if not rows:
        raise ValueError("No roads in the box")
    x, y = np.array([r[3] for r in rows]), np.array([r[4] for r in rows])
    lon, lat = back.transform(x, y)
    conv = Proj(CRS).get_factors(lon, lat).meridian_convergence
    grid_bearing = np.degrees(np.arctan2([r[5] for r in rows], [r[6] for r in rows]))
    keep = (lon >= w) & (lon <= e) & (lat >= s) & (lat <= n)
    pick = np.flatnonzero(keep)
    shapes = [list(zip(*(np.round(c, 5).tolist() for c in back.transform(rows[i][8], rows[i][9])))) for i in pick]
    f = lambda j: np.array([r[j] for r in rows])[keep]
    # The other side of a divided highway shows up as a second piece with the same name within half a piece.
    names, length = f(0), f(7)
    share = np.ones(len(names))
    for nm in np.unique(names[names != ""]):
        i = np.flatnonzero(names == nm)
        xy = np.column_stack([x[keep][i], y[keep][i]])
        share[i] = 1 / np.maximum(cKDTree(xy).query_ball_point(xy, step * .51, return_length=True), 1)
    return Roads(f(0), f(1), f(2), x[keep], y[keep], lon[keep], lat[keep], ((grid_bearing + conv) % 180)[keep],
                 length, length * share / 1609.344, conv[keep], shapes)
