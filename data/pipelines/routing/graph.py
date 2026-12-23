"""The routing graph file (`routing-<st>.json`): the road network as flat arrays the app can search on the device.

The app's download manager only keeps .pmtiles, .json and .geojson files, so the file is a small JSON object whose
"data" field is the binary graph in base64:

  {"format": "ultimate-chase-routing", "version": 1, "state": "ND", "dataVersion": "2026-12-23",
   "nodes": n, "edges": m, "data": "<base64>"}

Binary layout, little-endian, every section starting on a 4-byte boundary (Packages/MapToolsCore/RoadGraph.swift reads
the same thing):

  magic "UCRG", u32 version, u32 nodes, u32 edges, u32 shape points, u32 names, u32 name bytes, u32 rivers,
  u32 river points
  node lat i32[n], node lon i32[n]            1e-7 degrees
  node flags u8[n]                            bit 0: at or past the state line (the road goes on in another file)
  edge a u32[m], edge b u32[m]                node indexes
  edge length u32[m]                          decimeters
  edge way u32[m]                             OpenStreetMap way id
  edge flags u32[m]                           see the bits below
  edge class u8[m]                            index in classify.CLASSES
  edge kind u8[m]                             index in HIGHWAYS
  edge speed u8[m]                            posted mph, 0 = not posted
  edge name u32[m]                            index in names (0 = none)
  edge shape start u32[m+1]                   inner points of edge i are shape[start[i]..<start[i+1]]
  shape lat i32[], shape lon i32[]
  name start u32[names+1], name bytes (UTF-8)
  river name u32[rivers], river start u32[rivers+1], river lat i32[], river lon i32[]
"""
from __future__ import annotations

import base64
import json
import math
from pathlib import Path

import numpy as np

from pipelines.roads import classify as C
from pipelines.roads.geo import Coord, Flat
from pipelines.roads.network import Edge, Network

FORMAT = "ultimate-chase-routing"
VERSION = 1
MAGIC = b"UCRG"

# Edge flag bits (the app reads the same ones: MapToolsCore/RoadGraph.swift).
ONEWAY_AB = 1          # only a→b
ONEWAY_BA = 2          # only b→a
GATE = 4
FORD = 8               # the road goes through water (a low-water crossing)
BRIDGE = 16
RAIL = 32
RAIL_BUSY = 64
SEASONAL = 128
WET = 256              # you marked it impassable when wet
CLOSED = 512           # you marked it closed
PRIVATE = 1024
RIVER = 2048           # crosses one of the big rivers
SURFACE_SURE = 4096    # the surface comes from the state or a detailed map tag, not a guess

NODE_BORDER = 1

HIGHWAYS = ["motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "living_street",
            "road", "track", "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link"]

SIMPLIFY_M = 6.0


def simplify(points: list[tuple[float, float]], tolerance: float) -> list[int]:
    """Douglas-Peucker on flat meters. Returns the indexes kept (always both ends)."""
    n = len(points)
    if n <= 2:
        return list(range(n))
    keep = {0, n - 1}
    stack = [(0, n - 1)]
    while stack:
        i, j = stack.pop()
        if j - i < 2:
            continue
        (ax, ay), (bx, by) = points[i], points[j]
        dx, dy = bx - ax, by - ay
        len2 = dx * dx + dy * dy
        best, at = -1.0, i
        for k in range(i + 1, j):
            px, py = points[k][0] - ax, points[k][1] - ay
            t = 0.0 if len2 == 0 else max(0.0, min(1.0, (px * dx + py * dy) / len2))
            d = math.hypot(px - t * dx, py - t * dy)
            if d > best:
                best, at = d, k
        if best > tolerance:
            keep.add(at)
            stack += [(i, at), (at, j)]
    return sorted(keep)


def edge_flags(e: Edge, *, gate: bool, rail: int, river: bool) -> int:
    f = {1: ONEWAY_AB, -1: ONEWAY_BA, 0: 0}[e.oneway]
    f |= GATE if gate else 0
    f |= FORD if e.tags.get("ford") not in (None, "", "no") else 0
    f |= BRIDGE if e.tags.get("bridge") not in (None, "", "no") else 0
    f |= RAIL if rail else 0
    f |= RAIL_BUSY if rail > 1 else 0
    f |= SEASONAL if e.seasonal else 0
    f |= WET if e.wet else 0
    f |= CLOSED if e.closed else 0
    f |= PRIVATE if C.access_note(e.tags) in ("no", "private", "agricultural", "forestry") else 0
    f |= RIVER if river else 0
    f |= SURFACE_SURE if e.conf == C.HIGH else 0
    return f


class _Names:
    def __init__(self):
        self.index = {"": 0}
        self.items = [""]

    def add(self, s: str) -> int:
        i = self.index.get(s)
        if i is None:
            i = self.index[s] = len(self.items)
            self.items.append(s)
        return i


def encode(net: Network, *, gates: set[int], rail: dict[int, int], river: set[int], border: set[int],
           rivers: list[tuple[str, list[Coord]]]) -> tuple[bytes, int, int]:
    """The binary graph. `gates`, `river`: edge ids; `rail`: edge id → 1 (crossing) or 2 (busy); `border`: node ids."""
    edges = [e for e in net.edges if e.a != e.b or len(e.coords) > 2]
    used = {n for e in edges for n in (e.a, e.b)}

    # Nearby junctions next to each other in memory: rows of 0.05° from south to north.
    def order(n: int):
        lon, lat = net.node_coord[n]
        return math.floor(lat / 0.05), lon, lat, n

    nodes = sorted(used, key=order)
    index = {n: i for i, n in enumerate(nodes)}
    edges.sort(key=lambda e: (min(index[e.a], index[e.b]), max(index[e.a], index[e.b])))

    lat = np.array([round(net.node_coord[n][1] * 1e7) for n in nodes], dtype="<i4")
    lon = np.array([round(net.node_coord[n][0] * 1e7) for n in nodes], dtype="<i4")
    nflags = np.array([NODE_BORDER if n in border else 0 for n in nodes], dtype="u1")
    names = _Names()
    a, b, ln, way, flags, cls, kind, speed, name = ([] for _ in range(9))
    starts, slat, slon = [0], [], []
    for e in edges:
        a.append(index[e.a])
        b.append(index[e.b])
        ln.append(max(1, round(e.length * 10)))
        way.append(e.way & 0xFFFFFFFF)
        flags.append(edge_flags(e, gate=e.id in gates, rail=rail.get(e.id, 0), river=e.id in river))
        cls.append(C.CLASSES.index(e.cls))
        kind.append(HIGHWAYS.index(e.hw))
        speed.append(min(255, max(0, e.speed or 0)))
        name.append(names.add(e.label))
        flat = Flat(*e.coords[0])
        for k in simplify(flat.line(e.coords), SIMPLIFY_M)[1:-1]:
            slon.append(round(e.coords[k][0] * 1e7))
            slat.append(round(e.coords[k][1] * 1e7))
        starts.append(len(slat))
    rname, rstart, rlat, rlon = [], [0], [], []
    for nm, coords in rivers:
        flat = Flat(*coords[0])
        kept = simplify(flat.line(coords), 60.0)
        rname.append(names.add(nm))
        rlat += [round(coords[k][1] * 1e7) for k in kept]
        rlon += [round(coords[k][0] * 1e7) for k in kept]
        rstart.append(len(rlat))
    raw = [s.encode() for s in names.items]
    nstart = np.cumsum([0] + [len(r) for r in raw])
    blob = b"".join(raw)

    out = bytearray(MAGIC)

    def put(values, dtype: str) -> None:
        out.extend(np.asarray(values, dtype=dtype).tobytes())
        out.extend(b"\0" * (-len(out) % 4))

    put([VERSION, len(nodes), len(edges), len(slat), len(raw), len(blob), len(rname), len(rlat)], "<u4")
    put(lat, "<i4"); put(lon, "<i4"); put(nflags, "u1")  # noqa: E702
    for col in (a, b, ln, way, flags):
        put(col, "<u4")
    for col in (cls, kind, speed):
        put(col, "u1")
    put(name, "<u4"); put(starts, "<u4"); put(slat, "<i4"); put(slon, "<i4")  # noqa: E702
    put(nstart, "<u4")
    out.extend(blob)
    out.extend(b"\0" * (-len(out) % 4))
    put(rname, "<u4"); put(rstart, "<u4"); put(rlat, "<i4"); put(rlon, "<i4")  # noqa: E702
    return bytes(out), len(nodes), len(edges)


def write(path: Path, state: str, data_version: str, blob: bytes, nodes: int, edges: int) -> None:
    head = {"format": FORMAT, "version": VERSION, "state": state, "dataVersion": data_version, "nodes": nodes,
            "edges": edges}
    # "data" last, so the app can find it without parsing megabytes of JSON.
    text = json.dumps(head)[:-1] + ', "data": "' + base64.b64encode(blob).decode() + '"}\n'
    path.write_text(text)
