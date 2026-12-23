"""The area to search: one N W S office's area, or a plain box. Also small distance helpers (kilometers)."""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
from shapely.geometry import box as shp_box
from shapely.geometry import shape

from . import net

CWA_URL = ("https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/CWA/MapServer/0/query")
KM_PER_DEG = 111.195


def office_area(office: str, cache: Path | None):
    office = office.upper()
    if not (office.isalpha() and len(office) == 3):
        raise ValueError("an office is three letters, like FGF or OAX")
    d = net.get_json(CWA_URL, {"where": f"wfo='{office}'", "outFields": "wfo", "outSR": "4326", "f": "geojson"},
                     cache / f"cwa-{office}.json" if cache else None)
    if not d["features"]:
        raise ValueError(f"no N W S office called {office}")
    g = shape(d["features"][0]["geometry"])
    for f in d["features"][1:]:
        g = g.union(shape(f["geometry"]))
    return g.buffer(0)


def offices_in(box, cache: Path | None) -> list[str]:
    """Every N W S office whose area touches the box."""
    w, s, e, n = box
    d = net.get_json(CWA_URL, {"where": "1=1", "geometry": f"{w},{s},{e},{n}", "geometryType": "esriGeometryEnvelope",
                               "inSR": "4326", "spatialRel": "esriSpatialRelIntersects", "outFields": "wfo",
                               "returnGeometry": "false", "f": "json"},
                     cache / f"offices-{w:.2f}-{s:.2f}-{e:.2f}-{n:.2f}.json" if cache else None)
    return sorted({f["attributes"]["wfo"] for f in d["features"] if f["attributes"]["wfo"]})


def box_area(text: str):
    w, s, e, n = (float(x) for x in text.split(","))
    if not (-130 <= w < e <= -60 and 20 <= s < n <= 55):
        raise ValueError("the box is west,south,east,north in degrees, like -98,46,-95,49")
    return shp_box(w, s, e, n)


def bounds(area, pad_km: float = 25):
    w, s, e, n = area.bounds
    dlat = pad_km / KM_PER_DEG
    dlon = dlat / math.cos(math.radians((s + n) / 2))
    return w - dlon, s - dlat, e + dlon, n + dlat


def km(lat1, lon1, lat2, lon2):
    """Great-circle distance in km (works on arrays)."""
    a1, a2 = np.radians(lat1), np.radians(lat2)
    h = np.sin((a2 - a1) / 2) ** 2 + np.cos(a1) * np.cos(a2) * np.sin(np.radians(np.subtract(lon2, lon1)) / 2) ** 2
    return 2 * 6371.0 * np.arcsin(np.sqrt(np.clip(h, 0, 1)))


class Flat:
    """Local kilometers around one place, for exact line distances. Fine to a few hundred km across."""

    def __init__(self, lat0: float, lon0: float):
        self.lat0, self.lon0, self.kx = lat0, lon0, KM_PER_DEG * math.cos(math.radians(lat0))

    def xy(self, lon, lat):
        return (np.asarray(lon) - self.lon0) * self.kx, (np.asarray(lat) - self.lat0) * KM_PER_DEG

    def lonlat(self, x, y):
        return self.lon0 + np.asarray(x) / self.kx, self.lat0 + np.asarray(y) / KM_PER_DEG

    def geom(self, g):
        from shapely import transform
        return transform(g, lambda a: np.column_stack(self.xy(a[:, 0], a[:, 1])))
