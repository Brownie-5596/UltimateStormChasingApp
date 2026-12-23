"""Any RSS or Atom feed (IEMBot office feeds, local news, county pages that have one).

Use include_keywords to keep only matching entries, e.g. an IEMBot office feed limited to
["Local Storm Report", "Special Weather Statement"].
"""
from __future__ import annotations

import calendar
import logging
from datetime import datetime, timedelta, timezone

import aiohttp
import feedparser

from ..models import Item
from ..registry import account_key
from ..util import clean_text, short_hash, strip_html, trim, utcnow, web_link
from .base import Source, SourceProblem, register

log = logging.getLogger("engine.rss")


def entries_to_items(parsed, source_id: str, source_name: str, source_key: str | None = None) -> list[Item]:
    now = utcnow()
    feed_title = (parsed.get("feed") or {}).get("title") or source_name
    items: list[Item] = []
    for e in parsed.get("entries", [])[:50]:
        title = strip_html(e.get("title", "")).strip()
        summary = strip_html(e.get("summary", "") or "").strip()
        text = title if not summary or summary.startswith(title) else f"{title}\n{summary}"
        if summary.startswith(title) and summary:
            text = summary
        text = trim(clean_text(text), 2000)
        if not text:
            continue
        stamp = e.get("published_parsed") or e.get("updated_parsed")
        posted = datetime.fromtimestamp(calendar.timegm(stamp), tz=timezone.utc) if stamp else now
        unknown = stamp is None or posted > now + timedelta(minutes=10)   # no date, or the date of a coming event
        key = e.get("id") or e.get("link") or text[:200]
        media = " ".join(str(x.get("type", "")) for x in (e.get("media_content") or []) + (e.get("enclosures") or []))
        items.append(Item(id=f"rss:{short_hash(source_id, key)}", source=source_name or feed_title,
                          source_kind="rss", source_id=source_id, text=text, posted_at=min(posted, now),
                          fetched_at=now, url=web_link(e.get("link")), has_photo="image" in media, has_video="video" in media,
                          time_unknown=unknown, source_key=source_key))
    return items


@register("rss")
class RSSSource(Source):
    default_every = 5.0
    default_active_when = "always"

    def check_config(self) -> None:
        self.url = str(self.cfg.get("url") or "").strip()
        if not self.url.startswith("http"):
            raise SourceProblem("Add the feed's 'url'.")
        self.etag: str | None = None
        self.modified: str | None = None

    async def poll(self) -> list[Item]:
        headers = {}
        if self.etag:
            headers["If-None-Match"] = self.etag
        if self.modified:
            headers["If-Modified-Since"] = self.modified
        async with self.engine.session.get(self.url, headers=headers, timeout=aiohttp.ClientTimeout(total=30)) as r:
            if r.status == 304:
                self.note = "no change"
                return []
            r.raise_for_status()
            data = await r.read()
            self.etag = r.headers.get("ETag")
            self.modified = r.headers.get("Last-Modified")
        parsed = feedparser.parse(data)
        if parsed.get("bozo") and not parsed.get("entries"):
            raise RuntimeError(f"not a readable feed ({parsed.get('bozo_exception')})")
        items = entries_to_items(parsed, self.id, self.cfg.get("name") or "", account_key(self.url))
        self.note = f"{len(items)} entries"
        return items
