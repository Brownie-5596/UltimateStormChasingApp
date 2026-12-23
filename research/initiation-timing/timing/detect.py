"""First storm times: in a model run, and on radar."""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timedelta

import numpy as np
from scipy import ndimage

from .net import NotThere
from .sources import HOUR, Model, ModelData, Radar

QUARTER = timedelta(minutes=15)
TOUCHING = np.ones((3, 3))
UH_LIMIT = 75.0             # m2/s2, 2 to 5 km, a common sign of a rotating updraft in a 3 km model
CAP_CIN, CAP_CAPE = -25.0, 500.0


def largest(hit: np.ndarray) -> int:
    """Pixels in the biggest group of touching pixels."""
    labels, n = ndimage.label(hit, TOUCHING)
    return int(np.bincount(labels.ravel())[1:].max()) if n else 0


@dataclass(frozen=True)
class Rule:
    """What counts as a storm in a model."""
    name: str           # refc or ref10c
    limit: float        # dBZ
    pixels: int = 4     # touching 3 km squares


COMPOSITE = Rule("refc", 40)            # the spec's definition
COLD = Rule("ref10c", 35)               # Kain et al. 2013: 35 dBZ at -10 C


@dataclass
class Found:
    time: datetime | None = None        # None = no storm in the hours looked at
    at_start: bool = False              # already there at the first hour looked at
    missing: list[str] = field(default_factory=list)    # hours the archive didn't have


def model_first(data: ModelData, model: Model, run: datetime, start: datetime, end: datetime, rule: Rule,
                box_km: float, narrow: bool = True) -> Found:
    """The first storm in the box between start and end (whole hours) in one run."""
    inside = data.window.inside(box_km)
    out = Found()

    def storm(valid: datetime, name: str = rule.name) -> bool:
        return largest((data.field(model, run, valid, name) >= rule.limit) & inside) >= rule.pixels

    def look(valid: datetime) -> bool | None:
        try:
            return storm(valid)
        except NotThere:
            out.missing.append(f"{valid:%H}Z")
            return None

    end = min(end, run + model.length(run) * HOUR)
    first = max(start, run + HOUR)
    seen: dict[datetime, bool | None] = {}
    t = first
    while t <= end:
        for u in (t, t + HOUR):
            if u <= end and u not in seen:
                seen[u] = look(u)
                if not seen[u]:
                    break
        if seen[t] and (t == end or seen[t + HOUR]):
            break
        t += HOUR
    else:
        return out
    out.at_start = t == first
    out.time = t
    if out.at_start:
        return out
    if rule.name == "refc" and model.quarter and narrow:
        try:
            for _ in range(3):
                if not storm(out.time - QUARTER):
                    break
                out.time -= QUARTER
            return out
        except NotThere:
            pass
    out.time = t - timedelta(minutes=30)
    return out


def rotation_first(data: ModelData, model: Model, run: datetime, start: datetime, end: datetime, box_km: float,
                   limit: float = UH_LIMIT) -> datetime | None:
    """End of the first hour with strong rotation (2 to 5 km updraft helicity, highest in the hour) in the box."""
    inside = data.window.inside(box_km)
    t = max(start, run + HOUR)
    while t <= min(end, run + model.length(run) * HOUR):
        try:
            if (data.field(model, run, t, "uh")[inside] >= limit).any():
                return t
        except NotThere:
            pass
        t += HOUR
    return None


def cap_break(data: ModelData, model: Model, run: datetime, start: datetime, end: datetime, box_km: float) -> datetime | None:
    """First hour with box-average CIN weaker than -25 J/kg and CAPE above 500 J/kg (lowest 90 mb)."""
    inside = data.window.inside(box_km)
    t = max(start, run + HOUR)
    while t <= min(end, run + model.length(run) * HOUR):
        try:
            if data.field(model, run, t, "cape")[inside].mean() > CAP_CAPE \
                    and data.field(model, run, t, "cin")[inside].mean() > CAP_CIN:
                return t
        except NotThere:
            pass
        t += HOUR
    return None


# ---- radar ----
RADAR_DBZ, RADAR_KM2 = 35.0, 36.0


def radar_storm(radar: Radar, when: datetime, box_km: float) -> bool:
    part = radar.at(when)
    if (part[_middle(part, box_km / radar.keep_km)] <= -900).mean() > 0.2:
        raise NotThere("the radar mosaic doesn't cover the box")
    hit = part[_middle(part, box_km / radar.keep_km)] >= RADAR_DBZ
    return largest(hit) * radar.window.pixel_km2 >= RADAR_KM2


def _middle(part: np.ndarray, share: float) -> tuple[slice, slice]:
    cut = [round(n * (1 - share) / 2) for n in part.shape]
    return slice(cut[0], part.shape[0] - cut[0]), slice(cut[1], part.shape[1] - cut[1])


def radar_first(radar: Radar, start: datetime, end: datetime, box_km: float) -> Found:
    """The first time a storm is in the box and still there 15 minutes later."""
    out = Found()
    before: datetime | None = None
    t = start
    while t <= end + QUARTER:
        try:
            now = radar_storm(radar, t, box_km)
        except NotThere:
            out.missing.append(f"{t:%H:%M}Z")
            now = None
        if now and before:
            out.time, out.at_start = before, before == start
            return out
        if now is False:
            before = None
        elif now and t <= end:
            before = t
        t += QUARTER
    return out
