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

from pipelines.roads.geo import meters

log = logging.getLogger("pipeline")

GAS, GARAGE, CARWASH, COVERED, ROOF, STURDY, REST, STORM = ("gas", "garage", "carwash", "covered", "roof", "sturdy", "rest",
                                                            "storm")
PRIVATE = {"no", "private", "permit", "residents", "employees", "agricultural", "forestry", "military"}
MIN_ROOF_M2 = 300
# Fuel that isn't for him: aircraft, truck lanes, propane, natural gas, and pumps on a base. By name, because the map
# rarely says it any other way.
NOT_FOR_CARS = re.compile(
    r"aviation|avgas|\b100 ?ll\b|\bjet ?a\b|airport authority|air ?strip|landing strip|air ?field|\baero\b"
    r"|\btrucks? (fuel|diesel) only|\btrucks? only|\bdiesel( only| pumps?)?$|\(trucks?\)|\btrucking\b"
    r"|^(lp|propane)( gas)?( (refill|exchange|tanks?|sales|only|station|depot))*$|\bcng\b|\blng\b|natural gas"
    r"|\bmarinas?\b|\bprivate\b|\bafb\b|\baafes\b|\busaf\b|air force|\barmy\b|shoppette|national guard", re.I)
CAR_FUEL = re.compile(r"fuel:(octane_\d+|e\d+|gasoline|diesel|ethanol.*)$")
OTHER_FUEL = re.compile(r"fuel:(cng|lng|lpg|propane|lh2|h\d+|avgas|100ll|91ul|jeta1?|electricity|adblue)$", re.I)
# Open roofs nobody can park a truck under, or shouldn't: border stations, tents, stands, stages, platforms.
NOT_A_SHELTER = re.compile(r"border|customs|\btent\b|bleacher|grandstand|stadium|amphitheat|theat(er|re)|bowl\b|\bstage\b|band ?shell"
                           r"|tabernacle|transit|\bbus\b|platform|pool", re.I)
BORDER_M = 500
CANADA_LAT = 48.985        # the 49th parallel, less a mile: every big roof up there is the border station's
PLACES = {"city", "town", "village", "hamlet"}
FT = 3.28084

FILTER = ["nwr/amenity=fuel,parking,car_wash,hospital,school,college,university,townhall,courthouse,library,"
          "community_centre,police,fire_station,place_of_worship,shelter",
          "nwr/building=roof,school,church,hospital,university,college,civic,public,retail,supermarket",
          "nwr/shop=supermarket,department_store,mall,doityourself,wholesale", "nwr/highway=rest_area,services",
          "n/place=city,town,village,hamlet",
          "nwr/barrier=border_control", "wr/landuse=military", "wr/aeroway=aerodrome"]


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


def for_cars(tags: dict) -> bool:
    """False for a fuel place that's clearly not a gas station for a pickup."""
    if NOT_FOR_CARS.search(" ".join(tags.get(k) or "" for k in ("name", "brand", "operator")).strip()) or \
            any(NOT_FOR_CARS.search(tags.get(k) or "") for k in ("name", "brand", "operator")):
        return False
    if tags.get("aeroway") or tags.get("leisure") == "marina" or tags.get("hgv") == "only" or tags.get("motorcar") == "no" or tags.get("seamark:type"):
        return False
    sold = [k for k, v in tags.items() if k.startswith("fuel:") and v == "yes"]
    return any(CAR_FUEL.match(k) for k in sold) or not any(OTHER_FUEL.match(k) for k in sold)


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
        return None if _private(tags) or not for_cars(tags) else (GAS, "Gas station")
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
        if area < MIN_ROOF_M2 or _private(tags) or NOT_A_SHELTER.search(f"{tags.get('name', '')} {tags.get('operator', '')}") or \
                a or tags.get("barrier") or any(tags.get(k) for k in ("leisure", "sport", "railway", "public_transport", "stage")):
            return None
        return ROOF, "Big roof or overhang"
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
        self.border: list[tuple[float, float]] = []         # border stations: lon, lat
        self.closed_off: list = []                          # bases and airfields: (kind, shape)
        self._wkb = osmium.geom.WKBFactory()

    def node(self, n):
        if not n.tags:
            return
        tags = {t.k: t.v for t in n.tags}
        if tags.get("place") in PLACES and tags.get("name"):
            self.towns.append(Town(tags["name"], n.location.lon, n.location.lat,
                                   {"city": 3, "town": 2, "village": 1, "hamlet": 0}[tags["place"]]))
            return
        if tags.get("barrier") == "border_control":
            self.border.append((n.location.lon, n.location.lat))
        c = classify(tags, 0)
        if c:
            self.places.append(Place(c[0], f"n{n.id}", n.location.lon, n.location.lat, tags, 0, c[1]))

    def area(self, a):
        tags = {t.k: t.v for t in a.tags}
        if not any(k in tags for k in ("amenity", "building", "shop", "highway", "emergency", "barrier", "landuse", "aeroway")):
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
        if tags.get("barrier") == "border_control" or re.search(r"border|customs", f"{tags.get('name', '')} {tags.get('operator', '')}", re.I) \
                and tags.get("building"):
            self.border.append((c.x, c.y))
        if tags.get("landuse") == "military":
            self.closed_off.append(("base", g))
        elif tags.get("aeroway") == "aerodrome":
            self.closed_off.append(("airfield", g))
        k = classify(tags, m2)
        if k:
            self.places.append(Place(k[0], ("w" if a.from_way() else "r") + str(a.orig_id()), c.x, c.y, tags, m2, k[1]))


def reachable(places: list[Place], border, closed_off, has_brand) -> list[Place]:
    """Without the pumps on a base or an airfield (a chain's station at the airport stays) and the border's roofs."""
    tree = shapely.STRtree([g for _, g in closed_off]) if closed_off else None
    out = []
    for p in places:
        if p.kind == GAS and "chain" in p.extra and NOT_FOR_CARS.search(p.extra["chain"].name or ""):
            continue                       # a chain's list has its boat docks and truck lanes too
        if p.kind == GAS and tree is not None:
            kinds = {closed_off[i][0] for i in tree.query(shapely.points(p.lon, p.lat), predicate="within")}
            if "base" in kinds or ("airfield" in kinds and not has_brand(p)):
                continue
        if p.kind == ROOF and (p.lat > CANADA_LAT or any(meters((p.lon, p.lat), b) < BORDER_M for b in border)):
            continue
        out.append(p)
    log.info("Left out %d pumps on bases and airfields and roofs at the border", len(places) - len(out))
    return out


def read(path: Path) -> _Reader:
    r = _Reader()
    r.apply_file(str(path), locations=True, idx="flex_mem")
    log.info("OSM places: %d, towns %d, roofs %d", len(r.places), len(r.towns), len(r.roofs))
    return r
