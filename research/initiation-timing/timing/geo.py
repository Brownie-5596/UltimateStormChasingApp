"""Where a target box sits on the model grid and on the radar grid."""
from __future__ import annotations

import csv
import math
import re
from pathlib import Path

import numpy as np

MODEL_KM = 3.0
RADIUS_KM = 6371.229
LAT0, LON0 = 38.5, -97.5
FIRST = (21.138123, -122.719528)        # lower-left point of the 1799 x 1059 grid HRRR, RRFS and the NAM nest share
NX, NY = 1799, 1059
PLACES = Path(__file__).resolve().parents[3] / "engine" / "stormengine" / "data" / "places.csv"


def _lambert(lat: float, lon: float) -> tuple[float, float]:
    n = math.sin(math.radians(LAT0))
    f = math.cos(math.radians(LAT0)) * math.tan(math.pi / 4 + math.radians(LAT0) / 2) ** n / n
    rho = RADIUS_KM * f / math.tan(math.pi / 4 + math.radians(lat) / 2) ** n
    theta = n * math.radians(lon - LON0)
    return rho * math.sin(theta), -rho * math.cos(theta)


def grid_xy(lat: float, lon: float) -> tuple[float, float]:
    """Position on the model grid in grid steps from its lower-left corner."""
    x, y = _lambert(lat, lon)
    x0, y0 = _lambert(*FIRST)
    return (x - x0) / MODEL_KM, (y - y0) / MODEL_KM


class ModelWindow:
    """The piece of the model grid kept around a target, and which of its squares are inside a box."""

    def __init__(self, lat: float, lon: float, half: int = 36):
        x, y = grid_xy(lat, lon)
        self.i, self.j, self.half = round(x), round(y), half
        if not (half <= self.i < NX - half and half <= self.j < NY - half):
            raise ValueError("That target is outside the area these models cover (the lower 48 states).")
        steps = np.arange(-half, half + 1)
        self._dx = (self.i + steps - x) * MODEL_KM
        self._dy = (self.j + steps - y) * MODEL_KM

    def cut(self, field: np.ndarray) -> np.ndarray:
        h = self.half
        return field[self.j - h:self.j + h + 1, self.i - h:self.i + h + 1]

    def inside(self, box_km: float) -> np.ndarray:
        return np.outer(np.abs(self._dy) <= box_km / 2, np.abs(self._dx) <= box_km / 2)


class RadarWindow:
    """The same for the MRMS grid: 0.01 degree steps, first point 54.995 N 129.995 W, north to south."""
    KM_PER_DEG = 111.195

    def __init__(self, lat: float, lon: float, box_km: float):
        dlat = box_km / 2 / self.KM_PER_DEG
        dlon = dlat / math.cos(math.radians(lat))
        self.rows = slice(math.ceil((54.995 - (lat + dlat)) / 0.01), math.floor((54.995 - (lat - dlat)) / 0.01) + 1)
        self.cols = slice(math.ceil((lon - dlon + 129.995) / 0.01), math.floor((lon + dlon + 129.995) / 0.01) + 1)
        self.pixel_km2 = (0.01 * self.KM_PER_DEG) ** 2 * math.cos(math.radians(lat))


def find_place(text: str) -> tuple[str, float, float]:
    """'Norfolk, NE' or '42.03,-97.42' -> (name, lat, lon)."""
    m = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)\s*[, ]\s*(-?\d+(?:\.\d+)?)\s*", text)
    if m:
        lat, lon = float(m[1]), float(m[2])
        if not (20 <= lat <= 55 and -130 <= lon <= -60):
            raise ValueError("Give latitude first, then longitude with a minus sign, like 42.03,-97.42")
        return f"{lat:.2f}, {lon:.2f}", lat, lon
    m = re.fullmatch(r"\s*(.+?)[,\s]+([A-Za-z]{2})\s*", text)
    if m and PLACES.exists():
        with PLACES.open(encoding="utf-8", newline="") as f:
            hits = [r for r in csv.DictReader(f)
                    if r["state"] == m[2].upper() and r["name"].lower() == m[1].strip().lower()]
        if hits:
            r = max(hits, key=lambda r: float(r["land_sqmi"] or 0))
            return f"{r['name']}, {r['state']}", float(r["lat"]), float(r["lon"])
    raise ValueError(f"Couldn't find '{text}'. Use a town and state like \"Norfolk, NE\", or a position like 42.03,-97.42")
