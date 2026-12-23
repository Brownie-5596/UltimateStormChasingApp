"""How each part of a state behaves when wet: clay in the top foot and drainage, from the USDA's gridded soil survey
(ISSR-800: SSURGO averaged to 800 m by the California Soil Resource Lab at UC Davis).

One letter per 0.02 degree cell (about 1.4 by 1 mile):
  "a" + 3 x clay + drainage      clay: 0 under 15 % (sandy), 1 15-27 % (loam), 2 27-40 % (clay loam), 3 over 40 % (gumbo)
                                 drainage: 0 fast, 1 normal, 2 poor
  "."                            no soil data (water, towns, holes)
"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np

BASE = "https://casoilresource.lawr.ucdavis.edu/800m_grids/rasters/"
CLAY, DRAINAGE = "clay_025.tif", "drainage_class_int.tif"
STEP = 0.02
FAST, POOR = {1, 4}, {3, 5, 6, 7}     # numbers in the lab's drainage_class.csv


def albers(lon: np.ndarray, lat: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """NAD83 Conus Albers (EPSG:5070), the grids' projection."""
    a, f = 6378137.0, 1 / 298.257222101
    e2 = 2 * f - f * f
    e = math.sqrt(e2)
    rad = math.radians

    def m(p):
        return math.cos(p) / math.sqrt(1 - e2 * math.sin(p) ** 2)

    def q(p):
        s = np.sin(p)
        return (1 - e2) * (s / (1 - e2 * s * s) - np.log((1 - e * s) / (1 + e * s)) / (2 * e))

    p1, p2, p0, l0 = rad(29.5), rad(45.5), rad(23), rad(-96)
    n = (m(p1) ** 2 - m(p2) ** 2) / (q(p2) - q(p1))
    c = m(p1) ** 2 + n * q(p1)
    rho = a * np.sqrt(c - n * q(np.radians(lat))) / n
    rho0 = a * np.sqrt(c - n * q(p0)) / n
    t = n * (np.radians(lon) - l0)
    return rho * np.sin(t), rho0 - rho * np.cos(t)


def code(clay: float, drainage: int) -> str:
    if not (0 <= clay <= 100):
        return "."
    c = 0 if clay < 15 else 1 if clay < 27 else 2 if clay < 40 else 3
    d = 0 if drainage in FAST else 2 if drainage in POOR else 1
    return chr(ord("a") + 3 * c + d)


def grid(bbox, clay: np.ndarray, drainage: np.ndarray, origin: tuple[float, float], cell: float) -> dict:
    """`origin`: the grids' northwest corner in Albers meters. Rows go north to south, columns west to east."""
    w, s, e, n = bbox
    west, north = math.floor(w / STEP) * STEP, math.ceil(n / STEP) * STEP
    cols, rows = math.ceil((e - west) / STEP), math.ceil((north - s) / STEP)
    lon, lat = np.meshgrid(west + (np.arange(cols) + 0.5) * STEP, north - (np.arange(rows) + 0.5) * STEP)
    x, y = albers(lon, lat)
    c = np.floor((x - origin[0]) / cell).astype(int)
    r = np.floor((origin[1] - y) / cell).astype(int)
    ok = (r >= 0) & (r < clay.shape[0]) & (c >= 0) & (c < clay.shape[1])
    r, c = np.where(ok, r, 0), np.where(ok, c, 0)
    cl, dr = np.where(ok, clay[r, c], -9999.0), np.where(ok, drainage[r, c], 0)
    text = "".join(code(float(a), int(b)) for a, b in zip(cl.ravel(), dr.ravel()))
    return {"west": round(west, 4), "north": round(north, 4), "step": STEP, "cols": cols, "rows": rows, "cells": text}


def build(bbox, folder: Path, download) -> dict:
    import rasterio
    arrays = []
    for name in (CLAY, DRAINAGE):
        f = download(BASE + name, folder / name)
        with rasterio.open(f) as d:
            arrays.append(d.read(1))
            t = d.transform
    return grid(bbox, arrays[0], arrays[1], (t.c, t.f), t.a)
