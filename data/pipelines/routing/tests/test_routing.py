"""Routing graph on small made-up networks (no downloads)."""
import base64
import json
import struct

import numpy as np

from pipelines.roads import classify as C
from pipelines.roads.geo import Flat
from pipelines.roads.network import Network
from pipelines.roads.osm import Way
from pipelines.routing import graph, pipeline as P

LON, LAT = -97.0, 47.0


def way(wid, pts, **tags):
    tags.setdefault("highway", "unclassified")
    coords = [(LON + i * 0.0213, LAT + j * 0.0145) for i, j in pts]
    return Way(wid, tags, [1000 + round(i * 10) * 1000 + round(j * 10) for i, j in pts], coords)


def network(*ways):
    net = Network.from_ways(list(ways))
    for e in net.edges:
        e.cls, e.conf, e.why = C.osm_surface(e.tags)
        e.speed = C.parse_maxspeed(e.tags.get("maxspeed"))
    return net


def header(blob):
    assert blob[:4] == graph.MAGIC
    return struct.unpack("<8I", blob[4:36])


def test_layout_and_sizes():
    net = network(way(1, [(0, 0), (1, 0), (2, 0)], surface="asphalt", name="Main", maxspeed="55 mph"),
                  way(2, [(1, 0), (1, 1)], surface="gravel", oneway="yes"))
    blob, n, m = graph.encode(net, gates=set(), rail={0: 2}, river=set(), border=set(),
                              rivers=[("Test River", [(LON, LAT), (LON, LAT + 1)])])
    version, nodes, edges, shapes, names, name_bytes, rivers, river_pts = header(blob)
    assert (version, nodes, edges) == (1, n, m) == (1, 4, 3)
    assert (shapes, rivers, river_pts) == (0, 1, 2)
    pad = lambda b: b + (-b % 4)  # noqa: E731
    want = 36 + 8 * n + pad(n) + 20 * m + 3 * pad(m) + 4 * m + 4 * (m + 1) + 8 * shapes + 4 * (names + 1) \
        + pad(name_bytes) + 4 * rivers + 4 * (rivers + 1) + 8 * river_pts
    assert len(blob) == want
    lat = np.frombuffer(blob, "<i4", n, 36)
    assert lat.min() == round(LAT * 1e7)


def test_flags():
    net = network(way(1, [(0, 0), (1, 0)], oneway="-1", ford="yes", bridge="yes", access="private", surface="dirt"))
    f = graph.edge_flags(net.edges[0], gate=True, rail=1, river=True)
    assert f == (graph.ONEWAY_BA | graph.FORD | graph.BRIDGE | graph.PRIVATE | graph.GATE | graph.RAIL | graph.RIVER
                 | graph.SURFACE_SURE)


def test_simplify_keeps_corners_and_drops_straight_points():
    assert graph.simplify([(0, 0), (100, 1), (200, 0)], 6) == [0, 2]
    assert graph.simplify([(0, 0), (100, 0), (100, 100)], 6) == [0, 1, 2]


def test_file_is_json_with_the_binary_last(tmp_path):
    p = tmp_path / "routing-nd.json"
    graph.write(p, "ND", "2026-12-23", b"UCRGxxxx", 1, 2)
    d = json.loads(p.read_text())
    assert d["format"] == graph.FORMAT and d["nodes"] == 1 and list(d)[-1] == "data"
    assert base64.b64decode(d["data"]) == b"UCRGxxxx"


def test_border_rail_and_river():
    net = network(way(1, [(0, 0), (1, 0), (2, 0)]), way(2, [(1, 0), (1, 1)]))
    flat = Flat(LON, LAT)
    poly = "x\n1\n  -97.1 46.9\n  -96.97 46.9\n  -96.97 47.2\n  -97.1 47.2\n  -97.1 46.9\nEND\nEND\n"
    border = P.border_nodes(net, flat, P.read_poly(poly))
    assert border == {1000 + 20 * 1000}                    # only the node 2 miles east is past the line
    on = P.snap_crossings(net, flat, [{"lon": LON + 0.01, "lat": LAT + 0.0001, "busy": True},
                                      {"lon": LON + 0.01, "lat": LAT + 0.01, "busy": False}])
    assert list(on.values()) == [2]                        # the second is too far from any road
    river = P.crossing_edges(net, flat, [[(LON + 0.03, LAT - 0.1), (LON + 0.03, LAT + 0.1)]])
    assert len(river) == 1
