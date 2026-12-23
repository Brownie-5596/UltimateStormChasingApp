"""Where's the owner: the app sends a rounded position (about 1 km) every few minutes while chasing.

It arrives at POST /api/position on the engine's web server (or, if turned on, the private ntfy position topic). It is kept in
memory only: never written to disk, never in a feed.
"""
from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from datetime import datetime, timedelta

from .util import bearing_degrees, miles_between, parse_iso, utcnow

log = logging.getLogger("engine.position")


@dataclass
class Position:
    lat: float
    lon: float
    time: datetime
    chasing: bool
    via: str           # "app" | "web page"


def parse_position_message(text: str, received: datetime | None = None) -> Position | None:
    """Accepts {"lat":41.26,"lon":-96.01,"time":"…Z","chasing":true} or plain "41.26,-96.01"."""
    received = received or utcnow()
    text = (text or "").strip()
    lat = lon = None
    chasing = True
    when = received
    try:
        if text.startswith("{"):
            d = json.loads(text)
            lat, lon = float(d["lat"]), float(d["lon"])
            chasing = bool(d.get("chasing", True))
            when = parse_iso(d.get("time")) or received
        else:
            a, b = text.replace(";", ",").split(",")[:2]
            lat, lon = float(a), float(b)
    except (ValueError, KeyError, TypeError):
        return None
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        return None
    if when > received + timedelta(minutes=5):
        when = received
    return Position(round(lat, 2), round(lon, 2), when, chasing, "app")


class PositionTracker:
    def __init__(self, max_age_minutes: float = 30):
        self.max_age = timedelta(minutes=max_age_minutes)
        self.last: Position | None = None
        self.heading: float | None = None      # worked out from the last few positions, degrees
        self._from: Position | None = None
        self.manual_chasing = False

    def update(self, pos: Position) -> None:
        if self.last and pos.time < self.last.time:
            return
        new = Position(round(pos.lat, 2), round(pos.lon, 2), pos.time, pos.chasing, pos.via)
        base = self._from
        if base is None or new.time - base.time > timedelta(minutes=45):
            self._from, self.heading = new, None
        elif miles_between(base.lat, base.lon, new.lat, new.lon) >= 4:   # far enough for rounded positions
            self.heading = bearing_degrees(base.lat, base.lon, new.lat, new.lon)
            self._from = new
        self.last = new

    def current(self, max_age: timedelta | None = None) -> Position | None:
        """The last position if it's recent enough."""
        if not self.last:
            return None
        if utcnow() - self.last.time > (max_age or self.max_age):
            return None
        return self.last

    def is_chasing(self) -> bool:
        if self.manual_chasing:
            return True
        p = self.current()
        return bool(p and p.chasing)

    def age_minutes(self) -> float | None:
        if not self.last:
            return None
        return (utcnow() - self.last.time).total_seconds() / 60
