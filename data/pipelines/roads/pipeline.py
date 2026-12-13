"""Roads pipeline (spec 03): road type and surface with transitions, speed limits, dead ends, gates, minimum
maintenance, railroads and crossings, bridges, big rivers and their crossings, stop signs and uncontrolled
intersections, for one state.

Outputs (release `layers-roads`):
  roads-<st>.pmtiles        vector tiles, layers: roads, changes, junctions, deadends, gates, railroads,
                            crossings, bridges, rivers, river_crossings
  roads-<st>-ahead.json     the driving-alert index (see ahead.py)
  roads-<st>-surface.json   the unpaved-roads lookup for surface detection (see surface.py)

Options (`--set key=value`): osm=<path to a .osm.pbf> (skip the Geofabrik download), dot=0 (skip state DOT
layers), rail=0, bridges=0.
"""
from __future__ import annotations

import json
import logging
from collections import Counter

from factory import arcgis, http, tiles
from factory.pipeline import BuildContext, GeoJSONLines, Output, line, point

from . import ahead, bridges, classify as C, conflate, corrections, osm, rail, rivers, sources, surface
from .geo import Flat
from .network import Edge, Network

PACKAGE = "roads"
TITLE = "Roads"
log = logging.getLogger("pipeline")

ATTRIBUTION = ("© OpenStreetMap contributors (ODbL); state DOT road data; FRA crossing inventory; "
               "National Bridge Inventory; NTAD rail lines")


def build(ctx: BuildContext) -> list[Output]:
    st = ctx.state
    opt = ctx.options
    on = lambda k: str(opt.get(k, "1")).lower() not in ("0", "no", "false")  # noqa: E731
    if st.code == "NE":  # TEMPORARY spec 22 proof run: no OpenStreetMap download
        from . import ndot_proof
        return ndot_proof.proof(ctx)

    # 1. OpenStreetMap: roads, rivers, stop signs, gates.
    pbf = opt.get("osm")
    if pbf:
        from pathlib import Path
        pbf = Path(pbf)
    else:
        pbf = http.download(st.geofabrik_url, ctx.cache(f"{st.key}-latest.osm.pbf"), tries=6, max_age_hours=20)
    small = osm.shrink(pbf, ctx.tmp("roads.osm.pbf"))
    data = osm.read(small)
    net = Network.from_ways(data.roads)
    flat = Flat((st.bbox[0] + st.bbox[2]) / 2, (st.bbox[1] + st.bbox[3]) / 2)
    for e in net.edges:
        e.cls, e.conf, e.why = C.osm_surface(e.tags)
        e.src = "OpenStreetMap" if not e.why.startswith("Census") else "Census TIGER (via OpenStreetMap)"
        e.speed = C.parse_maxspeed(e.tags.get("maxspeed"))
        e.speed_src = "OpenStreetMap" if e.speed else None
        e.seasonal = C.is_seasonal(e.tags)
    log.info("Network: %d edges, %d junction nodes", len(net.edges), sum(1 for a in net.arms.values() if len(a) >= 3))

    # 2. The state DOT's surface layer (primary where it exists).
    src = sources.SURFACE.get(st.code)
    if src and on("dot"):
        feats = arcgis.features(src.url, src.where, [src.field], cache=ctx.cache(f"dot-surface-{st.key}.geojsonl"))
        index = conflate.LineIndex(flat, _lines(feats, lambda p: _dot_value(st.code, p.get(src.field))))
        matched, cut = conflate.apply(
            net, index,
            lambda e, v: {"cls": v[0], "conf": C.HIGH, "src": src.label, "why": f"{src.label}: {v[1]}"},
            only=lambda e: e.hw not in C.MAJOR)
        log.info("DOT surface: %d edges matched, %d cut where the surface changes", matched, cut)

    # 3. Posted speeds from official layers.
    for s in sources.SPEED.get(st.code, []) if on("dot") else []:
        feats = arcgis.features(s.url, s.where, [s.field], cache=ctx.cache(f"speed-{s.field}-{st.key}.geojsonl"))
        index = conflate.LineIndex(flat, _lines(feats, lambda p: _mph(p.get(s.field))))
        matched, _ = conflate.apply(net, index, lambda e, v, s=s: {"speed": v, "speed_src": s.label},
                                    only=lambda e: e.speed is None, split=False, max_dist=15)
        log.info("Speeds from %s: %d edges", s.label, matched)

    # 4. The owner's corrections.
    corrections.apply(net, flat, corrections.load(state=st.code))

    # 5. Topology: intersections, transitions, dead ends, gates.
    node_edges = net.node_to_edge()
    inter, junctions = net.intersections(data.nodes, node_edges)
    trans, change_points = net.transitions()
    dead, dead_points = net.dead_ends(st.bbox, data.nodes)
    gates = net.gates(data.nodes, node_edges)
    log.info("Intersections: %d approaches at %d junctions %s", len(inter), len(junctions),
             dict(Counter(j.kind for j in junctions)))
    log.info("Transitions: %d %s; dead ends: %d; gates: %d", len(trans), dict(Counter(r.kind for r in trans)),
             len(dead_points), len(gates))

    # 6. Rail, bridges, rivers.
    crossing_rows = rail.crossings(ctx) if on("rail") else []
    rail_lines = rail.lines(ctx) if on("rail") else []
    bridge_rows = bridges.fetch(ctx) if on("bridges") else []
    river_pieces, river_crossings = rivers.build(data.rivers, net, flat)

    # 7. Write the tile layers.
    t = lambda name: ctx.tmp(f"{name}.geojsonl")  # noqa: E731
    with GeoJSONLines(t("roads")) as w:
        for e in net.edges:
            w.add(line(e.coords), _road_props(e, st.code), minzoom=C.min_zoom(e.hw, e.cls), fid=e.id)
    with GeoJSONLines(t("changes")) as w:
        for lon, lat, a, b, label in change_points:
            w.add(point(lon, lat), {"from": a, "to": b, "label": label}, minzoom=11)
    with GeoJSONLines(t("junctions")) as w:
        for j in junctions:
            w.add(point(j.lon, j.lat), {"kind": j.kind, "posted": 1 if j.posted else 0, "detail": j.detail}, minzoom=12)
    with GeoJSONLines(t("deadends")) as w:
        for lon, lat, name, meters in dead_points:
            w.add(point(lon, lat), {"name": name, "len_mi": round(meters / 1609.344, 1)}, minzoom=11)
    with GeoJSONLines(t("gates")) as w:
        for g in gates:
            w.add(point(g.lon, g.lat), {"what": g.text}, minzoom=12)
    with GeoJSONLines(t("railroads")) as w:
        for coords, props in rail_lines:
            w.add(line(coords), props, minzoom=6 if props["main"] else 9)
    with GeoJSONLines(t("crossings")) as w:
        for c in crossing_rows:
            props = {k: v for k, v in c.items() if k not in ("lat", "lon")}
            props["busy"] = 1 if c["busy"] else 0
            props["warn_text"] = rail.WARNING_WORDS[c["warn"]]
            w.add(point(c["lon"], c["lat"]), props, minzoom=11)
    with GeoJSONLines(t("bridges")) as w:
        for b in bridge_rows:
            props = {k: v for k, v in b.items() if k not in ("lat", "lon")}
            w.add(point(b["lon"], b["lat"]), props, minzoom=13 if b["culvert"] else 10)
    with GeoJSONLines(t("rivers")) as w:
        for coords, props in river_pieces:
            w.add(line(coords), props, minzoom=5)
    with GeoJSONLines(t("river_crossings")) as w:
        for c in river_crossings:
            props = {k: v for k, v in c.items() if k not in ("lat", "lon", "along")}
            props["bridge"] = 1 if c["bridge"] else 0
            w.add(point(c["lon"], c["lat"]), props, minzoom=7)

    layer_names = ["roads", "changes", "junctions", "deadends", "gates", "railroads", "crossings", "bridges", "rivers",
                   "river_crossings"]
    out_tiles = ctx.out / f"roads-{st.key}.pmtiles"
    header = tiles.build(out_tiles, [tiles.TileLayer(n, t(n)) for n in layer_names],
                         tiles.TileOptions(min_zoom=5, max_zoom=14, name=f"{st.name} roads", attribution=ATTRIBUTION,
                                           description="Ultimate Chase roads layer (spec 03)"))

    # 8. The driving-alert index.
    records = inter + trans + dead + gates + rail.crossing_records(crossing_rows)
    out_ahead = ctx.out / f"roads-{st.key}-ahead.json"
    d = ahead.write(out_ahead, records, st.code, ctx.data_version)
    log.info("Ahead index: %d records (%.1f MB) %s", d["count"], out_ahead.stat().st_size / 1e6,
             dict(Counter(r.kind for r in records)))

    # 9. The unpaved-roads lookup for surface detection.
    out_surface = ctx.out / f"roads-{st.key}-surface.json"
    sd = surface.write(out_surface, net.edges, st.code, ctx.data_version)
    log.info("Surface lookup: %d lines (%.1f MB)", sd["count"], out_surface.stat().st_size / 1e6)

    stats = {
        "edges": len(net.edges),
        "miles_by_class": {k: round(v / 1609.344) for k, v in _miles(net.edges).items()},
        "miles_by_source": {k: round(v / 1609.344) for k, v in _miles(net.edges, key="src").items()},
        "posted_speed_miles": round(sum(e.length for e in net.edges if e.speed) / 1609.344),
        "junctions": dict(Counter(j.kind for j in junctions)),
        "ahead_records": dict(Counter(r.kind for r in records)),
        "rail_crossings": len(crossing_rows), "bridges": len(bridge_rows), "river_crossings": len(river_crossings),
    }
    (ctx.out / f"roads-{st.key}-stats.txt").write_text(json.dumps(stats, indent=1))
    log.info("Stats: %s", json.dumps(stats))

    return [
        Output(out_tiles, f"{st.name} roads", "vector", header.min_zoom, header.max_zoom, list(header.bounds),
               layers=layer_names),
        Output(out_ahead, f"{st.name} driving alerts", "json", notes="Driving-alert index (stop signs, pavement "
               "ends, dead ends, crossings) read by the app; not a map file."),
        Output(out_surface, f"{st.name} unpaved roads lookup", "json", notes="Roads not known to be paved, for the "
               "app's surface detection; not a map file."),
    ]


def _lines(feats, value_of):
    for f in feats:
        v = value_of(f.get("properties") or {})
        if v is None:
            continue
        g = f.get("geometry") or {}
        parts = g.get("coordinates") or []
        if g.get("type") == "LineString":
            parts = [parts]
        elif g.get("type") != "MultiLineString":
            continue
        for part in parts:
            if len(part) >= 2:
                yield [tuple(c[:2]) for c in part], v


def _dot_value(state: str, raw):
    cls = C.dot_surface(state, raw)
    return (cls, str(raw).strip()) if cls else None


def _mph(v):
    try:
        n = int(float(v))
    except (TypeError, ValueError):
        return None
    return n if 5 <= n <= 85 else None


def _miles(edges: list[Edge], key: str = "cls") -> dict:
    out: dict[str, float] = {}
    for e in edges:
        k = getattr(e, key)
        out[k] = out.get(k, 0.0) + e.length
    return out


def _road_props(e: Edge, state: str) -> dict:
    p = {
        "c": e.cls, "hw": e.hw, "nm": e.tags.get("name"), "ref": e.tags.get("ref"), "src": e.src, "conf": e.conf,
        "why": e.why, "osm": e.way,
        "spd": e.speed, "spds": e.speed_src,
    }
    if not e.speed:
        p["spdd"] = C.default_speed(state, e.cls)
        law = C.SPEED_DEFAULTS.get(state, {}).get("law")
        if law:
            p["spdl"] = law
    if e.dead:
        p["dead"] = 1
    if e.seasonal:
        p["seas"] = 1
    if e.tags.get("bridge") == "yes":
        p["br"] = 1
    if e.oneway:
        p["ow"] = 1
    acc = C.access_note(e.tags)
    if acc:
        p["acc"] = acc
    if e.wet:
        p["wet"] = 1
    if e.closed:
        p["closed"] = 1
    if e.corrected:
        p["cor"] = e.corrected
    return p
