"""Builds a PMTiles file from GeoJSON layers with tippecanoe (2.x)."""
from __future__ import annotations

import json
import logging
import math
import shutil
import subprocess
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

from .pipeline import MINZOOM_KEY
from .pmtiles import Header, feature_counts, read_header, tiles

log = logging.getLogger("factory")


@dataclass
class TileLayer:
    name: str                 # source-layer name the app's style uses
    path: Path                # GeoJSON-lines file (one Feature per line). Per-feature first zooms go in the
                              # MINZOOM_KEY property (GeoJSONLines.add(minzoom=…)).


@dataclass
class TileOptions:
    min_zoom: int = 5
    max_zoom: int = 14
    name: str = ""
    attribution: str = ""
    description: str = ""
    extra: list[str] = field(default_factory=list)


def tippecanoe_path(tool: str = "tippecanoe") -> str:
    exe = shutil.which(tool)
    if not exe:
        raise SystemExit(f"{tool} is not installed (Ubuntu: sudo apt-get install tippecanoe; or build "
                         "https://github.com/felt/tippecanoe from source).")
    return exe


# Most a compressed tile may take: bigger ones are slow on the iPad.
MAX_TILE_BYTES = 450_000


def zoom_filter(layers: list[TileLayer]) -> str:
    """Keeps a feature out of the zooms below its MINZOOM_KEY."""
    f = ["any", ["!has", MINZOOM_KEY]] + [["all", ["==", MINZOOM_KEY, z], [">=", "$zoom", z]] for z in range(25)]
    return json.dumps({layer.name: f for layer in layers})


def build(out: Path, layers: list[TileLayer], opts: TileOptions) -> Header:
    """Runs tippecanoe and checks the result: a PMTiles file MapLibre Native can read (gzip tiles) with every feature
    in it."""
    out.parent.mkdir(parents=True, exist_ok=True)
    raw = out.with_name("raw-" + out.name)
    for p in (out, raw):
        p.unlink(missing_ok=True)
    cmd = [tippecanoe_path(), "-o", str(raw), "--force", "--quiet",
           f"-Z{opts.min_zoom}", f"-z{opts.max_zoom}",
           # Keep lines and points honest: no thinning by zoom; drop the densest features only when a tile gets too big.
           "--drop-rate=1", "--drop-densest-as-needed", "--extend-zooms-if-still-dropping",
           f"--maximum-tile-bytes={MAX_TILE_BYTES}", "--no-feature-limit", "--simplification=4",
           "-j", zoom_filter(layers),
           # Inputs are GeoJSON-lines files (one feature per line), read in parallel.
           "--read-parallel"]
    if opts.name:
        cmd += ["-n", opts.name]
    if opts.attribution:
        cmd += ["-A", opts.attribution]
    if opts.description:
        cmd += ["-N", opts.description]
    cmd += opts.extra
    for layer in layers:
        cmd += ["-L", f"{layer.name}:{layer.path}"]
    log.info("tippecanoe → %s (%d layers)", out.name, len(layers))
    try:
        subprocess.run(cmd, check=True)
        # Take the zoom property out again, so the app sees only the layer's own properties.
        subprocess.run([tippecanoe_path("tile-join"), "-o", str(out), "--force", "--quiet", "--no-tile-size-limit",
                        "-x", MINZOOM_KEY, str(raw)], check=True)
    finally:
        raw.unlink(missing_ok=True)
    header = read_header(out)
    if not header.maplibre_can_read:
        raise RuntimeError(f"{out.name} uses {header.tile_compression} tiles; MapLibre needs gzip or none")
    check(out, layers, opts)
    log.info("%s: %.1f MB, zooms %d–%d, %d tiles, %s", out.name, out.stat().st_size / 1e6, header.min_zoom,
             header.max_zoom, header.addressed_tiles, header.tile_compression)
    return header


def _tile(lon: float, lat: float, z: int) -> tuple[int, int]:
    n = 1 << z
    y = (1 - math.asinh(math.tan(math.radians(max(-85.0, min(85.0, lat))))) / math.pi) / 2
    return min(n - 1, max(0, int((lon + 180) / 360 * n))), min(n - 1, max(0, int(y * n)))


def _start(geometry: dict) -> list[float]:
    c = geometry["coordinates"]
    while isinstance(c[0], (list, tuple)):
        c = c[0]
    return c


def check(path: Path, layers: list[TileLayer], opts: TileOptions, *, busiest: int = 3) -> None:
    """Counts the features in every tile against the source, and stops the build when they're missing at the last zoom.
    A tile must hold at least the features that start in it."""
    want: dict[tuple[int, str], Counter] = {}
    for layer in layers:
        with open(layer.path) as f:
            for row in f:
                feat = json.loads(row)
                lon, lat = _start(feat["geometry"])[:2]
                first = max(opts.min_zoom, feat["properties"].get(MINZOOM_KEY) or 0)
                for z in range(first, opts.max_zoom + 1):
                    want.setdefault((z, layer.name), Counter())[_tile(lon, lat, z)] += 1
    have: dict[tuple[int, str], dict[tuple[int, int], int]] = {}
    sizes: dict[int, list[int]] = {}
    for z, x, y, data in tiles(path):
        sizes.setdefault(z, []).append(len(data))
        for name, n in feature_counts(data).items():
            have.setdefault((z, name), {})[(x, y)] = n
    for z in sorted(sizes):
        log.info("  zoom %d: %d tiles, biggest %.0f KB, average %.1f KB", z, len(sizes[z]), max(sizes[z]) / 1000,
                 sum(sizes[z]) / len(sizes[z]) / 1000)
    problems = []
    for (z, name), source in sorted(want.items()):
        got = have.get((z, name), {})
        total = sum(source.values())
        missing = sum(max(0, n - got.get(t, 0)) for t, n in source.items())
        top = ", ".join(f"{z}/{t[0]}/{t[1]}: {n} start there, {got.get(t, 0)} in the tile" for t, n in source.most_common(busiest))
        log.info("  %s zoom %d: %d features, at least %d missing (%.1f%%); busiest %s", name, z, total, missing,
                 100 * missing / total, top)
        # The broken files of December 2026: never more than one feature in a tile.
        if max(source.values()) > 1 and max(got.values(), default=0) <= 1:
            problems.append(f"{name} has at most one feature in every zoom {z} tile")
        # Lines shorter than the tile's grid can vanish; anything more is a loss.
        elif z == opts.max_zoom and missing > 0.01 * total:
            problems.append(f"{name} is missing at least {missing} of {total} features at zoom {z}")
    if problems:
        raise RuntimeError(f"{path.name} lost features: " + "; ".join(problems))
