"""The confirmed source lists in engine/sources/<STATE>.yaml: which accounts, pages and feeds belong to which agency,
where that was confirmed, and how much their posts count (official, known, unconfirmed).

Entries that aren't `verified` are kept for the owner to look at but never used: not polled, not trusted.
"""
from __future__ import annotations

import logging
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

import yaml

from .util import ENGINE_DIR

log = logging.getLogger("engine.registry")

SOURCES_DIR = ENGINE_DIR / "sources"
OFFICIAL_TYPES = {"sheriff", "emergency", "police", "fire", "roads", "patrol", "nws", "power", "county", "city", "state"}
KNOWN_TYPES = {"scanner", "tv", "radio", "paper"}
PLATFORMS = {"x", "facebook", "bluesky", "rss", "web"}
TRUST_ORDER = {"unconfirmed": 0, "known": 1, "official": 2}


def account_key(url_or_handle: str, platform: str | None = None) -> str | None:
    """One spelling for an account however it was written: "x:omaha_scanner", "facebook:nestatepatrol",
    "bluesky:oax.nws-bot.us", "web:https host/path"."""
    text = (url_or_handle or "").strip()
    if not text:
        return None
    if platform and not text.startswith("http"):
        return f"{platform}:{text.lstrip('@').lower()}"
    u = urlparse(text)
    host = (u.hostname or "").lower().removeprefix("www.").removeprefix("m.").removeprefix("mobile.")
    parts = [p for p in u.path.split("/") if p]
    if host in ("x.com", "twitter.com") and parts:
        return f"x:{parts[0].lstrip('@').lower()}" if parts[0] not in ("i", "home", "search") else None
    if host in ("facebook.com", "web.facebook.com"):
        if parts and parts[0] == "profile.php":
            pid = parse_qs(u.query).get("id", [""])[0]
            return f"facebook:{pid}" if pid else None
        if parts and parts[0] in ("pages", "people", "p") and len(parts) > 1:
            tail = parts[-1]
            m = re.search(r"(\d{8,})$", tail)
            return f"facebook:{m.group(1) if m else tail.lower()}"
        if parts and parts[0] not in ("groups", "watch", "events", "share"):
            m = re.search(r"-(\d{10,})$", parts[0])   # /Adams-County-…-276541543068 is page 276541543068
            return f"facebook:{m.group(1) if m else parts[0].lower()}"
        return None
    if host == "bsky.app" and len(parts) >= 2 and parts[0] == "profile":
        return f"bluesky:{parts[1].lower()}"
    if host:
        q = f"?{u.query}" if u.query else ""
        return f"web:{host}{u.path.rstrip('/')}{q}".lower()
    return None


@dataclass
class Entry:
    name: str
    platform: str
    url: str
    type: str
    state: str
    counties: list[str] = field(default_factory=list)   # county names in `state`; empty = the whole state / region
    fips: set[str] = field(default_factory=set)
    towns: list[str] = field(default_factory=list)
    status: str = "unverified"
    confirmed: str = ""        # the page that proves it (best: the agency's own site)
    checked: str = ""
    note: str = ""
    center: tuple[float, float] | None = None
    radius_miles: float = 35

    @property
    def verified(self) -> bool:
        return self.status == "verified"

    @property
    def key(self) -> str | None:
        return account_key(self.url, None if self.url.startswith("http") else self.platform)

    @property
    def trust(self) -> str:
        if not self.verified:
            return "unconfirmed"
        return "official" if self.type in OFFICIAL_TYPES else "known" if self.type in KNOWN_TYPES else "unconfirmed"

    @property
    def agency(self) -> str:
        """The same for every account of one agency, so its X post and its Facebook post count as one source."""
        return "agency:" + re.sub(r"[^a-z0-9]+", "-", f"{self.state} {self.name}".lower()).strip("-")

    @property
    def id(self) -> str:
        return f"{self.state}:{self.key}"


class SourceRegistry:
    def __init__(self, entries: list[Entry] | None = None, none_found: dict[str, dict[str, str]] | None = None,
                 warnings: list[str] | None = None):
        self.entries = entries or []
        self.none_found = none_found or {}      # state → {county: why}
        self.warnings = warnings or []
        self.by_key: dict[str, Entry] = {}
        for e in self.entries:
            if e.verified and e.key:
                self.by_key.setdefault(e.key, e)

    def find(self, key: str | None) -> Entry | None:
        return self.by_key.get(key) if key else None

    def x_handles(self, states: list[str] | None = None) -> list[Entry]:
        return [e for e in self.entries if e.verified and e.platform == "x" and (not states or e.state in states)]

    @classmethod
    def load(cls, gazetteer=None, folder: Path = SOURCES_DIR) -> "SourceRegistry":
        entries: list[Entry] = []
        none: dict[str, dict[str, str]] = {}
        warnings: list[str] = []
        for path in sorted(folder.glob("*.yaml")):
            try:
                data = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
            except (OSError, yaml.YAMLError) as e:
                warnings.append(f"Source list {path.name} can't be read: {e}")
                continue
            state = str(data.get("state") or path.stem).upper()
            none[state] = {str(k): str(v) for k, v in (data.get("no_source_found") or {}).items()}
            for raw in data.get("sources") or []:
                e = _entry(raw, state, gazetteer, warnings, path.name)
                if e:
                    entries.append(e)
        return cls(entries, none, warnings)


def _entry(raw: Any, state: str, gaz, warnings: list[str], where: str) -> Entry | None:
    if not isinstance(raw, dict) or not raw.get("name") or not raw.get("url"):
        warnings.append(f"{where}: an entry without a name or link was skipped.")
        return None
    platform = str(raw.get("platform") or "web").lower()
    if platform not in PLATFORMS:
        warnings.append(f"{where}: '{raw['name']}' has an unknown platform '{platform}'.")
        return None
    e = Entry(name=str(raw["name"]), platform=platform, url=str(raw["url"]), type=str(raw.get("type") or ""),
              state=state, counties=[str(c) for c in raw.get("counties") or []],
              towns=[str(t) for t in raw.get("towns") or []], status=str(raw.get("status") or "unverified"),
              confirmed=str(raw.get("confirmed") or ""), checked=str(raw.get("checked") or ""),
              note=str(raw.get("note") or ""), radius_miles=float(raw.get("radius_miles") or 35))
    if e.verified and not (e.confirmed and e.checked):
        warnings.append(f"{where}: '{e.name}' says verified but not where or when, so it's not used.")
        e.status = "unverified"
    if gaz:
        pts = []
        for c in e.counties:
            county = gaz.county(f"{c}, {state}")
            if county:
                e.fips.add(county.fips)
                pts.append((county.lat, county.lon))
            else:
                warnings.append(f"{where}: no county called '{c}' in {state}.")
        for t in e.towns:
            town = gaz.town(f"{t}, {state}")
            if town:
                pts.append((town.lat, town.lon))
            else:
                warnings.append(f"{where}: no town called '{t}' in {state}.")
        if pts:
            e.center = (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
    return e
