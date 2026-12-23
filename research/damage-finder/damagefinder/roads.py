"""Public roads from the Census Bureau's TIGER files, one file per county, fetched only where spots are."""
from __future__ import annotations

import io
import zipfile
from pathlib import Path

import numpy as np
import shapefile
from shapely import STRtree
from shapely.geometry import LineString, Point, box, shape

from . import net
from .area import KM_PER_DEG, Flat

YEAR = 2024
COUNTIES = "https://www2.census.gov/geo/tiger/GENZ2023/shp/cb_2023_us_county_500k.zip"
ROADS = f"https://www2.census.gov/geo/tiger/TIGER{YEAR}/ROADS/tl_{YEAR}_{{}}_roads.zip"
# Primary (interstate-type), secondary, and local roads. Left out: S1500 vehicle trails, S1640 service drives,
# S1710-S1750 walkways, private roads and parking lots.
KINDS = {"S1100": "freeway", "S1200": "highway", "S1400": "local road"}


def _reader(raw: bytes) -> shapefile.Reader:
    z = zipfile.ZipFile(io.BytesIO(raw))
    part = {n.rsplit(".", 1)[-1]: io.BytesIO(z.read(n)) for n in z.namelist() if n.rsplit(".", 1)[-1] in ("shp", "shx", "dbf")}
    return shapefile.Reader(encoding="utf-8", encodingErrors="replace", **part)


class Roads:
    def __init__(self, cache: Path | None, log=lambda s: None):
        self.cache, self.log = cache, log
        self._counties = None
        self._lines: dict[str, list] = {}
        self.failed: set[str] = set()

    def _county_index(self):
        if self._counties is None:
            r = _reader(net.get(COUNTIES, cache=self.cache / "roads" / "counties.zip" if self.cache else None))
            ids, geoms = [], []
            for sr in r.iterShapeRecords():
                ids.append(sr.record["GEOID"])
                geoms.append(shape(sr.shape.__geo_interface__).buffer(0))
            self._counties = ids, STRtree(geoms), geoms
        return self._counties

    def _county(self, fips: str) -> list:
        if fips not in self._lines:
            try:
                r = _reader(net.get(ROADS.format(fips), cache=self.cache / "roads" / f"{fips}.zip" if self.cache else None))
            except net.SourceDown as e:
                self.log(f"roads for county {fips}: {e}")
                self.failed.add(fips)
                self._lines[fips] = []
                return []
            rows = []
            for sr in r.iterShapeRecords():
                k = KINDS.get(sr.record["MTFCC"])
                if k and len(sr.shape.points) > 1:
                    rows.append((np.asarray(sr.shape.points), sr.record["FULLNAME"] or "", k))
            self._lines[fips] = (rows, STRtree([LineString(a) for a, _, _ in rows])) if rows else []
        return self._lines[fips]

    def nearest(self, lat: float, lon: float, within_km: float) -> dict | None:
        """The closest public road point: lat, lon, name, kind, distance. None if there is none that close.
        A freeway is only used when nothing else is in range, because you can't stop there."""
        flat = Flat(lat, lon)
        dlat, dlon = within_km / KM_PER_DEG, within_km / flat.kx
        window = box(lon - dlon, lat - dlat, lon + dlon, lat + dlat)
        ids, tree, _ = self._county_index()
        best = {}
        for i in tree.query(window, predicate="intersects"):
            got = self._county(ids[i])
            if not got:
                continue
            rows, rt = got
            for j in rt.query(window):
                a, name, kind = rows[j]
                line = LineString(np.column_stack(flat.xy(a[:, 0], a[:, 1])))
                d = line.distance(Point(0, 0))
                group = kind == "freeway"
                if d <= within_km and (group not in best or d < best[group][0]):
                    p = line.interpolate(line.project(Point(0, 0)))
                    best[group] = d, p, name, kind
        if not best:
            return None
        d, p, name, kind = best.get(False) or best[True]
        x, y = flat.lonlat(p.x, p.y)
        return dict(lat=float(y), lon=float(x), name=name, kind=kind, km=float(d))
