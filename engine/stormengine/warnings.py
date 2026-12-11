"""Which NWS warnings are active, so browser watchers can wake up when a warning covers their area."""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from typing import Any

from .util import miles_between, utcnow


def point_in_ring(lat: float, lon: float, ring: list[list[float]]) -> bool:
    inside = False
    n = len(ring)
    for i in range(n):
        x1, y1 = ring[i][0], ring[i][1]
        x2, y2 = ring[(i + 1) % n][0], ring[(i + 1) % n][1]
        if (y1 > lat) != (y2 > lat):
            x = x1 + (lat - y1) * (x2 - x1) / ((y2 - y1) or 1e-12)
            if lon < x:
                inside = not inside
    return inside


def polygons_of(geometry: dict[str, Any] | None) -> list[list[list[float]]]:
    """Outer rings ([lon, lat] points) of a GeoJSON Polygon or MultiPolygon."""
    if not geometry:
        return []
    t, c = geometry.get("type"), geometry.get("coordinates") or []
    if t == "Polygon" and c:
        return [c[0]]
    if t == "MultiPolygon":
        return [p[0] for p in c if p]
    return []


@dataclass
class ActiveAlert:
    id: str
    event: str
    headline: str
    area_desc: str
    description: str
    fips: set[str]
    centroids: list[tuple[float, float]]
    polygons: list[list[list[float]]]
    expires: datetime | None
    severity: str = ""
    extra: dict[str, Any] = field(default_factory=dict)

    def distance_miles(self, lat: float, lon: float) -> float:
        """0 inside the warning; otherwise roughly how far its edge or its counties are."""
        best = float("inf")
        for ring in self.polygons:
            if point_in_ring(lat, lon, ring):
                return 0.0
            for x, y in ring[:: max(1, len(ring) // 60)]:
                best = min(best, miles_between(lat, lon, y, x))
        for clat, clon in self.centroids:
            best = min(best, max(0.0, miles_between(lat, lon, clat, clon) - 15))  # a county is ~30 mi across
        return best


class WarningIndex:
    def __init__(self) -> None:
        self.alerts: list[ActiveAlert] = []
        self.updated: datetime | None = None
        self.gating_events: set[str] = set()

    def update(self, alerts: list[ActiveAlert], gating_events: set[str]) -> None:
        self.alerts = alerts
        self.gating_events = gating_events
        self.updated = utcnow()

    def gating(self) -> list[ActiveAlert]:
        now = utcnow()
        return [a for a in self.alerts if a.event in self.gating_events and (a.expires is None or a.expires > now)]

    def covers(self, area) -> bool:
        """True when a warning (of the kinds that wake the watchers) touches the area."""
        for a in self.gating():
            if area.county_fips and area.county_fips & a.fips:
                return True
            if area.center and a.distance_miles(*area.center) <= area.radius_miles:
                return True
        return False
