"""Answers "what's new since last time?" for the app, so a phone hotspot only carries changes.

Every feed keeps a counter that goes up with each change, and each item remembers the counter value it last changed
at. The app gets a `cursor` with every answer and sends it back as `?since=`; the answer then holds only the items
changed after it, plus the ids of items that are gone. A cursor from before a restart isn't understood any more, so
the whole feed is sent once (`full: true`). Kept in memory only.
"""
from __future__ import annotations

import json
import secrets
from typing import Any

from .util import iso, short_hash, utcnow

KEEP_REMOVED = 600   # remembered removals per feed; an older cursor gets the whole feed


class FeedLog:
    def __init__(self) -> None:
        self.epoch = secrets.token_hex(3)
        self.rev: dict[str, int] = {}
        self.items: dict[str, dict[str, tuple[str, int, dict[str, Any]]]] = {}   # feed → id → (hash, rev, item)
        self.removed: dict[str, dict[str, int]] = {}
        self.generated: dict[str, str] = {}
        self.floor: dict[str, int] = {}                                         # cursors below this need everything

    @staticmethod
    def item_id(item: dict[str, Any]) -> str:
        return str(item.get("id") or short_hash(json.dumps(item, sort_keys=True, ensure_ascii=False)))

    def update(self, feed: str, items: list[dict[str, Any]]) -> None:
        self.generated[feed] = iso(utcnow()) or ""
        known = self.items.setdefault(feed, {})
        gone = self.removed.setdefault(feed, {})
        rev = self.rev.get(feed, 0) + 1
        changed = False
        now: dict[str, tuple[str, int, dict[str, Any]]] = {}
        for it in items:
            key = self.item_id(it)
            digest = short_hash(json.dumps(it, sort_keys=True, ensure_ascii=False))
            old = known.get(key)
            if old and old[0] == digest:
                now[key] = old
            else:
                now[key] = (digest, rev, it)
                changed = True
            gone.pop(key, None)
        for key in known:
            if key not in now:
                gone[key] = rev
                changed = True
        if changed:
            self.rev[feed] = rev
        self.items[feed] = now
        if len(gone) > KEEP_REMOVED:
            for key, r in sorted(gone.items(), key=lambda kv: kv[1])[: len(gone) - KEEP_REMOVED]:
                self.floor[feed] = max(self.floor.get(feed, 0), r)
                del gone[key]

    def cursor(self, feed: str) -> str:
        return f"{self.epoch}-{self.rev.get(feed, 0)}"

    def since(self, feed: str, cursor: str | None) -> dict[str, Any]:
        """→ {"cursor", "full", "items", "removed"}; `items` in the feed's own order."""
        rows = self.items.get(feed, {})
        rev = None
        if cursor and cursor.startswith(self.epoch + "-") and cursor.rsplit("-", 1)[1].isdigit():
            rev = int(cursor.rsplit("-", 1)[1])
            if rev > self.rev.get(feed, 0) or rev < self.floor.get(feed, 0):
                rev = None
        out: dict[str, Any] = {"cursor": self.cursor(feed), "full": rev is None}
        if rev is None:
            out["items"] = [r[2] for r in rows.values()]
        else:
            out["items"] = [r[2] for r in rows.values() if r[1] > rev]
            out["removed"] = [k for k, r in self.removed.get(feed, {}).items() if r > rev]
        return out
