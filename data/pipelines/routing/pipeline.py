"""Routing pipeline (spec 10): the road network of one state as a graph the app searches with no signal (escape check,
intercept calculator, routes). Everything about the roads comes from the roads pipeline (spec 03): the same
OpenStreetMap extract, state DOT surfaces, posted speeds and your corrections.

Output (release `layers-routing`): routing-<st>.json (see graph.py).

Options (`--set key=value`): osm=<path to a .osm.pbf>, poly=<path to a Geofabrik .poly>, dot=0, rail=0.
"""
from __future__ import annotations

import json
import logging
import re
from collections import Counter
from pathlib import Path

import numpy as np
import shapely

from factory import arcgis, http
from factory.pipeline import BuildContext, Output
from pipelines.roads import classify as C
from pipelines.roads import conflate, corrections, osm, rail, rivers, sources
from pipelines.roads.geo import Flat
from pipelines.roads.network import Network
from pipelines.roads.pipeline import _dot_value, _lines, _mph

from . import graph

PACKAGE = "routing"
TITLE = "Routing roads"
log = logging.getLogger("pipeline")

RAIL_MAX_M = 40.0        # a crossing belongs to the nearest road within this distance
BORDER_M = 400.0         # nodes this close to the state line may continue in the next state's file


def build(ctx: BuildContext) -> list[Output]:
    st, opt = ctx.state, ctx.options
    on = lambda k: str(opt.get(k, "1")).lower() not in ("0", "no", "false")  # noqa: E731
    if opt.get("osm"):
        pbf = Path(opt["osm"])
    else:
        pbf = http.download(st.geofabrik_url, ctx.cache(f"{st.key}-latest.osm.pbf"), tries=6, max_age_hours=20)
    if opt.get("poly"):
        poly = Path(opt["poly"])
    else:
        poly = http.download(st.geofabrik_url.replace("-latest.osm.pbf", ".poly"), ctx.cache(f"{st.key}.poly"), tries=6)
    data = osm.read(osm.shrink(pbf, ctx.tmp("roads.osm.pbf")))
    net = Network.from_ways(data.roads)
    flat = Flat((st.bbox[0] + st.bbox[2]) / 2, (st.bbox[1] + st.bbox[3]) / 2)
    for e in net.edges:
        e.cls, e.conf, e.why = C.osm_surface(e.tags)
        e.speed = C.parse_maxspeed(e.tags.get("maxspeed"))
        e.seasonal = C.is_seasonal(e.tags)

    src = sources.SURFACE.get(st.code)
    if src and on("dot"):
        feats = arcgis.features(src.url, src.where, [src.field], cache=ctx.cache(f"dot-surface-{st.key}.geojsonl"))
        index = conflate.LineIndex(flat, _lines(feats, lambda p: _dot_value(st.code, p.get(src.field))))
        matched, cut = conflate.apply(net, index, lambda e, v: {"cls": v[0], "conf": C.HIGH, "src": src.label},
                                      only=lambda e: e.hw not in C.MAJOR)
        log.info("DOT surface: %d edges matched, %d cut", matched, cut)
    for s in sources.SPEED.get(st.code, []) if on("dot") else []:
        feats = arcgis.features(s.url, s.where, [s.field], cache=ctx.cache(f"speed-{s.field}-{st.key}.geojsonl"))
        index = conflate.LineIndex(flat, _lines(feats, lambda p: _mph(p.get(s.field))))
        conflate.apply(net, index, lambda e, v: {"speed": v}, only=lambda e: e.speed is None, split=False, max_dist=15)
    corrections.apply(net, flat, corrections.load(state=st.code))

    node_edges = net.node_to_edge()
    gates = {node_edges[s.id].id for s in data.nodes.values() if s.kind == "gate" and s.id in node_edges}
    crossings = rail.crossings(ctx) if on("rail") else []
    rail_edges = snap_crossings(net, flat, crossings)
    pieces, _ = rivers.build(data.rivers, net, flat)
    river_lines = [(p["name"], c) for c, p in pieces]
    river_edges = crossing_edges(net, flat, [c for _, c in river_lines])
    border = border_nodes(net, flat, read_poly(poly.read_text()))

    blob, n, m = graph.encode(net, gates=gates, rail=rail_edges, river=river_edges, border=border, rivers=river_lines)
    out = ctx.out / f"routing-{st.key}.json"
    graph.write(out, st.code, ctx.data_version, blob, n, m)
    stats = {"nodes": n, "edges": m, "binary_mb": round(len(blob) / 1e6, 1), "file_mb": round(out.stat().st_size / 1e6, 1),
             "miles_by_class": {k: round(sum(e.length for e in net.edges if e.cls == k) / 1609.344) for k in C.CLASSES},
             "gates": len(gates), "rail_crossings": len(crossings), "rail_edges": len(rail_edges),
             "river_edges": len(river_edges), "border_nodes": len(border),
             "fords": sum(1 for e in net.edges if e.tags.get("ford") not in (None, "", "no")),
             "kinds": dict(Counter(e.hw for e in net.edges))}
    (ctx.out / f"routing-{st.key}-stats.txt").write_text(json.dumps(stats, indent=1))
    log.info("Stats: %s", json.dumps(stats))
    return [Output(out, f"{st.name} routing roads", "json", bounds=list(st.bbox),
                   notes="Road network for offline routes (escape check, intercept calculator); not a map file.")]


def snap_crossings(net: Network, flat: Flat, crossings: list[dict]) -> dict[int, int]:
    """Edge id → 1 (a railroad crossing on it) or 2 (a busy line)."""
    if not crossings or not net.edges:
        return {}
    tree = shapely.STRtree([shapely.linestrings(flat.line(e.coords)) for e in net.edges])
    pts = shapely.points(np.array([flat.xy((c["lon"], c["lat"])) for c in crossings]))
    hit = tree.query_nearest(pts, max_distance=RAIL_MAX_M, all_matches=False)
    out: dict[int, int] = {}
    for i, k in zip(*hit):
        out[int(k)] = max(out.get(int(k), 0), 2 if crossings[int(i)]["busy"] else 1)
    return out


def crossing_edges(net: Network, flat: Flat, lines: list) -> set[int]:
    """Edges that cross a big river."""
    if not lines:
        return set()
    tree = shapely.STRtree([shapely.linestrings(flat.line(e.coords)) for e in net.edges])
    hit = tree.query([shapely.linestrings(flat.line(c)) for c in lines], predicate="intersects")
    return {int(k) for k in hit[1]}


def read_poly(text: str) -> list[tuple[bool, list[tuple[float, float]]]]:
    """Osmosis .poly: [(is a hole, [(lon, lat), …])]."""
    rings, cur, hole = [], None, False
    for raw in text.splitlines()[1:]:
        s = raw.strip()
        if s == "END":
            if cur is not None:
                rings.append((hole, cur))
            cur = None
        elif cur is None:
            cur, hole = [], s.startswith("!")
        else:
            x, y = re.split(r"\s+", s)[:2]
            cur.append((float(x), float(y)))
    return rings


def border_nodes(net: Network, flat: Flat, rings) -> set[int]:
    """Nodes outside the state's extract outline or within BORDER_M of it."""
    shells = [shapely.Polygon(flat.line(r)) for hole, r in rings if not hole]
    holes = [shapely.Polygon(flat.line(r)) for hole, r in rings if hole]
    inside = shapely.union_all(shells)
    if holes:
        inside = inside.difference(shapely.union_all(holes))
    inside = inside.buffer(-BORDER_M)
    shapely.prepare(inside)
    ids = list({n for e in net.edges for n in (e.a, e.b)})
    xy = np.array([flat.xy(net.node_coord[n]) for n in ids])
    ok = shapely.contains_xy(inside, xy[:, 0], xy[:, 1])
    return {n for n, good in zip(ids, ok) if not good}
