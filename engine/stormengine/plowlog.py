"""When was a road last plowed? States only publish where their plows are right now, so this remembers it.

- `parse_*`: each state's answer -> {truck: [Fix, ...]};
- `Roads`: the state highways cut into pieces of about a mile, from the winter road reports, kept on disk;
- `Roads.passes`: which pieces a truck drove over between two positions. When in doubt it says none: the owner picks
  roads in a snowstorm by this, so a missed pass is much better than one that didn't happen;
- `PlowLog`: the last pass per piece and direction for 72 hours, and the times nothing was being recorded.

A pass means a plow truck drove there. It doesn't prove the blade was down: no state says that.
"""
from __future__ import annotations

import logging
import math
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, NamedTuple

from .util import bearing_degrees, iso, miles_between, parse_iso, read_json, write_json_atomic

log = logging.getLogger("engine.plows")

KEEP = 72 * 3600            # seconds a pass is kept
GAP = 20 * 60               # not recorded for longer than this = a gap
FRESH = 30 * 60             # a truck that moved this lately counts as working (the lists run up to 20 minutes behind)
MAX_STEP = 15 * 60          # positions further apart in time aren't connected
MIN_MOVE = 0.15             # miles
NO_ROUTE = "?"              # the state names routes, and this truck isn't on one
DETOUR_COLORS = {"#4287f5", "#0000ff"}   # hidden detour lines on the 511 sites


class Fix(NamedTuple):
    t: float | None         # unix seconds; None = the state gave no time
    lat: float
    lon: float
    route: str | None = None        # None = the state doesn't name routes
    heading: float | None = None    # degrees
    speed: float | None = None      # mph


class BadAnswer(Exception):
    """The answer isn't what this feed normally looks like."""


# ---- small helpers ----
def _num(x: Any) -> float | None:
    try:
        v = float(x)
    except (TypeError, ValueError):
        return None
    return v if math.isfinite(v) else None


def _millis(x: Any) -> float | None:
    v = _num(x)
    return v / 1000 if v else None


def _spot(lat: Any, lon: Any) -> tuple[float, float] | None:
    la, lo = _num(lat), _num(lon)
    return (la, lo) if la is not None and lo is not None and 25 < la < 60 and -130 < lo < -60 else None


def _list(data: Any, key: str) -> list[dict[str, Any]]:
    if not isinstance(data, dict) or not isinstance(data.get(key), list):
        raise BadAnswer
    return [f for f in data[key] if isinstance(f, dict)]


_ROUTE = re.compile(r"(I|US|ND|NE|N|IA|KS|K|MN)[ -]*(\d+)([A-Z]?)(?: (BUSINESS|BYPASS|ALTERNATE|SPUR|LINK))?", re.I)


def route_name(text: Any, state: str) -> str | None:
    """One spelling per route: "I 29" -> "I-29", "K-96" -> "KS 96". Anything else (streets, ramps) stays as it is."""
    s = re.sub(r"\s+", " ", str(text or "")).strip()
    m = _ROUTE.fullmatch(s)
    if not m:
        return s or None
    kind = m[1].upper()
    kind = "I-" if kind == "I" else "US " if kind == "US" else f"{state} "
    return f"{kind}{m[2]}{m[3].upper()}{' ' + m[4].capitalize() if m[4] else ''}"


# ---- trucks ----
Trucks = dict[str, list[Fix]]


def parse_nd(data: Any) -> Trucks:
    out: Trucks = {}
    for f in _list(data, "features"):
        p = f.get("properties") or {}
        c = (f.get("geometry") or {}).get("coordinates") or [None, None]
        at, when = _spot(c[1], c[0]), parse_iso(p.get("messageTime"))   # UTC; messageTimeTS is 6 hours off
        if at and when and p.get("vehicleId"):
            out.setdefault(str(p["vehicleId"]), []).append(
                Fix(when.timestamp(), *at, None, _num(p.get("heading")), _num(p.get("lastSpeed"))))
    return out


def parse_mn(data: Any) -> Trucks:
    out: Trucks = {}
    for f in _list(data, "features"):
        p = f.get("properties") or {}
        name = p.get("vehicleName") or p.get("id")
        if not name:
            continue
        rows = [(p.get("latitude"), p.get("longitude"), p.get("timestamp"), p.get("routeDesignator"))]
        for s in p.get("statuses") or []:
            c = s.get("coordinates") or [None, None]
            rows.append((c[1], c[0], s.get("timestamp"), s.get("routeDesignator")))
        for lat, lon, t, route in rows:
            at, when = _spot(lat, lon), _millis(t)
            if at and when:
                out.setdefault(str(name), []).append(Fix(when, *at, route_name(route, "MN") or NO_ROUTE))
    return out


def _ia_route(text: Any) -> str:
    return route_name(re.sub(r" [NSEW]$", "", str(text or "").strip()), "IA") or NO_ROUTE


def parse_ia(data: Any) -> Trucks:
    out: Trucks = {}
    for f in _list(data, "features"):
        a = f.get("attributes") or {}
        at, when = _spot(a.get("YPOSITION"), a.get("XPOSITION")), _millis(a.get("MODIFIEDDT"))   # LOGDT is 6 h off
        if at and when and a.get("LABEL"):
            out.setdefault(str(a["LABEL"]), []).append(
                Fix(when, *at, _ia_route(a.get("ROUTE_NAME")), _num(a.get("HEADING")), _num(a.get("VELOCITY"))))
    return out


def parse_ia_photos(data: Any) -> Trucks:
    """The past hour's dash camera photos, to fill in the hour before the engine started."""
    out: Trucks = {}
    for f in _list(data, "features"):
        a = f.get("attributes") or {}
        at, when = _spot(a.get("PHOTO_LATITUDE"), a.get("PHOTO_LONGITUDE")), _millis(a.get("PHOTO_FILEDATE"))
        if at and when and a.get("PHOTO_ANUMBER"):
            out.setdefault(str(a["PHOTO_ANUMBER"]), []).append(
                Fix(when, *at, _ia_route(a.get("ROUTE_NAME")), _num(a.get("PHOTO_BEARING")), _num(a.get("PHOTO_SPEED"))))
    return out


def map_features(data: Any) -> list[dict[str, Any]]:
    try:
        return _list(data["data"]["mapFeaturesQuery"], "mapFeatures")
    except (KeyError, TypeError):
        raise BadAnswer from None


def parse_511(data: Any, state: str) -> Trucks:
    """Nebraska and Kansas: "US 75: Plow Truck - 22079", one position each."""
    out: Trucks = {}
    for m in map_features(data):
        if m.get("__typename") != "Plow" or not m.get("uri"):
            continue
        title, when = str(m.get("title") or ""), _millis((m.get("lastUpdated") or {}).get("timestamp"))
        for f in m.get("features") or []:
            c = (f.get("geometry") or {}).get("coordinates") or [None, None]
            if at := _spot(c[1], c[0]):
                route = route_name(title.split(":")[0], state) if ":" in title else None
                out[str(m["uri"])] = [Fix(when, *at, route or NO_ROUTE)]
                break
    return out


# ---- road lines ----
Line = list[list[float]]    # [[lon, lat], ...]


def decode_polyline(text: str) -> Line:
    """Google's encoded line, but with the longitude first."""
    out, vals, cur, shift, acc = [], [0, 0], 0, 0, 0
    for ch in text:
        b = ord(ch) - 63
        acc |= (b & 31) << shift
        shift += 5
        if b < 32:
            vals[cur] += ~(acc >> 1) if acc & 1 else acc >> 1
            if cur:
                out.append([vals[0] / 1e5, vals[1] / 1e5])
            cur, shift, acc = 1 - cur, 0, 0
    return out


def _lines(geometry: Any) -> list[Line]:
    g = geometry or {}
    c = g.get("coordinates") or []
    raw = g.get("paths") or ([c] if g.get("type") == "LineString" else c if g.get("type") == "MultiLineString" else [])
    out = []
    for part in raw:
        pts = decode_polyline(part) if isinstance(part, str) else part
        pts = [[p[0], p[1]] for p in pts if len(p) >= 2 and _spot(p[1], p[0])]
        if len(pts) > 1:
            out.append(pts)
    return out


def road_lines(state: str, data: Any) -> list[tuple[str, Line]]:
    """(route, line) for every state highway in a state's winter road report."""
    rows: list[tuple[Any, Any]] = []
    if state == "ND":
        rows = [((f.get("properties") or {}).get("HwyDesc"), f.get("geometry")) for f in _list(data, "features")]
    elif state == "MN":
        for f in _list(data, "features"):
            p = f.get("properties") or {}
            if "winterDriving" in str(p.get("description")) or str(p.get("id")).startswith("MNSEG"):
                rows.append((p.get("route"), f.get("geometry")))
    elif state == "IA":
        rows = [((f.get("attributes") or {}).get("ROUTE_NAME"), f.get("geometry")) for f in _list(data, "features")]
    else:
        for m in map_features(data):
            title = str(m.get("title") or "")
            for f in m.get("features") or []:
                if ":" in title and str((f.get("properties") or {}).get("strokeColor")).lower() not in DETOUR_COLORS:
                    rows.append((title.split(":")[0], f.get("geometry")))
    return [(r, ln) for name, g in rows if (r := route_name(name, state)) for ln in _lines(g)]


def _xy(lat0: float, lon0: float):
    """Flat miles around a point; plenty exact within 20 miles."""
    kx, ky = 69.17 * math.cos(math.radians(lat0)), 69.05
    return lambda lon, lat: ((lon - lon0) * kx, (lat - lat0) * ky)


def _to_segment(p, a, b) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    n = dx * dx + dy * dy
    u = max(0.0, min(1.0, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / n)) if n else 0.0
    return math.hypot(p[0] - a[0] - u * dx, p[1] - a[1] - u * dy)


def simplify(line: Line, tolerance: float = 0.01) -> Line:
    """Fewer points, never more than `tolerance` miles off."""
    to = _xy(line[0][1], line[0][0])
    pts = [to(*p) for p in line]
    keep, todo = {0, len(line) - 1}, [(0, len(line) - 1)]
    while todo:
        i, j = todo.pop()
        far, k = max(((_to_segment(pts[n], pts[i], pts[j]), n) for n in range(i + 1, j)), default=(0.0, 0))
        if far > tolerance:
            keep.add(k)
            todo += [(i, k), (k, j)]
    return [line[n] for n in sorted(keep)]


def cut(line: Line, miles: float = 1.0) -> list[Line]:
    """Equal pieces of about `miles`."""
    steps = [miles_between(a[1], a[0], b[1], b[0]) for a, b in zip(line, line[1:])]
    size = sum(steps) / max(1, round(sum(steps) / miles))
    out, piece, room = [], [line[0]], size
    for a, b, step in zip(line, line[1:], steps):
        done = 0.0
        while step - done > room + 1e-6:
            done += room
            u = done / step
            mid = [a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u]
            out.append(piece + [mid])
            piece, room = [mid], size
        piece.append(b)
        room -= step - done
    # The last bit is only a rounding leftover when it has no length.
    if miles_between(piece[0][1], piece[0][0], piece[-1][1], piece[-1][0]) > 0.01 or not out:
        out.append(piece)
    return [[[round(x, 5), round(y, 5)] for x, y in p] for p in out]


def _middle(line: Line) -> tuple[float, float]:
    """(lon, lat) halfway along."""
    halves = cut(line, sum(miles_between(a[1], a[0], b[1], b[0]) for a, b in zip(line, line[1:])) / 2 or 1)
    return tuple(halves[0][-1])  # type: ignore[return-value]


class Piece:
    __slots__ = ("route", "line", "mid", "key")

    def __init__(self, route: str, line: Line):
        self.route, self.line, self.mid = route, line, _middle(line)
        self.key = f"{route}|{self.mid[0]:.4f},{self.mid[1]:.4f}"

    def nearest(self, lat: float, lon: float) -> tuple[float, float]:
        """(miles to the road, the road's bearing there)."""
        to = _xy(lat, lon)
        pts = [to(*p) for p in self.line]
        d, i = min((_to_segment((0, 0), a, b), i) for i, (a, b) in enumerate(zip(pts, pts[1:])))
        return d, math.degrees(math.atan2(pts[i + 1][0] - pts[i][0], pts[i + 1][1] - pts[i][1])) % 360


class Roads:
    CELL = 0.05     # degrees

    def __init__(self) -> None:
        self.pieces: dict[str, Piece] = {}
        self.grid: dict[tuple[int, int], list[Piece]] = {}
        self.by_route: dict[str, list[Piece]] = {}

    def _put(self, p: Piece) -> None:
        if p.key in self.pieces:
            return
        self.pieces[p.key] = p
        self.by_route.setdefault(p.route, []).append(p)
        xs, ys = [c[0] for c in p.line], [c[1] for c in p.line]
        for x in range(math.floor(min(xs) / self.CELL), math.floor(max(xs) / self.CELL) + 1):
            for y in range(math.floor(min(ys) / self.CELL), math.floor(max(ys) / self.CELL) + 1):
                self.grid.setdefault((x, y), []).append(p)

    def add(self, lines: list[tuple[str, Line]]) -> None:
        """Pieces we already have stay as they are, so passes keep fitting them after a refresh. The second line of a
        divided highway (within 0.2 mi) isn't added: one piece carries both directions."""
        for route, line in lines:
            for part in cut(simplify(line)):
                p = Piece(route, part)
                if not all(self.near(lat, lon, 0.2, route) for lon, lat in (part[0], p.mid, part[-1])):
                    self._put(p)

    def near(self, lat: float, lon: float, miles: float, route: str | None = None) -> list[tuple[float, float, Piece]]:
        """(distance, bearing, piece), nearest first."""
        dy = miles / 69
        dx = dy / math.cos(math.radians(lat))
        found = {p.key: p for x in range(math.floor((lon - dx) / self.CELL), math.floor((lon + dx) / self.CELL) + 1)
                 for y in range(math.floor((lat - dy) / self.CELL), math.floor((lat + dy) / self.CELL) + 1)
                 for p in self.grid.get((x, y), ()) if route in (None, p.route)}
        out = [(*p.nearest(lat, lon), p) for p in found.values()]
        return sorted((o for o in out if o[0] <= miles), key=lambda o: o[0])

    def passes(self, a: Fix, b: Fix) -> list[tuple[Piece, str, int]]:
        """(piece, direction, unix time) for what one truck drove over between two positions in a row."""
        if a.t is None or b.t is None or not 0 < b.t - a.t <= MAX_STEP:
            return []
        dist = miles_between(a.lat, a.lon, b.lat, b.lon)
        speed = dist / (b.t - a.t) * 3600
        if dist < MIN_MOVE or not 3 <= speed <= 80:
            return []
        if speed < 12 and b.t - a.t > 300:
            return []       # time enough to leave the road and come back (seen in real trails)
        named = {f.route for f in (a, b) if f.route}
        if len(named) > 1 or NO_ROUTE in named:
            return []       # it changed roads in between, or isn't on a highway
        if named and not self.pieces:       # no road map for this state: only a short straight bit
            line = [[round(f.lon, 5), round(f.lat, 5)] for f in (a, b)]
            if dist >= 1.5:
                return []
            p = Piece(named.pop(), line)
            return [(p, _side(bearing_degrees(a.lat, a.lon, b.lat, b.lon)), int((a.t + b.t) / 2))]
        reach = 0.15 if named else 0.1
        ends = [self.near(f.lat, f.lon, reach) for f in (a, b)]
        both = {p.route for _, _, p in ends[0]} & {p.route for _, _, p in ends[1]}
        if named:
            both &= named
        if len(both) != 1:
            return []       # off the highway, or two highways it could be on
        route = both.pop()
        for f, spots in zip((a, b), ends):   # crossing the highway isn't driving on it
            road = next(brg for _, brg, p in spots if p.route == route)
            if f.heading is not None and (f.speed or 0) > 5 and not _along(f.heading, road, 45):
                return []
        to = _xy(a.lat, a.lon)
        end = to(b.lon, b.lat)
        d = math.hypot(*end)
        picked = []         # (miles along a-b, miles beside it, piece)
        for p in self.by_route[route]:
            m = to(*p.mid)
            if math.hypot(*m) + math.hypot(m[0] - end[0], m[1] - end[1]) > 1.25 * d + 0.2:
                continue
            u, v = (m[0] * end[0] + m[1] * end[1]) / d, (m[0] * end[1] - m[1] * end[0]) / d
            if 0 <= u <= d:     # never past where it was last seen
                picked.append((u, v, p))
        out = []
        for u, v, p in picked:
            if any(abs(u - u2) < 0.5 and abs(v - v2) > 0.1 for u2, v2, q in picked if q is not p and not _joined(p, q)):
                continue    # the route has two roads side by side here: can't tell which
            (x0, y0), (x1, y1) = to(*p.line[0]), to(*p.line[-1])
            size, ahead = math.hypot(x1 - x0, y1 - y0), ((x1 - x0) * end[0] + (y1 - y0) * end[1]) / d
            if not size or abs(ahead) < 0.35 * size:
                continue    # this bit runs across the way it went: the direction would be a guess
            brg = math.degrees(math.atan2(x1 - x0, y1 - y0)) + (180 if ahead < 0 else 0)
            out.append((p, _side(brg), int(a.t + (b.t - a.t) * u / d)))
        return out

    # ---- disk ----
    def dump(self) -> list[list[Any]]:
        return [[p.route, p.line] for p in self.pieces.values()]

    @classmethod
    def load(cls, rows: Any) -> "Roads":
        r = cls()
        for route, line in rows or []:
            r._put(Piece(route, line))
        return r


def _side(bearing: float) -> str:
    return "NESW"[int((bearing % 360) / 90 + 0.5) % 4]


def _along(a: float, b: float, limit: float) -> bool:
    """Same line, either way."""
    d = abs(a - b) % 180
    return min(d, 180 - d) <= limit


def _joined(p: Piece, q: Piece) -> bool:
    return any(miles_between(a[1], a[0], b[1], b[0]) < 0.02 for a in (p.line[0], p.line[-1]) for b in (q.line[0], q.line[-1]))


class PlowLog:
    """What was recorded, one file per state in data/plows/."""

    def __init__(self, folder: Path, states: list[str]):
        self.folder = folder
        self.states: dict[str, dict[str, Any]] = {}
        for s in states:
            d = read_json(folder / f"log-{s}.json", {})
            d = d if isinstance(d, dict) else {}
            self.states[s] = {"since": d.get("since"), "ok": d.get("ok"), "gaps": d.get("gaps") or [],
                              "trucks": d.get("trucks") or 0, "passes": d.get("passes") or {},
                              "last": {k: Fix(*v) for k, v in (d.get("last") or {}).items()}, "error": None}

    def record(self, state: str, trucks: Trucks, roads: Roads, now: float) -> dict[str, int]:
        """Takes in one good answer. Returns how many trucks were seen, how many moved, and the passes found."""
        st = self.states[state]
        if st["ok"] and now - st["ok"] > KEEP:
            st["since"], st["gaps"] = None, []
        elif st["ok"] and now - st["ok"] > GAP:
            st["gaps"].append([int(st["ok"]), int(now)])
        st["since"] = st["since"] or int(now)
        st["ok"], st["error"] = int(now), None
        seen = moved = found = 0
        for name, fixes in trucks.items():
            last = st["last"].get(name)
            for f in sorted((f if f.t else f._replace(t=now) for f in fixes), key=lambda f: f.t):
                if f.t > now + 300 or f.t < now - KEEP or last and f.t <= last.t:
                    continue
                if last is None:
                    last = f
                    continue
                far = miles_between(last.lat, last.lon, f.lat, f.lon)
                if far < MIN_MOVE and f.t - last.t < MAX_STEP / 3 and far / (f.t - last.t) * 3600 >= 3:
                    continue        # crawling with a position every few seconds: measure from the older one
                for p, side, t in roads.passes(last, f):
                    row = st["passes"].setdefault(p.key, {"r": p.route, "l": p.line, "p": {}})
                    row["p"][side] = max(t, row["p"].get(side, 0))
                    found += 1
                moved += far >= MIN_MOVE and now - f.t < FRESH
                last = f
            if last:
                st["last"][name] = last
                seen += now - last.t < 3600
                moved += (last.speed or 0) >= 5 and now - last.t < FRESH
        st["trucks"] = seen
        self._prune(st, now)
        self.save(state)
        return {"seen": seen, "moved": moved, "passes": found}

    @staticmethod
    def _prune(st: dict[str, Any], now: float) -> None:
        old = now - KEEP
        for row in st["passes"].values():
            row["p"] = {k: t for k, t in row["p"].items() if t >= old}
        st["passes"] = {k: r for k, r in st["passes"].items() if r["p"]}
        st["gaps"] = [g for g in st["gaps"] if g[1] >= old]
        st["last"] = {k: f for k, f in st["last"].items() if f.t >= old}

    def save(self, state: str) -> None:
        d = {k: v for k, v in self.states[state].items() if k != "error"}
        try:
            write_json_atomic(self.folder / f"log-{state}.json", d, compact=True)
        except OSError as e:
            log.warning("Couldn't save the plow log: %s", e)

    def feed(self, now: float, near: tuple[float, float] | None = None, miles: float = 120,
             after: float | None = None) -> dict[str, Any]:
        """The answer of /feeds/plow-log.json (FEED_FORMAT.md)."""
        def z(t: float | None) -> str | None:
            return iso(datetime.fromtimestamp(t, timezone.utc)) if t else None

        old, gaps, pieces = now - KEEP, {}, []
        for s, st in self.states.items():
            g = [x for x in st["gaps"] if x[1] >= old]
            if st["ok"] and now - st["ok"] > GAP:
                g = g + [[st["ok"], now]]       # still going on
            if g:
                gaps[s] = [[z(a), z(b)] for a, b in g]
            for row in st["passes"].values():
                p = {k: t for k, t in row["p"].items() if t >= old}
                if not p or after is not None and max(p.values()) <= after:
                    continue
                if near:
                    mid = row["l"][len(row["l"]) // 2]
                    if abs(mid[1] - near[0]) * 69 > miles + 1 or miles_between(*near, mid[1], mid[0]) > miles:
                        continue
                pieces.append({"s": s, "r": row["r"], "l": row["l"], "p": p})
        return {"generatedAt": z(now), "recordingSince": {s: z(st["since"]) for s, st in self.states.items() if st["since"]},
                "gaps": gaps, "states": {s: {"okAt": z(st["ok"]), "error": st["error"], "trucks": st["trucks"]}
                                         for s, st in self.states.items()}, "pieces": pieces}
