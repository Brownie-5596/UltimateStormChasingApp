"""Places pipeline logic on small made-up data (no downloads)."""
import json
import math

import numpy as np
import pytest
import shapely

from factory import states
from pipelines.places import atp, chase, fuelgraph, hexgrid, poi, stations, terrain, views
from pipelines.places.pipeline import outline
from pipelines.roads import classify as C
from pipelines.roads.geo import Flat, meters
from pipelines.roads.network import Network
from pipelines.roads.osm import Way

ND = states.get("ND")


# ---- tags -------------------------------------------------------------------------------------------------------

@pytest.mark.parametrize("value,feet", [
    ("2.1", 6.9), ("2.1 m", 6.9), ("6'8\"", 6.7), ("6'8", 6.7), ("7'", 7.0), ("7 ft", 7.0), ("6 ft 6 in", 6.5),
    ("default", None), ("none", None), ("", None), ("below_default", None), ("210", None), ("0.5", None)])
def test_clearance(value, feet):
    assert poi.clearance_ft({"maxheight": value}) == feet


def test_clearance_prefers_the_measured_one():
    assert poi.clearance_ft({"maxheight": "3", "maxheight:physical": "2.2"}) == 7.2


def test_classify():
    k = lambda area=0, **t: (poi.classify({a.replace("__", ":"): b for a, b in t.items()}, area) or (None,))[0]  # noqa: E731
    assert k(amenity="fuel") == poi.GAS
    assert k(amenity="fuel", access="private") is None
    assert k(amenity="parking", parking="multi-storey") == poi.GARAGE
    assert k(amenity="parking", parking="underground", access="private") is None
    assert k(amenity="parking", parking="surface") is None
    assert k(amenity="parking", covered="yes") == poi.COVERED
    assert k(400, building="roof") == poi.ROOF
    assert k(80, building="roof") is None
    assert k(amenity="school", name="Rugby High School") == poi.STURDY
    assert k(amenity="school") is None                      # no name: can't tell him where to go
    assert k(120, building="church", name="Tiny") is None
    assert k(amenity="shelter") is None                     # a picnic shelter is neither


def test_fuel_that_isnt_for_a_pickup():
    ok = lambda **t: poi.classify({"amenity": "fuel", **{a.replace("__", ":"): b for a, b in t.items()}}, 0) is not None  # noqa: E731
    for n in ["Grand Forks Airport Authority", "Phillips 66 Aviation Fuel", "Truck Fuel Only", "Propane", "100LL Pump",
              "Metrolitan Utilities District CNG Filling Station", "University Landing Strip", "Minot AFB Gas Station / Shoppette",
              "Crystal Oil - Diesel", "AAFES Mini Mall Fuel", "Spirit Lake Marina", "Truck Fuel (PRIVATE)", "Shell (Trucks)", "Cenex Diesel Pumps", "100LL Self-Service"]:
        assert not ok(name=n), n
    for n in ["Otte Oil & Propane", "ARCO KOTACO FUEL and PROPANE", "Crystal Oil - Gasoline", "Airport BP", "Truck Stop", "Farmers Union Oil"]:
        assert ok(name=n), n
    assert not ok(fuel__cng="yes") and not ok(fuel__propane="yes", fuel__diesel="no")
    assert ok(fuel__cng="yes", fuel__octane_87="yes") and ok(fuel__diesel="yes") and ok()


def test_roofs_that_arent_shelter():
    for t in [{"name": "Big Top Tent"}, {"name": "Home Bleachers"}, {"name": "Canada Border Services Agency"}, {"leisure": "pitch"}]:
        assert poi.classify({"building": "roof", **t}, 900) is None, t
    assert poi.classify({"building": "roof", "name": "Sale Barn"}, 900)


def test_bases_airfields_and_the_border():
    import shapely
    base, field = shapely.box(-101.1, 48, -101, 48.1), shapely.box(-97.1, 47, -97, 47.1)
    P = lambda k, i, x, y, **t: poi.Place(k, i, x, y, t)  # noqa: E731
    ps = [P(poi.GAS, "onbase", -101.05, 48.05, brand="Shell"), P(poi.GAS, "airside", -97.05, 47.05), P(poi.GAS, "airport", -97.06, 47.05, brand="BP"),
          P(poi.GAS, "town", -99, 48), P(poi.ROOF, "line", -102.5, 48.998), P(poi.ROOF, "crossing", -96, 41.001), P(poi.ROOF, "barn", -99, 48)]
    kept = poi.reachable(ps, [(-96, 41)], [("base", base), ("airfield", field)], lambda p: "brand" in p.tags)
    assert [p.id for p in kept] == ["airport", "town", "barn"]


def test_never_offers_a_bridge_or_tunnel_as_cover():
    assert poi.classify({"building": "roof", "bridge": "yes"}, 900) is None
    assert poi.classify({"amenity": "parking", "covered": "yes", "tunnel": "yes"}, 900) is None


# ---- gas stations -------------------------------------------------------------------------------------------------

def gas(pid, lon, lat, **tags):
    return poi.Place(poi.GAS, pid, lon, lat, {"amenity": "fuel", **tags}, 0, "Gas station")


def chain(ref, lon, lat, brand="Cenex", **tags):
    return atp.Chain("cenex", ref, lon, lat, brand, brand, tags, "2026-12-05")


def test_merge_matches_same_brand_nearby_and_adds_the_rest():
    osm = [gas("n1", -100.0, 48.0, brand="Cenex"), gas("n2", -100.0, 48.1, brand="Shell")]
    out = stations.merge(osm, [chain("a", -100.0015, 48.0, opening_hours="24/7"),     # 110 m, same brand
                               chain("b", -100.0015, 48.1),                              # 110 m, another brand
                               chain("c", -101.0, 48.0)])
    assert [p.id for p in out] == ["n1", "n2", "atp-cenex-b", "atp-cenex-c"]
    assert out[0].extra["chain"].ref == "a" and "chain" not in out[1].extra


def test_unnamed_shape_next_to_a_named_station_is_the_same_place():
    osm = [gas("n1", -100.0, 48.0, brand="Cenex"), gas("n2", -100.0008, 48.0), gas("n3", -100.0, 48.1), gas("n4", -100.0008, 48.1)]
    assert [p.id for p in stations.merge(osm, [])] == ["n1", "n3", "n4"]         # two unnamed ones: can't tell, both stay


def test_two_shapes_of_one_station_count_once():
    osm = [gas("n1", -100.0, 48.0, name="Gastrak"), gas("n2", -100.0008, 48.0, name="Gastrak"), gas("n3", -100.0, 48.0005, name="Joe's")]
    assert [p.id for p in stations.merge(osm, [])] == ["n1", "n3"]


def test_store_that_doesnt_say_it_sells_fuel_isnt_added():
    c = chain("x", -101, 48, brand="Yesway")
    c.sells_fuel = False
    assert stations.merge([], [c]) == []


def recs(places, towns=(), roofs=()):
    return stations.records(list(places), list(towns), list(roofs), lambda lon, lat: None)


def test_unknown_stays_unknown():
    r = recs([gas("n1", -100, 48, name="Joe's Service")])[0]
    assert r["n"] == "Joe's Service"
    for key in ("h", "p", "d", "cl", "cn", "cw", "b"):
        assert key not in r


def test_record_hours_source_pay_and_canopy():
    p = gas("n1", -100, 48, brand="Cenex", opening_hours="Mo-Su 06:00-22:00")
    p.extra["chain"] = chain("a", -100, 48, opening_hours="24/7", **{"fuel:diesel": "yes"})
    r = recs([p], [poi.Town("Rugby", -100.01, 48.0, 2)], [(-100.0002, 48.0, 150.0)])[0]
    assert (r["h"], r["hs"]) == ("24/7", "Cenex store list, 2026-12-05")
    assert (r["p"], r["d"], r["cn"], r["t"]) == ("likely", 1, 1, "Rugby")


def test_pay_rule():
    assert stations.pay("Casey's General Store", {}) == "likely"
    assert stations.pay("BP", {}) == "likely"
    assert stations.pay("Tappen Coop", {}) is None           # "ta" must not match
    assert stations.pay("", {"automated": "yes"}) == "yes"


def test_canopy_roof_isnt_listed_twice_and_school_once():
    roof = poi.Place(poi.ROOF, "w9", -100, 48, {"building": "roof"}, 400, "Big roof or overhang")
    far = poi.Place(poi.ROOF, "w10", -100.1, 48, {"building": "roof"}, 400, "Big roof or overhang")
    s1 = poi.Place(poi.STURDY, "w1", -99, 48, {"name": "Rugby High School"}, 900, "School")
    s2 = poi.Place(poi.STURDY, "w2", -99.001, 48, {"name": "Rugby High School"}, 900, "School")
    assert [r["i"] for r in recs([gas("n1", -100, 48), roof, far, s1, s2])] == ["n1", "w10", "w1"]


def test_cut_short_store_list_falls_back_to_last_week():
    runs = ["2026-12-12", "2026-12-05", "2026-11-28"]
    assert atp.pick_run({"2026-12-12": 1206, "2026-12-05": 3691}, runs) == "2026-12-05"
    assert atp.pick_run({"2026-12-12": 3600, "2026-12-05": 3691}, runs) == "2026-12-12"
    assert atp.pick_run({}, runs) is None


def test_parse_joins_store_and_pumps():
    f = lambda ref, **p: {"geometry": {"type": "Point", "coordinates": [-100, 47]},  # noqa: E731
                          "properties": {"ref": ref, "addr:state": "ND", "brand": "Casey's", **p}}
    rows = atp.parse([f("12", shop="convenience", opening_hours="24/7"), f("12_fuel", amenity="fuel", **{"fuel:diesel": "yes"})],
                     "caseys", "2026-12-05", ND)
    assert len(rows) == 1 and rows[0].sells_fuel and rows[0].tags["opening_hours"] == "24/7" and rows[0].tags["fuel:diesel"] == "yes"


# ---- last-gas graph -----------------------------------------------------------------------------------------------

def test_graph_folds_bends_and_hangs_stations():
    flat = Flat(-100, 48)
    P = {1: (-100.0, 48.0), 2: (-99.9, 48.0), 3: (-99.8, 48.05), 4: (-99.7, 48.05), 5: (-99.8, 48.2)}
    way = lambda i, ns, hw="primary": Way(i, {"highway": hw}, ns, [P[n] for n in ns])  # noqa: E731
    shape = shapely.box(-100.0, 47, -98, 49)                 # node 1 sits on the state line
    ways = [way(1, [1, 2]), way(2, [2, 3]), way(3, [3, 4]), way(4, [3, 5], "tertiary"), way(5, [4, 5], "residential")]
    st = [{"i": "n9", "o": -99.75, "a": 48.0505}, {"i": "far", "o": -98.5, "a": 48.9}]
    d = fuelgraph.build(ways, st, shape, flat, "ND", "2026-12-23")
    assert len(d["lat"]) == 4 and len(d["a"]) == 3             # node 2 is only a bend
    k = d["n"].index(1)
    assert d["m"][k] == pytest.approx(meters(P[1], P[2]) + meters(P[2], P[3]), abs=2)
    assert d["sid"] == ["n9"] and d["so"][0] == pytest.approx(55, abs=5)
    lat = np.cumsum(d["lat"]) / 1e5
    lon = np.cumsum(d["lon"]) / 1e5
    assert [(round(lon[i], 3), round(lat[i], 3)) for i in d["end"]] == [(-100.0, 48.0)]   # dead ends inside aren't ends
    a = d["a"][k]
    i = 2 * sum(d["n"][:k])
    mid = (lon[a] + d["g"][i + 1] / 1e5, lat[a] + d["g"][i] / 1e5)
    assert mid == pytest.approx(P[2], abs=2e-5)


# ---- hexagons -----------------------------------------------------------------------------------------------------

def test_hex_centers_map_back_to_their_hexagon():
    rng = np.random.default_rng(1)
    lon, lat = rng.uniform(-104, -90, 500), rng.uniform(37, 49, 500)
    ids = hexgrid.cell(lon, lat)
    for o, a, c in zip(lon, lat, ids.tolist()):
        cx, cy = hexgrid.center(c)
        assert int(hexgrid.cell(cx, cy)) == c
        assert shapely.box(-180, 0, 0, 90).contains(shapely.Point(cx, cy))
        assert shapely.Polygon(hexgrid.ring(c)).buffer(1e-6).contains(shapely.Point(o, a))


def test_hex_ids_the_app_checks_too():
    """The same numbers are in PlacesCoreTests: Python and Swift must agree."""
    assert hexgrid.cell([-97.03, -96.0, -103.9, -100.0], [47.92, 41.25, 46.0, 44.0]).tolist() == SHARED_IDS


SHARED_IDS = [1993145, 2286899, 1747074, 2001000]


def test_section_grid_scores_high():
    flat = Flat(-98, 48)
    ways, nid = [], 0
    for k in range(-6, 7):
        for a, b in (((-6, k), (6, k)), ((k, -6), (k, 6))):
            pts = [flat.lonlat(x * 1609.344, y * 1609.344) for x, y in (a, b)]
            ways.append(Way(nid, {"highway": "unclassified", "surface": "gravel"}, [nid * 2, nid * 2 + 1], pts))
            nid += 1
    net = Network.from_ways(ways)
    for e in net.edges:
        e.cls = C.GRAVEL
    cid = int(hexgrid.cell(-98, 48))
    p = chase.parts(cid, chase.road_miles(net.edges)[cid], 1.0, None, flat, None)
    assert p["dens"] == pytest.approx(2.0, abs=0.35)
    assert p["rd"] >= 85 and p["gr"] == 100 and p["gv"] == 100 and p["sf"] == 60 and p["mm"] == 100
    empty = chase.parts(cid, {}, 1.0, None, flat, None)
    assert empty["rd"] == 0 and "sf" not in empty and "gr" not in empty and "te" not in empty


def test_unknown_surfaces_leave_the_surface_part_out():
    p = chase.parts(int(hexgrid.cell(-98, 48)), {C.UNKNOWN: 6, C.PAVED: 2, "grid": 8}, 1.0, None, Flat(-98, 48), None)
    assert p["un"] == 75 and "sf" not in p


# ---- views --------------------------------------------------------------------------------------------------------

def flat_terrain(height=300.0, w=1.3, h=0.9):
    rows, cols = int(h * terrain.N), int(w * terrain.N)
    return terrain.Terrain(-98 - w / 2, 47 + h / 2, np.full((rows, cols), int(height * 10), np.int16),
                           np.zeros((rows, cols), np.uint8), np.zeros((rows, cols), np.uint8))


def test_unknown_river_crossings_arent_made_up():
    import shapely
    flat, cid = Flat(-98, 48), int(hexgrid.cell(-98, 48))
    x, y = flat.xy(hexgrid.center(cid))
    line = shapely.linestrings([(x - 3000, y), (x + 3000, y)])

    def river(**p):
        return chase.parts(cid, {}, 1.0, (shapely.STRtree([line]), [(line, {"name": "Missouri River", **p})]), flat, None)
    both, one, none = river(up_mi=4.0, down_mi=6.0), river(up_mi=4.0, down_mi=None), river()
    assert both["rvg"] == 10 and "rva" not in both
    assert one["rvg"] == 4 and one["rva"] == 1
    assert none["rvn"] == "Missouri River" and "rvg" not in none and "rv" not in none


def test_flat_ground_horizon():
    """On dead flat ground, 2 m eyes see to about sqrt(2 R h / (1 - k)) = 5.4 km = 3.4 miles, the same every way."""
    v = views.look(flat_terrain(), [-98], [47])[0]
    assert v == pytest.approx(np.full(16, math.sqrt(2 * 6.371e6 * 2 / 0.87) / 1609.344), abs=0.2)


def test_hill_sees_far_and_trees_block_one_side():
    t = flat_terrain()
    i, j = t.index(-98, 47)
    t.ground[i - 5:i + 6, j - 8:j + 9] = 3400                   # a 40 m hill
    edge = int(300 / (111_320 * math.cos(math.radians(47)) / terrain.N))
    t.trees[i - 60:i + 60, j - edge - 2:j - edge] = 60          # 60 m wall 300 m west: 20 m above the eye
    v = views.look(t, [-98], [47])[0]
    assert v[4] > 14 and v[0] > 14                              # east and north: 25 km and more
    assert v[12] < 0.3                                          # west: the trees
    t.trees[:] = 0
    t.trees[i, j - edge] = 60                                    # one tree doesn't take the whole direction
    assert views.look(t, [-98], [47])[0][11] > 14


def test_unknown_ground_is_not_a_view():
    t = flat_terrain()
    i, j = t.index(-98, 47)
    t.ground[i - 5:i + 6, j - 8:j + 9] = 3400
    t.ground[:i - 400] = terrain.NODATA                           # nothing known past 12 km north
    v = views.look(t, [-98], [47])[0]
    assert v[0] < 7.8 and v[8] > 14


def test_candidates_find_the_rise():
    t = flat_terrain()
    i, j = t.index(-98, 47)
    t.ground[i - 5:i + 6, j - 8:j + 9] = 3400
    w = Way(1, {"highway": "unclassified", "name": "Hill Road"}, [1, 2], [(-98.05, 47.0), (-97.95, 47.0)])
    c = views.candidates(Network.from_ways([w]).edges, t, (-99, 46, -97, 48))
    assert len(c) == 1 and meters((c[0]["lon"], c[0]["lat"]), (-98, 47)) < 250 and c[0]["rise"] > 35


def test_canopy_reduction():
    a = np.zeros((64, 64), np.uint8)
    a[:32, 5:12] = 10            # a 7-pixel row of 10 m trees: 22 % of the block
    a[40, 40] = 20               # one lone tree
    a[:32, 40:] = 2              # brush doesn't count
    cover, tall = terrain.reduce_canopy(a)
    assert tall[0, 0] == 10 and cover[0, 0] >= terrain.BLOCKS_VIEW
    assert cover[1, 1] < terrain.BLOCKS_VIEW and cover[0, 1] == 0


def test_tile_names():
    assert set(terrain.dem_tiles(-98.5, 47.2, -96.9, 48.1)) == {"n48w099", "n48w098", "n48w097", "n49w099", "n49w098", "n49w097"}
    assert any(q == "021330023" for q, _, _ in terrain.quadkeys(-104.05, 45.93, -96.55, 49))


# ---- state outline -------------------------------------------------------------------------------------------------

def test_outline():
    nd, ne = outline("ND"), outline("NE")
    assert nd.contains(shapely.Point(-100.78, 46.81)) and not nd.contains(shapely.Point(-96.7, 46.87 - 1.2))
    assert ne.contains(shapely.Point(-99.9, 41.0)) and nd.area == pytest.approx(21.9, rel=0.06)


def test_reader_on_a_small_osm_file(tmp_path):
    f = tmp_path / "x.osm"
    f.write_text("""<osm version="0.6"><node id="1" lat="48" lon="-100"/><node id="2" lat="48" lon="-99.9995"/>
<node id="3" lat="48.0004" lon="-99.9995"/><node id="4" lat="48.0004" lon="-100"/>
<node id="5" lat="48.01" lon="-100"><tag k="amenity" v="fuel"/><tag k="name" v="Joe's"/></node>
<node id="6" lat="48.0" lon="-100.01"><tag k="place" v="town"/><tag k="name" v="Rugby"/></node>
<way id="7"><nd ref="1"/><nd ref="2"/><nd ref="3"/><nd ref="4"/><nd ref="1"/><tag k="building" v="roof"/></way></osm>""")
    r = poi.read(f)
    assert {(p.kind, p.id) for p in r.places} == {(poi.GAS, "n5"), (poi.ROOF, "w7")}
    assert r.towns[0].name == "Rugby" and r.roofs[0][2] == pytest.approx(1650, rel=0.05)
    assert json.dumps(stations.records(r.places, r.towns, r.roofs, lambda *_: None))
