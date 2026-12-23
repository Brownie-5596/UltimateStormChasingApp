"""Distances and directions on a flat map around one place, in kilometers. Direction is always "toward", in degrees."""
from __future__ import annotations

import math

import numpy as np

KM_PER_DEG = 111.195
KT = 0.514444  # one knot in m/s
MPH = 0.44704  # one mile an hour in m/s


class Flat:
    def __init__(self, lat0: float, lon0: float):
        self.lat0, self.lon0, self.kx = lat0, lon0, KM_PER_DEG * math.cos(math.radians(lat0))

    def xy(self, lon, lat):
        return (np.asarray(lon) - self.lon0) * self.kx, (np.asarray(lat) - self.lat0) * KM_PER_DEG

    def lonlat(self, x, y):
        return self.lon0 + np.asarray(x) / self.kx, self.lat0 + np.asarray(y) / KM_PER_DEG


def km(lat1, lon1, lat2, lon2):
    a1, a2 = np.radians(lat1), np.radians(lat2)
    h = (np.sin((a2 - a1) / 2) ** 2
         + np.cos(a1) * np.cos(a2) * np.sin(np.radians(np.subtract(lon2, lon1)) / 2) ** 2)
    return 2 * 6371.0 * np.arcsin(np.sqrt(np.clip(h, 0, 1)))


def toward(u, v):
    """Compass direction a motion points toward (0 = north, 90 = east)."""
    return np.degrees(np.arctan2(u, v)) % 360


def turn(before, after):
    """Change of direction in degrees: positive is to the right (clockwise), from -180 to 180."""
    return (np.asarray(after) - np.asarray(before) + 180) % 360 - 180


POINTS = "N NNE NE ENE E ESE SE SSE S SSW SW WSW W WNW NW NNW".split()


def compass(deg: float) -> str:
    return POINTS[int((deg % 360) / 22.5 + 0.5) % 16]
