"""The chaseability hexagons. The same formulas are in the app (PlacesCore/HexGrid.swift), so a GPS point finds its
hexagon on the iPad: pointy-top hexagons 2 km from middle to corner (about 4 square miles) on a flat map centered on
44° N, 100° W."""
from __future__ import annotations

import math

import numpy as np

SIZE_KM = 2.0
LAT0, LON0 = 44.0, -100.0
KX = math.cos(math.radians(LAT0)) * 111.320
KY = 110.574
SQ3 = math.sqrt(3)


def to_xy(lon, lat):
    return (np.asarray(lon) - LON0) * KX, (np.asarray(lat) - LAT0) * KY


def cell(lon, lat):
    """Hexagon ids of points (arrays or numbers)."""
    x, y = to_xy(lon, lat)
    q = (SQ3 / 3 * x - y / 3) / SIZE_KM
    r = (2 / 3 * y) / SIZE_KM
    s = -q - r
    rq, rr, rs = np.floor(q + 0.5), np.floor(r + 0.5), np.floor(s + 0.5)
    dq, dr, ds = np.abs(rq - q), np.abs(rr - r), np.abs(rs - s)
    fix_q = (dq > dr) & (dq > ds)
    fix_r = ~fix_q & (dr > ds)
    rq = np.where(fix_q, -rr - rs, rq)
    rr = np.where(fix_r, -rq - rs, rr)
    return ((rq + 1000) * 2000 + (rr + 1000)).astype(np.int64)


def center(cid: int) -> tuple[float, float]:
    q, r = cid // 2000 - 1000, cid % 2000 - 1000
    x = SIZE_KM * SQ3 * (q + r / 2)
    y = SIZE_KM * 1.5 * r
    return x / KX + LON0, y / KY + LAT0


def ring(cid: int) -> list[tuple[float, float]]:
    lon, lat = center(cid)
    pts = []
    for k in range(6):
        a = math.radians(60 * k + 30)
        pts.append((lon + SIZE_KM * math.cos(a) / KX, lat + SIZE_KM * math.sin(a) / KY))
    return pts + pts[:1]


def area_sq_mi(cid: int) -> float:
    """True area: the flat map stretches a little away from 44° N."""
    _, lat = center(cid)
    flat = 3 * SQ3 / 2 * SIZE_KM ** 2
    return flat * math.cos(math.radians(lat)) / math.cos(math.radians(LAT0)) / 2.589988
