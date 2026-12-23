"""N W S survey data from the Damage Assessment Toolkit. For checking only: nothing in damagefinder/ may import this."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from pathlib import Path

from shapely.geometry import shape

from damagefinder import net

DAT = "https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/DamageViewer/MapServer"


def _layer(n: int, start: datetime, end: datetime, box, cache: Path | None):
    out, offset = [], 0
    w, s, e, north = box
    while True:
        d = net.get_json(f"{DAT}/{n}/query", {
            "where": f"stormdate >= TIMESTAMP '{start:%Y-%m-%d %H:%M:%S}' AND stormdate < TIMESTAMP '{end:%Y-%m-%d %H:%M:%S}'",
            "geometry": f"{w},{s},{e},{north}", "geometryType": "esriGeometryEnvelope", "inSR": "4326", "outSR": "4326",
            "spatialRel": "esriSpatialRelIntersects", "outFields": "*", "orderByFields": "objectid",
            "resultOffset": offset, "f": "geojson"},
            cache / f"dat{n}-{start:%Y%m%d%H}-{w:.2f}-{s:.2f}-{offset}.json" if cache else None)
        out += d["features"]
        offset += len(d["features"])
        if not d["features"] or not (d.get("exceededTransferLimit") or d.get("properties", {}).get("exceededTransferLimit")):
            return out


def surveys(start: datetime, end: datetime, box, cache: Path | None = None) -> dict[str, list[dict]]:
    """points, lines and polygons whose storm time is in [start, end)."""
    res = {}
    for n, name in enumerate(("points", "lines", "polygons")):
        rows = []
        for f in _layer(n, start, end, box, cache):
            if not f.get("geometry"):
                continue
            p = f["properties"]
            rows.append(dict(geom=shape(f["geometry"]), rating=str(p.get("efscale") or ""),
                             office=p.get("wfo") or p.get("office") or "", id=p.get("event_id") or "",
                             time=datetime.fromtimestamp((p.get("starttime") or p["stormdate"]) / 1000, timezone.utc),
                             length_mi=p.get("length"), max_wind=p.get("maxwind") or p.get("windspeed")))
        res[name] = rows
    return res


def is_tornado(row) -> bool:
    """EF0 to EF5, EFU, and "UNKNOWN", the DAT's older word for EFU (straight-line wind has its own label)."""
    return row["rating"].startswith("EF") or row["rating"] == "UNKNOWN"


def is_ef1plus(row) -> bool:
    return row["rating"][2:3] in ("1", "2", "3", "4", "5")


def day_window(day: str) -> tuple[datetime, datetime]:
    s = datetime.strptime(day, "%Y-%m-%d").replace(hour=12, tzinfo=timezone.utc)
    return s, s + timedelta(days=1)
