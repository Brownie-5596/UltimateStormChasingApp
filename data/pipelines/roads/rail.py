"""Railroads (NTAD North American Rail Network) and highway-rail crossings (FRA crossing inventory)."""
from __future__ import annotations

import logging

from factory import arcgis, socrata
from factory.pipeline import BuildContext

from . import sources
from .network import BOTH_WAYS, BUSY, POSTED, WARNING_SHIFT, AheadRecord

log = logging.getLogger("pipeline")

# Thru trains a day at or above which a line counts as busy ("long freight trains may block this road").
BUSY_TRAINS = 20
INACTIVE = {"A", "X", "R"}          # abandoned, out of service, rail-banked
NET_WORDS = {"M": "main line", "I": "industry track", "S": "siding / spur", "Y": "yard", "O": "minor line"}
WARNING_WORDS = ["no signs", "signs only", "flashing lights", "gates and lights"]


def _int(v) -> int:
    try:
        return int(float(v))
    except (TypeError, ValueError):
        return 0


def warning_level(row: dict) -> int:
    """0 none · 1 signs (crossbucks / stop signs) · 2 flashing lights · 3 gates."""
    if _int(row.get("countroadwaygatearms")) > 0:
        return 3
    lights = sum(_int(row.get(k)) for k in ("countflashinglightpair", "countmastmountedflashinglight",
                                             "countcantileveroverlane", "countcantilevernolane",
                                             "countotherflashinglights"))
    if lights > 0 or (row.get("highwaytrafficsignal") == "Yes"):
        return 2
    if _int(row.get("numbercrossbuckassemblies")) > 0 or _int(row.get("numberstopsigns")) > 0:
        return 1
    return 0


def crossings(ctx: BuildContext) -> list[dict]:
    st = ctx.state
    where = (f"statename='{st.upper_name}' AND crossingclosed='No' AND crossingposition='At Grade' "
             f"AND crossingtype='Public' AND crossingpurpose='Highway'")
    out = []
    for row in socrata.rows(sources.FRA_CROSSINGS, where, cache=ctx.cache("fra-crossings.json")):
        try:
            lat, lon = float(row["latitude"]), float(row["longitude"])
        except (KeyError, TypeError, ValueError):
            continue
        if not (lat and lon):
            continue
        if not st.near(lon, lat):
            log.warning("Rail crossing %s left out: its position (%s, %s) isn't in %s", row.get("crossingid"), lat, lon, st.name)
            continue
        thru = _int(row.get("totaldaylightthrutrains")) + _int(row.get("totalnighttimethrutrains"))
        switching = _int(row.get("totalswitchingtrains"))
        warn = warning_level(row)
        street = (row.get("street") or row.get("highwayname") or "").strip().title()
        out.append({
            "id": row.get("crossingid", ""), "lat": lat, "lon": lon, "warn": warn,
            "rr": (row.get("railroadname") or "").strip(), "road": street, "thru": thru, "switching": switching,
            "maxspd": _int(row.get("maximumtimetablespeed")),
            "tracks": _int(row.get("numberofmaintracks")) + _int(row.get("othertrack")),
            "ens": (row.get("emergencytelephonenumber") or "").strip(),
            "busy": thru >= BUSY_TRAINS,
        })
    log.info("Rail crossings: %d public at-grade (%d busy)", len(out), sum(c["busy"] for c in out))
    return out


def crossing_records(rows: list[dict]) -> list[AheadRecord]:
    out = []
    for c in rows:
        flags = BOTH_WAYS | POSTED | (BUSY if c["busy"] else 0) | (c["warn"] << WARNING_SHIFT)
        text = c["rr"] + (f" · {c['road']}" if c["road"] else "")
        out.append(AheadRecord("rail", c["lon"], c["lat"], None, flags, c["thru"] + c["switching"], text or None))
    return out


def lines(ctx: BuildContext) -> list[tuple[list, dict]]:
    st = ctx.state
    fields = ["RROWNER1", "SUBDIV", "TRACKS", "NET", "PASSNGR", "MILES"]
    out = []
    for f in arcgis.features(sources.RAIL_LINES, f"STATEAB='{st.code}'", fields, cache=ctx.cache("rail-lines.geojsonl")):
        p = f.get("properties") or {}
        net = (p.get("NET") or "").strip()
        if net in INACTIVE:
            continue
        g = f.get("geometry") or {}
        parts = g.get("coordinates") or []
        if g.get("type") == "LineString":
            parts = [parts]
        props = {"owner": (p.get("RROWNER1") or "").strip(), "subdiv": (p.get("SUBDIV") or "").strip(),
                 "tracks": _int(p.get("TRACKS")) or None, "net": NET_WORDS.get(net, "rail line"),
                 "main": 1 if net == "M" else 0, "passenger": 1 if (p.get("PASSNGR") or "").strip() else 0}
        for part in parts:
            if len(part) >= 2:
                out.append(([tuple(c[:2]) for c in part], props))
    log.info("Rail lines: %d pieces", len(out))
    return out
