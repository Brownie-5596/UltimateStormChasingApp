"""What the storm did, from free public sources, once you're home and online.

- NWS Damage Assessment Toolkit: the surveyed tornado path and its EF rating.
- Iowa Environmental Mesonet (IEM): the text of each warning you were in, for the storm's position and motion
  (the "TIME...MOT...LOC" line), storm reports, and warning areas when the export has none of its own.
Surveys can take days to be entered, so make the recap again later to pick one up.
"""

from __future__ import annotations

import json
import math
import re
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from urllib.parse import urlencode

from chasemedia.casekit import IEM, Fetcher
from chasemedia.chase import parse_time

from .export import Chase, Fix, Report, Warned, compute_inside, miles_between, utc

DAT = ("https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/DamageViewer/FeatureServer/1/query")
SURVEY_MILES = 25.0  # surveyed tornadoes further than this from your route are left out
REPORT_MILES = 10.0  # the app's own default for "reports near your route"
MAX_EVENTS = 12


@dataclass
class Survey:
    """A surveyed tornado path."""

    rating: str
    path: list[tuple[float, float]]  # (lat, lon)
    start: datetime | None
    end: datetime | None
    miles: float | None = None
    max_wind: int | None = None
    width_yards: float | None = None


@dataclass
class StormPoint:
    """Where the N W S put the storm in a warning message, and which way it was going."""

    time: datetime
    lat: float
    lon: float
    toward: float  # degrees it moves toward
    mph: float
    key: str = ""


@dataclass
class StormData:
    surveys: list[Survey] = field(default_factory=list)
    storm: list[StormPoint] = field(default_factory=list)
    reports: list[Report] = field(default_factory=list)
    warnings: list[Warned] = field(default_factory=list)
    survey_checked: datetime | None = None  # None: couldn't check, or didn't try


# --------------------------------------------------------------------------------------------
# Reading what the servers send
# --------------------------------------------------------------------------------------------


def _epoch(v) -> datetime | None:
    return datetime.fromtimestamp(v / 1000, tz=timezone.utc) if isinstance(v, (int, float)) and v > 0 else None


def parse_surveys(geojson: dict) -> list[Survey]:
    out = []
    for f in geojson.get("features") or []:
        g, p = f.get("geometry") or {}, f.get("properties") or {}
        parts = {"LineString": [g.get("coordinates")], "MultiLineString": g.get("coordinates")}.get(g.get("type")) or []
        path = [(c[1], c[0]) for part in parts for c in part or []]
        if len(path) < 2:
            continue
        wind = p.get("maxwind")
        out.append(Survey(str(p.get("efscale") or "").strip() or "Tornado", path, _epoch(p.get("starttime")), _epoch(p.get("endtime")),
                          p.get("length") or None, int(wind) if wind and wind > 0 else None, p.get("width") or None))
    out.sort(key=lambda s: s.start or datetime.max.replace(tzinfo=timezone.utc))
    return out


_MOT = re.compile(r"TIME\.\.\.MOT\.\.\.LOC\s+(\d{4})Z\s+(\d{1,3})DEG\s+(\d{1,3})KT\s+((?:\d{4,5}\s+)+)")


def parse_motion(text: str, valid: datetime, key: str = "") -> list[StormPoint]:
    """Storm positions in a warning's text. Lines of storms (several positions) are skipped: they aren't one storm."""
    out = []
    for m in _MOT.finditer(text + "\n"):
        nums = m[4].split()
        if len(nums) != 2:
            continue
        lat, lon = int(nums[0]) / 100, int(nums[1]) / 100
        if lon < 50:  # some offices drop the leading 1 of longitudes past 100 W
            lon += 100
        t = utc(valid).replace(hour=int(m[1][:2]), minute=int(m[1][2:]), second=0, microsecond=0)
        t += timedelta(days=round((utc(valid) - t).total_seconds() / 86400))
        out.append(StormPoint(t, lat, -lon, (int(m[2]) + 180) % 360, int(m[3]) * 1.150779, key))
    return out


_LSR_CATEGORY = (("tornado", "tornado"), ("funnel", "funnelCloud"), ("wall cloud", "wallCloud"), ("hail", "hail"), ("wnd gst", "windGust"),
                 ("wnd dmg", "windDamage"), ("flash flood", "flashFlood"), ("snow", "snow"), ("blizzard", "snow"), ("freezing rain", "snow"),
                 ("ice storm", "snow"), ("flood", "flood"))


def parse_lsrs(geojson: dict) -> list[Report]:
    out = []
    for f in geojson.get("features") or []:
        p = f.get("properties") or {}
        try:
            lon, lat = f["geometry"]["coordinates"][:2]
            t = parse_time(p["valid"])
        except (KeyError, TypeError, ValueError):
            continue
        text = str(p.get("typetext") or "").lower()
        cat = next((c for w, c in _LSR_CATEGORY if w in text), "other")
        out.append(Report(t, lat, lon, cat, text.replace("tstm wnd", "thunderstorm wind").replace("gst", "gust").replace("dmg", "damage"),
                          p.get("magf"), (p.get("unit") or "").lower(), p.get("city") or "", p.get("county") or "", p.get("state") or "", "nwsLSR"))
    return out


def parse_polygons(geojson: dict) -> list[Warned]:
    out = []
    for f in geojson.get("features") or []:
        p, g = f.get("properties") or {}, f.get("geometry") or {}
        try:
            start, end = parse_time(p["polygon_begin"]), parse_time(p["polygon_end"])
            key = f"K{p['wfo']}.{p['phenomena']}.{p['significance']}.{int(p['eventid']):04d}"
        except (KeyError, TypeError, ValueError):
            continue
        polys = {"Polygon": [g.get("coordinates")], "MultiPolygon": g.get("coordinates")}.get(g.get("type")) or []
        rings = [([(c[1], c[0]) for c in poly[0]], [[(c[1], c[0]) for c in h] for h in poly[1:]]) for poly in polys if poly]
        out.append(Warned(key, str(p.get("ps") or "Warning"), start, end, None, rings, str(p.get("wfo") or ""), p.get("tornadotag") or "",
                          p.get("hailtag"), int(p["windtag"]) if p.get("windtag") else None, p.get("damagetag") or "",
                          bool(p.get("is_pds")), bool(p.get("is_emergency"))))
    return out


# --------------------------------------------------------------------------------------------
# Asking the servers
# --------------------------------------------------------------------------------------------


def _json(fetch: Fetcher, url: str) -> dict | None:
    text = fetch.text(url)
    try:
        data = json.loads(text) if text else None
    except ValueError:
        return None
    return data if isinstance(data, dict) and "error" not in data else None


def _thin(points: list[tuple[float, float]], n: int = 300) -> list[tuple[float, float]]:
    step = max(1, len(points) // n)
    return points[::step] + points[-1:]


def _route_miles(route: list[tuple[float, float]], lat: float, lon: float) -> float:
    return min((miles_between(a, b, lat, lon) for a, b in route), default=math.inf)


def rough_box(points: list[tuple[float, float]]) -> tuple[float, float, float, float]:
    """west, south, east, north, padded and rounded out to half degrees (no exact position leaves the PC)."""
    lats, lons = [p[0] for p in points], [p[1] for p in points]
    down, up = (lambda v: math.floor(v * 2 - 1) / 2), (lambda v: math.ceil(v * 2 + 1) / 2)
    return down(min(lons)), down(min(lats)), up(max(lons)), up(max(lats))


def download(chase: Chase, fetch: Fetcher | None = None) -> StormData:
    out = StormData()
    route = _thin(chase.path_points)
    if not route:
        return out
    fetch = fetch or Fetcher()
    w, s, e, n = rough_box(route)
    a, b = utc(chase.start), utc(chase.end)

    q = {"where": f"stormdate >= DATE '{a - timedelta(days=1):%Y-%m-%d}' AND stormdate <= DATE '{b + timedelta(days=1):%Y-%m-%d}'",
         "geometry": f"{w},{s},{e},{n}", "geometryType": "esriGeometryEnvelope", "inSR": 4326, "outSR": 4326, "outFields": "*", "f": "geojson"}
    data = _json(fetch, f"{DAT}?{urlencode(q)}")
    if data is not None:
        out.survey_checked = datetime.now(timezone.utc)
        out.surveys = [x for x in parse_surveys(data) if x.start and a - timedelta(hours=1) <= x.start <= b
                       and min(_route_miles(route, *p) for p in _thin(x.path, 20)) <= SURVEY_MILES]

    span = f"sts={a:%Y-%m-%dT%H:%MZ}&ets={b:%Y-%m-%dT%H:%MZ}"
    if not chase.warnings:
        data = _json(fetch, f"{IEM}/geojson/sbw.py?{span}")
        out.warnings = [x for x in parse_polygons(data or {}) if x.event.endswith("Warning") and any(
            w <= lon <= e and s <= lat <= n for outer, _ in x.rings for lat, lon in outer)]
    data = _json(fetch, f"{IEM}/geojson/lsr.php?sts={a:%Y%m%d%H%M}&ets={b:%Y%m%d%H%M}&west={w}&south={s}&east={e}&north={n}")
    for r in parse_lsrs(data or {}):
        if w <= r.lon <= e and s <= r.lat <= n and _route_miles(route, r.lat, r.lon) <= REPORT_MILES:
            out.reports.append(r)

    inside = chase.inside or compute_inside(chase.points, out.warnings)
    storms = [k for k in dict.fromkeys(i.key for i in sorted(inside, key=lambda i: i.event != "Tornado Warning"))
              if re.fullmatch(r"K[A-Z]{3}\.(TO|SV)\.W\.\d{4}", k)][:MAX_EVENTS]
    for key in storms:
        office, ph, sig, etn = key.split(".")
        data = _json(fetch, f"{IEM}/json/vtec_event.py?wfo={office}&year={a.year}&phenomena={ph}&significance={sig}&etn={int(etn)}")
        for part in [(data or {}).get("report")] + list((data or {}).get("svs") or []):
            if isinstance(part, dict) and part.get("text"):
                try:
                    out.storm += parse_motion(part["text"], parse_time(part.get("valid") or a), key)
                except ValueError:
                    continue
    out.storm = _unique(out.storm)
    return out


def _unique(points: list[StormPoint]) -> list[StormPoint]:
    return sorted({(p.key, p.time): p for p in points}.values(), key=lambda p: p.time)


def merge_reports(mine: list[Report], more: list[Report]) -> list[Report]:
    """The export's reports plus late ones, without counting the same report twice."""
    out = list(mine)
    for r in more:
        same = any(r.category == m.category and abs((r.time - m.time).total_seconds()) <= 120
                   and miles_between(r.lat, r.lon, m.lat, m.lon) <= 1.5 for m in out)
        if not same:
            out.append(r)
    return sorted(out, key=lambda r: r.time)


def storm_tracks(points: list[StormPoint], max_mph: float = 80) -> list[list[StormPoint]]:
    """Joins storm positions into tracks: the next position belongs to a track if a storm could have moved there."""
    tracks: list[list[StormPoint]] = []
    for p in sorted(points, key=lambda p: p.time):
        best = None
        for t in tracks:
            last = t[-1]
            hours = (p.time - last.time).total_seconds() / 3600
            miles = miles_between(last.lat, last.lon, p.lat, p.lon)
            if last.key == p.key or (hours <= 0.75 and miles <= max(6, max_mph * hours)):
                if best is None or miles < best[0]:
                    best = (miles, t)
        if best:
            if p.time > best[1][-1].time:
                best[1].append(p)
        else:
            tracks.append([p])
    return [t for t in tracks if len(t) > 1]


# --------------------------------------------------------------------------------------------
# Closest approach
# --------------------------------------------------------------------------------------------


@dataclass
class Approach:
    miles: float
    time: datetime
    surveyed: bool  # True: from the surveyed path; False: from a storm report's position (rougher)


def _here(chase: Chase, t: datetime) -> Fix | None:
    p, _ = chase.track.position(t, max_gap_s=300, max_outside_s=60)
    return p


def closest_tornado(chase: Chase, surveys: list[Survey], reports: list[Report]) -> Approach | None:
    """How near you were to a tornado while it was happening (not how near your route ever came to its path).

    The surveyed path is used when there is one, moving along it evenly from its start time to its end time.
    Otherwise the position and time of tornado reports.
    """
    best: Approach | None = None
    for s in surveys:
        if not s.start:
            continue
        secs = max(0.0, ((s.end or s.start) - s.start).total_seconds())
        legs = [miles_between(*a, *b) for a, b in zip(s.path, s.path[1:])]
        total = sum(legs) or 1e-9
        steps = max(1, int(secs // 5))
        for i in range(steps + 1):
            t = s.start + timedelta(seconds=secs * i / steps)
            here = _here(chase, t)
            if here is None:
                continue
            left = total * i / steps
            for (a, b), leg in zip(zip(s.path, s.path[1:]), legs):
                if left <= leg or (a, b) == (s.path[-2], s.path[-1]):
                    f = min(1.0, left / leg) if leg else 0.0
                    d = miles_between(here.lat, here.lon, a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)
                    if best is None or d < best.miles:
                        best = Approach(d, t, True)
                    break
                left -= leg
    if best:
        return best
    for r in reports:
        if r.category == "tornado" and (here := _here(chase, r.time)):
            d = miles_between(here.lat, here.lon, r.lat, r.lon)
            if best is None or d < best.miles:
                best = Approach(d, r.time, False)
    return best


def from_file(path) -> StormData:
    """The same information from a saved file (used for the sample chase, which no server knows about)."""
    data = json.loads(path.read_text(encoding="utf-8"))
    out = StormData(surveys=parse_surveys(data.get("survey") or {}), reports=parse_lsrs(data.get("reports") or {}))
    for m in data.get("messages") or []:
        out.storm += parse_motion(m["text"], parse_time(m["valid"]), m.get("key", ""))
    out.storm = _unique(out.storm)
    if "survey" in data:
        out.survey_checked = datetime.now(timezone.utc)
    return out
