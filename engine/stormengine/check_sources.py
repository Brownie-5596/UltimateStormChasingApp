"""`python -m stormengine check-sources`: tests every link in engine/sources, slowly and without logging in.

- web pages and RSS feeds: does it open, did it move to another address, when was the last entry?
- Bluesky: does the account exist, when did it last post?
- X and Facebook: they don't show pages to visitors without a login, so the check opens the agency's own page the link
  was confirmed on and looks whether the link is still there.
One request per site every GAP seconds. A site that refuses is reported as such and not asked again.
"""
from __future__ import annotations

import asyncio
import calendar
import time
from datetime import datetime, timezone
from urllib.parse import urlparse

import aiohttp
import feedparser

from .registry import Entry, SourceRegistry, account_key
from .sources.bluesky import FEED_URL
from .util import parse_iso, utcnow

UA = "Mozilla/5.0 (compatible; source-link-check/1.0)"
GAP = 15
SILENT_DAYS = 180


class Checker:
    def __init__(self, session: aiohttp.ClientSession, gap: float = GAP):
        self.session, self.gap = session, gap
        self.last: dict[str, float] = {}
        self.pages: dict[str, tuple[int, str, str]] = {}
        self.refused: set[str] = set()

    async def get(self, url: str, params=None) -> tuple[int, str, str]:
        """→ (status, final address, text). 0 = couldn't connect. Each page is fetched once."""
        cache = url + str(params or "")
        if cache in self.pages:
            return self.pages[cache]
        host = urlparse(url).hostname or ""
        if host in self.refused:
            return 403, url, ""
        wait = self.last.get(host, -1e9) + self.gap - time.monotonic()
        if wait > 0:
            await asyncio.sleep(wait)
        try:
            async with self.session.get(url, params=params, timeout=aiohttp.ClientTimeout(total=40)) as r:
                body = (await r.read())[:3_000_000].decode("utf-8", "replace")
                out = (r.status, str(r.url), body)
        except (aiohttp.ClientError, asyncio.TimeoutError, ValueError) as e:
            out = (0, url, str(e)[:120])
        self.last[host] = time.monotonic()
        if out[0] in (401, 403, 429):
            self.refused.add(host)
        self.pages[cache] = out
        return out

    async def check(self, e: Entry) -> tuple[str, str]:
        """→ (ok | silent | moved | dead | gone | refused, plain words)."""
        if e.platform in ("x", "facebook"):
            if not e.confirmed.startswith("http"):
                return "dead", "no page to check it against"
            status, _, body = await self.get(e.confirmed)
            if status in (401, 403, 429):
                return "refused", f"{urlparse(e.confirmed).hostname} refused the check ({status})"
            if status != 200:
                return "dead", f"the page that proves it doesn't open ({status or 'no connection'})"
            return ("ok", "still linked from the agency's page") if link_on_page(e, body) else \
                ("gone", "the agency's page no longer links to it: it may have been renamed or closed")
        if e.platform == "bluesky":
            handle = (e.key or "").split(":", 1)[-1]
            status, _, body = await self.get(FEED_URL, {"actor": handle, "limit": "5"})
            if status != 200:
                return "dead", f"account not found ({status})"
            import json
            try:
                rows = json.loads(body).get("feed", [])
            except ValueError:
                return "dead", "not readable"
            times = [t for t in (parse_iso(((r.get("post") or {}).get("record") or {}).get("createdAt")) for r in rows) if t]
            return age_result(max(times) if times else None)
        status, final, body = await self.get(e.url)
        if status in (401, 403, 429):
            return "refused", f"the site refused the check ({status})"
        if status != 200:
            return "dead", f"doesn't open ({status or 'no connection'})"
        if urlparse(final).hostname != urlparse(e.url).hostname:
            return "moved", f"now at {final}"
        if e.platform == "rss":
            parsed = feedparser.parse(body.encode())
            if parsed.get("bozo") and not parsed.get("entries"):
                return "dead", "no longer a readable feed"
            times = [datetime.fromtimestamp(calendar.timegm(t), tz=timezone.utc) for x in parsed.entries
                     if (t := x.get("published_parsed") or x.get("updated_parsed"))]
            return age_result(max(times) if times else None, bool(parsed.entries))
        return "ok", "opens"


def age_result(newest: datetime | None, has_entries: bool = False) -> tuple[str, str]:
    if newest is None:
        return ("ok", "works, but its entries have no dates") if has_entries else ("silent", "works, but it's empty")
    days = (utcnow() - newest).days
    if days >= SILENT_DAYS:
        return "silent", f"nothing new for {days} days"
    return "ok", f"last entry {days} days ago" if days else "last entry today"


def link_on_page(e: Entry, body: str) -> bool:
    import html
    import re
    links = re.findall(r"""https?:\\?/\\?/[^"'\s<>]+""", html.unescape(body))
    return any(account_key(u.replace("\\/", "/").rstrip("”’\\")) == e.key for u in links)


async def run(states: list[str], gap: float = GAP) -> int:
    reg = SourceRegistry.load()
    for w in reg.warnings:
        print(f"! {w}")
    todo = [e for e in reg.entries if e.verified and (not states or e.state in states)]
    print(f"Checking {len(todo)} confirmed links, one every {gap:g} s or so per site. This can take a while.\n")
    bad: list[str] = []
    counts: dict[str, int] = {}
    async with aiohttp.ClientSession(headers={"User-Agent": UA}, trust_env=True) as s:
        c = Checker(s, gap)
        for e in todo:
            verdict, words = await c.check(e)
            counts[verdict] = counts.get(verdict, 0) + 1
            line = f"{verdict.upper():8} {e.state} {e.name} ({e.platform}): {words}"
            print(line, flush=True)
            if verdict not in ("ok", "refused"):
                bad.append(f"{line}\n         {e.url}")
    print("\n" + ", ".join(f"{n} {k}" for k, n in sorted(counts.items())))
    if bad:
        print("\nLook at these (fix or remove them in engine/sources):\n" + "\n".join(bad))
    return 1 if bad else 0
