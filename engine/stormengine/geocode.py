"""Finds where a post is talking about, offline, from the Census town and county lists in stormengine/data.

Understands "3 mi SW of Larimore", "near Fremont, NE", "in Cass County", "Grand Forks". When a name exists in several
states it picks the one in the state written next to it, else in the source's area, else nearest the source's area
or the owner, else in the home states. Falls back to the source's own area ("near Omaha, NE") when nothing is named.
"""
from __future__ import annotations

import csv
import re
from dataclasses import dataclass, field
from pathlib import Path

from .models import Place
from .util import miles_between, offset_point

DATA_DIR = Path(__file__).resolve().parent / "data"

STATE_NAMES = {
    "ND": "north dakota", "SD": "south dakota", "NE": "nebraska", "MN": "minnesota", "IA": "iowa", "KS": "kansas",
    "MO": "missouri", "WI": "wisconsin", "MT": "montana", "WY": "wyoming", "CO": "colorado",
}
STATE_BY_NAME = {v: k for k, v in STATE_NAMES.items()}
STATE_ALIASES = {"nebr": "NE", "neb": "NE", "minn": "MN", "kan": "KS", "kans": "KS", "wis": "WI", "wisc": "WI",
                 "mont": "MT", "wyo": "WY", "colo": "CO", "n.d": "ND", "s.d": "SD", "n dak": "ND", "s dak": "SD"}

DIRECTIONS = {
    "n": 0, "north": 0, "nne": 22.5, "north northeast": 22.5, "ne": 45, "northeast": 45, "ene": 67.5,
    "east northeast": 67.5, "e": 90, "east": 90, "ese": 112.5, "east southeast": 112.5, "se": 135, "southeast": 135,
    "sse": 157.5, "south southeast": 157.5, "s": 180, "south": 180, "ssw": 202.5, "south southwest": 202.5,
    "sw": 225, "southwest": 225, "wsw": 247.5, "west southwest": 247.5, "w": 270, "west": 270, "wnw": 292.5,
    "west northwest": 292.5, "nw": 315, "northwest": 315, "nnw": 337.5, "north northwest": 337.5,
}
DIR_ABBR = {0: "N", 22.5: "NNE", 45: "NE", 67.5: "ENE", 90: "E", 112.5: "ESE", 135: "SE", 157.5: "SSE", 180: "S",
            202.5: "SSW", 225: "SW", 247.5: "WSW", 270: "W", 292.5: "WNW", 315: "NW", 337.5: "NNW"}
_DIR_RE = "|".join(sorted((re.escape(d).replace(r"\ ", r"[\s-]*") for d in DIRECTIONS), key=len, reverse=True))
OFFSET_BEFORE = re.compile(
    rf"(?<![\w\-.])(\d+(?:\.\d+)?)\s*(?:mi\b\.?|miles?\b|m\b)?\s*({_DIR_RE})\.?\s*(?:of\s+)?(?:the\s+(?:town|city)\s+of\s+)?$",
    re.IGNORECASE)
CONTEXT_BEFORE = re.compile(
    r"\b(in|near|of|at|outside|by|around|from|into|to|towards?|between|west|east|north|south|city of|town of)"
    r"\s*$", re.IGNORECASE)
_STATE_ALT = "|".join(sorted([*STATE_NAMES, *(re.escape(n) for n in STATE_NAMES.values()),
                              *(re.escape(a) for a in STATE_ALIASES)], key=len, reverse=True))
STATE_AFTER = re.compile(rf"^\s*,?\s*({_STATE_ALT})\.?(?![A-Za-z])", re.IGNORECASE)

STATE_FULL = re.compile(r"\b(?:" + "|".join(STATE_BY_NAME) + r")\b", re.IGNORECASE)

# Town names that are also ordinary words: only accepted with "in/near/of…", a state, or "3 mi N of" next to them.
COMMON = set("""
wall winner center centre mission hope power alliance union liberty friend plain plains story cash ideal bliss welcome
victory harmony comfort energy garden lake river valley grove park green spring springs summit ridge prairie dale forest
rock stone hill hills storm hail rain wind snow thunder cloud sunshine rainbow lightning tornado frost ice fog mist dawn
sunrise sunset early late north south east west central upper lower new old little big long high low white black red
blue brown gray grey golden silver plenty police fire sheriff county city road highway interstate street avenue main
star sun moon day may june july august march sunday monday tuesday wednesday thursday friday saturday christmas
canton chance climax colony crystal deer dodge eagle elk fairfax fountain freedom glen globe gold hazard home island
jet junction lone loyal manhattan midway modern mound oasis paradise peace pilot pioneer plaza pleasant point
reserve rescue rose royal ruby sale scotland security shelter sheridan stanton strong success superior table temple
trail triumph truth unity utility verona view vista waterloo wolf worthing york zenith college airport alert brandon
buffalo cannon clear cottonwood crown echo empire fairview fertile gibbon goodwin happy kingston leeds lucky marble
nora optimist orient page portland rush salem sanborn shell silent spirit sterling stockholm sublime tribune
trenton troy unity wakefield wells wheaton white bird grant gordon howard lyons wayne clay ord hartington beaver
outlook advisory warning statement discussion forecast report update emergency weather national service radar
""".split())


def norm_token(t: str) -> str:
    t = t.lower().replace("’", "").replace("'", "").replace(".", "")
    return {"st": "saint", "ste": "sainte", "ft": "fort", "mt": "mount"}.get(t, t)


def norm_name(name: str) -> str:
    return " ".join(norm_token(t) for t in re.split(r"[\s\-]+", name.strip()) if t)


@dataclass(frozen=True)
class Town:
    name: str
    state: str
    county: str
    fips: str
    lat: float
    lon: float
    kind: str
    land: float
    common: bool = False


@dataclass(frozen=True)
class County:
    name: str
    state: str
    fips: str
    lat: float
    lon: float


@dataclass
class GeoHint:
    """What the engine knows before reading the text: the source's area and the owner's position."""
    states: list[str] = field(default_factory=list)
    center: tuple[float, float] | None = None
    radius_miles: float = 150
    area_place: Place | None = None   # used when the text names no place


@dataclass
class _Mention:
    rank: float
    start: int
    place: Place


TOKEN = re.compile(r"[A-Za-z][A-Za-z'’.]*(?:-[A-Za-z][A-Za-z'’.]*)*")


class Gazetteer:
    def __init__(self, data_dir: Path = DATA_DIR, home_states: list[str] | None = None):
        self.home_states = [s.upper() for s in (home_states or ["ND", "SD", "NE", "MN", "IA", "KS"])]
        self.towns: dict[str, list[Town]] = {}
        self.counties: dict[str, list[County]] = {}
        self.all_towns: list[Town] = []
        self.county_index: dict[str, County] = {}
        with open(data_dir / "places.csv", encoding="utf-8") as f:
            for r in csv.DictReader(f):
                t = Town(r["name"], r["state"], r["county"], r["fips"], float(r["lat"]), float(r["lon"]), r["kind"],
                         float(r["land_sqmi"] or 0), r.get("common") == "1")
                self.all_towns.append(t)
                self.towns.setdefault(norm_name(t.name), []).append(t)
        with open(data_dir / "counties.csv", encoding="utf-8") as f:
            for r in csv.DictReader(f):
                c = County(r["county"], r["state"], r["fips"], float(r["lat"]), float(r["lon"]))
                self.counties.setdefault(norm_name(c.name), []).append(c)
                self.county_index[c.fips] = c
        self.max_words = max(len(k.split()) for k in [*self.towns, *self.counties])

    # ---- direct lookups (config "near: Omaha, NE", web page "I'm near …") ----

    def town(self, text: str) -> Town | None:
        """'Omaha, NE' / 'Larimore ND' / 'Grand Forks' → the best town."""
        text = text.strip()
        m = re.match(rf"^(.*?)[\s,]+({_STATE_ALT})\.?$", text, re.IGNORECASE)
        name, state = (m.group(1), _state_code(m.group(2))) if m else (text, None)
        found = self.towns.get(norm_name(name), [])
        if state:
            found = [t for t in found if t.state == state]
        if not found:
            return None
        return self._pick(found, GeoHint(states=[state] if state else []))  # type: ignore[return-value]

    def county(self, text: str) -> County | None:
        """'Douglas, NE' / 'Cass County ND' → the county."""
        text = re.sub(r"(?i)\s+(county|co\.?)\b", "", text.strip())
        m = re.match(rf"^(.*?)[\s,]+({_STATE_ALT})\.?$", text, re.IGNORECASE)
        name, state = (m.group(1), _state_code(m.group(2))) if m else (text, None)
        found = self.counties.get(norm_name(name), [])
        if state:
            found = [c for c in found if c.state == state]
        if not found:
            return None
        return self._pick(found, GeoHint(states=[state] if state else []))  # type: ignore[return-value]

    def county_by_fips(self, fips: str) -> County | None:
        return self.county_index.get(fips)

    def nearest_town(self, lat: float, lon: float, min_land: float = 0.4) -> tuple[Town, float] | None:
        best: tuple[Town, float] | None = None
        for t in self.all_towns:
            if t.land < min_land:
                continue
            d = miles_between(lat, lon, t.lat, t.lon)
            if best is None or d < best[1]:
                best = (t, d)
        return best

    # ---- reading free text ----

    def locate(self, text: str, hint: GeoHint | None = None) -> Place | None:
        hint = hint or GeoHint()
        mentions = self._mentions(text or "", hint)
        if mentions:
            best = max(mentions, key=lambda m: (m.rank, -m.start))
            return best.place
        area = hint.area_place
        if area and area.state:       # "Iowa DOT closing I-35" from an Omaha station isn't about Omaha
            named = {STATE_BY_NAME[m.group(0).lower()] for m in STATE_FULL.finditer(text or "")}
            if named and area.state not in named:
                return None
        return area

    def _mentions(self, text: str, hint: GeoHint) -> list[_Mention]:
        letters = [c for c in text if c.isalpha()]
        all_caps = bool(letters) and sum(c.isupper() for c in letters) / len(letters) > 0.7
        toks = [(m.group(0), m.start(), m.end()) for m in TOKEN.finditer(text)]
        norms = [norm_token(t[0]) for t in toks]
        out: list[_Mention] = []
        used: set[int] = set()

        # Counties first: "<name> County" / "<name> Co."
        for i, n in enumerate(norms):
            if n not in ("county", "co", "cnty") or i == 0:
                continue
            if n == "co" and toks[i][0] == "CO" and not all_caps:  # Colorado, not "Co."
                continue
            for size in range(min(self.max_words, i), 0, -1):
                key = " ".join(norms[i - size:i])
                found = self.counties.get(key)
                if not found:
                    continue
                after = text[toks[i][2]:toks[i][2] + 20]
                st = _state_after(after)
                cands = [c for c in found if c.state == st] if st else found
                c = self._pick(cands or found, hint)
                if c is None or not (st in self.home_states and c.state == st) and not self._plausible(c.lat, c.lon, hint):
                    break
                out.append(_Mention(1.5 if not st else 2.5, toks[i - size][1],
                                    Place(name=f"{c.name} County, {c.state}", lat=c.lat, lon=c.lon,
                                          precision="county", county=c.name, county_fips=c.fips, state=c.state)))
                used.update(range(i - size, i + 1))
                break

        # Towns: longest name first at each position.
        i = 0
        while i < len(toks):
            if i in used:
                i += 1
                continue
            matched = False
            for size in range(min(self.max_words, len(toks) - i), 0, -1):
                span = range(i, i + size)
                if any(j in used for j in span):
                    continue
                key = " ".join(norms[i:i + size])
                found = self.towns.get(key)
                if not found:
                    continue
                first, last = toks[i][0], toks[i + size - 1][0]
                if not all_caps and not (first[0].isupper() and last[0].isupper()):
                    continue
                start, end = toks[i][1], toks[i + size - 1][2]
                if end < len(text) and re.match(r"\s+(county|co\b)", text[end:end + 8], re.IGNORECASE):
                    continue  # it's a county name, handled above
                before = text[max(0, start - 60):start]
                after = text[end:end + 24]
                st = _state_after(after)
                offset = OFFSET_BEFORE.search(before)
                context = bool(CONTEXT_BEFORE.search(before[-20:]))
                if size == 1 and not (st or offset or context):
                    if key in COMMON or all(t.common for t in found):
                        continue
                    if all_caps and max(t.land for t in found) < 5:
                        continue
                cands = [t for t in found if t.state == st] if st else found
                if not cands:
                    continue
                town = self._pick(cands, hint)
                # Far from the source's area only counts when the post itself names one of the home states.
                if town is None or st not in self.home_states and not self._plausible(town.lat, town.lon, hint):
                    continue
                rank = 1.0 + (1.0 if context else 0) + (1.5 if st else 0)
                place = Place(name=f"{town.name}, {town.state}", lat=town.lat, lon=town.lon, precision="town",
                              town=town.name, county=town.county or None, county_fips=town.fips or None,
                              state=town.state)
                if offset:
                    miles = float(offset.group(1))
                    deg = DIRECTIONS.get(re.sub(r"[\s-]+", " ", offset.group(2).lower()).strip())
                    if deg is not None and 0 < miles <= 60:
                        lat, lon = offset_point(town.lat, town.lon, miles, deg)
                        place = Place(name=f"{miles:g} mi {DIR_ABBR[deg]} of {town.name}, {town.state}", lat=lat,
                                      lon=lon, precision="offset", town=town.name, county=town.county or None,
                                      county_fips=town.fips or None, state=town.state)
                        rank = 4.0
                out.append(_Mention(rank, start, place))
                used.update(span)
                i += size
                matched = True
                break
            if not matched:
                i += 1
        return out

    def _pick(self, cands: list, hint: GeoHint):
        if not cands:
            return None
        if len(cands) == 1:
            return cands[0]
        pool = cands
        if hint.states:
            in_hint = [c for c in pool if c.state in hint.states]
            pool = in_hint or pool
        if hint.center and len(pool) > 1:
            lat, lon = hint.center
            return min(pool, key=lambda c: miles_between(lat, lon, c.lat, c.lon))
        home = [c for c in pool if c.state in self.home_states]
        pool = home or pool
        return max(pool, key=lambda c: (getattr(c, "kind", "town") == "town", getattr(c, "land", 0)))

    @staticmethod
    def _plausible(lat: float, lon: float, hint: GeoHint) -> bool:
        if not hint.center:
            return True
        return miles_between(hint.center[0], hint.center[1], lat, lon) <= max(120.0, hint.radius_miles * 2)


def _state_code(text: str) -> str | None:
    t = text.lower().strip().rstrip(".")
    if t.upper() in STATE_NAMES:
        return t.upper()
    return STATE_BY_NAME.get(t) or STATE_ALIASES.get(t)


def _state_after(after: str) -> str | None:
    m = STATE_AFTER.match(after)
    if not m:
        return None
    raw = m.group(1)
    # "Fremont NE of town" is a direction, not Nebraska: only trust bare 2-letter codes in capitals.
    if len(raw) == 2 and raw != raw.upper():
        return None
    return _state_code(raw)
