"""Bridges from the National Bridge Inventory (NTAD copy of the 2025 NBI, the last old-format year)."""
from __future__ import annotations

import logging
import re

from factory import arcgis
from factory.pipeline import BuildContext

from . import sources

log = logging.getLogger("pipeline")

UNDER = {"0": "other", "1": "highway", "2": "railroad", "3": "path", "4": "highway and railroad", "5": "waterway",
         "6": "highway and waterway", "7": "railroad and waterway", "8": "highway, waterway and railroad",
         "9": "relief for a waterway"}
STATUS = {"A": "open", "B": "open, posting recommended", "D": "open, shored up", "E": "open, temporary bridge",
          "G": "new, not open yet", "K": "closed", "P": "posted for load", "R": "posted (other limits)"}
FIELDS = ["STRUCTURE_NUMBER_008", "FEATURES_DESC_006A", "FACILITY_CARRIED_007", "LOCATION_009", "SERVICE_ON_042A",
          "SERVICE_UND_042B", "MIN_VERT_CLR_010", "VERT_CLR_UND_REF_054A", "VERT_CLR_UND_054B", "OPEN_CLOSED_POSTED_041",
          "YEAR_BUILT_027", "YEAR_RECONSTRUCTED_106", "STRUCTURE_LEN_MT_049", "STRUCTURE_TYPE_043B", "ADT_029",
          "BRIDGE_CONDITION", "SCOUR_CRITICAL_113", "LATDD", "LONGDD"]


def clean(s) -> str:
    s = str(s or "").replace("'", "").strip()
    return re.sub(r"\s+", " ", s).title() if s.isupper() else re.sub(r"\s+", " ", s)


def feet(meters) -> float | None:
    try:
        m = float(meters)
    except (TypeError, ValueError):
        return None
    if m <= 0 or m >= 99:
        return None  # 0 = not applicable, 99.99 = no limit
    return round(m * 3.28084, 1)


def kind(under: str) -> str:
    if under in ("1", "4"):
        return "overpass"
    if under == "2":
        return "over railroad"
    if under in ("5", "6", "7", "8", "9"):
        return "water"
    return "other"


def fetch(ctx: BuildContext) -> list[dict]:
    out = []
    feats = arcgis.features(sources.BRIDGES, f"STATE_CODE_001='{ctx.state.fips}'", FIELDS, cache=ctx.cache("nbi.geojsonl"))
    for f in feats:
        p = f.get("properties") or {}
        try:
            lat, lon = float(p["LATDD"]), float(p["LONGDD"])
        except (KeyError, TypeError, ValueError):
            g = (f.get("geometry") or {}).get("coordinates")
            if not g:
                continue
            lon, lat = g[0], g[1]
        if not lat or not lon:
            continue
        if not ctx.state.near(lon, lat):
            log.warning("Bridge %s left out: its position (%s, %s) isn't in %s", p.get("STRUCTURE_NUMBER_008"), lat, lon, ctx.state.name)
            continue
        under = str(p.get("SERVICE_UND_042B") or "").strip()
        year = int(p["YEAR_BUILT_027"]) if str(p.get("YEAR_BUILT_027") or "").isdigit() else None
        rebuilt = int(p["YEAR_RECONSTRUCTED_106"]) if str(p.get("YEAR_RECONSTRUCTED_106") or "").isdigit() else None
        length_m = p.get("STRUCTURE_LEN_MT_049")
        scour = str(p.get("SCOUR_CRITICAL_113") or "").strip()
        out.append({
            "lon": lon, "lat": lat,
            "id": clean(p.get("STRUCTURE_NUMBER_008")),
            "carries": clean(p.get("FACILITY_CARRIED_007")),
            "crosses": clean(p.get("FEATURES_DESC_006A")),
            "where": clean(p.get("LOCATION_009")),
            "kind": kind(under), "under": UNDER.get(under, "other"),
            "culvert": 1 if str(p.get("STRUCTURE_TYPE_043B") or "").strip() == "19" else 0,
            "clr_on_ft": feet(p.get("MIN_VERT_CLR_010")),
            "clr_under_ft": feet(p.get("VERT_CLR_UND_054B")) if str(p.get("VERT_CLR_UND_REF_054A") or "") in ("H", "R") else None,
            "status": STATUS.get(str(p.get("OPEN_CLOSED_POSTED_041") or "").strip(), "unknown"),
            "year": year if year and year > 1800 else None,
            "rebuilt": rebuilt if rebuilt and rebuilt > 1800 else None,
            "len_ft": round(float(length_m) * 3.28084) if length_m else None,
            "adt": int(p["ADT_029"]) if str(p.get("ADT_029") or "").isdigit() else None,
            "cond": {"G": "good", "F": "fair", "P": "poor"}.get(str(p.get("BRIDGE_CONDITION") or "").strip()),
            "scour": 1 if scour in ("0", "1", "2", "3") else 0,
        })
    log.info("Bridges: %d (%d overpasses, %d over water)", len(out), sum(b["kind"] == "overpass" for b in out),
             sum(b["kind"] == "water" for b in out))
    return out
