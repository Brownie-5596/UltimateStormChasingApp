"""What the HUD says at a given second.

Nothing is made up to fill a gap: with no GPS fix there's no speed or place, and a Kestrel reading shows how old it is
and disappears after half an hour.
"""

from __future__ import annotations

import bisect
import math
from dataclasses import dataclass
from datetime import datetime

from wrapped.export import Chase, Fix, miles_between, warning_windows
from wrapped.maps import Hidden, places
from wrapped.theme import clock, number

GPS_GAP_S = 90  # the app keeps one point a minute while parked, so a longer gap means no GPS
DERIVED_GAP_S = 30
WEATHER_MAX_S = 30 * 60
MOVING_MPH = 3.0
HEADING_KEEP_S = 10 * 60
POINTS = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]


@dataclass(frozen=True)
class Warning:
    event: str
    until: str
    tag: str = ""


@dataclass(frozen=True)
class State:
    """Everything on screen, already as text, so two equal states are the same picture."""

    time: str
    date: str
    gps: bool = False
    mph: int | None = None
    heading: int | None = None
    place: str = ""
    warnings: tuple[Warning, ...] = ()
    weather: tuple[tuple[str, str], ...] = ()  # (label, value)
    weather_age: str = ""


def compass(degrees: float) -> str:
    return POINTS[int((degrees % 360) / 22.5 + 0.5) % 16]


def bearing(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    a, b, dl = math.radians(lat1), math.radians(lat2), math.radians(lon2 - lon1)
    return math.degrees(math.atan2(math.sin(dl) * math.cos(b), math.cos(a) * math.sin(b) - math.sin(a) * math.cos(b) * math.cos(dl))) % 360


def place_name(lat: float, lon: float) -> str:
    """'Pingree, ND' or '3 mi NW of Pingree, ND'."""
    best = None
    for name, state, plat, plon, area in places():
        if abs(plat - lat) > 0.6 or abs(plon - lon) > 0.9:
            continue
        reach = min(6.0, math.sqrt(max(0.1, area) / math.pi))  # about how far the town spreads from its middle
        d = miles_between(lat, lon, plat, plon)
        if best is None or d - reach < best[0]:
            best = (d - reach, d, name, state, plat, plon)
    if best is None:
        return ""
    edge, d, name, state, plat, plon = best
    if edge <= 0.5 or d < 1:
        return f"{name}, {state}"
    return f"{max(1, round(d))} mi {compass(bearing(plat, plon, lat, lon))} of {name}, {state}"


class Hud:
    def __init__(self, chase: Chase, speed: bool = True, place: bool = True, hide_miles: float = 5.0):
        self.chase = chase
        self.speed = speed
        self.place = place
        self.windows = warning_windows(chase.warnings)
        self.times = [p.time.timestamp() for p in chase.points]
        self.hidden = Hidden([chase.path_points], hide_miles)
        self._places: dict[int, str] = {}

    def at(self, t: datetime) -> State:
        c = self.chase
        local = c.local(t)
        here, _ = c.track.position(t, max_gap_s=GPS_GAP_S, max_outside_s=10)
        mph = heading = None
        place = ""
        if here and self.speed:
            v = self._mph(t)
            mph = None if v is None else round(v)
            h = self._heading(t)
            heading = None if h is None else round(h) % 360
        if here and self.place and (here.lat, here.lon) not in self.hidden:
            slot = int(t.timestamp() // 10)  # checked every 10 seconds, so the text doesn't flicker
            if slot not in self._places:
                self._places[slot] = place_name(here.lat, here.lon)
            place = self._places[slot]
        weather, age = self._weather(t)
        return State(f"{clock(local, True)} {local:%Z}", f"{local:%a} {local:%b} {local.day}, {local.year}", here is not None, mph, heading, place,
                     self._warnings(t, here), weather, age)

    def _around(self, t: datetime) -> tuple[Fix | None, Fix | None, float]:
        """The fixes before and after ``t``, and how far between them it is (0 to 1)."""
        x, pts = t.timestamp(), self.chase.points
        i = bisect.bisect_right(self.times, x) - 1
        a = pts[i] if i >= 0 else None
        b = pts[i + 1] if i + 1 < len(pts) else None
        if a and b:
            return a, b, (x - self.times[i]) / max(1e-6, self.times[i + 1] - self.times[i])
        return a, b, 0.0

    def _mph(self, t: datetime) -> float | None:
        a, b, f = self._around(t)
        if a and b:
            if a.mph is not None and b.mph is not None:
                return a.mph + (b.mph - a.mph) * f
            secs = (b.time - a.time).total_seconds()
            if a.mph is None and b.mph is None and 0 < secs <= DERIVED_GAP_S:  # a GPX with no speeds in it
                return miles_between(a.lat, a.lon, b.lat, b.lon) / secs * 3600
        near = a if a and (not b or f < 0.5) else b
        return near.mph if near else None

    def _heading(self, t: datetime) -> float | None:
        """Direction of travel; while stopped, the way you were last going."""
        a, b, f = self._around(t)
        if a and b and _moving(a) and _moving(b):
            turn = (b.course - a.course + 180) % 360 - 180
            return a.course + turn * f
        pts = self.chase.points
        i = bisect.bisect_right(self.times, t.timestamp()) - 1
        while i >= 0 and t.timestamp() - self.times[i] <= HEADING_KEEP_S:
            if _moving(pts[i]):
                return pts[i].course
            if pts[i].mph is None and i + 1 < len(pts) and self.times[i + 1] - self.times[i] <= DERIVED_GAP_S:
                p, q = pts[i], pts[i + 1]
                if miles_between(p.lat, p.lon, q.lat, q.lon) / max(1.0, self.times[i + 1] - self.times[i]) * 3600 > MOVING_MPH:
                    return bearing(p.lat, p.lon, q.lat, q.lon)
            i -= 1
        return None

    def _warnings(self, t: datetime, here) -> tuple[Warning, ...]:
        if here is None:
            return ()
        out = {}
        for w, a, b in self.windows:
            if a <= t < b and w.contains(here.lat, here.lon):
                tag = "Emergency" if w.emergency else "PDS" if w.pds else {"OBSERVED": "Observed", "RADAR CONFIRMED": "Radar confirmed",
                                                                          "RADAR INDICATED": "Radar indicated"}.get(w.detection.upper(), "")
                out[w.key] = (w.event != "Tornado Warning", w.event, Warning(w.event, clock(self.chase.local(w.end)) if w.end else "", tag))
        return tuple(x[2] for x in sorted(out.values(), key=lambda x: x[:2]))[:3]

    def _weather(self, t: datetime) -> tuple[tuple[tuple[str, str], ...], str]:
        k = next((k for k in reversed(self.chase.kestrel) if k["time"] <= t), None)
        if k is None or (t - k["time"]).total_seconds() > WEATHER_MAX_S:
            return (), ""

        def num(key: str) -> float | None:
            v = k.get(key)
            return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None

        out = []
        for label, key, digits, unit in (("TEMP", "tempF", 0, "°F"), ("DEWPOINT", "dewpointF", 0, "°F"), ("PRESSURE", "pressureInHg", 2, " inHg")):
            if (v := num(key)) is not None:
                out.append((label, (f"{v:.2f}" if digits == 2 else number(v, 0)) + unit))
        chill = num("windChillF")
        if chill is not None and chill <= 32 and len(out) < 3:
            out.append(("WIND CHILL", number(chill, 0) + "°F"))
        if not out:
            return (), ""
        mins = int((t - k["time"]).total_seconds() // 60)
        return tuple(out), "Measured just now" if mins < 1 else f"Measured {mins} min ago"


def _moving(p: Fix) -> bool:
    return p.course is not None and p.mph is not None and p.mph > MOVING_MPH
