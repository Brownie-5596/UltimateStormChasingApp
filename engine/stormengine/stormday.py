"""Is a storm day coming in his area? Watches SPC's day 1 and day 2 outlooks (Slight risk or higher) and N W S winter
storm watches and warnings, so the confirmed official sources there are followed, slowly, from the evening before.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any

import aiohttp

from .util import parse_iso, utcnow
from .warnings import point_in_ring

log = logging.getLogger("engine.stormday")

SPC = {1: "https://www.spc.noaa.gov/products/outlook/day1otlk_cat.nolyr.geojson",
       2: "https://www.spc.noaa.gov/products/outlook/day2otlk_cat.nolyr.geojson"}
RISK = {"SLGT": "Slight", "ENH": "Enhanced", "MDT": "Moderate", "HIGH": "High"}
ORDER = ["SLGT", "ENH", "MDT", "HIGH"]
WINTER = {"Winter Storm Watch", "Winter Storm Warning", "Blizzard Watch", "Blizzard Warning", "Ice Storm Warning"}
REFRESH = timedelta(minutes=60)
EVENING_BEFORE = timedelta(hours=20)    # the SPC day starts 7 am CDT (6 am CST): 20 hours before is the afternoon before


@dataclass
class Outlook:
    day: int
    valid: datetime
    expires: datetime
    areas: list[tuple[str, list[list[list[list[float]]]]]]     # (risk, polygons → rings → points)


def _spc_time(text: Any) -> datetime | None:
    t = str(text or "")
    if len(t) == 12 and t.isdigit():
        return parse_iso(f"{t[:4]}-{t[4:6]}-{t[6:8]}T{t[8:10]}:{t[10:]}:00Z")
    return parse_iso(t)


def parse_outlook(data: dict[str, Any], day: int) -> Outlook | None:
    areas, valid, expires = [], None, None
    for f in data.get("features") or []:
        p, g = f.get("properties") or {}, f.get("geometry") or {}
        valid = valid or _spc_time(p.get("VALID_ISO") or p.get("VALID"))
        expires = expires or _spc_time(p.get("EXPIRE_ISO") or p.get("EXPIRE"))
        if p.get("LABEL") in RISK:
            c = g.get("coordinates") or []
            areas.append((p["LABEL"], [c] if g.get("type") == "Polygon" else c if g.get("type") == "MultiPolygon" else []))
    return Outlook(day, valid, expires, areas) if valid and expires else None


def _inside(lat: float, lon: float, polygons: list[list[list[list[float]]]]) -> bool:
    return any(p and point_in_ring(lat, lon, p[0]) and not any(point_in_ring(lat, lon, h) for h in p[1:])
               for p in polygons)


class StormDay:
    def __init__(self) -> None:
        self.outlooks: list[Outlook] = []
        self.checked: datetime | None = None
        self.problem: str | None = None

    async def refresh(self, session: aiohttp.ClientSession, now: datetime | None = None) -> None:
        now = now or utcnow()
        if self.checked and now - self.checked < REFRESH:
            return
        self.checked = now
        found, errors = [], []
        for day, url in SPC.items():
            try:
                async with session.get(url, timeout=aiohttp.ClientTimeout(total=30)) as r:
                    r.raise_for_status()
                    o = parse_outlook(await r.json(content_type=None), day)
                    if o:
                        found.append(o)
            except Exception as e:
                errors.append(f"day {day}: {e}")
                found += [o for o in self.outlooks if o.day == day]
        self.outlooks = found
        self.problem = "; ".join(errors) or None
        if errors:
            log.info("SPC outlook: %s", self.problem)

    def reason(self, lat: float, lon: float, warnings=None, fips: set[str] | None = None,
               now: datetime | None = None) -> str | None:
        """Why this spot has a storm day now or tomorrow, or None."""
        now = now or utcnow()
        for a in (warnings.alerts if warnings else []):
            if a.event in WINTER and (a.expires is None or a.expires > now):
                starts = parse_iso(a.extra.get("onset"))
                if starts and starts - now > EVENING_BEFORE:
                    continue
                if fips and fips & a.fips or a.distance_miles(lat, lon) == 0:
                    return a.event
        best: tuple[int, str] | None = None
        for o in self.outlooks:
            if not (o.valid - EVENING_BEFORE <= now < o.expires):
                continue
            for risk, polygons in o.areas:
                if _inside(lat, lon, polygons):
                    when = "today" if o.valid <= now else "tomorrow"
                    if best is None or ORDER.index(risk) > best[0]:
                        best = (ORDER.index(risk), f"SPC {RISK[risk]} risk {when}")
        return best[1] if best else None
