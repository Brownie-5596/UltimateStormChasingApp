"""Puts OpenStreetMap gas stations and the chains' own lists together, and turns every place into the compact records
the app reads. Anything not known stays unknown (left out of the record)."""
from __future__ import annotations

import logging
import re
from collections import defaultdict

from pipelines.roads.geo import meters

from . import poi
from .atp import Chain
from .poi import Place, Town

log = logging.getLogger("pipeline")

MATCH_M = 75          # same brand
NEAR_M = 40           # any brand (rebranded, or OSM has no brand)
UNNAMED_M = 90        # an unnamed station this close to a named one is the same place

# Chains whose pumps take cards nearly everywhere (a rule of thumb, shown as "likely", never as a fact).
CARD_BRANDS = ("casey", "kwik trip", "kwik star", "cenex", "sinclair", "maverik", "love's", "loves", "pilot", "flying j",
               "phillips 66", "conoco", "76", "shell", "bp", "amoco", "holiday", "circle k", "murphy", "quiktrip", "kum & go",
               "exxon", "mobil", "marathon", "valero", "speedway", "petro", "ta", "costco", "sam's club", "hy-vee", "walmart")


def norm(brand: str) -> str:
    b = re.sub(r"[^a-z0-9& ]", "", (brand or "").lower())
    return re.sub(r"\b(general stores?|travel stops?|travel cent(er|re)s?|gas|fuel|stations?|stores?|express)\b", "", b).strip()


def pay(brand: str, tags: dict) -> str | None:
    """"yes" (mapped as automated card pumps), "likely" (big chain), or None = not known."""
    if tags.get("automated") == "yes":
        return "yes"
    b = (brand or "").lower().strip()
    for c in CARD_BRANDS:
        if b == c or (len(c) > 3 and b.startswith(c)):
            return "likely"
    return None


def same_brand(a: str, b: str) -> bool:
    a, b = norm(a), norm(b)
    return bool(a and b) and (a == b or a in b or b in a)


class Near:
    """Finds points within a few hundred meters."""

    def __init__(self, items, pos, cell: float = 0.01):
        self.cell, self.pos = cell, pos
        self.grid = defaultdict(list)
        for it in items:
            lon, lat = pos(it)
            self.grid[(int(lon // cell), int(lat // cell))].append(it)

    def within(self, lon: float, lat: float, m: float):
        x, y = int(lon // self.cell), int(lat // self.cell)
        out = []
        for i in range(x - 1, x + 2):
            for j in range(y - 1, y + 2):
                for it in self.grid.get((i, j), ()):
                    d = meters((lon, lat), self.pos(it))
                    if d <= m:
                        out.append((d, it))
        out.sort(key=lambda t: t[0])
        return out


def merge(osm: list[Place], chains: list[Chain]) -> list[Place]:
    """The gas stations: OSM's, with hours and brand from the chain where one matches, plus the chain stores OSM misses."""
    idx = Near(osm, lambda p: (p.lon, p.lat))
    used: set[str] = set()
    out = list(osm)
    added = matched = 0
    for c in chains:
        hit = None
        for d, p in idx.within(c.lon, c.lat, 250):
            if p.id in used:
                continue
            b = p.tags.get("brand") or p.tags.get("name") or p.tags.get("operator") or ""
            # Store finders are often off by a building or two, so the same brand counts a bit farther out.
            if (d <= NEAR_M) or (same_brand(b, c.brand) and d <= max(MATCH_M, 250)):
                hit = p
                break
        if hit:
            used.add(hit.id)
            hit.extra["chain"] = c
            matched += 1
        elif c.sells_fuel:
            p = Place(poi.GAS, f"atp-{c.spider}-{c.ref}", c.lon, c.lat, {}, 0, "Gas station", {"chain": c})
            out.append(p)
            added += 1
    # A station with no name, brand or operator right next to a named one is that station's second mapped shape (truck
    # pumps, the shop), not another station.
    named = lambda p: "chain" in p.extra or any(p.tags.get(k) for k in ("name", "brand", "operator"))  # noqa: E731
    near = Near([p for p in out if named(p)], lambda p: (p.lon, p.lat))
    before = len(out)
    out = [p for p in out if named(p) or not near.within(p.lon, p.lat, UNNAMED_M)]
    log.info("Left out %d unnamed shapes next to a named station", before - len(out))
    # The same goes for two shapes of the same name (the store and its pumps, or the map and the chain's list).
    name = lambda p: p.extra["chain"].brand if "chain" in p.extra else p.tags.get("brand") or p.tags.get("name") or ""  # noqa: E731
    near, gone = Near(out, lambda p: (p.lon, p.lat)), set()
    for p in out:
        if p.id not in gone:
            gone |= {q.id for _, q in near.within(p.lon, p.lat, UNNAMED_M)
                     if q.id != p.id and "chain" not in q.extra and same_brand(name(p), name(q))}
    out = [p for p in out if p.id not in gone]
    log.info("Left out %d second shapes of the same station", len(gone))
    log.info("Gas stations: %d (%d from OSM, %d matched to a chain list, %d only on a chain list)", len(out), len(osm),
             matched, added)
    return out


def town_of(lon: float, lat: float, towns: Near) -> str | None:
    """The town a place is in or near. Bigger places reach farther."""
    best = None
    for d, t in towns.within(lon, lat, 8000):
        score = d / (1 + t.size)
        if d <= (1500, 2500, 4000, 8000)[t.size] and (best is None or score < best[0]):
            best = (score, t.name)
    return best[1] if best else None


def records(places: list[Place], towns: list[Town], roofs, tz_of) -> list[dict]:
    """The app's records (short keys; see PlacesCore/PlacesData.swift)."""
    tidx = Near(towns, lambda t: (t.lon, t.lat), cell=0.12)
    ridx = Near([r for r in roofs if r[2] >= 40], lambda r: (r[0], r[1]))
    gidx = Near([p for p in places if p.kind == poi.GAS], lambda p: (p.lon, p.lat))
    out = []
    sturdy_seen = Near([], lambda r: (r["o"], r["a"]))
    for p in places:
        if p.kind == poi.ROOF and gidx.within(p.lon, p.lat, 70):
            continue                                       # that's the gas station's canopy
        t = p.tags
        c: Chain | None = p.extra.get("chain")
        ct = c.tags if c else {}
        r = {"k": p.kind, "i": p.id, "o": round(p.lon, 5), "a": round(p.lat, 5), "w": p.what,
             "n": t.get("name") or (c.name if c else None), "t": town_of(p.lon, p.lat, tidx), "z": tz_of(p.lon, p.lat)}
        if p.kind == poi.GAS:
            brand = (c.brand if c else "") or t.get("brand") or ""
            r["b"] = brand or None
            r["n"] = r["n"] or brand or t.get("operator")
            # The chain's own hours win over OpenStreetMap's (kept up to date by the chain).
            if ct.get("opening_hours"):
                r["h"], r["hs"] = ct["opening_hours"], f"{c.brand or 'chain'} store list, {c.run}"
            elif t.get("opening_hours"):
                r["h"], r["hs"] = t["opening_hours"], "OpenStreetMap"
            r["p"] = pay(brand or r["n"] or "", t)
            diesel = {ct.get("fuel:diesel"), ct.get("fuel:HGV_diesel"), t.get("fuel:diesel"), t.get("fuel:HGV_diesel")}
            r["d"] = 1 if "yes" in diesel else 0 if "no" in diesel else None
            r["cw"] = 1 if "yes" in (ct.get("car_wash"), t.get("car_wash")) else None
            r["cn"] = 1 if ridx.within(p.lon, p.lat, 60) else None
            r["s"] = "OpenStreetMap + chain list" if c and t else "chain list" if c else "OpenStreetMap"
        elif t.get("opening_hours"):
            r["h"], r["hs"] = t["opening_hours"], "OpenStreetMap"
        if p.kind in (poi.GAS, poi.GARAGE, poi.CARWASH, poi.COVERED, poi.ROOF):
            r["cl"] = poi.clearance_ft(t)
            if t.get("access") == "customers":
                r["ac"] = "Customers only"
        if p.kind == poi.STURDY:
            # The school grounds and the school building are the same place.
            key = (r["n"] or "").lower()
            if any((x["n"] or "").lower() == key or d < 25 for d, x in sturdy_seen.within(p.lon, p.lat, 400)):
                continue
            sturdy_seen.grid[(int(r["o"] // 0.01), int(r["a"] // 0.01))].append(r)
        out.append({k: v for k, v in r.items() if v is not None and v != ""})
    return out


def coverage(recs: list[dict]) -> dict:
    gas = [r for r in recs if r["k"] == poi.GAS]
    n = max(1, len(gas))
    pct = lambda key: round(100 * sum(key in r for r in gas) / n)  # noqa: E731
    kinds: dict[str, int] = {}
    for r in recs:
        kinds[r["k"]] = kinds.get(r["k"], 0) + 1
    return {"places": kinds, "gas_pct": {"brand": pct("b"), "hours": pct("h"), "pay": pct("p"), "diesel": pct("d"),
                                         "canopy mapped": pct("cn")},
            "clearance_known": sum("cl" in r for r in recs)}
