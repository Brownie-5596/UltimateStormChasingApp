"""Places from an OpenStreetMap extract: gas stations, places to get under cover from hail, sturdy buildings, rest
areas and town names. Pure tag rules (unit-tested) plus the pyosmium reader."""
from __future__ import annotations

import logging
import re
import shutil
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

import osmium
import shapely

log = logging.getLogger("pipeline")

GAS, GARAGE, CARWASH, COVERED, ROOF, STURDY, REST, STORM = ("gas", "garage", "carwash", "covered", "roof", "sturdy", "rest",
                                                            "storm")
PRIVATE = {"no", "private", "permit", "residents", "employees", "agricultural", "forestry", "military"}
MIN_ROOF_M2 = 300
PLACES = {"city", "town", "village", "hamlet"}
FT = 3.28084

FILTER = ["nwr/amenity=fuel,parking,car_wash,hospital,school,college,university,townhall,courthouse,library,"
          "community_centre,police,fire_station,place_of_worship,shelter",
          "nwr/building=roof,school,church,hospital,university,college,civic,public,retail,supermarket",
          "nwr/shop=supermarket,department_store,mall,doityourself,wholesale", "nwr/highway=rest_area,services",
          "n/place=city,town,village,hamlet"]


@dataclass
class Place:
    kind: str
    id: str                 # "n123", "w123", "r123" (OpenStreetMap) or "atp-<chain>-<ref>"
    lon: float
    lat: float
    tags: dict
    area: float = 0.0       # m², 0 for a node
    what: str = ""          # plain words: "School", "Parking garage"
    extra: dict = field(default_factory=dict)


@dataclass
class Town:
    name: str
    lon: float
    lat: float
    size: int               # 3 city, 2 town, 1 village, 0 hamlet


def clearance_ft(tags: dict) -> float | None:
    """Clearance in feet from maxheight tags; None when it isn't tagged as a number (never guessed)."""
    for key in ("maxheight:physical", "maxheight"):
        v = (tags.get(key) or "").strip().lower().replace("′", "'").replace("″", '"').replace("’", "'").replace("”", '"')
        if not v:
            continue
        m = re.fullmatch(r"(\d+)\s*(?:'|ft|feet)\s*(?:(\d+(?:\.\d+)?)\s*(?:\"|''|in|inches)?)?", v)
        if m:
            ft = int(m.group(1)) + float(m.group(2) or 0) / 12
        else:
            m = re.fullmatch(r"(\d+(?:\.\d+)?)\s*(m|ft|feet)?", v)
            if not m:
                continue
            ft = float(m.group(1)) * (1 if m.group(2) in ("ft", "feet") else FT)
        # A number outside this range is a typo or in the wrong unit: treat it as unknown.
        if 5 <= ft <= 30:
            return round(ft, 1)
    return None


def _private(tags: dict) -> bool:
    return (tags.get("access") or "").lower() in PRIVATE or (tags.get("motor_vehicle") or "").lower() in PRIVATE


STURDY_AMENITY = {"hospital": "Hospital", "school": "School", "college": "College", "university": "University",
                  "townhall": "City hall", "courthouse": "Courthouse", "library": "Library",
                  "community_centre": "Community center", "police": "Police station", "fire_station": "Fire station",
                  "place_of_worship": "Church"}
STURDY_SHOP = {"supermarket": "Grocery store", "department_store": "Big store", "mall": "Mall",
               "doityourself": "Home improvement store", "wholesale": "Big store"}
STURDY_BUILDING = {"hospital": "Hospital", "school": "School", "college": "College", "university": "University",
                   "church": "Church", "civic": "Public building", "public": "Public building", "retail": "Store",
                   "supermarket": "Grocery store"}


def classify(tags: dict, area: float) -> tuple[str, str] | None:
    """(kind, plain words) for one mapped thing, or None. Bridges and tunnels are never offered as cover."""
    if tags.get("bridge") not in (None, "no") or tags.get("tunnel") not in (None, "no") or tags.get("man_made") == "bridge":
        return None
    if tags.get("abandoned") == "yes" or tags.get("disused") == "yes":
        return None
    a = tags.get("amenity")
    if a == "fuel":
        return None if _private(tags) else (GAS, "Gas station")
    if tags.get("shelter_type") == "storm_shelter" or tags.get("emergency") == "storm_shelter" or tags.get("building") == "storm_shelter":
        return STORM, "Storm shelter"
    if a == "parking":
        if _private(tags):
            return None
        kind = tags.get("parking")
        if kind == "multi-storey":
            return GARAGE, "Parking garage"
        if kind == "underground":
            return GARAGE, "Underground parking"
        if tags.get("covered") == "yes" or kind in ("carports", "sheds"):
            return COVERED, "Covered parking"
        return None
    if a == "car_wash":
        return None if _private(tags) else (CARWASH, "Car wash")
    if tags.get("highway") in ("rest_area", "services"):
        return REST, "Rest area" if tags["highway"] == "rest_area" else "Travel plaza"
    if tags.get("building") == "roof":
        # A big open roof. Small ones (picnic shelters, bus stops) don't fit a truck.
        return (ROOF, "Big roof or overhang") if area >= MIN_ROOF_M2 and not _private(tags) else None
    if not tags.get("name"):
        return None
    # A node has no size; a mapped outline has to be a real building, not a shed.
    if 0 < area < 200:
        return None
    if a in STURDY_AMENITY:
        return STURDY, STURDY_AMENITY[a]
    if tags.get("shop") in STURDY_SHOP:
        return STURDY, STURDY_SHOP[tags["shop"]]
    b = tags.get("building")
    if b in STURDY_BUILDING and (b != "retail" or area >= 2000):
        return STURDY, STURDY_BUILDING[b]
    return None


def shrink(pbf: Path, out: Path) -> Path:
    if not shutil.which("osmium"):
        log.warning("osmium-tool not installed; reading the whole extract (slower)")
        return pbf
    subprocess.run(["osmium", "tags-filter", str(pbf), *FILTER, "-o", str(out), "--overwrite"], check=True)
    return out


class _Reader(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.places: list[Place] = []
        self.towns: list[Town] = []
        self.roofs: list[tuple[float, float, float]] = []   # every building=roof: lon, lat, m² (gas canopies)
        self._wkb = osmium.geom.WKBFactory()

    def node(self, n):
        if not n.tags:
            return
        tags = {t.k: t.v for t in n.tags}
        if tags.get("place") in PLACES and tags.get("name"):
            self.towns.append(Town(tags["name"], n.location.lon, n.location.lat,
                                   {"city": 3, "town": 2, "village": 1, "hamlet": 0}[tags["place"]]))
            return
        c = classify(tags, 0)
        if c:
            self.places.append(Place(c[0], f"n{n.id}", n.location.lon, n.location.lat, tags, 0, c[1]))

    def area(self, a):
        tags = {t.k: t.v for t in a.tags}
        if not any(k in tags for k in ("amenity", "building", "shop", "highway", "emergency")):
            return
        try:
            g = shapely.from_wkb(self._wkb.create_multipolygon(a), on_invalid="ignore")
        except RuntimeError:   # a broken outline
            return
        if g is None or g.is_empty:
            return
        c = g.centroid
        import math
        m2 = g.area * (111_320 * math.cos(math.radians(c.y))) * 110_574
        if tags.get("building") == "roof":
            self.roofs.append((c.x, c.y, m2))
        k = classify(tags, m2)
        if k:
            self.places.append(Place(k[0], ("w" if a.from_way() else "r") + str(a.orig_id()), c.x, c.y, tags, m2, k[1]))


def read(path: Path) -> _Reader:
    r = _Reader()
    r.apply_file(str(path), locations=True, idx="flex_mem")
    log.info("OSM places: %d, towns %d, roofs %d", len(r.places), len(r.towns), len(r.roofs))
    return r
