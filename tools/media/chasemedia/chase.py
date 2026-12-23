"""Reading chase exports: times, GPX tracks and marks.

The app's own export (spec 06) is recognized, and each chase is read from one of its files. Otherwise this reads anything reasonable:
- GPX files: track points become the track, waypoints become marks.
- JSON: {"marks": [...], "track": [...]} or a plain list of marks. Each item needs a time and
  may have lat, lon, heading, label and note (several spellings accepted).
- CSV: a header row with a time column, plus any of lat, lon, heading, label, note.
- A folder: the .gpx, .json and .csv files inside it.
"""

from __future__ import annotations

import bisect
import csv
import json
import math
import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

# --------------------------------------------------------------------------------------------
# Times
# --------------------------------------------------------------------------------------------


def zone(name: str | None) -> timezone | ZoneInfo:
    if not name:
        return timezone.utc
    try:
        return ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError):
        raise SystemExit(
            f"Unknown time zone '{name}'. Use a name like America/Chicago. "
            "(On Windows this needs the 'tzdata' package: run setup.bat again.)"
        )


_EXIF_RE = re.compile(r"^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})(\.\d+)?(.*)$")


def parse_time(value, default_tz: str | None = None) -> datetime:
    """Parse a time into an aware datetime.

    Accepts ISO 8601 (with Z or an offset), EXIF style "2025:05:20 18:22:11", Apple's
    "2025-05-20T18:22:11-0500", and Unix seconds/milliseconds. Times without a zone are taken to
    be in ``default_tz`` (UTC if not given).
    """
    if isinstance(value, datetime):
        dt = value
    elif isinstance(value, (int, float)) or (isinstance(value, str) and re.fullmatch(r"\d{9,13}(\.\d+)?", value.strip())):
        v = float(value)
        if v > 1e11:
            v /= 1000.0
        return datetime.fromtimestamp(v, tz=timezone.utc)
    else:
        s = str(value).strip()
        m = _EXIF_RE.match(s)
        if m:
            s = f"{m[1]}-{m[2]}-{m[3]}T{m[4]}:{m[5]}:{m[6]}{m[7] or ''}{m[8].strip()}"
        s = s.replace(" UTC", "Z").replace(" ", "T", 1) if "T" not in s else s
        if s.endswith("Z") or s.endswith("z"):
            s = s[:-1] + "+00:00"
        s = re.sub(r"([+-]\d{2})(\d{2})$", r"\1:\2", s)
        # Python before 3.11 can't take more than 6 fraction digits; trim to be safe.
        s = re.sub(r"(\.\d{6})\d+", r"\1", s)
        try:
            dt = datetime.fromisoformat(s)
        except ValueError:
            raise ValueError(f"can't read the time {value!r}")
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=zone(default_tz))
    return dt


def parse_offset(value: str | float) -> float:
    """Clock offset in seconds from '90', '-30.5', '+0:01:30', '-1:02' (m:ss) or '1:00:00'."""
    if isinstance(value, (int, float)):
        return float(value)
    s = str(value).strip()
    sign = -1.0 if s.startswith("-") else 1.0
    s = s.lstrip("+-")
    parts = s.split(":")
    try:
        nums = [float(p) for p in parts]
    except ValueError:
        raise ValueError(f"can't read the offset {value!r}; use seconds like -30 or h:mm:ss")
    total = 0.0
    for n in nums:
        total = total * 60 + n
    return sign * total


def fmt_local(dt: datetime, tz: str | None) -> str:
    return dt.astimezone(zone(tz)).strftime("%Y-%m-%d %H:%M:%S %Z")


# --------------------------------------------------------------------------------------------
# Geometry
# --------------------------------------------------------------------------------------------


def distance_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371.0088
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(a)))


# --------------------------------------------------------------------------------------------
# Tracks and marks
# --------------------------------------------------------------------------------------------


@dataclass
class Point:
    time: datetime
    lat: float
    lon: float
    ele: float | None = None


@dataclass
class Mark:
    time: datetime
    lat: float | None = None
    lon: float | None = None
    heading: float | None = None
    label: str = ""
    note: str = ""
    source: str = ""


@dataclass
class Track:
    points: list[Point] = field(default_factory=list)

    def __post_init__(self) -> None:
        self.points.sort(key=lambda p: p.time)
        self._ts = [p.time.timestamp() for p in self.points]

    def __len__(self) -> int:
        return len(self.points)

    @property
    def start(self) -> datetime | None:
        return self.points[0].time if self.points else None

    @property
    def end(self) -> datetime | None:
        return self.points[-1].time if self.points else None

    def position(self, t: datetime, max_gap_s: float = 1800, max_outside_s: float = 300) -> tuple[Point | None, str]:
        """Position at time ``t`` by straight-line interpolation between track points.

        Returns (point, how) where how is 'interpolated', 'nearest' (just outside the track) or a
        reason it couldn't be placed.
        """
        if not self.points:
            return None, "no track"
        x = t.timestamp()
        ts = self._ts
        i = bisect.bisect_left(ts, x)
        if i < len(ts) and ts[i] == x:
            return self.points[i], "exact"
        if i == 0:
            gap = ts[0] - x
            return (self.points[0], "nearest") if gap <= max_outside_s else (None, f"{gap / 60:.0f} min before the track starts")
        if i == len(ts):
            gap = x - ts[-1]
            return (self.points[-1], "nearest") if gap <= max_outside_s else (None, f"{gap / 60:.0f} min after the track ends")
        a, b = self.points[i - 1], self.points[i]
        span = ts[i] - ts[i - 1]
        if span > max_gap_s:
            near = a if x - ts[i - 1] <= ts[i] - x else b
            if min(x - ts[i - 1], ts[i] - x) <= max_outside_s:
                return near, "nearest"
            return None, f"in a {span / 60:.0f} min gap in the track"
        f = (x - ts[i - 1]) / span if span > 0 else 0.0
        ele = None
        if a.ele is not None and b.ele is not None:
            ele = a.ele + (b.ele - a.ele) * f
        return Point(t, a.lat + (b.lat - a.lat) * f, a.lon + (b.lon - a.lon) * f, ele), "interpolated"


def _ns(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def read_gpx(path: Path) -> tuple[list[Point], list[Mark]]:
    points: list[Point] = []
    marks: list[Mark] = []
    root = ET.parse(path).getroot()
    for el in root.iter():
        name = _ns(el.tag)
        if name not in ("trkpt", "rtept", "wpt"):
            continue
        try:
            lat, lon = float(el.get("lat")), float(el.get("lon"))
        except (TypeError, ValueError):
            continue
        child = {_ns(c.tag): (c.text or "").strip() for c in el}
        if not child.get("time"):
            continue
        t = parse_time(child["time"])
        ele = float(child["ele"]) if child.get("ele") else None
        if name == "wpt":
            heading = None
            for c in el.iter():
                if _ns(c.tag) in ("course", "heading") and c.text:
                    try:
                        heading = float(c.text)
                    except ValueError:
                        pass
            marks.append(Mark(t, lat, lon, heading, child.get("type") or child.get("sym") or "",
                              " ".join(x for x in (child.get("name"), child.get("desc"), child.get("cmt")) if x), path.name))
        else:
            points.append(Point(t, lat, lon, ele))
    return points, marks


_KEYS = {
    "time": ("time", "timestamp", "date", "datetime", "t", "marked_at", "utc"),
    "lat": ("lat", "latitude"),
    "lon": ("lon", "lng", "long", "longitude"),
    "heading": ("heading", "course", "bearing", "direction"),
    "label": ("label", "type", "tag", "category", "kind"),
    "note": ("note", "notes", "text", "transcript", "comment", "name", "description"),
    "ele": ("ele", "elevation", "alt", "altitude"),
}


def _get(d: dict, what: str):
    lower = {str(k).lower(): v for k, v in d.items()}
    for k in _KEYS[what]:
        if k in lower and lower[k] not in (None, ""):
            return lower[k]
    return None


def _num(v) -> float | None:
    try:
        return None if v is None else float(v)
    except (TypeError, ValueError):
        return None


def _mark_from(d: dict, tz: str | None, source: str) -> Mark | None:
    t = _get(d, "time")
    if t is None:
        return None
    note = _get(d, "note")
    return Mark(parse_time(t, tz), _num(_get(d, "lat")), _num(_get(d, "lon")), _num(_get(d, "heading")),
                str(_get(d, "label") or ""), str(note or ""), source)


def _point_from(d: dict, tz: str | None) -> Point | None:
    t, lat, lon = _get(d, "time"), _num(_get(d, "lat")), _num(_get(d, "lon"))
    if t is None or lat is None or lon is None:
        return None
    return Point(parse_time(t, tz), lat, lon, _num(_get(d, "ele")))


# Folders and files these tools write; never read back as part of a chase export.
OWN_OUTPUTS = {"marks_synced", "soundings", "reports", "radar"}
OWN_FILES = {"geotag_report.csv", "case.json"}


@dataclass
class ChaseExport:
    track: Track
    marks: list[Mark]
    files: list[Path]


# The app writes one chase as a .json (everything), a .gpx (track and marks) and a .csv per table, all with the same name.
_APP_NAME = re.compile(r"(chase-\d{4}-\d{2}-\d{2}.*?)(?:-(track|marks|warnings|reports|costs|kestrel|journal|recoveries|signal))?")
_SEASON_NAME = re.compile(r"chase-season-\d{4}(-chases)?")
_COPY = re.compile(r"\s*\(\d+\)$")  # "name (1)", from downloading or copying a file twice


@dataclass
class _AppChase:
    """One copy of a chase the app exported, and the files to read it from."""

    name: str
    files: list[Path]
    rank: int  # 0: the .json, 1: the .gpx, 2: the tables
    id: str = ""
    exported: str = ""

    def same_as(self, other: "_AppChase") -> bool:
        return self.id == other.id if self.id and other.id else self.name == other.name


def _load_json(f: Path):
    try:
        return json.loads(f.read_text(encoding="utf-8-sig"))
    except (ValueError, OSError) as e:
        raise SystemExit(f"Could not read {f}: {e}")


def _sort_files(files: list[Path]) -> tuple[list[_AppChase], list[Path], list[Path]]:
    """(chases the app exported, its season files, any other files)."""
    chases: list[_AppChase] = []
    seasons: list[Path] = []
    others: list[Path] = []
    tables: dict[tuple[Path, str], list[tuple[Path, str]]] = {}
    for f in files:
        ext, stem = f.suffix.lower(), _COPY.sub("", f.stem)
        data = _load_json(f) if ext == ".json" else None
        fmt = data.get("format") if isinstance(data, dict) else None
        if fmt == "ultimate-chase-season" or (ext != ".json" and _SEASON_NAME.fullmatch(stem)):
            seasons.append(f)
        elif fmt == "ultimate-chase-export":
            log = (data.get("extras") or {}).get("chaselog") or {}
            chases.append(_AppChase(stem, [f], 0, str((log.get("chase") or {}).get("id") or ""), str(data.get("exportedAt") or "")))
        elif ext == ".gpx" and _APP_NAME.fullmatch(stem):
            tables.setdefault((f.parent, stem), []).append((f, "gpx"))
        elif ext == ".csv" and (m := _APP_NAME.fullmatch(stem)) and m[2]:
            tables.setdefault((f.parent, m[1]), []).append((f, m[2]))
        else:
            others.append(f)
    for (_, name), found in tables.items():
        if gpx := [f for f, kind in found if kind == "gpx"]:
            chases.append(_AppChase(name, gpx[:1], 1))
        else:  # the other tables (costs, Kestrel readings, ...) have times in them too, but they aren't marks
            chases.append(_AppChase(name, [f for f, kind in found if kind in ("track", "marks")], 2))
    return chases, seasons, others


def _pick_chase(chases: list[_AppChase]) -> list[Path]:
    """The one best source of the chase. Stops when the files are from different chases."""
    different: list[_AppChase] = []
    # Newest .json first, then .gpx, then tables, so what's kept is the most complete copy.
    for c in sorted(sorted(chases, key=lambda c: c.exported, reverse=True), key=lambda c: c.rank):
        if not any(c.same_as(d) for d in different):
            different.append(c)
    if len(different) > 1:
        names = "\n".join(f"  {d.files[0] if d.files else d.name}" for d in sorted(different, key=lambda d: d.name))
        raise SystemExit(f"These files are from {len(different)} different chases:\n{names}\nUse one chase at a time: its .json file is enough.")
    return different[0].files if different else []


def read_export(paths: list[Path] | Path, tz: str | None = None) -> ChaseExport:
    """Read marks and track from files or folders of a chase export.

    The app's own export holds the same chase several times over (.json, .gpx and tables), so only the best one is read.
    Files from anywhere else are added together.
    """
    if isinstance(paths, Path):
        paths = [paths]
    files: list[Path] = []
    for p in paths:
        if p.is_dir():
            files += sorted(
                f for f in p.rglob("*")
                if f.suffix.lower() in (".gpx", ".json", ".csv") and not (OWN_OUTPUTS & {x.name for x in f.parents})
                and f.name not in OWN_FILES
            )
        elif p.is_file():
            files.append(p)
    files = list({f.resolve(): f for f in files}.values())  # a file dragged along with its folder
    chases, seasons, others = _sort_files(files)
    files = _pick_chase(chases) + others
    if seasons and not files:
        raise SystemExit(f"{seasons[0].name} has a whole season in it. Use the export of one chase: its chase-....json file.")
    points: list[Point] = []
    marks: list[Mark] = []
    for f in files:
        ext = f.suffix.lower()
        try:
            if ext == ".gpx":
                pts, mks = read_gpx(f)
                points += pts
                marks += mks
            elif ext == ".json":
                data = json.loads(f.read_text(encoding="utf-8-sig"))
                items = data if isinstance(data, list) else data.get("marks", []) if isinstance(data, dict) else []
                for d in items:
                    if isinstance(d, dict) and (m := _mark_from(d, tz, f.name)):
                        marks.append(m)
                if isinstance(data, dict):
                    trk = data.get("track") or data.get("points") or []
                    if isinstance(trk, dict):
                        trk = trk.get("points", [])
                    for d in trk:
                        if isinstance(d, dict) and (p := _point_from(d, tz)):
                            points.append(p)
            elif ext == ".csv":
                with open(f, newline="", encoding="utf-8-sig") as fh:
                    rows = list(csv.DictReader(fh))
                is_track = "track" in f.stem.lower() or "gps" in f.stem.lower()
                for d in rows:
                    if is_track:
                        if p := _point_from(d, tz):
                            points.append(p)
                    elif m := _mark_from(d, tz, f.name):
                        marks.append(m)
        except (ValueError, ET.ParseError, json.JSONDecodeError, OSError) as e:
            raise SystemExit(f"Could not read {f}: {e}")
    marks.sort(key=lambda m: m.time)
    return ChaseExport(Track(points), marks, files)


def shift(dt: datetime, seconds: float) -> datetime:
    return dt + timedelta(seconds=seconds)
