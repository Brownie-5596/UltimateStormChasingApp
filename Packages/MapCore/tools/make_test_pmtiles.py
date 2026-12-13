"""Builds the download-test map files (spec 01) and their manifest.

Makes one vector PMTiles file per state (source layer "counties", properties fips/name/state) from the county lines
bundled with MapCore, plus manifest.json in the "ultimate-chase-layers" format the app's download manager reads.
Publish the output as GitHub release `layers-test` (see docs/ARCHITECTURE.md, "Map layers").

    pip install pmtiles mapbox-vector-tile shapely
    python make_test_pmtiles.py --out build/layers-test --states ND NE

Tiles are gzip-compressed: MapLibre Native can't read brotli or zstd PMTiles.
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import hashlib
import json
import math
from pathlib import Path

import mapbox_vector_tile
import numpy as np
import shapely
from pmtiles.tile import Compression, TileType, zxy_to_tileid
from pmtiles.writer import Writer
from shapely.geometry import box, shape

HERE = Path(__file__).resolve().parent
COUNTIES = HERE.parent / "Sources" / "MapCore" / "MapResources" / "data" / "counties.json"
STATE_NAMES = {"ND": "North Dakota", "SD": "South Dakota", "NE": "Nebraska", "MN": "Minnesota", "IA": "Iowa", "KS": "Kansas"}
R = 6378137.0
EXTENT = 4096


def merc(geom):
    """Lon/lat → Web Mercator meters (and repairs any self-touching rings from the simplified source)."""

    def project(coords: np.ndarray) -> np.ndarray:
        lon = np.radians(coords[:, 0])
        lat = np.radians(np.clip(coords[:, 1], -85.0511, 85.0511))
        return np.column_stack([lon * R, np.log(np.tan(np.pi / 4 + lat / 2)) * R])

    return shapely.make_valid(shapely.transform(geom, project))


def tile_bounds(z: int, x: int, y: int):
    size = 2 * math.pi * R / (1 << z)
    minx = -math.pi * R + x * size
    maxy = math.pi * R - y * size
    return minx, maxy - size, minx + size, maxy


def tile_range(z: int, w: float, s: float, e: float, n: float):
    def tx(lon):
        return int((lon + 180) / 360 * (1 << z))

    def ty(lat):
        r = math.radians(lat)
        return int((1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * (1 << z))

    return range(tx(w), tx(e) + 1), range(ty(n), ty(s) + 1)


def load_counties(path: Path) -> list:
    """GeoJSON features from MapCore's compact counties.json (see tools/borders/make_borders.py)."""
    doc = json.loads(path.read_text())
    scale = doc["scale"]

    def ring(flat: list[int]) -> list[list[float]]:
        x = y = 0
        out = []
        for i in range(0, len(flat) - 1, 2):
            x += flat[i]
            y += flat[i + 1]
            out.append([x / scale, y / scale])
        return out

    return [{"type": "Feature",
             "properties": {"fips": c["fips"], "name": c["name"], "state": c["state"]},
             "geometry": {"type": "MultiPolygon", "coordinates": [[ring(r) for r in poly] for poly in c["polygons"]]}}
            for c in doc["counties"]]


def build_state(state: str, features: list, out: Path, minzoom: int, maxzoom: int) -> dict:
    geoms = [(shape(f["geometry"]), f["properties"]) for f in features if f["properties"]["state"] == state]
    if not geoms:
        raise SystemExit(f"No counties for {state}")
    merc_geoms = [(merc(g), p) for g, p in geoms]
    w = min(g.bounds[0] for g, _ in geoms)
    s = min(g.bounds[1] for g, _ in geoms)
    e = max(g.bounds[2] for g, _ in geoms)
    n = max(g.bounds[3] for g, _ in geoms)

    tiles = []
    for z in range(minzoom, maxzoom + 1):
        xs, ys = tile_range(z, w, s, e, n)
        for x in xs:
            for y in ys:
                b = tile_bounds(z, x, y)
                pad = (b[2] - b[0]) * 8 / EXTENT
                clip = box(b[0] - pad, b[1] - pad, b[2] + pad, b[3] + pad)
                feats = []
                for g, p in merc_geoms:
                    if not g.intersects(clip):
                        continue
                    part = g.intersection(clip)
                    if part.is_empty:
                        continue
                    feats.append({"geometry": part.wkt, "properties": {"fips": p["fips"], "name": p["name"], "state": p["state"]}})
                if not feats:
                    continue
                data = mapbox_vector_tile.encode(
                    [{"name": "counties", "features": feats}],
                    default_options={"quantize_bounds": b, "extents": EXTENT},
                )
                tiles.append((zxy_to_tileid(z, x, y), gzip.compress(data, mtime=0)))

    tiles.sort(key=lambda t: t[0])
    name = f"test-{state.lower()}.pmtiles"
    path = out / name
    with path.open("wb") as f:
        writer = Writer(f)
        for tileid, data in tiles:
            writer.write_tile(tileid, data)
        writer.finalize(
            {
                "tile_type": TileType.MVT,
                "tile_compression": Compression.GZIP,
                "min_zoom": minzoom,
                "max_zoom": maxzoom,
                "min_lon_e7": int(w * 1e7),
                "min_lat_e7": int(s * 1e7),
                "max_lon_e7": int(e * 1e7),
                "max_lat_e7": int(n * 1e7),
                "center_zoom": minzoom + 2,
                "center_lon_e7": int((w + e) / 2 * 1e7),
                "center_lat_e7": int((s + n) / 2 * 1e7),
            },
            {
                "name": f"{STATE_NAMES.get(state, state)} counties (download test)",
                "attribution": "U.S. Census Bureau",
                "vector_layers": [
                    {"id": "counties", "fields": {"fips": "String", "name": "String", "state": "String"},
                     "minzoom": minzoom, "maxzoom": maxzoom}
                ],
            },
        )
    raw = path.read_bytes()
    return {
        "name": name,
        "region": state,
        "title": f"{STATE_NAMES.get(state, state)} counties (test)",
        "bytes": len(raw),
        "sha256": hashlib.sha256(raw).hexdigest(),
        "kind": "vector",
        "minzoom": minzoom,
        "maxzoom": maxzoom,
        "bounds": [round(w, 5), round(s, 5), round(e, 5), round(n, 5)],
    }


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", type=Path, default=Path("build/layers-test"))
    ap.add_argument("--states", nargs="+", default=["ND", "NE"])
    ap.add_argument("--minzoom", type=int, default=4)
    ap.add_argument("--maxzoom", type=int, default=10)
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    features = load_counties(COUNTIES)
    files = [build_state(st.upper(), features, args.out, args.minzoom, args.maxzoom) for st in args.states]
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    manifest = {
        "format": "ultimate-chase-layers",
        "version": 1,
        "package": "test",
        "title": "Download test",
        "built": now.isoformat().replace("+00:00", "Z"),
        "dataVersion": now.strftime("%Y-%m-%d"),
        "files": files,
    }
    (args.out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    for f in files:
        print(f"{f['name']}: {f['bytes']} bytes")


if __name__ == "__main__":
    main()
