"""Census TIGER/Line road lines for one county (public domain), used to line the NDOT county maps up with real
coordinates. One small zip per county: https://www2.census.gov/geo/tiger/TIGER<year>/ROADS/tl_<year>_<fips>_roads.zip
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from pathlib import Path

import shapefile  # pyshp

from factory import http

log = logging.getLogger("pipeline")

YEARS = (2025, 2024, 2026)


@dataclass
class TigerRoad:
    coords: list[tuple[float, float]]
    mtfcc: str      # S1100 primary … S1400 local, S1500 4WD trail, S1640 service drive
    name: str


def url(fips: str, year: int) -> str:
    return f"https://www2.census.gov/geo/tiger/TIGER{year}/ROADS/tl_{year}_{fips}_roads.zip"


def download(fips: str, cache_dir: Path) -> Path:
    errors = []
    for y in YEARS:
        dest = cache_dir / f"tl_{y}_{fips}_roads.zip"
        if dest.exists() and dest.stat().st_size > 0:
            return dest
        try:
            return http.download(url(fips, y), dest, tries=2)
        except RuntimeError as e:
            errors.append(str(e))
    raise RuntimeError(f"TIGER roads for {fips}: " + " | ".join(errors))


def read(path: Path, keep: tuple[str, ...] = ("S1100", "S1200", "S1400", "S1500")) -> list[TigerRoad]:
    out = []
    with shapefile.Reader(str(path)) as r:
        names = [f[0] for f in r.fields[1:]]
        i_m, i_n = names.index("MTFCC"), names.index("FULLNAME")
        for sr in r.iterShapeRecords():
            m = sr.record[i_m]
            if m not in keep:
                continue
            pts = sr.shape.points
            parts = list(sr.shape.parts) + [len(pts)]
            for a, b in zip(parts, parts[1:]):
                if b - a >= 2:
                    out.append(TigerRoad([tuple(p[:2]) for p in pts[a:b]], m, sr.record[i_n] or ""))
    return out
