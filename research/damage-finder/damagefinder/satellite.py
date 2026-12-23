"""Days later: does Sentinel-2 show a fresh streak through crops or grass near a spot? Optional, a second opinion only.

Compares greenness (NDVI) in the last clear picture before the storm with the first clear one after, takes off the
change the whole neighborhood shared, and looks for a long narrow strip that lost green, lined up with the storm's
motion. Needs requirements-satellite.txt. No key: Element 84's Earth Search catalog and its public files.
"""
from __future__ import annotations

import math
from datetime import datetime, timedelta

import numpy as np
import requests

from . import net

STAC = "https://earth-search.aws.element84.com/v1/search"
HALF_KM = 5.0
STEP_M = 20
CLEAR = (4, 5, 6, 7, 11)       # scene classes: plants, bare ground, water, unclassified, snow
DROP = -0.12                    # NDVI lost beyond the neighborhood's own change
MIN_KM, MIN_RATIO, MAX_TURN = 1.5, 4.0, 35.0


def search(lat, lon, start: datetime, end: datetime) -> list[dict]:
    try:
        r = requests.post(STAC, json={"collections": ["sentinel-2-l2a"], "limit": 60,
                                      "intersects": {"type": "Point", "coordinates": [lon, lat]},
                                      "datetime": f"{start:%Y-%m-%dT%H:%M:%SZ}/{end:%Y-%m-%dT%H:%M:%SZ}",
                                      "query": {"eo:cloud_cover": {"lt": 70}}}, timeout=(15, 60),
                          headers={"User-Agent": "damage-finder-research/1.0"})
        r.raise_for_status()
    except requests.RequestException as e:
        raise net.SourceDown(f"Earth Search: {type(e).__name__}") from e
    return sorted(r.json()["features"], key=lambda f: f["properties"]["datetime"])


def _read(item, band, lat, lon):
    """A square around the place at STEP_M, or None when the tile doesn't cover all of it."""
    import rasterio
    from rasterio.enums import Resampling
    from rasterio.warp import transform
    from rasterio.windows import Window
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", CPL_VSIL_CURL_ALLOWED_EXTENSIONS=".tif", GDAL_HTTP_MAX_RETRY="3"):
        with rasterio.open(item["assets"][band]["href"]) as d:
            (x,), (y,) = transform("EPSG:4326", d.crs, [lon], [lat])
            res = d.transform.a
            half = int(HALF_KM * 1000 / res)
            c, r = int((x - d.transform.c) / res), int((d.transform.f - y) / res)
            if r - half < 0 or c - half < 0 or r + half > d.height or c + half > d.width:
                return None
            n = int(2 * HALF_KM * 1000 / STEP_M)
            return d.read(1, window=Window(c - half, r - half, 2 * half, 2 * half), out_shape=(n, n),
                          resampling=Resampling.nearest if band == "scl" else Resampling.average).astype(np.float32)


def ndvi(item, lat, lon):
    """NDVI with clouds blanked out, or None if less than 70% of the square is clear."""
    scl = _read(item, "scl", lat, lon)
    if scl is None:
        return None
    clear = np.isin(scl, CLEAR)
    if clear.mean() < 0.7:
        return None
    red, nir = _read(item, "red", lat, lon), _read(item, "nir", lat, lon)
    if red is None or nir is None:
        return None
    if not item["properties"].get("earthsearch:boa_offset_applied", True):
        red, nir = red - 1000, nir - 1000
    s = nir + red
    return np.where(clear & (s > 0), (nir - red) / np.where(s > 0, s, 1), np.nan)


def streaks(change: np.ndarray, heading: float | None, step_km: float = STEP_M / 1000) -> list[dict]:
    """Long narrow patches of lost green. heading = the storm's motion in degrees from north, if known."""
    from scipy import ndimage as ndi
    x = change - np.nanmedian(change)
    low = ndi.median_filter(np.where(np.isfinite(x), x, 0), 3) < DROP
    lab, n = ndi.label(ndi.binary_closing(low, iterations=2), np.ones((3, 3)))
    out = []
    for i, sl in enumerate(ndi.find_objects(lab), 1):
        r, c = np.nonzero(lab[sl] == i)
        if len(r) < 40:
            continue
        e, nn = (c - c.mean()) * step_km, -(r - r.mean()) * step_km
        val, vec = np.linalg.eigh(np.cov(np.stack([e, nn])))
        length, width = (math.sqrt(12 * max(v, 1e-6)) for v in (val[1], val[0]))  # as if it were an even bar
        az = math.degrees(math.atan2(vec[0, 1], vec[1, 1])) % 180
        turn = None if heading is None else abs((az - heading + 90) % 180 - 90)
        # Section roads and field edges run due north or east: a square field is not a scar.
        if length >= MIN_KM and length / width >= MIN_RATIO and (turn is None or turn <= MAX_TURN):
            rr, cc = r + sl[0].start - change.shape[0] / 2, c + sl[1].start - change.shape[1] / 2
            out.append(dict(length_km=round(length, 1), width_m=round(width * 1000), heading=round(az),
                            drop=round(float(np.nanmean(x[sl][lab[sl] == i])), 2),
                            km_from_spot=round(float(np.hypot(rr, cc).min() * step_km), 1)))
    return sorted(out, key=lambda s: -s["length_km"])


def check(lat, lon, storm: datetime, heading: float | None, before_days=30, after_days=30, now=None) -> dict:
    """What the satellite says about one spot: "streak", "nothing", or "no clear picture"."""
    now = now or datetime.now(storm.tzinfo)
    pre = post = None
    for it in reversed(search(lat, lon, storm - timedelta(days=before_days), storm - timedelta(hours=2))):
        if (pre := ndvi(it, lat, lon)) is not None:
            pre_day = it["properties"]["datetime"][:10]
            break
    if pre is not None:
        for it in search(lat, lon, storm + timedelta(hours=8), min(now, storm + timedelta(days=after_days))):
            if (post := ndvi(it, lat, lon)) is not None:
                post_day = it["properties"]["datetime"][:10]
                break
    if pre is None or post is None:
        return dict(result="no clear picture")
    d = post - pre
    if np.isfinite(d).mean() < 0.5:
        return dict(result="no clear picture")
    s = streaks(d, heading)
    return dict(result="streak" if s else "nothing", before=pre_day, after=post_day, green_before=round(float(np.nanmedian(pre)), 2), streaks=s[:3])
