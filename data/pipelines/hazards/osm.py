"""Roads, streams and fords from an OpenStreetMap extract (shrunk with osmium-tool first)."""
from __future__ import annotations

import logging
import shutil
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

import osmium

from pipelines.roads.classify import ROAD_HIGHWAYS

log = logging.getLogger("pipeline")
ROAD_TAGS = ("highway", "name", "ref", "surface", "tracktype", "smoothness", "tiger:cfcc", "access", "motor_vehicle", "bridge",
             "tunnel", "ford", "embankment")
NO = {"no", "false", "0"}
Coord = tuple[float, float]


@dataclass
class Road:
    id: int
    tags: dict
    coords: list[Coord]
    ford_at: list[Coord] = field(default_factory=list)


@dataclass
class Stream:
    name: str
    kind: str              # "river" or "stream"
    intermittent: bool
    coords: list[Coord]


@dataclass
class Extract:
    roads: list[Road] = field(default_factory=list)
    streams: list[Stream] = field(default_factory=list)


def shrink(pbf: Path, out: Path) -> Path:
    if not shutil.which("osmium"):
        log.warning("osmium-tool not installed; reading the whole extract (slower)")
        return pbf
    subprocess.run(["osmium", "tags-filter", str(pbf), "w/highway", "w/waterway=river,stream", "n/ford", "n/highway=ford",
                    "-o", str(out), "--overwrite"], check=True)
    return out


def is_ford(tags) -> bool:
    f = tags.get("ford")
    return (f is not None and f not in NO) or tags.get("highway") == "ford" or tags.get("bridge") == "low_water_crossing"


class _Handler(osmium.SimpleHandler):
    def __init__(self, data: Extract):
        super().__init__()
        self.data = data
        self.fords: set[int] = set()

    def node(self, n):
        if is_ford(n.tags):
            self.fords.add(n.id)

    def way(self, w):
        hw, water = w.tags.get("highway"), w.tags.get("waterway")
        if hw not in ROAD_HIGHWAYS and water not in ("river", "stream"):
            return
        nodes = [(n.ref, n.location.lon, n.location.lat) for n in w.nodes if n.location.valid()]
        if len(nodes) < 2 or len(nodes) != len(w.nodes):
            return
        coords = [(x, y) for _, x, y in nodes]
        if hw in ROAD_HIGHWAYS:
            tags = {k: w.tags.get(k) for k in ROAD_TAGS if w.tags.get(k) is not None}
            self.data.roads.append(Road(w.id, tags, coords, [(x, y) for i, x, y in nodes if i in self.fords]))
        # A stream drawn as a tunnel or culvert already goes under the road.
        elif w.tags.get("tunnel", "no") in NO:
            self.data.streams.append(Stream(w.tags.get("name", ""), water, w.tags.get("intermittent") == "yes", coords))


def read(pbf: Path) -> Extract:
    data = Extract()
    _Handler(data).apply_file(str(pbf), locations=True, idx="flex_mem")
    log.info("OSM: %d roads, %d streams", len(data.roads), len(data.streams))
    return data
