"""Positions: the GOES fixed grid, parallax, local km around a point, sun height."""
from __future__ import annotations

from datetime import datetime

import numpy as np

REQ, RPOL, H = 6378137.0, 6356752.31414, 42164160.0      # GRS80, satellite distance from the earth's centre (m)
PIXEL = 56e-6                                            # radians, the 2 km grid
EARTH_KM = 6371.0


def lonlat_from_scan(x, y, sat_lon: float, height_km=0.0):
    """Where the line of sight at scan angles x, y (radians) meets a surface `height_km` above the ellipsoid.

    With height 0 this is the usual GOES navigation. With the cloud top's height it's the parallax-corrected place.
    """
    h = np.asarray(height_km) * 1000.0
    a2, b2 = (REQ + h) ** 2, (RPOL + h) ** 2
    sx, cx, sy, cy = np.sin(x), np.cos(x), np.sin(y), np.cos(y)
    # Unit view vector from the satellite in earth-centred axes (satellite on the first axis).
    vx, vy, vz = -cx * cy, sx, cx * sy
    a = (vx ** 2 + vy ** 2) / a2 + vz ** 2 / b2
    b = 2 * H * vx / a2
    c = H ** 2 / a2 - 1
    with np.errstate(invalid="ignore"):
        d = (-b - np.sqrt(b * b - 4 * a * c)) / (2 * a)
        px, py, pz = H + d * vx, d * vy, d * vz
        lat = np.degrees(np.arctan2(pz * (REQ / RPOL) ** 2, np.hypot(px, py)))
        lon = sat_lon + np.degrees(np.arctan2(py, px))
    return lon, lat


def scan_from_lonlat(lon, lat, sat_lon: float, height_km: float = 0.0):
    """Scan angles of a point `height_km` above the ellipsoid."""
    phi, lam = np.radians(lat), np.radians(np.asarray(lon) - sat_lon)
    e2 = 1 - (RPOL / REQ) ** 2
    n = REQ / np.sqrt(1 - e2 * np.sin(phi) ** 2)
    h = height_km * 1000.0
    px, py = (n + h) * np.cos(phi) * np.cos(lam), (n + h) * np.cos(phi) * np.sin(lam)
    pz = (n * (1 - e2) + h) * np.sin(phi)
    dx, dy, dz = px - H, py, pz
    r = np.sqrt(dx ** 2 + dy ** 2 + dz ** 2)
    return np.arcsin(dy / r), np.arctan2(dz, -dx)


def to_km(lat, lon, lat0: float, lon0: float):
    """East and north km from (lat0, lon0), true distance and direction from that point."""
    p1, p2 = np.radians(lat0), np.radians(lat)
    dl = np.radians(np.asarray(lon) - lon0)
    c = np.arccos(np.clip(np.sin(p1) * np.sin(p2) + np.cos(p1) * np.cos(p2) * np.cos(dl), -1, 1))
    k = np.where(c < 1e-9, 1.0, c / np.where(c < 1e-9, 1.0, np.sin(c)))
    return EARTH_KM * k * np.cos(p2) * np.sin(dl), \
        EARTH_KM * k * (np.cos(p1) * np.sin(p2) - np.sin(p1) * np.cos(p2) * np.cos(dl))


def from_km(east, north, lat0: float, lon0: float):
    c = np.hypot(east, north) / EARTH_KM
    az = np.arctan2(east, north)
    p1 = np.radians(lat0)
    lat = np.arcsin(np.sin(p1) * np.cos(c) + np.cos(p1) * np.sin(c) * np.cos(az))
    lon = np.radians(lon0) + np.arctan2(np.sin(az) * np.sin(c) * np.cos(p1), np.cos(c) - np.sin(p1) * np.sin(lat))
    return np.degrees(lat), np.degrees(lon)


COMPASS = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]


def miles_and_direction(lat, lon, lat0, lon0) -> tuple[float, str]:
    e, n = to_km(lat, lon, lat0, lon0)
    return float(np.hypot(e, n)) / 1.609344, COMPASS[int(round(np.degrees(np.arctan2(e, n)) / 22.5)) % 16]


def cos_sun(lat: float, lon: float, t: datetime) -> float:
    """Cosine of the sun's angle from straight up (negative at night). Good to about a degree."""
    day = t.timetuple().tm_yday + (t.hour + t.minute / 60) / 24
    g = 2 * np.pi * (day - 1) / 365.25
    dec = 0.006918 - 0.399912 * np.cos(g) + 0.070257 * np.sin(g) - 0.006758 * np.cos(2 * g) + 0.000907 * np.sin(2 * g)
    eot = 229.18 * (0.000075 + 0.001868 * np.cos(g) - 0.032077 * np.sin(g)
                    - 0.014615 * np.cos(2 * g) - 0.040849 * np.sin(2 * g))
    hour = np.radians(((t.hour * 60 + t.minute + t.second / 60 + eot + 4 * lon) / 4) - 180)
    p = np.radians(lat)
    return float(np.sin(p) * np.sin(dec) + np.cos(p) * np.cos(dec) * np.cos(hour))
