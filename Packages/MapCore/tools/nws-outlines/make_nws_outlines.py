"""Builds MapCore's bundled NWS zone and county outlines (MapResources/data/nws-outlines.json).

The map's all-alerts layer draws alerts that have no polygon of their own (most winter, wind, fog and county-based
alerts) from these outlines, so it never downloads one shape per zone.

Usage (Python 3.11+, `pip install -r requirements.txt`):
    python make_nws_outlines.py z_16ap26.shp c_16ap26.shp ../../Sources/MapCore/MapResources/data/nws-outlines.json

Inputs are the NWS shapefiles from https://www.weather.gov/gis/PublicZones and https://www.weather.gov/gis/Counties
(public domain). Update when the NWS publishes new ones (a few times a year).

Output format (small and quick to read on the iPad):
    {"format": "nws-outlines", "version": 1, "source": "...", "scale": 1000,
     "outlines": {"NDZ001": [[lon0, lat0, dlon, dlat, dlon, dlat, ...], ...], "NDC035": [...]}}
Each ring is integers (degrees x scale): the first point, then the change from the point before. Outer rings only
(holes don't matter for shading an alert area). Rings are simplified to about 1 km.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import shapefile  # pyshp
from shapely.geometry import shape as to_shape
from shapely.ops import unary_union

SCALE = 1000
TOLERANCE = 0.01  # degrees, about 1 km


def rings(geom) -> list[list[tuple[float, float]]]:
    geom = geom.buffer(0) if not geom.is_valid else geom
    simple = geom.simplify(TOLERANCE, preserve_topology=True)
    polys = [simple] if simple.geom_type == "Polygon" else list(getattr(simple, "geoms", []))
    out = []
    for p in polys:
        if p.geom_type != "Polygon" or p.is_empty:
            continue
        coords = list(p.exterior.coords)
        if len(coords) >= 4:
            out.append(coords)
    return out


def encode(ring: list[tuple[float, float]]) -> list[int]:
    flat: list[int] = []
    px = py = 0
    pts = []
    for lon, lat in ring:
        x, y = round(lon * SCALE), round(lat * SCALE)
        if pts and pts[-1] == (x, y):
            continue
        pts.append((x, y))
    if len(pts) < 4:
        return []
    for i, (x, y) in enumerate(pts):
        if i == 0:
            flat += [x, y]
        else:
            flat += [x - px, y - py]
        px, py = x, y
    return flat


def read(path: str, ugc_of) -> dict[str, list]:
    by_ugc: dict[str, list] = {}
    r = shapefile.Reader(path)
    fields = [f[0] for f in r.fields[1:]]
    for sr in r.iterShapeRecords():
        rec = dict(zip(fields, sr.record))
        ugc = ugc_of(rec)
        if not ugc or not sr.shape.points:
            continue
        by_ugc.setdefault(ugc, []).append(to_shape(sr.shape.__geo_interface__))
    return by_ugc


def main(zones_shp: str, counties_shp: str, out_path: str) -> None:
    zones = read(zones_shp, lambda r: f"{r['STATE']}Z{r['ZONE']}" if r.get("ZONE") else None)
    counties = read(counties_shp, lambda r: f"{r['STATE']}C{str(r['FIPS'])[-3:]}" if r.get("FIPS") else None)
    outlines: dict[str, list[list[int]]] = {}
    for ugc, geoms in sorted({**zones, **counties}.items()):
        merged = unary_union(geoms) if len(geoms) > 1 else geoms[0]
        enc = [e for e in (encode(rg) for rg in rings(merged)) if e]
        if enc:
            outlines[ugc] = enc
    doc = {"format": "nws-outlines", "version": 1, "scale": SCALE,
           "source": f"NWS {Path(zones_shp).stem} public zones and {Path(counties_shp).stem} counties, simplified to about 1 km",
           "outlines": outlines}
    Path(out_path).write_text(json.dumps(doc, separators=(",", ":")))
    print(f"{len(outlines)} outlines, {Path(out_path).stat().st_size / 1e6:.2f} MB -> {out_path}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
