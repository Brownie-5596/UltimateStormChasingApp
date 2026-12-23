"""New graphics from the National Weather Service offices near you ("weather stories": the pictures they also post on
X). Official, free, no login. Sends a ping with the picture; tapping it opens the office's page."""
from __future__ import annotations

import asyncio
import logging
from datetime import timedelta
from typing import Any

import aiohttp

from ..models import Item
from ..util import iso, miles_between, parse_iso, short_hash, trim, utcnow, web_link
from .base import Source, register

log = logging.getLogger("engine.graphics")

API = "https://api.weather.gov/offices/{}/weatherstories"
OFFICES = {     # name on the ping, and where the office is
    "FGF": ("Grand Forks", 47.92, -97.10), "BIS": ("Bismarck", 46.77, -100.76), "ABR": ("Aberdeen", 45.46, -98.41),
    "FSD": ("Sioux Falls", 43.59, -96.73), "UNR": ("Rapid City", 44.07, -103.21), "MPX": ("Twin Cities", 44.85, -93.57),
    "DLH": ("Duluth", 46.84, -92.21), "ARX": ("La Crosse", 43.82, -91.19), "DMX": ("Des Moines", 41.74, -93.72),
    "DVN": ("Quad Cities", 41.61, -90.58), "OAX": ("Omaha", 41.32, -96.37), "GID": ("Hastings", 40.65, -98.38),
    "LBF": ("North Platte", 41.13, -100.68), "TOP": ("Topeka", 39.07, -95.63), "ICT": ("Wichita", 37.65, -97.43),
    "EAX": ("Kansas City", 38.81, -94.26), "GLD": ("Goodland", 39.37, -101.70), "DDC": ("Dodge City", 37.76, -99.97)}
KIND = "nws-graphics"
MAX_OFFICES = 4
OFFICE_GAP = timedelta(minutes=10)
TOO_OLD = timedelta(hours=6)        # not news any more (the PC was off)


def nearest_offices(points: list[tuple[float, float]]) -> list[str]:
    if not points:
        return []
    return sorted(OFFICES, key=lambda o: min(miles_between(la, lo, *OFFICES[o][1:]) for la, lo in points))[:MAX_OFFICES]


def read_stories(data: Any, now) -> list[dict[str, Any]]:
    """The current ones, the office's most important first, each once. `sig` changes when the office updates it."""
    rows = data.get("stories") if isinstance(data, dict) else None
    out: dict[str, dict[str, Any]] = {}
    for s in rows if isinstance(rows, list) else []:
        if not isinstance(s, dict):
            continue
        end, when = parse_iso(s.get("endTime")), parse_iso(s.get("updateTime") or s.get("startTime"))
        title = " ".join(str(s.get("title") or "").split())
        text = str(s.get("description") or s.get("altText") or "").strip()
        if end and end <= now or not (title or text):
            continue
        pic = web_link(s.get("download"))
        sig = short_hash(title, iso(when) or f"{text}{pic}")
        order = s.get("order")
        out.setdefault(sig, {"sig": sig, "title": title or "New graphic", "text": text, "when": when, "picture": pic,
                             "rank": (not s.get("priority"), order if isinstance(order, (int, float)) else 99)})
    return sorted(out.values(), key=lambda s: s["rank"])


@register("nws_graphics")
class NWSGraphicsSource(Source):
    default_every = 5.0

    def check_config(self) -> None:
        self.max_a_day = int(self.cfg.get("max_a_day", 12))

    async def _get(self, office: str) -> Any:
        contact = self.engine.cfg.secret("NWS_CONTACT") or "personal use"
        async with self.engine.session.get(API.format(office), timeout=aiohttp.ClientTimeout(total=30), headers={
                "User-Agent": f"(UltimateStormChasingApp engine, {contact})"}) as r:
            r.raise_for_status()
            return await r.json(content_type=None)

    def offices(self) -> list[str]:
        pos = self.engine.positions.current(max_age=timedelta(hours=3))
        return nearest_offices([(pos.lat, pos.lon)] if pos else [(la, lo) for _, la, lo in self.engine.home_points()])

    async def poll(self) -> list[Item]:
        offices = self.offices()
        if not offices:
            self.note = "add your bases under home: places in Settings"
            return []
        answers = await asyncio.gather(*(self._get(o) for o in offices), return_exceptions=True)
        failed = [a for a in answers if isinstance(a, BaseException)]
        for office, a in zip(offices, answers):
            if not isinstance(a, BaseException):
                await self._office(office, read_stories(a, utcnow()))
        self.note = "watching " + ", ".join(OFFICES[o][0] for o in offices)
        if len(failed) == len(offices):
            raise failed[0]
        return []

    async def _office(self, office: str, stories: list[dict[str, Any]]) -> None:
        store, now = self.engine.store, utcnow()
        memory = store.bookmark(KIND) or {}
        first = office not in memory        # nothing is pinged for what was already there
        seen = {k: v for k, v in memory.get(office, {}).items() if (parse_iso(v) or now) > now - timedelta(days=4)}

        def remember(rows: list[dict[str, Any]]) -> None:
            seen.update({s["sig"]: iso(now) for s in rows})
            store.set_bookmark(KIND, {**(store.bookmark(KIND) or {}), office: seen})

        new = [s for s in stories if s["sig"] not in seen]
        remember([s for s in stories if s["sig"] in seen])      # still up: keep it in mind
        news = [] if first else [s for s in new if not s["when"] or s["when"] > now - TOO_OLD]
        remember([s for s in new if s not in news])
        if not news:
            return
        if store.count(KIND) >= self.max_a_day:
            remember(news)      # today's share is used up
            return
        name, top = OFFICES[office][0], news[0]
        if len(news) == 1:
            title, text = top["title"], trim(top["text"], 300)
        else:
            title, text = f"{len(news)} new graphics", "\n".join(f"• {s['title']}: {trim(s['text'], 120)}" for s in news[:5])
        r = await self.engine.pinger.send(
            KIND, f"NWS {name}: {title}", text or title, priority=3, key=f"{KIND}:{office}",
            cooldown_minutes=OFFICE_GAP.total_seconds() / 60, click=f"https://www.weather.gov/{office.lower()}/weatherstory",
            tags=["frame_with_picture"], attach=next((s["picture"] for s in news if s["picture"]), None))
        if r.sent:
            store.bump(KIND)
        # Within 10 minutes of the last one, or when ntfy can't be reached: it goes with the next check.
        if r.sent or r.reason in ("quiet hours", "daily ping limit reached") or "turned off" in r.reason:
            remember(news)
