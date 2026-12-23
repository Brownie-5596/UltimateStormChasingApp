"""Publishes the engine's feeds (format in FEED_FORMAT.md):

- as files in data/feeds/<feed>.json, served by the engine's web server at /feeds/<feed>.json (the app's
  "Background engine" address points at that folder), and optionally copied to another folder;
- as small envelopes on the private ntfy feed topic, so the app can read new items from anywhere without reaching
  the PC. ntfy keeps them 12 hours; the app keeps its own history.
"""
from __future__ import annotations

import json
import logging
import shutil
import time as _time
from pathlib import Path
from typing import Any, Callable

from .ntfy import Ntfy
from .pings import NtfyBudget
from .util import iso, trim, utcnow, write_json_atomic

log = logging.getLogger("engine.publish")

FORMAT = "ultimate-chase-feed"
VERSION = 1
NTFY_LIMIT = 3900  # bytes per ntfy message we allow ourselves (ntfy's limit is 4,096)


def envelope(feed: str, items: list[dict[str, Any]]) -> dict[str, Any]:
    return {"format": FORMAT, "version": VERSION, "feed": feed, "generated": iso(utcnow()), "items": items}


def compact(obj: Any) -> str:
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def _fit_item(feed: str, item: dict[str, Any]) -> dict[str, Any] | None:
    """Shortens an item's text until one envelope with only that item fits an ntfy message."""
    item = dict(item)
    for limit in (None, 1500, 800, 400, 200, 80):
        if limit is not None and "text" in item:
            item["text"] = trim(str(item["text"]), limit)
            item.pop("alsoFrom", None) if limit <= 400 else None
        if len(compact(envelope(feed, [item])).encode("utf-8")) <= NTFY_LIMIT:
            return item
    return None


def pack(feed: str, items: list[dict[str, Any]]) -> list[str]:
    """Packs items into as few ntfy-sized envelope messages as possible, newest first."""
    messages: list[str] = []
    batch: list[dict[str, Any]] = []
    for raw in items:
        item = _fit_item(feed, raw)
        if item is None:
            log.warning("Item %s is too big for ntfy even trimmed; skipped on ntfy.", raw.get("id"))
            continue
        trial = compact(envelope(feed, batch + [item]))
        if batch and len(trial.encode("utf-8")) > NTFY_LIMIT:
            messages.append(compact(envelope(feed, batch)))
            batch = [item]
        else:
            batch.append(item)
    if batch:
        messages.append(compact(envelope(feed, batch)))
    return messages


class Publisher:
    def __init__(self, cfg: dict[str, Any], data_dir: Path, ntfy: Ntfy, budget: NtfyBudget, feed_topic: str):
        self.cfg = cfg
        self.dir = data_dir / "feeds"
        self.dir.mkdir(parents=True, exist_ok=True)
        self.ntfy = ntfy
        self.budget = budget
        self.topic = feed_topic
        self.pending: dict[str, list[dict[str, Any]]] = {}
        self.urgent_pending = False
        self.last_flush = 0.0
        self.last_status_ntfy = 0.0
        self.sent_messages = 0
        self.skipped_for_budget = 0
        self.on_write: Callable[[str, list[dict[str, Any]]], None] | None = None   # the engine's "what's new" log

    # ---- files ----
    def write_feed(self, feed: str, items: list[dict[str, Any]]) -> None:
        if self.on_write:
            self.on_write(feed, items)
        if not self.cfg.get("file", True):
            return
        path = self.dir / f"{feed}.json"
        try:
            write_json_atomic(path, envelope(feed, items))
            extra = str(self.cfg.get("folder") or "").strip()
            if extra:
                Path(extra).mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, Path(extra) / path.name)
        except OSError as e:
            log.warning("Couldn't write the %s feed file: %s", feed, e)

    # ---- ntfy ----
    def queue(self, feed: str, items: list[dict[str, Any]], urgent: bool = False) -> None:
        if not items or not self.cfg.get("ntfy_feed", True) or not self.topic:
            return
        q = self.pending.setdefault(feed, [])
        ids = {i.get("id") for i in items}
        q[:] = [i for i in q if i.get("id") not in ids] + list(items)
        self.urgent_pending = self.urgent_pending or urgent

    def _min_gap(self) -> float:
        gap = float(self.cfg.get("min_seconds_between_ntfy", 60))
        left = self.budget.remaining() - self.budget.reserve
        if left < 30:
            gap = max(gap, 300)   # running low: send fewer, bigger batches
        if left < 10:
            gap = max(gap, 900)
        return gap

    async def flush(self, force: bool = False) -> int:
        if not self.pending:
            return 0
        now = _time.monotonic()
        if not force and not self.urgent_pending and now - self.last_flush < self._min_gap():
            return 0
        sent = 0
        for feed in list(self.pending):
            items = sorted(self.pending[feed], key=lambda i: str(i.get("postedAt") or i.get("time") or ""), reverse=True)
            # Closures leave first, in case the day's messages run out.
            items.sort(key=lambda i: (i.get("road") or {}).get("status") in (None, "reopened") and not i.get("closure"))
            messages = pack(feed, items)
            remaining_msgs = list(messages)
            while remaining_msgs:
                if not self.budget.can_send(for_ping=False):
                    self.skipped_for_budget += 1
                    log.warning("ntfy daily allowance nearly used: feed messages wait (pings still go).")
                    break
                ok = await self.ntfy.publish(self.topic, remaining_msgs[0], priority=1, tags=["package"])
                if not ok:
                    break
                self.budget.used()
                remaining_msgs.pop(0)
                sent += 1
            if not remaining_msgs:
                del self.pending[feed]
        self.sent_messages += sent
        self.last_flush = now
        self.urgent_pending = False
        return sent

    async def maybe_send_status(self, status_item: dict[str, Any], force: bool = False) -> bool:
        every = float(self.cfg.get("status_every_minutes", 60)) * 60
        now = _time.monotonic()
        if not force and (every <= 0 or now - self.last_status_ntfy < every):
            return False
        if not self.cfg.get("ntfy_feed", True) or not self.topic or not self.budget.can_send(for_ping=False):
            return False
        msg = pack("engine-status", [status_item])
        if not msg:
            return False
        ok = await self.ntfy.publish(self.topic, msg[0], priority=1, tags=["gear"])
        if ok:
            self.budget.used()
            self.last_status_ntfy = now
        return ok
