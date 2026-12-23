"""Phone pings through ntfy: each ping type on/off, quiet hours, a daily limit, one ping per event.

Priorities on iPhone (ntfy app): 5 and 4 arrive as Time Sensitive (they get through a Focus if you allow ntfy's
Time Sensitive notifications there), 3 is normal, 1–2 are quiet. Priority 5 is kept for life-safety reports.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime, time, timedelta
from typing import Any

from .ntfy import Ntfy
from .store import Store, last_pings
from .util import iso, parse_iso, short_hash, trim, utcnow

log = logging.getLogger("engine.pings")

KNOWN_TYPES = ("local-urgent", "local-damage", "trusted-urgent", "trusted-damage", "road-closed", "nws-winter",
               "nws-warning", "nws-graphics", "first-storm", "lightning", "module", "engine-health", "test")


class NtfyBudget:
    """Counts messages sent through ntfy today so the feed never uses up the pings' share."""

    def __init__(self, store: Store, daily_budget: int, reserve_for_pings: int):
        self.store = store
        self.daily_budget = daily_budget
        self.reserve = reserve_for_pings
        self.server_remaining: int | None = None

    def remaining(self) -> int:
        mine = self.daily_budget - self.store.utc_count("ntfy")
        if self.server_remaining is not None:
            return max(0, min(mine, self.server_remaining))
        return max(0, mine)

    def can_send(self, for_ping: bool) -> bool:
        return self.remaining() > (0 if for_ping else self.reserve)

    def used(self) -> None:
        self.store.utc_bump("ntfy")
        if self.server_remaining is not None:
            self.server_remaining = max(0, self.server_remaining - 1)


@dataclass
class PingResult:
    sent: bool
    reason: str


def parse_clock(text: str) -> time | None:
    try:
        h, m = str(text).strip().split(":")
        return time(int(h), int(m))
    except (ValueError, AttributeError):
        return None


def in_quiet_hours(now_local: datetime, start: str, end: str) -> bool:
    s, e = parse_clock(start), parse_clock(end)
    if s is None or e is None or s == e:
        return False
    t = now_local.time()
    return s <= t < e if s < e else (t >= s or t < e)


class Pinger:
    def __init__(self, cfg: dict[str, Any], ntfy: Ntfy, store: Store, budget: NtfyBudget, topic: str):
        self.cfg = cfg
        self.ntfy = ntfy
        self.store = store
        self.budget = budget
        self.topic = topic
        self.on_ping = None  # set by the engine: called with the ping record (for the engine-pings feed)

    def type_settings(self, kind: str) -> dict[str, Any]:
        types = self.cfg.get("types", {})
        return types.get(kind) or types.get("module") or {"on": True}

    async def send(self, kind: str, title: str, message: str, *, priority: int = 3, click: str | None = None,
                   tags: list[str] | None = None, key: str | None = None, cooldown_minutes: float = 0,
                   lat: float | None = None, lon: float | None = None, force: bool = False,
                   closure: bool = False, attach: str | None = None) -> PingResult:
        if kind not in KNOWN_TYPES:
            kind_settings = self.type_settings("module")
        else:
            kind_settings = self.type_settings(kind)
        now = utcnow()
        if not force:
            if not self.cfg.get("enabled", True):
                return PingResult(False, "pings are turned off")
            if not kind_settings.get("on", True):
                return PingResult(False, f"'{kind}' pings are turned off")
            if key:
                last = parse_iso(self.store.state["pinged"].get(key))
                if last and (cooldown_minutes <= 0 or now - last < timedelta(minutes=cooldown_minutes)):
                    return PingResult(False, "already pinged about this")
            q = self.cfg.get("quiet_hours", {})
            if in_quiet_hours(now.astimezone(), q.get("start", ""), q.get("end", "")) and \
                    priority < int(q.get("let_through_priority", 5)):
                self._record(kind, title, message, priority, click, lat, lon, sent=False, why="quiet hours", closure=closure)
                if key:
                    self.store.state["pinged"][key] = iso(now)
                return PingResult(False, "quiet hours")
            limit = int(self.cfg.get("daily_limit", 60))
            if not closure:
                limit -= min(10, limit // 4)      # the last ones of the day are kept for road closures and people in danger
            # Graphics have their own daily limit (their source counts them), so they never use up the warnings' share.
            if kind != "nws-graphics" and self.store.count("pings") >= limit and priority < 5:
                return PingResult(False, "daily ping limit reached")
        if not self.topic:
            return PingResult(False, "no ping topic set (NTFY_PING_TOPIC in .env)")
        if not self.budget.can_send(for_ping=True):
            return PingResult(False, "ntfy's daily message allowance is used up")
        ok = await self.ntfy.publish(self.topic, trim(message, 3000), title=trim(title, 200), priority=priority,
                                     tags=tags, click=click, attach=attach)
        if not ok:
            return PingResult(False, self.ntfy.last_error or "ntfy didn't accept it")
        self.budget.used()
        if kind != "nws-graphics":
            self.store.bump("pings")
        if key:
            self.store.state["pinged"][key] = iso(now)
        self._record(kind, title, message, priority, click, lat, lon, sent=True, why=None, closure=closure)
        log.info("Ping sent (%s, priority %s): %s", kind, priority, title)
        return PingResult(True, "sent")

    def _record(self, kind: str, title: str, message: str, priority: int, click: str | None, lat: float | None,
                lon: float | None, sent: bool, why: str | None, closure: bool = False) -> None:
        now = utcnow()
        rec: dict[str, Any] = {"id": f"ping:{short_hash(kind, title, iso(now) or '')}", "type": kind,
                               "title": title, "message": trim(message, 600), "priority": priority,
                               "time": iso(now), "sent": sent}
        if click:
            rec["url"] = click
        if lat is not None and lon is not None:
            rec["lat"], rec["lon"] = round(lat, 3), round(lon, 3)
        if closure:
            rec["closure"] = True
        if why:
            rec["held"] = why
        self.store.state["pings"].append(rec)
        self.store.state["pings"] = last_pings(self.store.state["pings"], 100)
        if self.on_ping:
            self.on_ping(rec)
