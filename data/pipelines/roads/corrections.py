"""Folds the owner's road corrections (exported from the app) into the data.

Put exported files in data/pipelines/roads/corrections/ (any name ending in .geojson). Each feature is a point
where the owner long-pressed or tapped a road, with properties:
  {"kind": "paved|gravel|dirt|minmaint|trail|wet|closed|open", "way": <OSM way id or null>, "state": "ND",
   "note": "…", "created": "2026-06-01T…Z", "source": "you|sensor"}
A "sensor" surface (felt by the iPad and accepted by you) never overrides high-confidence DOT or OSM data.
"""
from __future__ import annotations

import json
import logging
from pathlib import Path

import shapely

from . import classify as C
from .geo import Flat
from .network import Network

log = logging.getLogger("pipeline")

HERE = Path(__file__).resolve().parent / "corrections"
CLASS_KINDS = {"paved": C.PAVED, "gravel": C.GRAVEL, "dirt": C.DIRT, "minmaint": C.MINMAINT, "trail": C.TRAIL}


def load(folder: Path = HERE, state: str | None = None) -> list[dict]:
    out = []
    for p in sorted(folder.glob("*.geojson")):
        try:
            fc = json.loads(p.read_text())
        except ValueError:
            log.warning("Skipping %s: not JSON", p.name)
            continue
        for f in fc.get("features", []):
            props = f.get("properties") or {}
            g = f.get("geometry") or {}
            if g.get("type") != "Point" or props.get("kind") not in (*CLASS_KINDS, "wet", "closed", "open"):
                continue
            if state and props.get("state") and props["state"].upper() != state:
                continue
            lon, lat = g["coordinates"][:2]
            out.append({"lon": lon, "lat": lat, **props})
    # Newest last so it wins.
    return sorted(out, key=lambda c: c.get("created", ""))


def apply(net: Network, flat: Flat, corrections: list[dict]) -> int:
    if not corrections:
        return 0
    geoms = [shapely.linestrings(flat.line(e.coords)) for e in net.edges]
    tree = shapely.STRtree(geoms)
    done = 0
    for c in corrections:
        p = shapely.Point(*flat.xy((c["lon"], c["lat"])))
        way = str(c.get("way") or "")
        idx = tree.query(p.buffer(150))
        cands = [int(i) for i in idx if not way or str(net.edges[int(i)].way) == way] or \
                [int(i) for i in tree.query(p.buffer(40))]
        if not cands:
            continue
        i = min(cands, key=lambda k: geoms[k].distance(p))
        e = net.edges[i]
        kind = c["kind"]
        if c.get("source") == "sensor" and kind in CLASS_KINDS and e.conf == C.HIGH and e.src != "Your correction":
            # A surface the iPad felt (and you accepted) doesn't beat state DOT or detailed OSM data.
            continue
        if kind in CLASS_KINDS:
            e.cls, e.conf, e.src, e.why = CLASS_KINDS[kind], C.HIGH, "Your correction", c.get("note") or "marked by you"
        elif kind == "wet":
            e.wet = True
        elif kind == "closed":
            e.closed = True
        elif kind == "open":
            e.closed = False
        e.corrected = kind
        done += 1
    log.info("Corrections: %d of %d applied", done, len(corrections))
    return done
