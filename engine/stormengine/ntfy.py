"""ntfy client: send pings and feed messages, read the position topic, check the daily allowance.

ntfy.sh without an account: 250 messages a day per internet address, messages kept 12 hours, 4,096 bytes each.
"""
from __future__ import annotations

import json
import logging
from typing import Any

import aiohttp

log = logging.getLogger("engine.ntfy")
MAX_MESSAGE_BYTES = 4096


class Ntfy:
    def __init__(self, session: aiohttp.ClientSession, server: str = "https://ntfy.sh", token: str = ""):
        self.session = session
        self.server = (server or "https://ntfy.sh").rstrip("/")
        self.token = token
        self.last_error: str | None = None

    def _headers(self) -> dict[str, str]:
        return {"Authorization": f"Bearer {self.token}"} if self.token else {}

    async def publish(self, topic: str, message: str, *, title: str | None = None, priority: int = 3,
                      tags: list[str] | None = None, click: str | None = None, attach: str | None = None) -> bool:
        if not topic:
            self.last_error = "no topic set"
            return False
        body: dict[str, Any] = {"topic": topic, "message": message, "priority": max(1, min(5, int(priority)))}
        if title:
            body["title"] = title
        if tags:
            body["tags"] = tags
        if click:
            body["click"] = click
        if attach:
            body["attach"] = attach     # a picture's address; ntfy shows it with the ping
        try:
            async with self.session.post(self.server + "/", json=body, headers=self._headers(),
                                         timeout=aiohttp.ClientTimeout(total=20)) as r:
                if r.status == 429:
                    self.last_error = "ntfy says too many messages today (429)"
                    log.warning(self.last_error)
                    return False
                if r.status >= 300:
                    self.last_error = f"ntfy answered {r.status}: {(await r.text())[:200]}"
                    log.warning(self.last_error)
                    return False
                self.last_error = None
                return True
        except (aiohttp.ClientError, TimeoutError) as e:
            self.last_error = f"couldn't reach ntfy: {e}"
            log.warning(self.last_error)
            return False

    async def poll(self, topic: str, since: str) -> list[dict[str, Any]]:
        """Messages on `topic` since an id, a unix time or a duration like '1h' (no waiting)."""
        url = f"{self.server}/{topic}/json"
        async with self.session.get(url, params={"poll": "1", "since": since}, headers=self._headers(),
                                    timeout=aiohttp.ClientTimeout(total=30)) as r:
            r.raise_for_status()
            text = await r.text()
        out = []
        for line in text.splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if msg.get("event") == "message":
                out.append(msg)
        return out

    async def messages_remaining(self) -> int | None:
        """ntfy's own count of messages left today for this address (None if unknown)."""
        try:
            async with self.session.get(self.server + "/v1/account", headers=self._headers(),
                                        timeout=aiohttp.ClientTimeout(total=15)) as r:
                if r.status != 200:
                    return None
                data = await r.json(content_type=None)
            rem = (data.get("stats") or {}).get("messages_remaining")
            return int(rem) if rem is not None else None
        except (aiohttp.ClientError, TimeoutError, ValueError):
            return None
