"""NWS active alerts (api.weather.gov). Feeds nothing into local reports (the app already shows NWS alerts), but:

- wakes the X and Facebook watchers when a warning covers their area ("chasing_or_warnings");
- pings winter alerts near you or near home: blizzard and snow squall warnings, and any winter alert or statement
  that mentions a ground blizzard, blowing snow or whiteouts ("nws-winter" pings);
- optionally pings warnings you're inside or close to ("nws-warning" pings, off by default).
"""
from __future__ import annotations

import logging
from datetime import timedelta
from typing import Any

import aiohttp

from ..models import Item
from ..util import parse_iso, trim
from ..warnings import ActiveAlert, polygons_of
from .base import Source, register

log = logging.getLogger("engine.nws")

API = "https://api.weather.gov/alerts/active"
DEFAULT_GATING = ["Tornado Warning", "Severe Thunderstorm Warning", "Flash Flood Warning", "Blizzard Warning",
                  "Snow Squall Warning", "Extreme Wind Warning", "Tornado Watch", "Severe Thunderstorm Watch"]
DEFAULT_WINTER_EVENTS = ["Blizzard Warning", "Snow Squall Warning"]
DEFAULT_WINTER_TEXT_EVENTS = ["Winter Storm Warning", "Winter Weather Advisory", "Winter Storm Watch",
                              "Special Weather Statement", "Wind Advisory", "High Wind Warning", "Blowing Dust Advisory"]
DEFAULT_WINTER_WORDS = ["ground blizzard", "blowing snow", "whiteout", "near zero visibility", "zero visibility",
                        "visibilities below a quarter", "visibility below a quarter"]
DEFAULT_PING_WARNINGS = ["Tornado Warning", "Severe Thunderstorm Warning", "Flash Flood Warning",
                         "Extreme Wind Warning"]


def parse_alerts(data: dict[str, Any], county_centroid) -> list[ActiveAlert]:
    out = []
    for f in data.get("features", []):
        p = f.get("properties") or {}
        fips = set()
        for same in (p.get("geocode") or {}).get("SAME", []) or []:
            s = str(same)
            fips.add(s[1:] if len(s) == 6 else s)
        cents = [c for c in (county_centroid(x) for x in fips) if c]
        out.append(ActiveAlert(
            id=str(p.get("id") or f.get("id")), event=str(p.get("event") or ""), headline=str(p.get("headline") or ""),
            area_desc=str(p.get("areaDesc") or ""), description=str(p.get("description") or ""), fips=fips,
            centroids=cents, polygons=polygons_of(f.get("geometry")),
            expires=parse_iso(p.get("ends") or p.get("expires")), severity=str(p.get("severity") or ""),
            extra={"onset": p.get("onset") or p.get("effective") or "", "instruction": p.get("instruction") or "", "senderName": p.get("senderName") or ""}))
    return out


@register("nws")
class NWSAlertsSource(Source):
    default_every = 2.0
    default_active_when = "always"

    def check_config(self) -> None:
        states = self.cfg.get("states") or self.engine.cfg.get("home", "states", default=[])
        self.states = [str(s).upper() for s in states if str(s).strip()]
        self.gating = set(self.cfg.get("warning_events") or DEFAULT_GATING)
        self.winter_events = set(self.cfg.get("winter_events") or DEFAULT_WINTER_EVENTS)
        self.winter_text_events = set(self.cfg.get("winter_text_events") or DEFAULT_WINTER_TEXT_EVENTS)
        self.winter_words = [w.lower() for w in (self.cfg.get("winter_words") or DEFAULT_WINTER_WORDS)]
        self.ping_warnings = set(self.cfg.get("ping_warning_events") or DEFAULT_PING_WARNINGS)
        self.near_miles = float(self.cfg.get("near_miles", 40))
        self.active_count = 0

    def _centroid(self, fips: str):
        c = self.engine.gazetteer.county_by_fips(fips)
        return (c.lat, c.lon) if c else None

    async def poll(self) -> list[Item]:
        contact = self.engine.cfg.secret("NWS_CONTACT") or "personal use"
        headers = {"User-Agent": f"(UltimateStormChasingApp engine, {contact})", "Accept": "application/geo+json"}
        params = {"area": ",".join(self.states)} if self.states else {}
        async with self.engine.session.get(API, params=params, headers=headers,
                                           timeout=aiohttp.ClientTimeout(total=30)) as r:
            r.raise_for_status()
            data = await r.json(content_type=None)
        alerts = parse_alerts(data, self._centroid)
        self.engine.warnings.update(alerts, self.gating)
        self.active_count = len(self.engine.warnings.gating())
        self.note = f"{len(alerts)} alerts active, {self.active_count} wake the watchers"
        await self._ping(alerts)
        return []

    def _places_to_check(self) -> list[tuple[str, float, float]]:
        out = []
        pos = self.engine.positions.current(max_age=timedelta(hours=3))
        if pos:
            out.append(("you", pos.lat, pos.lon))
        for name, lat, lon in self.engine.home_points():
            out.append((name, lat, lon))
        return out

    def is_winter_ping(self, a: ActiveAlert) -> bool:
        if a.event in self.winter_events:
            return True
        if a.event in self.winter_text_events:
            text = f"{a.headline}\n{a.description}".lower()
            return any(w in text for w in self.winter_words)
        return False

    async def _ping(self, alerts: list[ActiveAlert]) -> None:
        spots = self._places_to_check()
        if not spots:
            return
        for a in alerts:
            winter = self.is_winter_ping(a)
            warn = a.event in self.ping_warnings
            if not (winter or warn):
                continue
            hits = [(name, a.distance_miles(lat, lon)) for name, lat, lon in spots]
            hits = [(n, d) for n, d in hits if d <= (self.near_miles if n == "you" else
                                                    float(self.engine.cfg.get("home", "near_home_miles", default=40)))]
            if not hits:
                continue
            name, dist = min(hits, key=lambda h: h[1])
            where = ("you're inside it" if dist == 0 else f"about {dist:.0f} mi from you") if name == "you" \
                else (f"covers {name}" if dist == 0 else f"about {dist:.0f} mi from {name}")
            if winter:
                ground = any(w in f"{a.headline}\n{a.description}".lower() for w in ("ground blizzard", "blowing snow"))
                title = f"{'Ground blizzard: ' if ground and a.event not in self.winter_events else ''}{a.event} ({where})"
                prio = 4 if a.event in self.winter_events or (name == "you" and dist == 0) else 3
                kind = "nws-winter"
            else:
                title = f"{a.event} ({where})"
                prio = 5 if a.event == "Tornado Warning" and name == "you" and dist == 0 else 4
                kind = "nws-warning"
            body = trim(f"{a.area_desc}\n{a.headline}\n\n{a.description}", 900)
            await self.engine.pinger.send(kind, title, body, priority=prio, key=f"nws:{a.id}:{name}",
                                          tags=["snowflake"] if winter else ["warning"])
