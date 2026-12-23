"""Chain gas stations from All the Places (weekly copies of the chains' own store finders, CC-0): brand, opening hours,
diesel, car wash. https://www.alltheplaces.xyz/"""
from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field

from factory import http
from factory.pipeline import BuildContext

log = logging.getLogger("pipeline")

HISTORY = "https://data.alltheplaces.xyz/runs/history.json"
FILE = "https://alltheplaces-data.openaddresses.io/runs/{run}/output/{spider}.geojson"
SPIDERS = ["caseys_general_store_us", "cenex", "kwik_trip", "sinclair_us", "maverik", "loves_us", "pilot_flying_j",
           "phillips_66_conoco_76", "shell", "bp", "circle_k", "quiktrip_us", "murphy_usa_us", "valero",
           "speedway_us", "allsups_yesway_us", "exxon_mobil", "marathon_petroleum_us", "travelcenters_of_america_us"]
RUNS = 3


@dataclass
class Chain:
    spider: str
    ref: str
    lon: float
    lat: float
    brand: str
    name: str
    tags: dict
    run: str                                 # "2026-12-05"
    sells_fuel: bool = True
    extra: dict = field(default_factory=dict)


def sells_fuel(p: dict) -> bool:
    """The chain's own listing says there's fuel. A convenience store that doesn't say so isn't called a gas station."""
    return p.get("amenity") == "fuel" or any(k.startswith("fuel:") and v == "yes" for k, v in p.items())


def pick_run(counts: dict[str, int], newest_first: list[str]) -> str | None:
    """The newest run that isn't cut short: a store finder sometimes returns only part of its list
    (Casey's: 3,691 one week, 1,206 the next)."""
    best = max(counts.values(), default=0)
    return next((r for r in newest_first if counts.get(r, 0) >= 0.8 * best and best > 0), None)


def fetch(ctx: BuildContext) -> list[Chain]:
    runs = sorted((r["run_id"] for r in http.get_json(HISTORY)), reverse=True)[:RUNS]
    out: list[Chain] = []
    for spider in SPIDERS:
        found: dict[str, list] = {}
        for run in runs:
            try:
                r = http.get(FILE.format(run=run, spider=spider), tries=2, timeout=300)
                found[run] = json.loads(r.text)["features"]
            except (RuntimeError, ValueError, KeyError):
                continue
        run = pick_run({k: len(v) for k, v in found.items()}, runs)
        if not run:
            log.warning("All the Places has no usable %s list", spider)
            continue
        rows = parse(found[run], spider, run[:10], ctx.state)
        log.info("All the Places %s (%s): %d in %s", spider, run[:10], len(rows), ctx.state.code)
        out.extend(rows)
    return out


def parse(features: list[dict], spider: str, run: str, state) -> list[Chain]:
    out = []
    seen = set()
    for f in features:
        p, g = f.get("properties") or {}, f.get("geometry") or {}
        if g.get("type") != "Point":
            continue
        lon, lat = g["coordinates"][:2]
        if p.get("addr:state") not in (state.code, None) or not state.near(lon, lat, 0.02):
            continue
        ref = str(p.get("ref") or f"{lat:.4f},{lon:.4f}").removesuffix("_fuel")
        fuel = sells_fuel(p)
        if p.get("addr:state") is None and not state.near(lon, lat, 0):
            continue
        # Casey's lists each store twice (store and pumps).
        if ref in seen:
            for c in out:
                if c.ref == ref:
                    c.sells_fuel = c.sells_fuel or fuel
                    c.tags = {**p, **c.tags} if c.sells_fuel and not fuel else {**c.tags, **p}
            continue
        seen.add(ref)
        out.append(Chain(spider, ref, lon, lat, p.get("brand") or "", p.get("name") or "", p, run, fuel))
    return out
