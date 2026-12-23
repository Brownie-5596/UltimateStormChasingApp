"""Reading the app's chase export, with everything the recap and the HUD need.

The app writes (see ExportKit.swift and ChaseExporter.swift):
- chase-<date>-<title>.json   {"format": "ultimate-chase-export", "track": [...], "marks": [...],
                               "extras": {"chaselog": {...}}}. Speeds are meters per second, times are UTC.
- chase-season-<year>.json    {"format": "ultimate-chase-season", "totals": {...}, "chases": [chase exports]}
- the same chase as .gpx and .csv tables. The JSON has everything, so it's used whenever it's there. A GPX on its
  own still works: route and marks only.
"""

from __future__ import annotations

import bisect
import json
import math
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path

from chasemedia.chase import Mark, Point, Track, distance_km, parse_time, read_gpx, zone

MPS_TO_MPH = 2.236936
KM_TO_MILES = 0.621371192
CHASE_FORMAT = "ultimate-chase-export"
SEASON_FORMAT = "ultimate-chase-season"
MODULE = "chaselog"

# The same rules the app uses for "warnings you were inside" (Warnings.swift).
MAX_GAP_S = 15 * 60
LAST_SEEN_GRACE_S = 3 * 60


class ExportError(SystemExit):
    """Something's wrong with the file; the message is meant for a person."""


def miles_between(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    return distance_km(lat1, lon1, lat2, lon2) * KM_TO_MILES


@dataclass
class Fix(Point):
    """One GPS point: speed in mph and course in degrees, None when the GPS didn't know."""

    mph: float | None = None
    course: float | None = None


@dataclass
class Warned:
    """One version of a warning: an area and when it counted."""

    key: str
    event: str
    start: datetime
    end: datetime | None
    last_seen: datetime | None
    rings: list[tuple[list[tuple[float, float]], list[list[tuple[float, float]]]]]  # (outer, holes) of (lat, lon)
    office: str = ""
    detection: str = ""
    hail: float | None = None
    wind: int | None = None
    damage: str = ""
    pds: bool = False
    emergency: bool = False
    from_zones: bool = False

    def contains(self, lat: float, lon: float) -> bool:
        return any(_in_ring(outer, lat, lon) and not any(_in_ring(h, lat, lon) for h in holes) for outer, holes in self.rings)


@dataclass
class Inside:
    """A warning you were in, and for how long."""

    key: str
    event: str
    first: datetime
    last: datetime
    seconds: float
    detection: str = ""
    pds: bool = False
    emergency: bool = False

    @property
    def minutes(self) -> int:
        return int(self.seconds / 60 + 0.5)


@dataclass
class Report:
    time: datetime
    lat: float
    lon: float
    category: str
    text: str
    magnitude: float | None = None
    unit: str = ""
    place: str = ""
    county: str = ""
    state: str = ""
    source: str = ""

    @property
    def hail_inches(self) -> float | None:
        if self.category == "hail" and self.magnitude and (self.unit or "inch").lower().startswith(("in", '"')):
            return self.magnitude
        return None


@dataclass
class Chase:
    title: str
    start: datetime
    end: datetime
    tz: str
    points: list[Fix]
    marks: list[Mark] = field(default_factory=list)
    warnings: list[Warned] = field(default_factory=list)
    inside: list[Inside] = field(default_factory=list)
    reports: list[Report] = field(default_factory=list)
    kestrel: list[dict] = field(default_factory=list)
    journal: dict = field(default_factory=dict)
    entries: list[tuple[datetime, str]] = field(default_factory=list)
    photos: dict[str, dict] = field(default_factory=dict)  # app photo file name -> {time, caption}
    recoveries: list[dict] = field(default_factory=list)
    tags: list[str] = field(default_factory=list)
    tornadoes: int = 0
    hail: float | None = None
    miles: float = 0.0
    hours: float = 0.0
    states: list[str] = field(default_factory=list)
    route: list[tuple[float, float]] = field(default_factory=list)
    sample: bool = False
    id: str = ""
    path: Path | None = None
    has_log: bool = False  # the file carried the app's chase log, not just a track

    def __post_init__(self) -> None:
        self.points.sort(key=lambda p: p.time)
        self.track = Track(self.points)

    def local(self, t: datetime) -> datetime:
        return t.astimezone(zone(self.tz))

    @property
    def warned_seconds(self) -> float:
        """Time inside at least one warning. Overlapping warnings count once, so this can be less than the app's total."""
        whole = sum(i.seconds for i in self.inside)
        if len(self.inside) < 2 or len(self.points) < 2 or not self.warnings:
            return whole
        windows = warning_windows(self.warnings)
        at = [any(a <= p.time <= b and w.contains(p.lat, p.lon) for w, a, b in windows) for p in self.points]
        total = 0.0
        for i in range(len(at) - 1):
            dt = (self.points[i + 1].time - self.points[i].time).total_seconds()
            if 0 < dt <= MAX_GAP_S:
                total += dt * (at[i] + at[i + 1]) / 2
        return min(total, whole) or whole

    @property
    def winter(self) -> bool:
        words = " ".join(self.tags).lower() + " " + " ".join(i.event for i in self.inside).lower()
        return any(w in words for w in ("winter", "blizzard", "snow", "ice storm", "wind chill", "extreme cold"))

    @property
    def path_points(self) -> list[tuple[float, float]]:
        """The route as (lat, lon): the GPS track, or the thinned route the app keeps when old track days are gone."""
        return [(p.lat, p.lon) for p in self.points] if len(self.points) > 1 else list(self.route)


def _in_ring(ring: list[tuple[float, float]], lat: float, lon: float) -> bool:
    inside = False
    j = len(ring) - 1
    for i in range(len(ring)):
        yi, xi = ring[i]
        yj, xj = ring[j]
        if (yi > lat) != (yj > lat) and lon < (xj - xi) * (lat - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


# --------------------------------------------------------------------------------------------
# Warnings you were inside (same method as the app, so a GPX-only chase gets the same answer)
# --------------------------------------------------------------------------------------------


def warning_windows(warnings: list[Warned]) -> list[tuple[Warned, datetime, datetime]]:
    """When each version counts: from its start until the next version, its own end, or shortly after it was last seen."""
    by_key: dict[str, list[Warned]] = {}
    for w in warnings:
        by_key.setdefault(w.key, []).append(w)
    out = []
    for versions in by_key.values():
        versions.sort(key=lambda w: w.start)
        seen = [w.last_seen for w in versions if w.last_seen]
        for i, w in enumerate(versions):
            ends = [max(seen) + timedelta(seconds=LAST_SEEN_GRACE_S)] if seen else []
            if w.end:
                ends.append(w.end)
            if i + 1 < len(versions):
                ends.append(versions[i + 1].start)
            if w.rings and ends and min(ends) > w.start:
                out.append((w, w.start, min(ends)))
    out.sort(key=lambda x: x[1])
    return out


def compute_inside(points: list[Fix], warnings: list[Warned]) -> list[Inside]:
    windows = warning_windows(warnings)
    at = [{w.key: w for w, a, b in windows if a <= p.time <= b and w.contains(p.lat, p.lon)} for p in points]
    found: dict[str, Inside] = {}
    for i, here in enumerate(at):
        for key, w in here.items():
            f = found.setdefault(key, Inside(key, w.event, points[i].time, points[i].time, 0.0))
            f.last = points[i].time
            if _rank(w.detection) > _rank(f.detection):
                f.detection = w.detection
            f.pds |= w.pds
            f.emergency |= w.emergency
    for i in range(len(points) - 1):
        dt = (points[i + 1].time - points[i].time).total_seconds()
        if 0 < dt <= MAX_GAP_S:
            for key in at[i].keys() | at[i + 1].keys():
                found[key].seconds += dt if key in at[i] and key in at[i + 1] else dt / 2
    return sorted(found.values(), key=lambda f: f.first)


def _rank(detection: str) -> int:
    return {"": 0, "POSSIBLE": 1, "RADAR INDICATED": 2, "OBSERVED": 3, "RADAR CONFIRMED": 3}.get(detection.upper(), 0)


# --------------------------------------------------------------------------------------------
# JSON
# --------------------------------------------------------------------------------------------


def when(d: dict, key: str) -> datetime | None:
    v = d.get(key)
    try:
        return None if v in (None, "") else parse_time(v)
    except ValueError:
        return None


def _num(v) -> float | None:
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) else None


def _dicts(v) -> list[dict]:
    return [x for x in v if isinstance(x, dict)] if isinstance(v, list) else []


def _ring(points) -> list[tuple[float, float]]:
    return [(p["lat"], p["lon"]) for p in _dicts(points) if _num(p.get("lat")) is not None and _num(p.get("lon")) is not None]


def _warned(d: dict) -> Warned | None:
    start = when(d, "validFrom")
    if start is None:
        return None
    shape = d.get("shape") if isinstance(d.get("shape"), dict) else {}
    rings = [(_ring(p.get("outer")), [_ring(h) for h in p.get("holes") or []]) for p in _dicts(shape.get("polygons"))]
    wind = _num(d.get("maxWindMPH"))
    return Warned(str(d.get("key", "")), str(d.get("event", "Warning")), start, when(d, "validTo"), when(d, "lastSeen"),
                  [r for r in rings if len(r[0]) >= 3], d.get("office") or "", d.get("tornadoDetection") or "",
                  _num(d.get("maxHailInches")), int(wind) if wind is not None else None, d.get("damageTag") or "",
                  bool(d.get("pds")), bool(d.get("emergency")), bool(d.get("fromZones")))


def _report(d: dict) -> Report | None:
    t, lat, lon = when(d, "time"), _num(d.get("lat")), _num(d.get("lon"))
    if t is None or lat is None or lon is None:
        return None
    return Report(t, lat, lon, str(d.get("category", "other")), str(d.get("typeText", "")), _num(d.get("magnitude")), d.get("unit") or "",
                  d.get("place") or "", d.get("county") or "", d.get("state") or "", d.get("source") or "")


def _fix(d: dict) -> Fix | None:
    t, lat, lon = when(d, "time"), _num(d.get("lat")), _num(d.get("lon"))
    if t is None or lat is None or lon is None:
        return None
    speed = _num(d.get("speed"))
    return Fix(t, lat, lon, _num(d.get("altitude")), None if speed is None or speed < 0 else speed * MPS_TO_MPH, _num(d.get("course")))


def track_miles(points: list[Fix]) -> float:
    return sum(miles_between(a.lat, a.lon, b.lat, b.lon) for a, b in zip(points, points[1:]))


def chase_from_json(data: dict, path: Path | None = None, default_tz: str = "America/Chicago") -> Chase:
    start, end = when(data, "start"), when(data, "end")
    extras = data.get("extras") if isinstance(data.get("extras"), dict) else {}
    log = extras.get(MODULE) if isinstance(extras.get(MODULE), dict) else {}
    rec = log.get("chase") if isinstance(log.get("chase"), dict) else {}
    summary = log.get("summary") if isinstance(log.get("summary"), dict) else {}
    points = [f for f in map(_fix, _dicts(data.get("track"))) if f]
    if start is None or end is None:
        if not points:
            raise ExportError(f"{path or 'This export'} has no start time and no GPS track, so there's nothing to show.")
        start, end = start or min(p.time for p in points), end or max(p.time for p in points)
    marks = [Mark(t, _num(d.get("lat")), _num(d.get("lon")), _num(d.get("heading")), d.get("label") or "", d.get("note") or "")
             for d in _dicts(data.get("marks")) if (t := when(d, "time"))]
    c = Chase(
        title=str(data.get("title") or "Chase"), start=start, end=end, tz=log.get("timeZone") or rec.get("timeZoneID") or default_tz,
        points=points, marks=sorted(marks, key=lambda m: m.time), path=path, id=str(rec.get("id") or ""), has_log=bool(log),
        warnings=[w for w in map(_warned, _dicts(rec.get("warnings"))) if w],
        reports=[r for r in map(_report, _dicts(rec.get("reports"))) if r],
        kestrel=sorted(({**k, "time": t} for k in _dicts(rec.get("kestrel")) if (t := when(k, "time"))), key=lambda k: k["time"]),
        journal=rec.get("journal") if isinstance(rec.get("journal"), dict) else {},
        entries=sorted((t, str(e.get("text", ""))) for e in _dicts(rec.get("journalEntries")) if (t := when(e, "time"))),
        photos={str(p.get("fileName")): p for p in _dicts(rec.get("photos"))},
        recoveries=_dicts(log.get("recoveries")), tags=[str(t) for t in rec.get("tags") or []],
        tornadoes=int(rec.get("tornadoCount") or 0), hail=_num(rec.get("largestHailInches")),
        states=[str(s) for s in summary.get("states") or []], route=_ring(summary.get("route")),
        sample="SAMPLE" in str(data.get("app", "")).upper(),
    )
    miles, hours = _num(summary.get("miles")), _num(summary.get("hours"))
    c.miles = miles if miles is not None else track_miles(c.points)
    c.hours = hours if hours is not None else (end - start).total_seconds() / 3600
    if "warningsInside" in summary:
        for d in _dicts(summary["warningsInside"]):
            a, b = when(d, "firstInside"), when(d, "lastInside")
            if a and b:
                c.inside.append(Inside(str(d.get("key", "")), str(d.get("event", "Warning")), a, b, _num(d.get("seconds")) or 0.0,
                                       d.get("tornadoDetection") or "", bool(d.get("pds")), bool(d.get("emergency"))))
    else:
        c.inside = compute_inside(c.points, c.warnings)
    return c


def _gpx_motion(path: Path) -> dict[datetime, tuple[float | None, float | None]]:
    """The speed (as mph) and course the app writes in each track point's <extensions>, by time."""
    out = {}
    for el in ET.parse(path).iter():
        if not el.tag.endswith("trkpt"):
            continue
        got = {child.tag.rsplit("}", 1)[-1]: child.text for child in el.iter()}
        try:
            t = parse_time(got["time"])
            speed, course = (float(got[k]) if got.get(k) else None for k in ("speed", "course"))
        except (KeyError, TypeError, ValueError):
            continue
        out[t] = (None if speed is None or speed < 0 else speed * MPS_TO_MPH, None if course is None or course < 0 else course)
    return out


def chase_from_gpx(path: Path, default_tz: str = "America/Chicago") -> Chase:
    pts, marks = read_gpx(path)
    motion = _gpx_motion(path)
    points = [Fix(p.time, p.lat, p.lon, p.ele, *motion.get(p.time, (None, None))) for p in pts]
    if not points:
        raise ExportError(f"{path.name} has no GPS track in it.")
    points.sort(key=lambda p: p.time)
    title = path.stem.split("-", 4)[-1].replace("-", " ").capitalize() if path.stem.startswith("chase-") else path.stem
    for m in marks:  # the app writes <type>mark</type> and puts the label in the name
        if m.label == "mark":
            m.label, m.note = m.note, ""
    c = Chase(title, points[0].time, points[-1].time, default_tz, points, sorted(marks, key=lambda m: m.time), path=path)
    c.miles, c.hours = track_miles(points), (c.end - c.start).total_seconds() / 3600
    return c


# --------------------------------------------------------------------------------------------
# Finding the files
# --------------------------------------------------------------------------------------------


@dataclass
class Season:
    year: int
    chases: list[Chase]
    totals: dict
    sample: bool = False
    path: Path | None = None


def _load_json(path: Path) -> dict | None:
    try:
        data = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as e:
        raise ExportError(f"Could not read {path}: {e}")
    return data if isinstance(data, dict) else None


def load(paths: list[Path], default_tz: str = "America/Chicago") -> Chase | Season:
    """The chase (or season) in these files and folders. Several chases together make a season."""
    files: list[Path] = []
    for p in paths:
        if p.is_dir():
            files += sorted(f for f in p.iterdir() if f.suffix.lower() in (".json", ".gpx"))
        elif p.is_file():
            files.append(p)
        else:
            raise ExportError(f"Not found: {p}")
    chases: list[Chase] = []
    used: set[str] = set()
    for f in (f for f in files if f.suffix.lower() == ".json"):
        data = _load_json(f)
        fmt = data.get("format") if data else None
        if fmt == SEASON_FORMAT:
            return season_from_json(data, f, default_tz)
        if fmt == CHASE_FORMAT:
            chases.append(chase_from_json(data, f, default_tz))
            used.add(f.stem)
        elif len(files) == 1:
            raise ExportError(f"{f.name} isn't a chase export from the app. In the app: Chase tab, Log & season, open the chase, "
                              "scroll down to Export, and send the .json file here.")
    for f in (f for f in files if f.suffix.lower() == ".gpx"):
        if f.stem in used:
            continue
        twin = f.with_suffix(".json")  # dropped only the .gpx, but the full export is right next to it
        data = _load_json(twin) if twin.is_file() else None
        if data and data.get("format") == CHASE_FORMAT:
            chases.append(chase_from_json(data, twin, default_tz))
        else:
            chases.append(chase_from_gpx(f, default_tz))
    unique = {(c.id or c.title, c.start): c for c in chases}
    chases = sorted(unique.values(), key=lambda c: c.start)
    if not chases:
        raise ExportError("No chase export found. It's the chase-....json file the app makes (Chase tab, Log & season, "
                          "open the chase, Export).")
    if len(chases) == 1:
        return chases[0]
    return Season(chases[-1].local(chases[-1].start).year, chases, add_up(chases), any(c.sample for c in chases), chases[0].path)


def season_from_json(data: dict, path: Path | None = None, default_tz: str = "America/Chicago") -> Season:
    chases = [chase_from_json(d, path, default_tz) for d in _dicts(data.get("chases"))]
    if not chases:
        raise ExportError(f"{path.name if path else 'The season file'} has no chases in it.")
    chases.sort(key=lambda c: c.start)
    totals = add_up(chases)
    totals.update({k: v for k, v in (data.get("totals") or {}).items() if v is not None and k != "warningMinutes"})
    return Season(int(data.get("year") or chases[-1].start.year), chases, totals, any(c.sample for c in chases), path)


def add_up(chases: list[Chase]) -> dict:
    """Season totals, with the same names the app uses."""
    hail = [c.hail for c in chases if c.hail]
    states: list[str] = []
    for c in chases:
        states += [s for s in c.states if s not in states]
    inside = [i for c in chases for i in c.inside]
    return {
        "chases": len(chases), "miles": sum(c.miles for c in chases), "hours": sum(c.hours for c in chases),
        "tornadoes": sum(c.tornadoes for c in chases), "largestHailInches": max(hail) if hail else None,
        "warningsInside": len(inside), "tornadoWarningsInside": sum(i.event == "Tornado Warning" for i in inside),
        "warningMinutes": round(sum(c.warned_seconds for c in chases) / 60), "states": states, "marks": sum(len(c.marks) for c in chases),
        "recoveries": sum(len(c.recoveries) for c in chases),
    }


def nearest_index(points: list[Fix], t: datetime) -> int:
    """Index of the last point at or before ``t`` (-1 if none)."""
    return bisect.bisect_right([p.time for p in points], t) - 1


def utc(t: datetime) -> datetime:
    return t.astimezone(timezone.utc)
