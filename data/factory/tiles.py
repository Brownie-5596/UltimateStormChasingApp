"""Builds a PMTiles file from GeoJSON layers with tippecanoe (2.x)."""
from __future__ import annotations

import json
import logging
import shutil
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

from .pipeline import MINZOOM_KEY
from .pmtiles import Header, read_header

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


def tippecanoe_path() -> str:
    exe = shutil.which("tippecanoe")
    if not exe:
        raise SystemExit("tippecanoe is not installed (Ubuntu: sudo apt-get install tippecanoe; or build "
                         "https://github.com/felt/tippecanoe from source).")
    return exe


def zoom_filter(layers: list[TileLayer]) -> str:
    """Keeps a feature out of the zooms below its MINZOOM_KEY."""
    f = ["any", ["!has", MINZOOM_KEY]] + [["all", ["==", MINZOOM_KEY, z], [">=", "$zoom", z]] for z in range(0, 25)]
    return json.dumps({layer.name: f for layer in layers})


def build(out: Path, layers: list[TileLayer], opts: TileOptions) -> Header:
    """Runs tippecanoe and checks the result is a PMTiles file MapLibre Native can read (gzip tiles)."""
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists():
        out.unlink()
    cmd = [tippecanoe_path(), "-o", str(out), "--force", "--quiet",
           f"-Z{opts.min_zoom}", f"-z{opts.max_zoom}",
           # Keep lines and points honest: drop the densest features only when a tile gets too big.
           "--drop-densest-as-needed", "--extend-zooms-if-still-dropping",
           "--maximum-tile-bytes=1500000", "--simplification=4",
           # Inputs are GeoJSON-lines files (one feature per line), read in parallel.
           "--read-parallel", "-j", zoom_filter(layers)]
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
    subprocess.run(cmd, check=True)
    header = read_header(out)
    if not header.maplibre_can_read:
        raise RuntimeError(f"{out.name} uses {header.tile_compression} tiles; MapLibre needs gzip or none")
    log.info("%s: %.1f MB, zooms %d–%d, %d tiles, %s", out.name, out.stat().st_size / 1e6, header.min_zoom,
             header.max_zoom, header.addressed_tiles, header.tile_compression)
    return header
