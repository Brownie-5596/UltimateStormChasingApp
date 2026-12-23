"""Builds MapCore's bundled border files (spec 23): state, county, country and NWS office-area lines for the whole U.S.

Outputs (in MapResources/data/):
  borders.pmtiles  vector tiles, zooms 0-10 (the map overzooms past 10). Source layers:
                     states          state lines (only where two states meet: no coastlines)
                     counties        county lines inside a state (not repeated where a state line already is)
                     country         the U.S. land borders with Canada and Mexico
                     cwa             NWS office areas (County Warning Areas), where two offices meet
                     county_labels   one point per county (name, fips, state), from zoom 6
                     cwa_labels      one point per office (wfo: "FGF"), from zoom 5
  counties.json    every county's outline for "which county am I in" (taps, "Entering Clay County"), compact:
                     {"format": "us-counties", "version": 1, "source": "...", "scale": 10000,
                      "counties": [{"fips": "38017", "name": "Cass County", "state": "ND",
                                    "polygons": [[[x0, y0, dx, dy, ...], [hole...]], ...]}]}
                   Each ring is integers (degrees x scale): the first point, then the change from the point before.
                   Simplified to about 40 m.

Usage (Python 3.11+, `pip install -r requirements.txt`, tippecanoe 2.x on the PATH):
    python make_borders.py --counties cb_2024_us_county_500k.shp --cwa w_16ap26.shp \
        --country ne_10m_admin_0_boundary_lines_land.geojson --out ../../Sources/MapCore/MapResources/data

Sources (all public domain):
  https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_county_500k.zip  (U.S. Census Bureau, 1:500,000)
  https://www.weather.gov/gis/CWABounds                                      (NWS County Warning Areas)
  https://www.naturalearthdata.com  ne_10m_admin_0_boundary_lines_land      (Natural Earth)

NWS office lines are county lines too: each county goes to the office whose area covers most of it.

Lines are found by counting polygon edges: an edge two counties share is a county line (same state) or a state line
(different states); an edge only one county has is a coastline or the national border and is left out. The Census
cartographic files share vertices exactly along common edges, so this needs no snapping.
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

import shapefile  # pyshp
from shapely import make_valid
from shapely.geometry import LineString, MultiLineString, shape as to_shape
from shapely.ops import linemerge, polylabel
from shapely.strtree import STRtree

SCALE = 10_000
INDEX_TOLERANCE = 0.0004  # degrees, about 40 m: the county index for taps and "entering" hints
# 50 states, DC and Puerto Rico (not the Pacific territories or the Virgin Islands).
SKIP_STATES = {"AS", "GU", "MP", "VI", "UM"}
MAX_ZOOM = 10
MINZOOM_KEY = "_minz"     # a name's first zoom, taken out again before the file is saved


def polygons(geom) -> list:
    if geom.geom_type == "Polygon":
        return [geom]
    return [g for g in getattr(geom, "geoms", []) if g.geom_type == "Polygon"]


def rings_of(geom) -> list[list[tuple[float, float]]]:
    out = []
    for p in polygons(geom):
        out.append(list(p.exterior.coords))
        out.extend(list(r.coords) for r in p.interiors)
    return out


def shared_edges(items: list[tuple[str, object]]) -> dict[tuple, list[str]]:
    """Edge (sorted point pair) → the keys of the shapes that have it."""
    edges: dict[tuple, list[str]] = defaultdict(list)
    for key, geom in items:
        for ring in rings_of(geom):
            for a, b in zip(ring, ring[1:]):
                if a == b:
                    continue
                e = (a, b) if a < b else (b, a)
                edges[e].append(key)
    return edges


def merged_lines(segments: list[tuple]) -> list[LineString]:
    if not segments:
        return []
    merged = linemerge(MultiLineString([list(s) for s in segments]))
    return list(merged.geoms) if merged.geom_type == "MultiLineString" else [merged]


def write_lines(path: Path, lines: list[LineString], props: dict | None = None) -> int:
    with path.open("w") as f:
        for line in lines:
            f.write(json.dumps({"type": "Feature", "properties": props or {},
                                "geometry": {"type": "LineString", "coordinates": [[round(x, 6), round(y, 6)] for x, y in line.coords]}}))
            f.write("\n")
    return len(lines)


def write_points(path: Path, points: list[tuple[tuple[float, float], dict]], minzoom: int) -> None:
    with path.open("w") as f:
        for (x, y), props in points:
            # Not tippecanoe's own per-feature "minzoom": version 2.49 (Ubuntu's) then keeps one name per tile.
            f.write(json.dumps({"type": "Feature", "properties": {**props, MINZOOM_KEY: minzoom},
                                "geometry": {"type": "Point", "coordinates": [round(x, 5), round(y, 5)]}}))
            f.write("\n")


def label_point(geom) -> tuple[float, float]:
    biggest = max(polygons(geom), key=lambda p: p.area)
    try:
        p = polylabel(biggest, tolerance=0.002)
    except Exception:
        p = biggest.representative_point()
    return (p.x, p.y)


def encode_ring(ring) -> list[int]:
    pts: list[tuple[int, int]] = []
    for lon, lat in ring:
        q = (round(lon * SCALE), round(lat * SCALE))
        if not pts or pts[-1] != q:
            pts.append(q)
    if len(pts) < 4:
        return []
    flat = [pts[0][0], pts[0][1]]
    for (px, py), (x, y) in zip(pts, pts[1:]):
        flat += [x - px, y - py]
    return flat


def index_entry(fips: str, name: str, state: str, geom) -> dict | None:
    simple = geom.simplify(INDEX_TOLERANCE, preserve_topology=True)
    polys = []
    for p in polygons(simple):
        outer = encode_ring(p.exterior.coords)
        if not outer:
            continue
        holes = [h for h in (encode_ring(r.coords) for r in p.interiors) if h]
        polys.append([outer] + holes)
    if not polys:
        return None
    return {"fips": fips, "name": name, "state": state, "polygons": polys}


def read_counties(path: Path):
    r = shapefile.Reader(str(path))
    out = []
    for sr in r.iterShapeRecords():
        rec = sr.record.as_dict()
        state = rec["STUSPS"]
        if state in SKIP_STATES:
            continue
        geom = to_shape(sr.shape.__geo_interface__)
        if not geom.is_valid:
            geom = make_valid(geom)
        out.append({"fips": rec["GEOID"], "name": rec["NAME"], "full": rec["NAMELSAD"], "state": state, "geom": geom})
    return out


def read_cwas(path: Path):
    r = shapefile.Reader(str(path))
    out = []
    for sr in r.iterShapeRecords():
        rec = sr.record.as_dict()
        geom = to_shape(sr.shape.__geo_interface__)
        if not geom.is_valid:
            geom = make_valid(geom)
        out.append({"wfo": rec["WFO"], "geom": geom})
    return out


def read_country(path: Path) -> list[LineString]:
    data = json.loads(path.read_text())
    lines: list[LineString] = []
    for f in data["features"]:
        p = f["properties"]
        sides = {p.get("ADM0_A3_L"), p.get("ADM0_A3_R")}
        if "USA" not in sides or not sides & {"CAN", "MEX"}:
            continue
        g = to_shape(f["geometry"])
        lines.extend(list(g.geoms) if g.geom_type == "MultiLineString" else [g])
    return lines


def tippecanoe(out: Path, layers: dict[str, Path]) -> None:
    exe = shutil.which("tippecanoe")
    if not exe:
        sys.exit("tippecanoe 2.x is needed (Ubuntu: sudo apt-get install tippecanoe)")
    join = shutil.which("tile-join")
    if not join:
        sys.exit("tile-join is needed (it comes with tippecanoe)")
    raw = out.with_name("raw-" + out.name)
    first = ["any", ["!has", MINZOOM_KEY]] + [["all", ["==", MINZOOM_KEY, z], [">=", "$zoom", z]] for z in range(MAX_ZOOM + 1)]
    cmd = [exe, "-o", str(raw), "--force", "--quiet", "-Z0", f"-z{MAX_ZOOM}",
           "-n", "U.S. borders", "-A", "U.S. Census Bureau; NWS; Natural Earth",
           # Lines stay connected and nothing is dropped: borders must be complete at every zoom.
           "--no-feature-limit", "--no-tile-size-limit", "--simplification=4",
           # Full detail at the last zoom (about 10 m), which the map stretches when you zoom in further.
           "--simplify-only-low-zooms",
           # Every name from its first zoom on (the map leaves out the ones that would overlap).
           "--drop-rate=1", "-j", json.dumps({name: first for name in layers})]
    for name, path in layers.items():
        cmd += ["-L", f"{name}:{path}"]
    try:
        subprocess.run(cmd, check=True)
        subprocess.run([join, "-o", str(out), "--force", "--quiet", "--no-tile-size-limit", "-x", MINZOOM_KEY, str(raw)], check=True)
    finally:
        raw.unlink(missing_ok=True)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--counties", type=Path, required=True)
    ap.add_argument("--cwa", type=Path, required=True)
    ap.add_argument("--country", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--work", type=Path, default=Path("build/borders"))
    a = ap.parse_args()
    a.work.mkdir(parents=True, exist_ok=True)
    a.out.mkdir(parents=True, exist_ok=True)

    counties = read_counties(a.counties)
    print(f"{len(counties)} counties")
    state_of = {c["fips"]: c["state"] for c in counties}
    edges = shared_edges([(c["fips"], c["geom"]) for c in counties])
    state_segs, county_segs, odd = [], [], 0
    for e, keys in edges.items():
        if len(keys) == 1:
            continue  # coast, lake shore or the national border
        if len(keys) > 2:
            odd += 1
        if len({state_of[k] for k in keys}) > 1:
            state_segs.append(e)
        else:
            county_segs.append(e)
    print(f"edges: {len(edges)}, state {len(state_segs)}, county {len(county_segs)}, shared by 3+: {odd}")
    state_lines = merged_lines(state_segs)
    county_lines = merged_lines(county_segs)

    # NWS office areas follow county lines, but the NWS file's vertices don't match the Census file's: give each
    # county to the office that covers most of it, then an edge between counties of two offices is an office line.
    # (The few counties two offices split are drawn as one office's.)
    cwas = read_cwas(a.cwa)
    tree = STRtree([c["geom"] for c in cwas])
    wfo_of: dict[str, str] = {}
    for c in counties:
        best, best_area = None, 0.0
        for i in tree.query(c["geom"]):
            area = c["geom"].intersection(cwas[int(i)]["geom"]).area
            if area > best_area:
                best, best_area = cwas[int(i)]["wfo"], area
        wfo_of[c["fips"]] = best or "?"
    cwa_segs = [e for e, keys in edges.items() if len(keys) > 1 and len({wfo_of[k] for k in keys}) > 1]
    cwa_lines = merged_lines(cwa_segs)
    print(f"cwa: {len(cwas)} areas, {len(cwa_segs)} edges → {len(cwa_lines)} lines; unassigned counties: "
          f"{sorted(f for f, w in wfo_of.items() if w == '?')}")

    country_lines = read_country(a.country)
    print(f"country: {len(country_lines)} lines")

    w = a.work
    write_lines(w / "states.geojsonl", state_lines)
    write_lines(w / "counties.geojsonl", county_lines)
    write_lines(w / "cwa.geojsonl", cwa_lines)
    write_lines(w / "country.geojsonl", country_lines)
    write_points(w / "county_labels.geojsonl",
                 [(label_point(c["geom"]), {"fips": c["fips"], "name": c["name"], "state": c["state"]}) for c in counties], 6)
    by_wfo: dict[str, list] = defaultdict(list)
    for c in cwas:
        by_wfo[c["wfo"]].append(c["geom"])
    write_points(w / "cwa_labels.geojsonl",
                 [(label_point(max(gs, key=lambda g: g.area)), {"wfo": wfo}) for wfo, gs in sorted(by_wfo.items())], 5)

    out_tiles = a.out / "borders.pmtiles"
    tippecanoe(out_tiles, {name: w / f"{name}.geojsonl" for name in
                           ["states", "counties", "country", "cwa", "county_labels", "cwa_labels"]})
    print(f"{out_tiles.name}: {out_tiles.stat().st_size / 1e6:.2f} MB")

    entries = [e for c in sorted(counties, key=lambda c: c["fips"])
               if (e := index_entry(c["fips"], c["full"], c["state"], c["geom"]))]
    doc = {"format": "us-counties", "version": 1, "scale": SCALE,
           "source": "U.S. Census Bureau cb_2024_us_county_500k, simplified to about 40 m", "counties": entries}
    out_index = a.out / "counties.json"
    out_index.write_text(json.dumps(doc, separators=(",", ":")))
    print(f"{out_index.name}: {len(entries)} counties, {out_index.stat().st_size / 1e6:.2f} MB")


if __name__ == "__main__":
    main()
