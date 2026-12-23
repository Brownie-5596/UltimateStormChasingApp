"""Road hazards pipeline (spec 08): the parts that don't change from day to day, for one state.

Outputs (release `layers-hazards`):
  hazards-<st>.pmtiles       vector tiles, layers: deer (highway stretches), crossings (fords and possible low-water
                             crossings)
  hazards-<st>-ahead.json    soil, crossings and deer stretches for the driving alerts and cards (lookup.py)

Today's rain, floods and radar aren't in here: the app downloads those itself.

Options (`--set key=value`): osm=<path to a .osm.pbf> (skip the Geofabrik download).
"""
from __future__ import annotations

import json
import logging
from collections import Counter
from pathlib import Path

from factory import http, tiles
from factory.pipeline import BuildContext, GeoJSONLines, Output, line, point
from pipelines.roads import bridges
from pipelines.roads.geo import Flat, length

from . import crossings, deer, landcover, lookup, osm, soil

PACKAGE = "hazards"
TITLE = "Mud, low water & deer"
ATTRIBUTION = f"© OpenStreetMap contributors (ODbL); USDA-NRCS soils; National Bridge Inventory; {landcover.ATTRIBUTION}"
log = logging.getLogger("pipeline")


def build(ctx: BuildContext) -> list[Output]:
    st = ctx.state
    if ctx.options.get("osm"):
        pbf = Path(ctx.options["osm"])
    else:
        pbf = http.download(st.geofabrik_url, ctx.cache(f"{st.key}-latest.osm.pbf"), tries=6, max_age_hours=20)
    data = osm.read(osm.shrink(pbf, ctx.tmp("hazards.osm.pbf")))
    if not data.roads or not data.streams:
        raise RuntimeError(f"No roads or no streams in {pbf.name}")
    flat = Flat((st.bbox[0] + st.bbox[2]) / 2, (st.bbox[1] + st.bbox[3]) / 2)

    nbi = [(b["lon"], b["lat"]) for b in bridges.fetch(ctx) if b["kind"] == "water" or b["culvert"]]
    if not nbi:
        raise RuntimeError("The bridge inventory came back empty: every bridge would look like a low-water crossing")
    spots = [c for c in crossings.build(data, nbi, flat) if st.near(c["lon"], c["lat"], 0)]
    log.info("Crossings: %s", dict(Counter(c["kind"] for c in spots)))

    stretches = [p for p in deer.pieces(data, flat) if st.near(*p.coords[0], 0)]
    deer.measure(stretches, landcover.LandCover(ctx.cache("landcover")), flat)
    miles = Counter()
    for p in stretches:
        miles[p.level] += length(p.coords) / 1609.344
    zones = deer.zones(stretches, 15, flat)
    log.info("Deer: miles by level %s, %d stretches", {k: round(v) for k, v in sorted(miles.items())}, len(zones))

    highways = [h for h in crossings.paved_highways(data, flat) if st.near(*h[1][0], 0)]
    log.info("Paved highways: %d lines, %d points", len(highways), sum(len(h[1]) for h in highways))

    ground = soil.build(st.bbox, ctx.cache("soil"), lambda url, dest: http.download(url, dest, max_age_hours=24 * 60))
    known = 1 - ground["cells"].count(".") / len(ground["cells"])
    if known < 0.5:
        raise RuntimeError(f"Soil is known for only {known:.0%} of {st.name}")

    with GeoJSONLines(ctx.tmp("deer.geojsonl")) as w:
        for p in zones:
            w.add(line(p.coords), {"level": p.level, "road": p.name, "woods": round(p.woods * 100), "water": round(p.water * 100)},
                  minzoom=7 if p.highway in ("motorway", "trunk", "primary") else 9)
    with GeoJSONLines(ctx.tmp("crossings.geojsonl")) as w:
        for c in spots:
            w.add(point(c["lon"], c["lat"]), {"kind": c["kind"], "c": c["cls"], "road": c["road"], "stream": c["stream"], "dry": c["dry"] or None},
                  minzoom=9 if c["kind"] == "ford" else 11)
    out_tiles = ctx.out / f"hazards-{st.key}.pmtiles"
    header = tiles.build(out_tiles, [tiles.TileLayer(n, ctx.tmp(f"{n}.geojsonl")) for n in ("deer", "crossings")],
                         tiles.TileOptions(min_zoom=7, max_zoom=13, name=f"{st.name} road hazards", attribution=ATTRIBUTION,
                                           description="Ultimate Chase road hazards (spec 08)"))
    out_ahead = ctx.out / f"hazards-{st.key}-ahead.json"
    lookup.write(out_ahead, lookup.encode(st.code, ctx.data_version, ground, spots, zones, highways))

    stats = {"crossings": dict(Counter(f"{c['kind']} {c['cls']}" for c in spots)), "deer_miles": {str(k): round(v) for k, v in sorted(miles.items())},
             "deer_stretches": len(zones), "soil_known": round(known, 3), "soil": dict(Counter(ground["cells"]).most_common())}
    (ctx.out / f"hazards-{st.key}-stats.txt").write_text(json.dumps(stats, indent=1))
    log.info("Stats: %s", json.dumps(stats))
    return [
        Output(out_tiles, f"{st.name} deer and low water", "vector", header.min_zoom, header.max_zoom, list(header.bounds), layers=["deer", "crossings"]),
        Output(out_ahead, f"{st.name} mud, low water and deer alerts", "json",
               notes="Soil, crossings and deer stretches for the driving alerts; not a map file."),
    ]
