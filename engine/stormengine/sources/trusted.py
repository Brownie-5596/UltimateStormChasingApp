"""Follows the confirmed source lists (engine/sources/*.yaml): RSS feeds and Bluesky accounts of sheriffs, emergency
managers, DOTs, power companies and local media. No login, no browser.

Only sources near you, ahead of you, under a warning or in a storm day are read, a few at a time, and never the same
one more often than `entry_min_minutes`. A site that refuses (401, 403, 429) is left alone for a day.
The lists' X accounts belong on your X List, and their Facebook pages go through the facebook source.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from urllib.parse import urlparse

import aiohttp
import feedparser

from ..models import Item, Place
from ..registry import Entry
from ..util import iso, parse_iso, utcnow
from .base import Area, Source, plain_error, register
from .bluesky import FEED_URL, post_to_item
from .rss import entries_to_items

log = logging.getLogger("engine.trusted")
LONG_AGO = datetime(2000, 1, 1, tzinfo=timezone.utc)


def entry_area(e: Entry, gaz) -> Area:
    area = Area(center=e.center, states=[e.state], radius_miles=e.radius_miles, county_fips=e.fips or None)
    if e.center and (e.counties or e.towns):
        name = f"near {e.counties[0]} County, {e.state}" if e.counties else f"near {e.towns[0]}, {e.state}"
        area.place = Place(name=name, lat=e.center[0], lon=e.center[1], precision="area", state=e.state)
        area.label = name
    return area


@register("trusted")
class TrustedSource(Source):
    default_every = 1.0
    default_active_when = "chasing_or_warnings"

    def check_config(self) -> None:
        self.entry_min = float(self.cfg.get("entry_min_minutes", 10))
        self.storm_day_min = float(self.cfg.get("storm_day_minutes", 45))
        self.per_check = max(1, min(6, int(self.cfg.get("per_check", 3))))

    def _wanted(self) -> list[tuple[Entry, str]]:
        return [(e, why) for e, why in self.engine.listed_sources() if e.platform in ("rss", "bluesky")]

    def is_active(self) -> tuple[bool, str]:
        if self.active_when == "always" or self._wanted():
            return True, ""
        return False, "waiting: nothing on the lists near you, ahead of you, under a warning or in a storm day"

    def _due(self) -> list[Entry]:
        store, now = self.engine.store, utcnow()
        due = []
        for e, why in self._wanted():
            last = parse_iso(store.bookmark(f"trusted:{e.id}")) or LONG_AGO
            gap = self.entry_min if why in ("near", "ahead", "warning") else self.storm_day_min
            if now - last >= timedelta(minutes=gap) and not store.paused_until(f"trusted:{e.id}"):
                due.append((last, e))
        picked: list[Entry] = []
        for _, e in sorted(due, key=lambda x: x[0]):      # longest wait first, one per site per check
            host = urlparse(e.url).hostname if e.platform == "rss" else "bsky"
            if all((urlparse(p.url).hostname if p.platform == "rss" else "bsky") != host for p in picked):
                picked.append(e)
            if len(picked) >= self.per_check:
                break
        return picked

    async def poll(self) -> list[Item]:
        items: list[Item] = []
        errors: list[str] = []
        picked = self._due()
        for e in picked:
            self.engine.store.set_bookmark(f"trusted:{e.id}", iso(utcnow()))
            try:
                found = await (self._rss(e) if e.platform == "rss" else self._bluesky(e))
            except Exception as err:
                errors.append(f"{e.name}: {plain_error(err)}")
                continue
            hint = entry_area(e, self.engine.gazetteer).hint()
            for it in found:
                it.from_list = True
                it.source = e.name if not it.reposted_by else it.source
                it.place = it.place or self.engine.locate(it.text, hint, self)
                items.append(it)
        if errors and len(errors) == len(picked):
            raise RuntimeError("; ".join(errors[:3]))
        self.note = f"following {len(self._wanted())} listed sources" + (f" ({errors[0]})" if errors else "")
        return items

    async def _get(self, e: Entry, url: str, params=None):
        r = await self.engine.session.get(url, params=params, timeout=aiohttp.ClientTimeout(total=25))
        if r.status in (401, 403, 429):
            r.release()
            self.engine.store.pause(f"trusted:{e.id}", utcnow() + timedelta(hours=24))
            raise RuntimeError(f"the site refused ({r.status}); left alone until tomorrow")
        r.raise_for_status()
        return r

    async def _rss(self, e: Entry) -> list[Item]:
        async with await self._get(e, e.url) as r:
            parsed = feedparser.parse(await r.read())
        return entries_to_items(parsed, e.id, e.name, e.key)

    async def _bluesky(self, e: Entry) -> list[Item]:
        handle = (e.key or "").split(":", 1)[-1]
        async with await self._get(e, FEED_URL, {"actor": handle, "limit": "15", "filter": "posts_no_replies"}) as r:
            data = await r.json(content_type=None)
        out = []
        for row in data.get("feed", []):
            post, reason = row.get("post") or {}, row.get("reason") or {}
            by = e.name if "reasonRepost" in str(reason.get("$type")) else None
            author = str((post.get("author") or {}).get("handle") or "").lower()
            it = post_to_item(post, self.id, by, listed=not by or
                              self.engine.trust.registry.find(f"bluesky:{author}") is not None)
            if it:
                out.append(it)
        return out
