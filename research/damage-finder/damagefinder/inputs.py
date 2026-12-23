"""The two files other tools can hand in: debris signatures (storm watch, spec 25) and damage posts (engine, spec 26).

Both are optional. Formats are in README.md. A missing file is said in the output and never lowers a spot's rank.
"""
from __future__ import annotations

import json
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

from shapely.geometry import shape
from shapely.geometry.base import BaseGeometry

DEBRIS_CONFIDENCE = {"high": 1.0, "medium": 0.7, "low": 0.4}
TRUST = {"official": 1.0, "known": 0.7, "unconfirmed": 0.3}


@dataclass
class Debris:
    geom: BaseGeometry
    time: datetime
    weight: float
    radar: str = ""
    beam_m: float | None = None
    end: datetime | None = None     # areas cover a stretch of time

    def minutes_from(self, t: datetime) -> float:
        """0 while it was being seen, otherwise minutes before the start or after the end."""
        return max((self.time - t).total_seconds(), (t - (self.end or self.time)).total_seconds(), 0) / 60


@dataclass
class DamageEvent:
    lat: float
    lon: float
    time: datetime
    trust: str
    weight: float
    sources: int
    text: str
    precision: str
    links: list = field(default_factory=list)


def _time(s) -> datetime:
    t = datetime.fromisoformat(str(s).replace("Z", "+00:00"))
    if t.tzinfo is None:
        raise ValueError(f"time without a time zone: {s}")
    return t.astimezone(timezone.utc)


def _late(p: dict, as_of) -> bool:
    """Was this written after the moment the list is made for?"""
    return as_of is not None and any(p.get(k) and _time(p[k]) > as_of for k in ("time", "detected", "postedAt"))


def load_debris(path: Path | None, as_of: datetime | None = None) -> tuple[list[Debris], str]:
    """Detections and a sentence for the output. Bad rows are skipped and counted, never guessed."""
    if path is None or not Path(path).exists():
        return [], "No debris file, so debris signatures were not checked. That says nothing about any spot."
    d = json.loads(Path(path).read_text(encoding="utf-8"))
    if d.get("type") != "FeatureCollection":
        raise ValueError(f"{path} is not a GeoJSON FeatureCollection")
    out, bad, late = [], 0, 0
    for f in d["features"]:
        try:
            p = f["properties"]
            if _late(p, as_of):
                late += 1
                continue
            c = p.get("confidence", "low")
            w = DEBRIS_CONFIDENCE[c.lower()] if isinstance(c, str) else min(1.0, max(0.0, float(c)))
            g = shape(f["geometry"])
            if g.is_empty:
                raise ValueError("empty shape")
            out.append(Debris(g, _time(p["time"]), w, str(p.get("radar", "")), p.get("beamHeightM"),
                              _time(p["endTime"]) if p.get("endTime") else None))
        except (KeyError, TypeError, ValueError, AttributeError):
            bad += 1
    note = f"Debris file: {len(out)} possible debris signatures."
    if bad:
        note += f" {bad} rows could not be read."
    if late:
        note += f" {late} came after the cutoff time and were left out."
    return out, note + " No signature never means no tornado."


def load_damage(path: Path | None, as_of: datetime | None = None) -> tuple[list[DamageEvent], str]:
    if path is None or not Path(path).exists():
        return [], "No damage posts file from the engine, so local posts were not checked."
    d = json.loads(Path(path).read_text(encoding="utf-8"))
    if d.get("format") != "ultimate-chase-feed" or d.get("feed") != "damage-events":
        raise ValueError(f"{path} is not a damage-events feed")
    if d.get("version") != 1:
        raise ValueError(f"{path} is version {d.get('version')}; this reads version 1")
    out, bad, surveys, late = [], 0, 0, 0
    for i in d["items"]:
        try:
            if i.get("isSurvey"):
                surveys += 1
                continue
            if _late(i, as_of):
                late += 1
                continue
            t = i["trust"].lower()
            pl = i["place"]
            out.append(DamageEvent(float(pl["lat"]), float(pl["lon"]), _time(i["time"]), t, TRUST[t],
                                   int(i.get("independentSources", 1)), str(i.get("text", "")),
                                   str(pl.get("precision", "town")), [str(x) for x in i.get("links", [])]))
        except (KeyError, TypeError, ValueError, AttributeError):
            bad += 1
    note = f"Damage posts file: {len(out)} events."
    if surveys:
        note += f" {surveys} survey results left out of the ranking."
    if late:
        note += f" {late} came after the cutoff time and were left out."
    if bad:
        note += f" {bad} rows could not be read."
    return out, note
