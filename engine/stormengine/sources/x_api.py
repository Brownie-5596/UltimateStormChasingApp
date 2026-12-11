"""OPTIONAL, COSTS MONEY: reads an X List through X's official API instead of the browser.

X charges per post read (pay-per-use credits, about half a cent per new post in late 2026). No account risk,
no browser. Off unless you add a source with kind "x_api" and put X_BEARER_TOKEN in .env.
"""
from __future__ import annotations

import aiohttp

from ..models import Item
from ..util import clean_text, parse_iso, utcnow
from .base import Source, SourceProblem, register

API = "https://api.x.com/2/lists/{list_id}/tweets"


def parse_api(data: dict, source_id: str) -> list[Item]:
    users = {u["id"]: u for u in (data.get("includes") or {}).get("users", [])}
    media = {m["media_key"]: m for m in (data.get("includes") or {}).get("media", [])}
    now = utcnow()
    items = []
    for t in data.get("data", []) or []:
        u = users.get(t.get("author_id"), {})
        kinds = {media.get(k, {}).get("type") for k in (t.get("attachments") or {}).get("media_keys", [])}
        handle = u.get("username") or "i"
        text = (t.get("note_tweet") or {}).get("text") or t.get("text") or ""
        items.append(Item(id=f"x:{t['id']}", source=u.get("name") or handle, source_kind="x", source_id=source_id,
                          text=clean_text(text), posted_at=parse_iso(t.get("created_at")) or now, fetched_at=now,
                          url=f"https://x.com/{handle}/status/{t['id']}", author=f"@{handle}",
                          has_photo="photo" in kinds, has_video=bool(kinds & {"video", "animated_gif"})))
    return items


@register("x_api")
class XAPISource(Source):
    default_every = 5.0
    default_active_when = "chasing_or_warnings"

    def check_config(self) -> None:
        self.list_id = str(self.cfg.get("list_id") or "").strip()
        self.token = self.engine.cfg.secret("X_BEARER_TOKEN")
        if not self.list_id:
            raise SourceProblem("Add 'list_id' (the number at the end of the X List's address).")
        if not self.token:
            raise SourceProblem("Put X_BEARER_TOKEN in .env (this source costs money; see README).")

    async def poll(self) -> list[Item]:
        params = {"max_results": "20", "tweet.fields": "created_at,author_id,attachments,note_tweet",
                  "expansions": "author_id,attachments.media_keys", "user.fields": "username,name",
                  "media.fields": "type"}
        async with self.engine.session.get(API.format(list_id=self.list_id), params=params,
                                           headers={"Authorization": f"Bearer {self.token}"},
                                           timeout=aiohttp.ClientTimeout(total=30)) as r:
            if r.status in (401, 403):
                raise RuntimeError(f"X refused the token ({r.status}). Check X_BEARER_TOKEN and your credits.")
            if r.status == 429:
                raise RuntimeError("X says too many requests; slowing down.")
            r.raise_for_status()
            data = await r.json(content_type=None)
        items = parse_api(data, self.id)
        self.note = f"{len(items)} posts"
        return items
