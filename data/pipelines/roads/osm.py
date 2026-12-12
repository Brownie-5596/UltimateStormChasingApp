"""Reads roads, rivers and road-side nodes (stop signs, gates, signals) from an OpenStreetMap .pbf extract.

The extract is first shrunk with osmium-tool (`osmium tags-filter`) so pyosmium only sees what we use.
"""
from __future__ import annotations

import logging
import shutil
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

import osmium

from .classify import ROAD_HIGHWAYS

log = logging.getLogger("pipeline")

WAY_TAGS = ("highway", "name", "ref", "surface", "tracktype", "smoothness", "maxspeed", "tiger:cfcc", "access",
            "motor_vehicle", "seasonal", "winter_road", "access:conditional", "motor_vehicle:conditional", "bridge",
            "tunnel", "ford", "oneway", "noexit", "junction", "layer")
NODE_KINDS = {
    ("highway", "stop"): "stop", ("highway", "give_way"): "yield", ("highway", "traffic_signals"): "signals",
    ("barrier", "gate"): "gate", ("barrier", "lift_gate"): "gate", ("barrier", "swing_gate"): "gate",
    ("barrier", "chain"): "gate", ("barrier", "bollard"): "gate", ("barrier", "block"): "gate",
    ("noexit", "yes"): "noexit",
}


@dataclass
class Way:
    id: int
    tags: dict
    nodes: list[int]
    coords: list[tuple[float, float]]


@dataclass
class SpecialNode:
    id: int
    kind: str          # stop, yield, signals, gate, noexit
    lon: float
    lat: float
    tags: dict


@dataclass
class OSMData:
    roads: list[Way] = field(default_factory=list)
    rivers: list[Way] = field(default_factory=list)
    nodes: dict[int, SpecialNode] = field(default_factory=dict)


def shrink(pbf: Path, out: Path) -> Path:
    """Keeps only roads, rivers and the node tags we read (needs osmium-tool)."""
    if not shutil.which("osmium"):
        log.warning("osmium-tool not installed; reading the whole extract (slower)")
        return pbf
    subprocess.run(["osmium", "tags-filter", str(pbf), "w/highway", "w/waterway=river",
                    "n/highway=stop,give_way,traffic_signals", "n/barrier", "n/noexit",
                    "-o", str(out), "--overwrite"], check=True)
    return out


class _Handler(osmium.SimpleHandler):
    def __init__(self, data: OSMData):
        super().__init__()
        self.data = data

    def node(self, n):
        for k, v in n.tags:
            kind = NODE_KINDS.get((k, v))
            if kind:
                tags = {t.k: t.v for t in n.tags}
                self.data.nodes[n.id] = SpecialNode(n.id, kind, n.location.lon, n.location.lat, tags)
                return

    def way(self, w):
        hw = w.tags.get("highway")
        river = w.tags.get("waterway") == "river"
        if not river and hw not in ROAD_HIGHWAYS:
            return
        if hw and (w.tags.get("area") == "yes" or w.tags.get("construction") or hw == "construction"):
            return
        try:
            coords = [(n.location.lon, n.location.lat) for n in w.nodes]
        except osmium.InvalidLocationError:
            coords = [(n.location.lon, n.location.lat) for n in w.nodes if n.location.valid()]
            if len(coords) != len(w.nodes):
                return
        if len(coords) < 2:
            return
        ids = [n.ref for n in w.nodes]
        if river:
            self.data.rivers.append(Way(w.id, {"name": w.tags.get("name", ""), "waterway": "river"}, ids, coords))
            if not hw:
                return
        tags = {k: w.tags.get(k) for k in WAY_TAGS if w.tags.get(k) is not None}
        self.data.roads.append(Way(w.id, tags, ids, coords))


def read(pbf: Path) -> OSMData:
    data = OSMData()
    _Handler(data).apply_file(str(pbf), locations=True, idx="flex_mem")
    log.info("OSM: %d road ways, %d river ways, %d stop/gate/signal nodes", len(data.roads), len(data.rivers), len(data.nodes))
    return data
