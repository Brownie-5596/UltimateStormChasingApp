"""Places pipeline (spec 09): gas stations, hail cover, sturdy buildings, rest areas, the last-gas road graph,
viewpoints and the chaseability hexagons, for one state.

Outputs (release `layers-places`):
  places-<st>.pmtiles           vector tiles, layers: viewpoints, hexes
  places-<st>-points.json       gas, hail cover, sturdy buildings, rest areas (the app filters and draws them)
  places-<st>-fuelgraph.json    main roads with the gas stations on them (see fuelgraph.py)
  places-<st>-views.json        the viewpoints as a list, for "nearby"

Options (`--set key=value`): osm=<path to a .osm.pbf>, terrain=0 (skip ground and trees: no viewpoints), dot=0, atp=0.
"""
from __future__ import annotations

import json
import logging
from pathlib import Path

import shapely

from factory import arcgis, http, tiles
from factory.pipeline import BuildContext, GeoJSONLines, Output, point
from pipelines.roads import classify as C, conflate, osm as roads_osm, rivers, sources
from pipelines.roads.geo import Flat
from pipelines.roads.network import Network
from pipelines.roads.pipeline import _dot_value, _lines

from . import atp, chase, fuelgraph, hexgrid, poi, stations, terrain, views

PACKAGE = "places"
TITLE = "Places, viewpoints and chaseability"
ATTRIBUTION = ("© OpenStreetMap contributors (ODbL); All the Places (CC0); USGS 3DEP; canopy height © Meta and World "
               "Resources Institute (CC BY 4.0); state DOT road data")
COUNTIES = Path(__file__).resolve().parents[3] / "Packages/MapCore/Sources/MapCore/MapResources/data/counties.json"
log = logging.getLogger("pipeline")


def outline(code: str):
    """The state's shape, from the county lines bundled with the app (within about 40 m)."""
    d = json.loads(COUNTIES.read_text())
    k = d["scale"]
    polys = []
    for c in d["counties"]:
        if c["state"] != code:
            continue
        for rings in c["polygons"]:
            shape = []
            for r in rings:
                x = y = 0
                pts = []
                for i in range(0, len(r), 2):
                    x, y = x + r[i], y + r[i + 1]
                    pts.append((x / k, y / k))
                shape.append(pts)
            polys.append(shapely.make_valid(shapely.Polygon(shape[0], shape[1:])))
    return shapely.union_all(polys)


def time_zone():
    from timezonefinder import TimezoneFinder
    tf = TimezoneFinder()

    def of(lon: float, lat: float) -> str | None:
        z = tf.timezone_at(lng=lon, lat=lat) or ""
        # The app reads the zone's name; most of the area is Central, which is left out to keep the file small.
        return None if z == "America/Chicago" else z or None
    return of


def build(ctx: BuildContext) -> list[Output]:
    st, opt = ctx.state, ctx.options
    on = lambda k: str(opt.get(k, "1")).lower() not in ("0", "no", "false")  # noqa: E731
    shape = outline(st.code)
    flat = Flat((st.bbox[0] + st.bbox[2]) / 2, (st.bbox[1] + st.bbox[3]) / 2)
    pbf = Path(opt["osm"]) if opt.get("osm") else http.download(st.geofabrik_url, ctx.cache(f"{st.key}-latest.osm.pbf"),
                                                               tries=6, max_age_hours=20)

    # 1. Gas, cover, sturdy buildings.
    found = poi.read(poi.shrink(pbf, ctx.tmp("places.osm.pbf")))
    chains = atp.fetch(ctx) if on("atp") else []
    near = shape.buffer(0.01)
    shapely.prepare(near)
    chains = [c for c in chains if near.contains(shapely.points(c.lon, c.lat))]
    places = [p for p in found.places if near.contains(shapely.points(p.lon, p.lat))]
    gas = stations.merge([p for p in places if p.kind == poi.GAS], chains)
    kept = poi.reachable(gas + [p for p in places if p.kind != poi.GAS], found.border, found.closed_off,
                         lambda p: "chain" in p.extra or bool(p.tags.get("brand")))
    recs = stations.records(kept, found.towns, found.roofs, time_zone())
    out_points = ctx.out / f"places-{st.key}-points.json"
    out_points.write_text(json.dumps({"format": "ultimate-chase-places", "version": 1, "state": st.code,
                                      "dataVersion": ctx.data_version, "items": recs}, separators=(",", ":"), ensure_ascii=False))
    cover = stations.coverage(recs)
    log.info("Places: %s", cover)

    # 2. The last-gas graph.
    data = roads_osm.read(roads_osm.shrink(pbf, ctx.tmp("roads.osm.pbf")))
    out_graph = ctx.out / f"places-{st.key}-fuelgraph.json"
    graph = fuelgraph.build(data.roads, [r for r in recs if r["k"] == poi.GAS], shape, flat, st.code, ctx.data_version)
    fuelgraph.write(out_graph, graph)
    log.info("Last-gas graph: %d junctions, %d roads, %d stations, %d ends at the state line (%.1f MB)", len(graph["lat"]),
             len(graph["a"]), len(graph["sid"]), len(graph["end"]), out_graph.stat().st_size / 1e6)

    # 3. Road surfaces, the same way the roads pipeline does it.
    net = Network.from_ways(data.roads)
    for e in net.edges:
        e.cls, e.conf, e.why = C.osm_surface(e.tags)
    src = sources.SURFACE.get(st.code)
    if src and on("dot"):
        feats = arcgis.features(src.url, src.where, [src.field], cache=ctx.cache(f"dot-surface-{st.key}.geojsonl"))
        index = conflate.LineIndex(flat, _lines(feats, lambda p: _dot_value(st.code, p.get(src.field))))
        conflate.apply(net, index, lambda e, v: {"cls": v[0]}, only=lambda e: e.hw not in C.MAJOR)
    river_pieces, _ = rivers.build(data.rivers, net, flat)

    # 4. Ground and trees, viewpoints.
    ter, spots = None, []
    if on("terrain"):
        ter = terrain.load(ctx.cache("terrain"), st.bbox, workers=int(opt.get("workers", 4)))
        stop = [e for e in net.edges if e.hw not in ("motorway", "track") and not e.hw.endswith("_link") and e.cls not in C.ROUGH
                and C.access_note(e.tags) not in ("no", "private", "agricultural")]
        cands = [c for c in views.candidates(stop, ter, st.bbox) if shape.contains(shapely.points(c["lon"], c["lat"]))]
        if cands:
            spots = views.best(cands, views.look(ter, [c["lon"] for c in cands], [c["lat"] for c in cands]))
        log.info("Viewpoints: %d", len(spots))

    # 5. Chaseability.
    hexes = chase.build(net.edges, river_pieces, flat, shape, ter)

    # 6. Files.
    t = lambda name: ctx.tmp(f"{name}.geojsonl")  # noqa: E731
    with GeoJSONLines(t("viewpoints")) as w:
        for k, c in enumerate(spots):
            e = c["edge"]
            props = {f"v{i}": v for i, v in enumerate(c["view"])}
            props.update(road=e.label, sf=e.cls, rise=round(c["rise"] * 3.28084))
            w.add(point(c["lon"], c["lat"]), props, minzoom=7 if c["mean"] >= 12 else 9, fid=k + 1)
    with GeoJSONLines(t("hexes")) as w:
        for cid, p in hexes:
            ring = [[round(x, 5), round(y, 5)] for x, y in hexgrid.ring(cid)]
            w.add({"type": "Polygon", "coordinates": [ring]}, p, fid=cid)
    out_tiles = ctx.out / f"places-{st.key}.pmtiles"
    h = tiles.build(out_tiles, [tiles.TileLayer(n, t(n)) for n in ("viewpoints", "hexes") if t(n).stat().st_size],
                    tiles.TileOptions(min_zoom=4, max_zoom=11, name=f"{st.name} places", attribution=ATTRIBUTION,
                                      description="Ultimate Chase places layer (spec 09)",
                                      # Every hexagon and spot stays: no thinning at low zooms.
                                      extra=["--drop-rate=1", "--no-tiny-polygon-reduction"]))
    out_views = ctx.out / f"places-{st.key}-views.json"
    out_views.write_text(json.dumps({
        "format": "ultimate-chase-views", "version": 1, "state": st.code, "dataVersion": ctx.data_version,
        "lat": [round(c["lat"], 5) for c in spots], "lon": [round(c["lon"], 5) for c in spots],
        "road": [c["edge"].label for c in spots], "sf": [c["edge"].cls for c in spots],
        "rise": [round(c["rise"] * 3.28084) for c in spots], "view": [c["view"] for c in spots]},
        separators=(",", ":"), ensure_ascii=False))

    stats = {**cover, "graph_edges": len(graph["a"]), "graph_ends": len(graph["end"]), "viewpoints": len(spots),
             "hexes": len(hexes), "hex_surface_known": sum("sf" in p for _, p in hexes)}
    (ctx.out / f"places-{st.key}-stats.txt").write_text(json.dumps(stats, indent=1))
    log.info("Stats: %s", json.dumps(stats))
    return [
        Output(out_tiles, f"{st.name} viewpoints and chaseability", "vector", h.min_zoom, h.max_zoom, list(h.bounds),
               layers=["viewpoints", "hexes"]),
        Output(out_points, f"{st.name} gas, hail cover and buildings", "json", notes="Read by the app; not a map file."),
        Output(out_graph, f"{st.name} last-gas roads", "json", notes="Main roads with gas stations, for the last-gas warning."),
        Output(out_views, f"{st.name} viewpoint list", "json", notes="Read by the app; not a map file."),
    ]
