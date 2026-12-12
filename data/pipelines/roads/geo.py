"""Small geometry helpers on (lon, lat) tuples: meters, bearings, points along a line, and a flat projection for
shapely (meters around the state's middle; fine for matching within tens of meters)."""
from __future__ import annotations

import math
from typing import Sequence

R = 6_371_008.8
Coord = tuple[float, float]  # (lon, lat)


def meters(a: Coord, b: Coord) -> float:
    lat1, lat2 = math.radians(a[1]), math.radians(b[1])
    dlat = lat2 - lat1
    dlon = math.radians(b[0] - a[0])
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * R * math.asin(min(1.0, math.sqrt(h)))


def bearing(a: Coord, b: Coord) -> float:
    """Degrees clockwise from north, a → b."""
    lat1, lat2 = math.radians(a[1]), math.radians(b[1])
    dlon = math.radians(b[0] - a[0])
    x = math.sin(dlon) * math.cos(lat2)
    y = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dlon)
    return (math.degrees(math.atan2(x, y)) + 360) % 360


def angle_diff(a: float, b: float) -> float:
    """Smallest difference between two bearings (0…180)."""
    d = abs(a - b) % 360
    return 360 - d if d > 180 else d


def length(coords: Sequence[Coord]) -> float:
    return sum(meters(coords[i], coords[i + 1]) for i in range(len(coords) - 1))


def point_at(coords: Sequence[Coord], dist: float) -> Coord:
    """The point `dist` meters along the line (clamped to its ends)."""
    if dist <= 0:
        return coords[0]
    run = 0.0
    for i in range(len(coords) - 1):
        seg = meters(coords[i], coords[i + 1])
        if run + seg >= dist and seg > 0:
            t = (dist - run) / seg
            a, b = coords[i], coords[i + 1]
            return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
        run += seg
    return coords[-1]


def split_at(coords: Sequence[Coord], dist: float) -> tuple[list[Coord], list[Coord]]:
    """The line cut `dist` meters from its start."""
    run = 0.0
    for i in range(len(coords) - 1):
        seg = meters(coords[i], coords[i + 1])
        if run + seg >= dist and seg > 0:
            t = (dist - run) / seg
            a, b = coords[i], coords[i + 1]
            p = (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
            return list(coords[: i + 1]) + [p], [p] + list(coords[i + 1:])
        run += seg
    return list(coords), [coords[-1]]


def approach_bearing(coords: Sequence[Coord], back: float = 60.0) -> float:
    """Direction of travel arriving at the line's LAST point, measured from `back` meters before it."""
    rev = list(reversed(coords))
    p = point_at(rev, min(back, max(1.0, length(rev) * 0.9)))
    return bearing(p, coords[-1])


def leave_bearing(coords: Sequence[Coord], ahead: float = 60.0) -> float:
    """Direction of travel leaving the line's FIRST point."""
    p = point_at(coords, min(ahead, max(1.0, length(coords) * 0.9)))
    return bearing(coords[0], p)


class Flat:
    """Equirectangular projection to meters around (lon0, lat0)."""

    def __init__(self, lon0: float, lat0: float):
        self.lon0, self.lat0 = lon0, lat0
        self.kx = math.cos(math.radians(lat0)) * 111_320.0
        self.ky = 110_574.0

    def xy(self, c: Coord) -> tuple[float, float]:
        return ((c[0] - self.lon0) * self.kx, (c[1] - self.lat0) * self.ky)

    def lonlat(self, x: float, y: float) -> Coord:
        return (x / self.kx + self.lon0, y / self.ky + self.lat0)

    def line(self, coords: Sequence[Coord]) -> list[tuple[float, float]]:
        return [self.xy(c) for c in coords]


COMPASS = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
COMPASS_SHORT = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]


def compass(deg: float, short: bool = False) -> str:
    i = int(((deg % 360) + 22.5) // 45) % 8
    return (COMPASS_SHORT if short else COMPASS)[i]
