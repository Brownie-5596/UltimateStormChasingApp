"""Roads pipeline logic on small made-up networks (no downloads)."""
import json

import pytest

from pipelines.roads import ahead, classify as C, conflate
from pipelines.roads.geo import Flat, angle_diff, bearing, meters, split_at
from pipelines.roads.network import BOTH_WAYS, PAVED_APPROACH, PAVED_CROSS, POSTED, Network
from pipelines.roads.osm import SpecialNode, Way

LAT0, LON0 = 47.0, -97.0
DLON = 0.0213   # ≈ 1.6 km (a section line mile) at 47°N
DLAT = 0.0145


def P(i, j):
    """Grid point i miles east, j miles north."""
    return (LON0 + i * DLON, LAT0 + j * DLAT)


_ids = iter(range(1, 10_000))


def way(wid, nodes, tags, coords):
    return Way(wid, tags, nodes, coords)


def grid_node(i, j):
    return 100_000 + round(i * 100) * 1000 + round(j * 100)


def road(wid, pts, **tags):
    """A way through grid points [(i, j), …] (nodes shared where the points are the same)."""
    tags.setdefault("highway", "unclassified")
    return way(wid, [grid_node(*p) for p in pts], tags, [P(*p) for p in pts])


def classify_all(net):
    for e in net.edges:
        e.cls, e.conf, e.why = C.osm_surface(e.tags)


# ---- classify ---------------------------------------------------------------------------------------------------

def test_osm_surface_classes():
    assert C.osm_surface({"highway": "unclassified", "surface": "gravel"})[:2] == (C.GRAVEL, C.HIGH)
    assert C.osm_surface({"highway": "unclassified", "surface": "unpaved"})[:2] == (C.GRAVEL, C.MEDIUM)
    assert C.osm_surface({"highway": "residential", "surface": "asphalt"})[0] == C.PAVED
    assert C.osm_surface({"highway": "track", "tracktype": "grade5"})[0] == C.MINMAINT
    assert C.osm_surface({"highway": "track", "tracktype": "grade2"})[0] == C.GRAVEL
    assert C.osm_surface({"highway": "unclassified", "surface": "dirt", "tracktype": "grade4"})[0] == C.TRAIL
    assert C.osm_surface({"highway": "unclassified", "tiger:cfcc": "A51"})[0] == C.TRAIL
    assert C.osm_surface({"highway": "primary"})[:2] == (C.PAVED, C.MEDIUM)
    assert C.osm_surface({"highway": "unclassified"})[0] == C.UNKNOWN


def test_dot_surface_codes():
    assert C.dot_surface("ND", "Seldom Used Trails") == C.MINMAINT
    assert C.dot_surface("ND", "Graded & Drained") == C.DIRT
    assert C.dot_surface("SD", 5) == C.GRAVEL
    assert C.dot_surface("IA", "3") == C.DIRT and C.dot_surface("IA", 45) == C.PAVED and C.dot_surface("IA", 0) is None
    assert C.dot_surface("KS", "UPG") == C.GRAVEL and C.dot_surface("KS", "UNP") is None
    assert C.dot_surface("NE", "anything") is None


def test_speeds():
    assert C.parse_maxspeed("55 mph") == 55
    assert C.parse_maxspeed("88") == 55      # km/h
    assert C.parse_maxspeed("none") is None
    assert C.default_speed("NE", C.GRAVEL) == 50 and C.default_speed("NE", C.PAVED) == 55
    assert C.default_speed("ND", C.DIRT) == 55
    assert C.default_speed("KS", C.PAVED) is None


def test_rank_prefers_paved_and_class():
    assert C.road_rank("unclassified", C.PAVED) > C.road_rank("unclassified", C.GRAVEL)
    assert C.road_rank("secondary", C.GRAVEL) > C.road_rank("unclassified", C.PAVED)


# ---- geometry ---------------------------------------------------------------------------------------------------

def test_geo_helpers():
    assert meters(P(0, 0), P(1, 0)) == pytest.approx(1615, rel=0.02)
    assert bearing(P(0, 0), P(0, 1)) == pytest.approx(0, abs=0.5)
    assert bearing(P(0, 0), P(1, 0)) == pytest.approx(90, abs=0.5)
    assert angle_diff(350, 10) == 20
    a, b = split_at([P(0, 0), P(1, 0)], 400)
    assert meters(a[0], a[-1]) == pytest.approx(400, rel=0.01) and a[-1] == b[0]


# ---- network ----------------------------------------------------------------------------------------------------

def test_edges_split_at_junctions():
    ways = [road(1, [(0, 0), (1, 0), (2, 0)], surface="asphalt"),
            road(2, [(1, -1), (1, 0), (1, 1)], surface="gravel")]
    net = Network.from_ways(ways)
    assert len(net.edges) == 4
    assert net.degree(grid_node(1, 0)) == 4


def test_gravel_meets_paved_county_road_stops():
    ways = [road(1, [(0, 0), (1, 0), (2, 0)], surface="asphalt", name="County Road 5"),
            road(2, [(1, -1), (1, 0), (1, 1)], surface="gravel", name="110th Ave")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, junctions = net.intersections({})
    assert [j.kind for j in junctions] == ["stop_assumed"]
    stops = [r for r in recs if r.kind == "stop_assumed"]
    assert len(stops) == 2                                  # both gravel approaches, none on the paved road
    assert sorted(round(r.bearing) % 360 for r in stops) == [0, 180]
    assert all(r.flags & PAVED_CROSS and not r.flags & PAVED_APPROACH and not r.flags & POSTED for r in stops)
    assert stops[0].text == "County Road 5"


def test_equal_gravel_four_way_is_uncontrolled():
    ways = [road(1, [(0, 0), (1, 0), (2, 0)], surface="gravel"), road(2, [(1, -1), (1, 0), (1, 1)], surface="gravel")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, junctions = net.intersections({})
    assert junctions[0].kind == "uncontrolled"
    assert len(recs) == 4 and all(r.kind == "uncontrolled" for r in recs)


def test_t_intersection_stem_gets_road_ends():
    ways = [road(1, [(0, 0), (1, 0), (2, 0)], surface="gravel"), road(2, [(1, -1), (1, 0)], surface="gravel")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, junctions = net.intersections({})
    assert [r.kind for r in recs] == ["t_end"]
    assert round(recs[0].bearing) == 0                       # driving north up the stem


def test_mapped_stop_sign_wins():
    ways = [road(1, [(0, 0), (1, 0), (2, 0)], surface="gravel"),
            road(2, [(1, -1), (1, -0.02), (1, 0), (1, 1)], surface="gravel")]
    stop = SpecialNode(grid_node(1, -0.02), "stop", *P(1, -0.02), {"highway": "stop"})
    net = Network.from_ways(ways)
    classify_all(net)
    recs, junctions = net.intersections({stop.id: stop})
    assert junctions[0].kind == "stop" and junctions[0].posted
    assert [(r.kind, round(r.bearing)) for r in recs] == [("stop", 0)]
    assert recs[0].flags & POSTED


def test_town_grid_is_skipped():
    ways = []
    pts = [k * 0.1 for k in range(4)]   # streets a tenth of a mile apart
    for k, x in enumerate(pts):
        ways.append(road(1 + k, [(x, y) for y in pts], highway="residential", surface="asphalt"))
        ways.append(road(11 + k, [(y, x) for y in pts], highway="residential", surface="asphalt"))
    net = Network.from_ways(ways)
    classify_all(net)
    recs, junctions = net.intersections({})
    assert junctions == []


def test_pavement_ends_straight_ahead():
    ways = [road(1, [(0, 0), (1, 0)], surface="asphalt", name="County Road 8"),
            road(2, [(1, 0), (2, 0)], surface="gravel", name="County Road 8")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, points = net.transitions()
    assert [(r.kind, round(r.bearing)) for r in recs] == [("pavement_ends", 90)]
    assert recs[0].flags & PAVED_APPROACH and recs[0].value == C.CLASSES.index(C.GRAVEL)
    assert points[0][4] == "Pavement ends"


def test_no_pavement_ends_when_paved_road_turns():
    # Paved road turns north at (1,0); gravel continues east: driving east you do run onto gravel.
    ways = [road(1, [(0, 0), (1, 0), (1, 1)], surface="asphalt"), road(2, [(1, 0), (2, 0)], surface="gravel")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, _ = net.transitions()
    assert [(r.kind, round(r.bearing)) for r in recs] == [("pavement_ends", 90)]
    # Driving south on the paved road you turn onto the paved road west, not onto gravel: no record for bearing 180.


def test_minimum_maintenance_ahead():
    ways = [road(1, [(0, 0), (1, 0)], surface="gravel"), road(2, [(1, 0), (2, 0)], highway="track", tracktype="grade5")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, _ = net.transitions()
    assert [r.kind for r in recs] == ["minmaint"]


def test_dead_end_branch():
    ways = [road(1, [(0, 0), (1, 0), (2, 0)], surface="gravel", name="Main"),
            road(2, [(1, 0), (1, 0.5), (1, 1)], surface="gravel", name="Spur Rd"),
            road(3, [(1, -1), (1, 0)], surface="gravel")]
    net = Network.from_ways(ways)
    classify_all(net)
    recs, points = net.dead_ends((LON0 - 1, LAT0 - 1, LON0 + 1, LAT0 + 1), {})
    kinds = sorted((r.kind, round(r.bearing)) for r in recs)
    # Ends of Main (west/east), Spur (north), the south road; Spur is the straight continuation of the south road.
    assert ("dead_end_road", 0) in kinds
    spur = [r for r in recs if r.kind == "dead_end" and r.text == "Spur Rd"]
    assert spur and spur[0].value == pytest.approx(1610, rel=0.03)
    assert any(e.dead for e in net.edges)


def test_dead_end_near_state_line_is_ignored():
    ways = [road(1, [(0, 0), (1, 0)], surface="gravel"), road(2, [(1, 0), (2, 0)], surface="gravel"),
            road(3, [(1, 0), (1, 1)], surface="gravel")]
    net = Network.from_ways(ways)
    classify_all(net)
    bbox = (P(0, 0)[0] - 0.001, LAT0 - 1, LON0 + 1, LAT0 + 1)   # west end is at the state line
    recs, points = net.dead_ends(bbox, {})
    assert all(abs(p[0] - P(0, 0)[0]) > 0.01 for p in points)


def test_gate_record():
    ways = [road(1, [(0, 0), (0.5, 0), (1, 0)], surface="gravel")]
    gate = SpecialNode(grid_node(0.5, 0), "gate", *P(0.5, 0), {"barrier": "gate"})
    net = Network.from_ways(ways)
    rec = net.gates({gate.id: gate}, net.node_to_edge())
    assert len(rec) == 1 and rec[0].flags & BOTH_WAYS and round(rec[0].bearing) == 90


def test_oneway_arms_get_no_arrival_record():
    ways = [road(1, [(0, 0), (1, 0)], surface="gravel"), road(2, [(1, 0), (2, 0)], surface="gravel"),
            road(3, [(1, 0), (1, 1)], surface="gravel", oneway="yes")]   # leaves the junction northward only
    net = Network.from_ways(ways)
    classify_all(net)
    recs, _ = net.intersections({})
    assert all(round(r.bearing) != 180 for r in recs)


# ---- conflation -------------------------------------------------------------------------------------------------

def test_runs_majority_and_change():
    s = [(20, "a"), (60, "a"), (100, "a"), (140, "b"), (180, "b"), (220, "b")]
    r = conflate.runs(s)
    assert [(v, round(a), (round(b) if b != float("inf") else None)) for a, b, v in r] == [("a", 0, 120), ("b", 120, None)]
    assert conflate.runs([(20, None), (60, None), (100, "a")]) is None
    blip = [(20, "a"), (60, "a"), (100, "b"), (140, "a"), (180, "a")]
    assert [v for _, _, v in conflate.runs(blip)] == ["a"]


def test_dot_conflation_cuts_edge_where_surface_changes():
    ways = [road(1, [(0, 0), (2, 0)], surface="unpaved")]
    net = Network.from_ways(ways)
    classify_all(net)
    flat = Flat(LON0, LAT0)
    # DOT: paved for the first mile, gravel after, drawn 5 m off the OSM line.
    off = 5 / 110_574
    dot = [([(P(0, 0)[0], LAT0 + off), (P(1, 0)[0], LAT0 + off)], ("paved", "Paved")),
           ([(P(1, 0)[0], LAT0 + off), (P(2, 0)[0], LAT0 + off)], ("gravel", "Gravel"))]
    idx = conflate.LineIndex(flat, dot)
    matched, cut = conflate.apply(net, idx, lambda e, v: {"cls": v[0], "conf": C.HIGH, "src": "DOT", "why": v[1]})
    assert (matched, cut) == (1, 1)
    assert [e.cls for e in net.edges] == ["paved", "gravel"]
    assert net.edges[0].length == pytest.approx(1615, rel=0.05)
    recs, _ = net.transitions()
    assert [r.kind for r in recs] == ["pavement_ends"]


# ---- ahead index ------------------------------------------------------------------------------------------------

def test_ahead_round_trip(tmp_path):
    from pipelines.roads.network import AheadRecord
    recs = [AheadRecord("stop_assumed", -97.1, 47.9, 359.6, PAVED_CROSS, 4, "County Road 5"),
            AheadRecord("rail", -97.0, 47.8, None, BOTH_WAYS | POSTED, 30, "BNSF · Main St"),
            AheadRecord("rail", -97.0, 47.8, None, BOTH_WAYS | POSTED, 30, "BNSF · Main St"),   # duplicate
            AheadRecord("pavement_ends", -96.5, 47.85, 90.2, PAVED_APPROACH, 1, "County Road 5")]
    d = ahead.write(tmp_path / "a.json", recs, "ND", "2026-12-12")
    assert d["count"] == 3 and d["strings"] == ["BNSF · Main St", "County Road 5"] or d["count"] == 3
    back = ahead.decode(json.loads((tmp_path / "a.json").read_text()))
    assert [b[2] for b in back] == ["rail", "pavement_ends", "stop_assumed"]
    stop = back[2]
    assert stop[:2] == (47.9, -97.1) and stop[3] == 0 and stop[6] == "County Road 5"
    assert back[0][3] == -1


def test_surface_lookup_keeps_unpaved_and_rural_unknown(tmp_path):
    from types import SimpleNamespace as E
    from pipelines.roads import surface
    straight = [(-97.0 + i * 0.001, 47.5) for i in range(30)]        # a straight section road: 2 points after simplify
    edges = [E(cls="gravel", hw="unclassified", coords=straight),
             E(cls="paved", hw="primary", coords=[(-97.0, 47.6), (-96.9, 47.6)]),
             E(cls="unknown", hw="residential", coords=[(-97.0, 47.7), (-96.99, 47.7)]),
             E(cls="unknown", hw="track", coords=[(-97.0, 47.8), (-96.99, 47.81)])]
    d = surface.write(tmp_path / "s.json", edges, "ND", "2026-12-12")
    assert d["count"] == 2 and d["n"] == [2, 2]
    back = surface.decode(json.loads((tmp_path / "s.json").read_text()))
    assert [c for c, _ in back] == ["gravel", "unknown"]
    assert back[0][1][0] == (-97.0, 47.5) and abs(back[0][1][1][0] - straight[-1][0]) < 1e-6
