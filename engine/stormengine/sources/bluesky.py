"""Bluesky: public posts from chosen accounts (and optional keyword searches). Free, no login, no key.

Accounts: app.bsky.feed.getAuthorFeed on public.api.bsky.app. Searches: app.bsky.feed.searchPosts on api.bsky.app
(the public cache refuses searches), newest first, since the last check, no paging (paging needs a login).
"""
from __future__ import annotations

import logging
from datetime import timedelta
from typing import Any

import aiohttp

from ..models import Item
from ..util import clean_text, iso, parse_iso, utcnow
from .base import Source, SourceProblem, plain_error, register

log = logging.getLogger("engine.bluesky")

FEED_URL = "https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed"
SEARCH_URL = "https://api.bsky.app/xrpc/app.bsky.feed.searchPosts"


def post_url(post: dict[str, Any]) -> str | None:
    uri = post.get("uri") or ""
    handle = (post.get("author") or {}).get("handle") or (post.get("author") or {}).get("did")
    if not uri.startswith("at://") or not handle:
        return None
    rkey = uri.rsplit("/", 1)[-1]
    return f"https://bsky.app/profile/{handle}/post/{rkey}"


def media_flags(post: dict[str, Any]) -> tuple[bool, bool]:
    embed = post.get("embed") or {}
    kinds = [embed.get("$type", "")]
    media = embed.get("media")
    if isinstance(media, dict):
        kinds.append(media.get("$type", ""))
    photo = any("embed.images" in k for k in kinds)
    video = any("embed.video" in k for k in kinds)
    return photo, video


def photo_ids(post: dict[str, Any]) -> list[dict[str, str]]:
    embed = post.get("embed") or {}
    media = embed.get("media") if isinstance(embed.get("media"), dict) else embed
    out = []
    for im in media.get("images") or []:
        cid = str(im.get("fullsize") or "").rsplit("/", 1)[-1].split("@")[0]
        if cid:
            out.append({"id": f"bluesky:{cid}"})
    return out


def quoted(post: dict[str, Any]) -> dict[str, Any] | None:
    """The post this one quotes, if any."""
    embed = post.get("embed") or {}
    rec = embed.get("record") or {}
    rec = rec.get("record") if isinstance(rec.get("record"), dict) else rec
    if "embed.record" not in str(embed.get("$type")) or not rec.get("uri") or not isinstance(rec.get("author"), dict):
        return None
    handle = rec["author"].get("handle") or rec["author"].get("did") or ""
    return {"key": f"bluesky:{handle.lower()}", "kind": "quotes", "url": post_url({"uri": rec["uri"], "author": {
            "did": rec["author"].get("did") or handle}}), "postedAt": (rec.get("value") or {}).get("createdAt")}


def post_to_item(post: dict[str, Any], source_id: str, reposted_by: str | None = None,
                 listed: bool = True) -> Item | None:
    """`listed` False: an account nobody chose (a search hit or a repost), so its name is left out."""
    record = post.get("record") or {}
    text = record.get("text") or ""
    author = post.get("author") or {}
    posted = parse_iso(record.get("createdAt")) or parse_iso(post.get("indexedAt"))
    if not post.get("uri") or posted is None:
        return None
    now = utcnow()
    if posted > now + timedelta(minutes=5):  # clocks on some clients are wrong; trust the index time then
        posted = parse_iso(post.get("indexedAt")) or now
    photo, video = media_flags(post)
    if not text.strip() and not (photo or video):
        return None
    name = (author.get("displayName") or author.get("handle") or "Bluesky") if listed else "A post on Bluesky"
    link = post_url(post) if listed else post_url({"uri": post["uri"], "author": {"did": author.get("did")}}) or post_url(post)
    return Item(id=f"bluesky:{post['uri']}", source=name,
                source_kind="bluesky", source_id=source_id, text=clean_text(text), posted_at=posted, fetched_at=now,
                url=link, author=f"@{author['handle']}" if author.get("handle") and listed else None,
                has_photo=photo, has_video=video, reposted_by=reposted_by, media=photo_ids(post), origin=quoted(post),
                source_key=None if listed else f"bluesky:{author.get('did') or post['uri']}")


@register("bluesky")
class BlueskySource(Source):
    default_every = 2.0
    default_active_when = "always"

    def check_config(self) -> None:
        acc = self.cfg.get("accounts") or []
        srch = self.cfg.get("search") or []
        self.accounts = [str(a).strip().lstrip("@") for a in ([acc] if isinstance(acc, str) else acc) if str(a).strip()]
        self.searches = [str(q).strip() for q in ([srch] if isinstance(srch, str) else srch) if str(q).strip()]
        if not self.accounts and not self.searches:
            raise SourceProblem("Add 'accounts' (like omahascanner.bsky.social) and/or 'search' words.")

    def _known(self, post: dict[str, Any]) -> bool:
        handle = str((post.get("author") or {}).get("handle") or "").lower()
        return handle in [a.lower() for a in self.accounts] or \
            self.engine.trust.registry.find(f"bluesky:{handle}") is not None

    async def poll(self) -> list[Item]:
        session = self.engine.session
        items: list[Item] = []
        errors: list[str] = []
        for handle in self.accounts:
            try:
                async with session.get(FEED_URL, params={"actor": handle, "limit": "25",
                                                         "filter": "posts_no_replies"},
                                       timeout=aiohttp.ClientTimeout(total=20)) as r:
                    if r.status == 400:
                        errors.append(f"{handle}: account not found")
                        continue
                    r.raise_for_status()
                    data = await r.json(content_type=None)
                for entry in data.get("feed", []):
                    post, by = entry.get("post") or {}, None
                    reason = entry.get("reason") or {}
                    if "reasonRepost" in str(reason.get("$type")):
                        by = (reason.get("by") or {}).get("displayName") or (reason.get("by") or {}).get("handle") or handle
                    it = post_to_item(post, self.id, by, listed=not by or self._known(post))
                    if it:
                        items.append(it)
            except Exception as e:
                errors.append(f"{handle}: {plain_error(e)}")
        for q in self.searches:
            since = self.engine.store.bookmark(f"bsky-search:{self.id}:{q}") or iso(utcnow() - timedelta(hours=6))
            try:
                async with session.get(SEARCH_URL, params={"q": q, "sort": "latest", "limit": "25", "since": since},
                                       timeout=aiohttp.ClientTimeout(total=20)) as r:
                    r.raise_for_status()
                    data = await r.json(content_type=None)
                newest = since
                for post in data.get("posts", []):
                    it = post_to_item(post, self.id, listed=self._known(post))
                    if it:
                        items.append(it)
                        newest = max(newest, iso(it.posted_at) or newest)
                self.engine.store.set_bookmark(f"bsky-search:{self.id}:{q}", newest)
            except Exception as e:
                errors.append(f"search '{q}': {plain_error(e)}")
        if errors and not items:
            raise RuntimeError("; ".join(errors[:3]))
        self.note = f"{len(items)} recent posts" + (f" ({len(errors)} problems: {errors[0]})" if errors else "")
        return items
