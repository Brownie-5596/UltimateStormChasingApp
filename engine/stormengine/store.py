"""What the engine remembers between restarts, in data/ (git-ignored): recent items, seen ids, daily counters,
pauses, the email bookmark. The owner's position is never written to disk.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

from .models import Item, is_closure, is_open
from .util import iso, parse_iso, read_json, utcnow, write_json_atomic

log = logging.getLogger("engine.store")


class Store:
    def __init__(self, data_dir: Path, keep_hours: float = 24, max_items: int = 300):
        self.data_dir = data_dir
        self.keep = timedelta(hours=keep_hours)
        self.max_items = max_items
        self.items_path = data_dir / "items.json"
        self.state_path = data_dir / "state.json"
        data_dir.mkdir(parents=True, exist_ok=True)
        self.items: dict[str, Item] = {}
        for d in read_json(self.items_path, []):
            try:
                it = Item.from_feed(d)
                if it.posted_at and it.fetched_at:
                    self.items[it.id] = it
            except (KeyError, TypeError, ValueError):
                continue
        self.state: dict[str, Any] = read_json(self.state_path, {})
        self.state.setdefault("seen", {})       # id -> first seen (ISO)
        self.state.setdefault("counters", {})   # "YYYY-MM-DD:<name>" -> count
        self.state.setdefault("paused", {})     # site or source id -> until (ISO)
        self.state.setdefault("pinged", {})     # dedupe key -> when (ISO)
        self.state.setdefault("bookmarks", {})  # per-source progress (email UID, ntfy ids...)
        self.state.setdefault("read", {})       # id -> [hash of the words, what they said about a road], to notice edits
        self.state.setdefault("road_pings", []) # closures and people in danger pinged about (events.py ping_memory)
        self.state.setdefault("pings", [])      # recent pings for the engine-pings feed
        self.prune()

    # ---- items ----
    def seen(self, item_id: str) -> bool:
        return item_id in self.state["seen"] or item_id in self.items

    def mark_seen(self, item_id: str) -> None:
        self.state["seen"].setdefault(item_id, iso(utcnow()))

    def add(self, item: Item) -> None:
        self.items[item.id] = item
        self.mark_seen(item.id)

    def recent(self, hours: float | None = None) -> list[Item]:
        cutoff = utcnow() - (timedelta(hours=hours) if hours else self.keep)
        items = self._current(cutoff)
        return sorted(items, key=lambda i: i.posted_at, reverse=True)

    def _current(self, cutoff: datetime) -> list[Item]:
        """Posts newer than `cutoff`. A closure stays as long as a post in its group that says the road reopened."""
        reopened = {i.cluster_id or i.id for i in self.items.values() if is_open(i) and i.posted_at >= cutoff}
        return [i for i in self.items.values() if i.posted_at >= cutoff or is_closure(i) and (i.cluster_id or i.id) in reopened]

    def prune(self) -> None:
        now = utcnow()
        cutoff = now - self.keep
        self.items = {i.id: i for i in self._current(cutoff)}
        if len(self.items) > self.max_items:
            # The limit is for everything else: a closure only goes when it's too old.
            self.items = {i.id: i for i in closures_first(list(self.items.values()), self.max_items)}
        seen_cutoff = now - timedelta(days=4)
        self.state["seen"] = {k: v for k, v in self.state["seen"].items()
                              if (parse_iso(v) or now) >= seen_cutoff}
        self.state["read"] = {k: v for k, v in self.state["read"].items() if k in self.state["seen"]}
        self.state["road_pings"] = [p for p in self.state["road_pings"]
                                    if (parse_iso(p.get("time")) or now) >= now - timedelta(days=1)]
        self.state["pinged"] = {k: v for k, v in self.state["pinged"].items()
                                if (parse_iso(v) or now) >= now - timedelta(days=2)}
        self.state["paused"] = {k: v for k, v in self.state["paused"].items() if (parse_iso(v) or now) > now}
        today = local_day(now)
        self.state["counters"] = {k: v for k, v in self.state["counters"].items()
                                  if k.split(":", 1)[0] >= _days_ago(today, 3)}
        self.state["pings"] = [p for p in self.state["pings"]
                               if (parse_iso(p.get("time")) or now) >= now - timedelta(hours=24)]
        self.state["pings"] = last_pings(self.state["pings"], 100)

    # ---- counters, pauses, bookmarks ----
    def count(self, name: str, day: str | None = None) -> int:
        return int(self.state["counters"].get(f"{day or local_day(utcnow())}:{name}", 0))

    def bump(self, name: str, by: int = 1) -> int:
        key = f"{local_day(utcnow())}:{name}"
        self.state["counters"][key] = int(self.state["counters"].get(key, 0)) + by
        return self.state["counters"][key]

    def utc_count(self, name: str) -> int:
        return int(self.state["counters"].get(f"{utcnow().strftime('%Y-%m-%d')}U:{name}", 0))

    def utc_bump(self, name: str) -> int:
        key = f"{utcnow().strftime('%Y-%m-%d')}U:{name}"
        self.state["counters"][key] = int(self.state["counters"].get(key, 0)) + 1
        return self.state["counters"][key]

    def paused_until(self, key: str) -> datetime | None:
        until = parse_iso(self.state["paused"].get(key))
        return until if until and until > utcnow() else None

    def pause(self, key: str, until: datetime) -> None:
        self.state["paused"][key] = iso(until)

    def resume(self, key: str) -> None:
        self.state["paused"].pop(key, None)

    def bookmark(self, key: str, default: Any = None) -> Any:
        return self.state["bookmarks"].get(key, default)

    def set_bookmark(self, key: str, value: Any) -> None:
        self.state["bookmarks"][key] = value

    def save(self) -> None:
        try:
            write_json_atomic(self.items_path, [i.to_store() for i in self.recent()])
            write_json_atomic(self.state_path, self.state)
        except OSError as e:
            log.warning("Couldn't save engine state: %s", e)


def closures_first(items: list[Item], limit: int) -> list[Item]:
    """Newest first, cut to `limit`, but no closure is ever cut, and a post that says a road reopened never stands above
    a closure of that road."""
    items = sorted(items, key=lambda i: i.posted_at, reverse=True)
    closures = [i for i in items if is_closure(i) and not i.old]
    room = max(0, limit - len(closures))
    kept = {i.id for i in closures} | {i.id for i in [i for i in items if not is_closure(i) or i.old][:room]}
    out: list[Item] = []
    waiting: list[Item] = []
    left = list(closures)

    def held(o: Item) -> bool:
        return is_open(o) and any(not o.road.get("routeKey") or c.road.get("routeKey") in (None, o.road.get("routeKey"))  # type: ignore[union-attr]
                                  for c in left)

    for i in (i for i in items if i.id in kept):
        if held(i):
            waiting.append(i)
            continue
        out.append(i)
        if is_closure(i) and not i.old:
            left.remove(i)
            out += [w for w in waiting if not held(w)]
            waiting = [w for w in waiting if held(w)]
    return out + waiting


def last_pings(pings: list[dict[str, Any]], limit: int) -> list[dict[str, Any]]:
    """The newest ones, in the order they were sent. Pings about closures go last."""
    if len(pings) <= limit:
        return pings
    order = sorted(range(len(pings)), key=lambda n: (bool(pings[n].get("closure")), n), reverse=True)[:limit]
    return [pings[n] for n in sorted(order)]


def local_day(now: datetime) -> str:
    return now.astimezone().strftime("%Y-%m-%d")


def _days_ago(day: str, n: int) -> str:
    return (datetime.strptime(day, "%Y-%m-%d") - timedelta(days=n)).strftime("%Y-%m-%d")
