"""Road classes, surface classes, confidence and speed defaults. Pure functions (unit-tested).

Surface classes (what the app colors):
  paved · gravel · dirt (graded & drained earth, unimproved) · trail (4WD trail) · minmaint (minimum maintenance /
  seldom-used trail) · unknown
"""
from __future__ import annotations

import re

PAVED, GRAVEL, DIRT, TRAIL, MINMAINT, UNKNOWN = "paved", "gravel", "dirt", "trail", "minmaint", "unknown"
CLASSES = [PAVED, GRAVEL, DIRT, TRAIL, MINMAINT, UNKNOWN]
UNPAVED = {GRAVEL, DIRT, TRAIL, MINMAINT}
ROUGH = {TRAIL, MINMAINT}

HIGH, MEDIUM, LOW = "high", "medium", "low"

# OSM highway values kept as roads (service roads, paths and driveways are left out).
ROAD_HIGHWAYS = {
    "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "living_street", "road",
    "track", "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link",
}
MAJOR = {"motorway", "trunk", "primary", "motorway_link", "trunk_link", "primary_link"}

# Base rank of a road for "who has to stop" at an intersection.
BASE_RANK = {
    "motorway": 9, "trunk": 8, "primary": 7, "secondary": 6, "tertiary": 5, "unclassified": 3, "residential": 3,
    "road": 3, "living_street": 2, "track": 1,
    "motorway_link": 4, "trunk_link": 4, "primary_link": 4, "secondary_link": 4, "tertiary_link": 4,
}

# The lowest zoom each road shows at in the tiles.
MIN_ZOOM = {
    "motorway": 5, "trunk": 5, "primary": 5, "secondary": 6, "tertiary": 8, "motorway_link": 9, "trunk_link": 9,
    "primary_link": 10, "secondary_link": 10, "tertiary_link": 10, "unclassified": 9, "residential": 10,
    "living_street": 12, "road": 10, "track": 11,
}

_OSM_SURFACE = {
    PAVED: {"paved", "asphalt", "concrete", "concrete:plates", "concrete:lanes", "chipseal", "paving_stones", "sett",
            "metal", "wood", "bricks", "cobblestone", "unhewn_cobblestone"},
    GRAVEL: {"gravel", "fine_gravel", "compacted", "pebblestone", "crushed_limestone", "shells", "rock"},
    DIRT: {"dirt", "earth", "ground", "mud", "sand", "grass", "clay", "soil", "grass_paver"},
}


def road_rank(highway: str, surface_class: str) -> int:
    """Higher = more important. Paved beats unpaved on the same class."""
    base = BASE_RANK.get(highway, 2)
    return base * 2 + (1 if surface_class == PAVED else 0)


def min_zoom(highway: str, surface_class: str) -> int:
    z = MIN_ZOOM.get(highway, 11)
    if surface_class in ROUGH:
        z = max(z, 10)
    return z


def osm_surface(tags: dict) -> tuple[str, str, str]:
    """(class, confidence, why) from OSM tags alone."""
    hw = tags.get("highway", "")
    s = (tags.get("surface") or "").strip().lower()
    tt = (tags.get("tracktype") or "").strip().lower()
    smooth = (tags.get("smoothness") or "").strip().lower()
    cfcc = tags.get("tiger:cfcc", "")
    if s:
        first = s.split(";")[0]
        for cls, words in _OSM_SURFACE.items():
            if first in words:
                if cls != PAVED and (tt in ("grade4", "grade5") or smooth in ("very_horrible", "horrible", "impassable")):
                    return (TRAIL if tt == "grade4" else MINMAINT), HIGH, f"OSM surface={first}, {('tracktype=' + tt) if tt else 'smoothness=' + smooth}"
                return cls, HIGH, f"OSM surface={first}"
        if first == "unpaved":
            if hw == "track":
                return _track(tt, MEDIUM, "OSM surface=unpaved, track")
            # Mostly an old bulk tag on the plains: a gravel road in almost every case.
            return GRAVEL, MEDIUM, "OSM surface=unpaved (kind not given; most are gravel)"
    if hw == "track":
        return _track(tt, LOW if not tt else MEDIUM, "OSM track")
    if cfcc.startswith("A5"):
        return TRAIL, MEDIUM, f"Census TIGER class {cfcc} (4WD trail)"
    if hw in ("motorway", "trunk", "primary", "secondary") or hw.endswith("_link"):
        return PAVED, MEDIUM, f"assumed paved ({hw} road)"
    if hw == "tertiary":
        return PAVED, LOW, "assumed paved (tertiary road)"
    return UNKNOWN, LOW, "no surface information"


def _track(tt: str, conf: str, why: str) -> tuple[str, str, str]:
    if tt == "grade1":
        return PAVED, conf, why + " grade1"
    if tt == "grade2":
        return GRAVEL, conf, why + " grade2"
    if tt == "grade3":
        return DIRT, conf, why + " grade3"
    if tt == "grade4":
        return TRAIL, conf, why + " grade4"
    if tt == "grade5":
        return MINMAINT, conf, why + " grade5"
    return TRAIL, LOW, why + " (no grade)"


# State DOT surface codes → our class. Keys are the DOT's value as text.
DOT_SURFACE = {
    "ND": {"Paved": PAVED, "Gravel": GRAVEL, "Graded & Drained": DIRT, "Unimproved": DIRT, "Trail": TRAIL,
           "Seldom Used Trails": MINMAINT},
    "SD": {"1": TRAIL, "2": DIRT, "3": DIRT, "5": GRAVEL, "4": PAVED, "8": PAVED, "9": PAVED},
    "MN": {"Bituminous": PAVED, "Concrete": PAVED, "Aggregate/Gravel": GRAVEL, "Dirt/Unimproved": DIRT},
    "KS": {"UPE": DIRT, "UPG": GRAVEL},
}


def dot_surface(state: str, value) -> str | None:
    if value is None:
        return None
    v = str(value).strip()
    table = DOT_SURFACE.get(state, {})
    if v in table:
        return table[v]
    if state == "IA":
        try:
            n = int(float(v))
        except ValueError:
            return None
        if n == 3:
            return DIRT
        if n == 20:
            return GRAVEL
        if 30 <= n <= 92:
            return PAVED
        return None
    if state == "KS" and v and v not in ("UNP",):
        return PAVED
    return None


# Speed where none is posted (mph), by state and paved / unpaved. None = not looked up yet: the app says
# "unknown — check the state's default".
SPEED_DEFAULTS = {
    # NDCC 39-09-02: 55 on gravel/dirt and on unposted paved county and township roads.
    "ND": {"paved": 55, "unpaved": 55, "law": "NDCC 39-09-02"},
    # Neb. Rev. Stat. 60-6,186: 50 on roads that aren't dustless-surfaced, 55 on dustless-surfaced roads off the
    # state highway system.
    "NE": {"paved": 55, "unpaved": 50, "law": "Neb. Rev. Stat. 60-6,186"},
}


def default_speed(state: str, surface_class: str) -> int | None:
    d = SPEED_DEFAULTS.get(state)
    if not d:
        return None
    return d["paved"] if surface_class == PAVED else d["unpaved"] if surface_class in UNPAVED else None


_MPH = re.compile(r"^\s*(\d+(?:\.\d+)?)\s*(mph)?\s*$", re.I)


def parse_maxspeed(value: str | None) -> int | None:
    """OSM maxspeed → mph ("55 mph" → 55, "88" (km/h) → 55). None for "none", "signals", zones."""
    if not value:
        return None
    v = value.split(";")[0].strip()
    m = _MPH.match(v)
    if not m:
        return None
    n = float(m.group(1))
    if m.group(2):
        return int(round(n))
    return int(round(n / 1.609344 / 5) * 5) if n > 0 else None


def is_seasonal(tags: dict) -> bool:
    if tags.get("seasonal") in ("yes", "winter", "summer") or tags.get("winter_road") == "yes":
        return True
    cond = (tags.get("access:conditional") or tags.get("motor_vehicle:conditional") or "").lower()
    return "no @" in cond and any(m in cond for m in ("nov", "dec", "jan", "feb", "mar", "apr", "winter"))


def access_note(tags: dict) -> str | None:
    a = (tags.get("motor_vehicle") or tags.get("access") or "").lower()
    if a in ("no", "private", "agricultural", "forestry", "permissive", "destination"):
        return a
    return None
