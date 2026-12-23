"""The road graph behind "last gas for X miles": the state's highways and main county roads as a small graph with the
gas stations hung on it (`places-<st>-fuelgraph.json`). The app walks it ahead of the truck.

{"format": "ultimate-chase-fuelgraph", "version": 1, "state": "ND", "dataVersion": …,
 "lat": [Δ int 1e-5 °], "lon": [Δ …]                      nodes, in order
 "end": [node numbers]                                    where the state's road data stops (the state line)
 "a": […], "b": […], "m": [meters]                        edges
 "n": [points between a and b], "g": [Δlat, Δlon, …]      their shapes, each edge starting from node a
 "sid": [station ids], "se": [edge], "sm": [meters from a], "so": [meters off the road]}
"""
from __future__ import annotations

import json
from collections import defaultdict
from pathlib import Path

import shapely

from pipelines.roads.geo import Flat
from pipelines.roads.network import Network
from pipelines.roads.osm import Way

FORMAT, VERSION = "ultimate-chase-fuelgraph", 1
MAIN = {"motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link", "trunk_link", "primary_link",
        "secondary_link", "tertiary_link"}
SIMPLIFY_M = 25
STATION_MAX_M = 5000


def contract(ways: list[Way]) -> tuple[dict, list]:
    """(node → coord, edges [(a, b, meters, coords)]) with the bends between junctions folded into the edges."""
    net = Network.from_ways([w for w in ways if w.tags.get("highway") in MAIN and w.tags.get("access") not in ("no", "private")])
    arms: dict[int, list[int]] = defaultdict(list)
    for i, e in enumerate(net.edges):
        arms[e.a].append(i)
        arms[e.b].append(i)
    keep = {n for n, a in arms.items() if len(a) != 2}
    used = [False] * len(net.edges)
    out = []

    def walk(start: int, i: int):
        coords, n, total = [net.node_coord[start]], start, 0.0
        while True:
            e = net.edges[i]
            used[i] = True
            c = e.coords if e.a == n else e.coords[::-1]
            n = e.b if e.a == n else e.a
            coords += c[1:]
            total += e.length
            if n in keep or n == start:
                return n, total, coords
            nxt = [k for k in arms[n] if not used[k]]
            if not nxt:
                return n, total, coords
            i = nxt[0]

    for n in list(keep):
        for i in arms[n]:
            if not used[i]:
                b, m, c = walk(n, i)
                out.append((n, b, m, c))
    for i, e in enumerate(net.edges):          # loops with no junction
        if not used[i]:
            b, m, c = walk(e.a, i)
            out.append((e.a, b, m, c))
    return net.node_coord, out


def build(ways: list[Way], stations: list[dict], outline, flat: Flat, state: str, version: str) -> dict:
    """`outline`: the state's shape (lon/lat). Loose ends near or past it are where our data stops, not dead ends."""
    coord, edges = contract(ways)
    ids: dict[int, int] = {}
    for a, b, _, _ in edges:
        for n in (a, b):
            ids.setdefault(n, len(ids))
    degree = defaultdict(int)
    for a, b, _, _ in edges:
        degree[a] += 1
        degree[b] += 1
    nodes = list(ids)
    inner = outline.buffer(-0.01)
    pts = shapely.points([coord[n] for n in nodes])
    inside = shapely.contains(inner, pts) if len(nodes) else []
    end = [i for i, n in enumerate(nodes) if degree[n] == 1 and not inside[i]]

    q = lambda v: round(v * 1e5)  # noqa: E731
    lat, lon, pa, po = [], [], 0, 0
    for n in nodes:
        o, a = q(coord[n][0]), q(coord[n][1])
        lat.append(a - pa)
        lon.append(o - po)
        pa, po = a, o
    A, B, M, N, G, lines = [], [], [], [], [], []
    for a, b, m, c in edges:
        ls = shapely.linestrings(flat.line(c))
        lines.append(ls)
        s = shapely.simplify(ls, SIMPLIFY_M)
        mid = [flat.lonlat(x, y) for x, y in list(s.coords)[1:-1]]
        A.append(ids[a])
        B.append(ids[b])
        M.append(round(m))
        N.append(len(mid))
        la, lo = q(coord[a][1]), q(coord[a][0])
        for o, l in mid:
            G += [q(l) - la, q(o) - lo]
            la, lo = q(l), q(o)
    sid, se, sm, so = [], [], [], []
    if lines and stations:
        tree = shapely.STRtree(lines)
        p = shapely.points([flat.xy((s["o"], s["a"])) for s in stations])
        (si, ei), dist = tree.query_nearest(p, max_distance=STATION_MAX_M, return_distance=True, all_matches=False)
        for s, e, d in zip(si, ei, dist):
            along = shapely.line_locate_point(lines[e], p[s])
            sid.append(stations[s]["i"])
            se.append(int(e))
            sm.append(round(float(along) / max(1.0, lines[e].length) * M[e]))
            so.append(round(float(d)))
    return {"format": FORMAT, "version": VERSION, "state": state, "dataVersion": version, "lat": lat, "lon": lon, "end": end,
            "a": A, "b": B, "m": M, "n": N, "g": G, "sid": sid, "se": se, "sm": sm, "so": so}


def write(path: Path, d: dict) -> None:
    path.write_text(json.dumps(d, separators=(",", ":")))
