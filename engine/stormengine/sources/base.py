"""What every source plugin has in common: how often it runs, when it's active, back-off after errors, status.

To add a source kind, make a file in this folder with a class like:

    @register("mykind")
    class MySource(Source):
        default_every = 5          # minutes
        async def poll(self) -> list[Item]:
            ...

and add its module name to SOURCE_MODULES in sources/__init__.py.
"""
from __future__ import annotations

import asyncio
import random
import re
from dataclasses import dataclass
from datetime import datetime
from typing import TYPE_CHECKING, Any

from ..geocode import GeoHint
from ..models import Item, Place
from ..util import iso, miles_between, utcnow

if TYPE_CHECKING:
    from ..engine import Engine

REGISTRY: dict[str, type["Source"]] = {}


def register(kind: str):
    def deco(cls: type["Source"]) -> type["Source"]:
        cls.kind = kind
        REGISTRY[kind] = cls
        return cls
    return deco


class SiteWarning(Exception):
    """X or Facebook showed a warning, a login page or a block: stop using that site for a while."""

    def __init__(self, site: str, reason: str, logged_out: bool = False):
        super().__init__(reason)
        self.site = site
        self.reason = reason
        self.logged_out = logged_out


class SourceProblem(Exception):
    """The source's settings are incomplete (plain-language message for the owner)."""


@dataclass
class Area:
    """Where a source (or a Facebook page) reports from; used to pick places and to decide when to watch."""
    center: tuple[float, float] | None = None
    states: list[str] | None = None
    radius_miles: float = 60
    label: str | None = None
    county_fips: set[str] | None = None
    place: Place | None = None

    def hint(self, extra_center: tuple[float, float] | None = None) -> GeoHint:
        return GeoHint(states=list(self.states or []), center=self.center or extra_center,
                       radius_miles=self.radius_miles, area_place=self.place)


def resolve_area(raw: dict[str, Any] | None, engine: "Engine", warnings: list[str] | None = None) -> Area:
    raw = raw or {}
    gaz = engine.gazetteer
    area = Area(radius_miles=float(raw.get("radius_miles", 60) or 60))
    states: list[str] = [str(s).upper() for s in (raw.get("states") or []) if str(s).strip()]
    points: list[tuple[float, float]] = []
    fips: set[str] = set()
    labels: list[str] = []
    near = raw.get("near")
    for n in ([near] if isinstance(near, str) else (near or [])):
        t = gaz.town(str(n))
        if t:
            points.append((t.lat, t.lon))
            states.append(t.state)
            labels.append(f"{t.name}, {t.state}")
            if t.fips:
                fips.add(t.fips)
        elif warnings is not None:
            warnings.append(f"Couldn't find the town '{n}'.")
    for c in raw.get("counties") or []:
        cty = gaz.county(str(c))
        if cty:
            points.append((cty.lat, cty.lon))
            states.append(cty.state)
            fips.add(cty.fips)
            labels.append(f"{cty.name} County, {cty.state}")
        elif warnings is not None:
            warnings.append(f"Couldn't find the county '{c}' (write it like 'Douglas, NE').")
    if points:
        area.center = (sum(p[0] for p in points) / len(points), sum(p[1] for p in points) / len(points))
        area.label = labels[0] if len(labels) == 1 else ", ".join(labels[:3])
        area.place = Place(name=f"near {labels[0]}" if near else labels[0], lat=area.center[0],
                           lon=area.center[1], precision="area", state=states[0] if states else None)
    area.states = sorted(set(states)) or None
    area.county_fips = fips or None
    return area


class Source:
    kind = "base"
    default_every = 5.0                    # minutes between checks
    default_active_when = "always"         # always | chasing | chasing_or_warnings
    site: str | None = None                # x / facebook: pauses apply to every source on the site
    uses_browser = False

    def __init__(self, cfg: dict[str, Any], engine: "Engine"):
        self.cfg = cfg
        self.engine = engine
        self.id: str = cfg["id"]
        self.name: str = cfg.get("name") or self.id
        self.every = float(cfg.get("every_minutes") or self.default_every)
        self.active_when = str(cfg.get("active_when") or self.default_active_when)
        self.config_warnings: list[str] = []
        self.area = resolve_area(cfg.get("area"), engine, self.config_warnings)
        self.include = [str(k).lower() for k in cfg.get("include_keywords") or []]
        self.exclude = [str(k).lower() for k in cfg.get("exclude_keywords") or []]
        self.state = "starting"
        self.note = ""
        self.last_run: datetime | None = None
        self.last_ok: datetime | None = None
        self.last_error: str | None = None
        self.errors_in_row = 0
        self.found_total = 0
        self.next_run: datetime | None = None
        self.manually_paused = False
        self.wake = asyncio.Event()
        self.problem: str | None = None
        try:
            self.check_config()
        except SourceProblem as e:
            self.problem = str(e)

    # ---- for subclasses ----
    def check_config(self) -> None:
        """Raise SourceProblem with a plain message when a needed setting is missing."""

    async def poll(self) -> list[Item]:
        raise NotImplementedError

    async def close(self) -> None:
        """Called when the engine stops or reloads."""

    # ---- helpers ----
    def wants(self, text: str) -> bool:
        low = (text or "").lower()
        if self.include and not any(k in low for k in self.include):
            return False
        return not any(k in low for k in self.exclude)

    def is_active(self) -> tuple[bool, str]:
        return self.area_active(self.area)

    def area_active(self, area: Area) -> tuple[bool, str]:
        """Should a source (or one Facebook page) with this area be watched right now?"""
        eng = self.engine
        mode = self.active_when
        if mode == "always":
            return True, ""
        chasing = eng.positions.is_chasing()
        if chasing and area.center:
            pos = eng.positions.current()
            if pos and miles_between(pos.lat, pos.lon, *area.center) > \
                    float(eng.cfg.get("chasing", "watch_radius_miles", default=150)):
                chasing = False
                if mode == "chasing":
                    return False, "waiting: you're chasing too far from its area"
        if chasing:
            return True, ""
        if mode == "chasing_or_warnings" and eng.warnings.covers(area):
            return True, ""
        return False, "waiting: not chasing" + (" and no warnings in its area" if mode == "chasing_or_warnings"
                                                else "")

    def next_delay(self) -> float:
        base = self.every * 60
        return max(20.0, base * random.uniform(0.75, 1.3))

    def backoff_delay(self) -> float:
        base = self.every * 60 * (2 ** min(self.errors_in_row, 5))
        return min(3600.0, max(60.0, base)) * random.uniform(0.9, 1.2)

    def status(self) -> dict[str, Any]:
        d: dict[str, Any] = {"id": self.id, "name": self.name, "kind": self.kind, "state": self.state,
                             "note": self.note, "lastRun": iso(self.last_run), "lastOk": iso(self.last_ok),
                             "lastError": self.last_error, "foundTotal": self.found_total,
                             "nextRun": iso(self.next_run), "everyMinutes": self.every,
                             "activeWhen": self.active_when, "paused": self.manually_paused}
        if self.problem:
            d["problem"] = self.problem
        if self.config_warnings:
            d["configWarnings"] = self.config_warnings
        if self.area.label:
            d["area"] = self.area.label
        return d


def plain_error(e: BaseException) -> str:
    text = str(e) or e.__class__.__name__
    text = re.sub(r"\s+", " ", text)
    return text[:300]


def now() -> datetime:
    return utcnow()
