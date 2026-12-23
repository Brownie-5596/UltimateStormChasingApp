"""Surveys, storm reports and N W S warnings. For choosing days and scoring only: nothing in stormwatch/ may import this."""
from __future__ import annotations

import math
import re
from datetime import datetime, timedelta, timezone
from pathlib import Path

from stormwatch import geo, net

DAT = "https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/DamageViewer/MapServer"
IEM = "https://mesonet.agron.iastate.edu"
UTC = timezone.utc


def iso(s: str) -> datetime:
    return datetime.fromisoformat(s.replace("Z", "+00:00"))


def dat_tracks(where: str, cache: Path, name: str, geometry=True) -> list[dict]:
    """Survey tracks. The efscale field holds EF0-EF5, EFU, or a wind/other label."""
    out, offset = [], 0
    while True:
        d = net.get_json(DAT + "/1/query", {
            "where": where, "outFields": "stormdate,starttime,endtime,efscale,length,wfo,event_id", "outSR": "4326",
            "returnGeometry": str(geometry).lower(), "orderByFields": "objectid", "resultOffset": offset, "f": "json"},
            cache / f"dat-{name}-{offset}.json")
        for f in d["features"]:
            a = f["attributes"]
            if not str(a["efscale"]).startswith("EF"):
                continue
            t = a["starttime"] or a["stormdate"]
            if not t:
                continue
            out.append(dict(start=datetime.fromtimestamp(t / 1000, UTC), has_time=bool(a["starttime"]),
                            end=datetime.fromtimestamp((a["endtime"] or t) / 1000, UTC), ef=a["efscale"],
                            office=a["wfo"], id=a["event_id"],
                            path=[p for part in (f.get("geometry") or {}).get("paths", []) for p in part]))
        offset += len(d["features"])
        if not d["features"] or not d.get("exceededTransferLimit"):
            return out


def reports(start: datetime, end: datetime, cache: Path, wfo: str | None = None, name="") -> list[dict]:
    q = {"sts": f"{start:%Y%m%d%H%M}", "ets": f"{end:%Y%m%d%H%M}"}
    if wfo:
        q["wfos"] = wfo
    d = net.get_json(IEM + "/geojson/lsr.geojson", q, cache / f"lsr-{name or wfo}-{start:%Y%m%d%H}-{end:%Y%m%d%H}.json")
    out = []
    for f in d["features"]:
        p = f["properties"]
        mag = p["magf"] or 0
        if p["unit"] in ("KTS", "KT"):
            mag *= 1.15078
        kind = p["typetext"]
        kind = ("tornado" if kind == "TORNADO" else "hail" if kind == "HAIL" else
                "wind" if kind == "TSTM WND DMG" or (kind == "TSTM WND GST" and mag >= 58) else None)
        if kind:
            out.append(dict(kind=kind, mag=mag, time=iso(p["valid"]), lat=p["lat"], lon=p["lon"], wfo=p["wfo"],
                            remark=p["remark"] or ""))
    return out


def polygons(start: datetime, end: datetime, cache: Path, wfo: str | None = None) -> list[dict]:
    """Every version of every severe thunderstorm and tornado warning polygon touching the period."""
    q = {"sts": f"{start:%Y-%m-%dT%H:%MZ}", "ets": f"{end:%Y-%m-%dT%H:%MZ}"}
    if wfo:
        q["wfo"] = wfo
    d = net.get_json(IEM + "/geojson/sbw.geojson", q, cache / f"sbw-{wfo or 'all'}-{start:%Y%m%d%H}-{end:%Y%m%d%H}.json")
    out = []
    for f in d["features"]:
        p = f["properties"]
        if p["phenomena"] in ("SV", "TO") and p["significance"] == "W" and f["geometry"]:
            out.append(dict(kind=p["phenomena"], wfo=p["wfo"], etn=p["eventid"], year=p["year"], issue=iso(p["issue"]),
                            begin=iso(p["polygon_begin"]), end=iso(p["polygon_end"]), tornadotag=p["tornadotag"],
                            rings=[poly[0] for poly in f["geometry"]["coordinates"]]))
    return out


VTEC = re.compile(r"/O\.([A-Z]{3})\.K?([A-Z]{3,4})\.(TO|SV)\.W\.(\d{4})\.(\d{6}T\d{4}Z)-(\d{6}T\d{4}Z)/")
LATLON = re.compile(r"LAT\.\.\.LON((?:\s+\d{4,5})+)")


def version(text: str, etn: int, kind: str) -> dict | None:
    """What one bulletin says is still in force for this warning: polygon, end time and tornado tag. None if nothing."""
    for part in text.split("$$"):
        v = next((m for m in VTEC.finditer(part) if m[3] == kind and int(m[4]) == etn and m[1] not in ("CAN", "EXP", "UPG")), None)
        q = LATLON.search(part)
        if not v or not q:
            continue
        n = [int(x) for x in q[1].split()]
        ring = [[-n[i + 1] / 100, n[i] / 100] for i in range(0, len(n) - 1, 2)]
        tag = re.search(r"^TORNADO\.\.\.([A-Z ]+?)\s*$", part, re.M)
        return dict(rings=[ring + ring[:1]], end=datetime.strptime(v[6], "%y%m%dT%H%MZ").replace(tzinfo=timezone.utc),
                    tornadotag=tag[1] if tag else None)
    return None


def tornado_versions(polys: list[dict], cache: Path) -> list[dict]:
    """Every version of these tornado warnings, from the original bulletins.

    The polygon feed only gives the first version of each warning and ends it at the first update."""
    out = []
    for wfo, etn, year in sorted({(p["wfo"], p["etn"], p["year"]) for p in polys if p["kind"] == "TO"}):
        d = net.get_json(IEM + "/json/vtec_event.py", {"wfo": wfo, "year": year, "phenomena": "TO", "significance": "W",
                                                       "etn": f"{etn:04d}"}, cache / f"ev-{year}-{wfo}-TO-{etn}.json")
        texts = sorted((x for x in [d.get("report")] + (d.get("svs") or []) if x and x.get("valid")), key=lambda x: iso(x["valid"]))
        for i, x in enumerate(texts):
            v = version(x["text"], etn, "TO")
            if v:
                begin = iso(x["valid"])
                end = min(v["end"], iso(texts[i + 1]["valid"])) if i + 1 < len(texts) else v["end"]
                out.append(dict(v, kind="TO", wfo=wfo, etn=etn, year=year, issue=iso(texts[0]["valid"]), begin=begin, end=end))
    return out


MOT = re.compile(r"TIME\.\.\.MOT\.\.\.LOC\s+(\d{4})Z\s+(\d{1,3})DEG\s+(\d{1,3})KT\s+((?:\d{4,5}\s+)+)")


def parse_motion(text: str, valid: datetime) -> dict | None:
    """The forecaster's storm motion. "DEG" is where it comes FROM; we keep the direction it goes toward."""
    m = MOT.search(text)
    if not m:
        return None
    n = [int(x) for x in m[4].split()]
    if len(n) < 2:
        return None
    lats, lons = n[0::2], n[1::2]
    k = min(len(lats), len(lons))
    lon = [-(x if x > 4000 else x + 10000) / 100 for x in lons[:k]]
    t = valid.replace(hour=int(m[1][:2]), minute=int(m[1][2:]), second=0)
    if t - valid > timedelta(hours=12):
        t -= timedelta(days=1)
    elif valid - t > timedelta(hours=12):
        t += timedelta(days=1)
    return dict(time=t, toward=(int(m[2]) + 180) % 360, kt=int(m[3]), lat=sum(lats[:k]) / k / 100, lon=sum(lon) / k,
                points=k)


def motions(polys: list[dict], cache: Path) -> list[dict]:
    """Typed motions of these warnings and their updates, oldest first."""
    out = []
    for wfo, kind, etn, year in sorted({(p["wfo"], p["kind"], p["etn"], p["year"]) for p in polys}):
        d = net.get_json(IEM + "/json/vtec_event.py", {"wfo": wfo, "year": year, "phenomena": kind, "significance": "W",
                                                       "etn": f"{etn:04d}"}, cache / f"ev-{year}-{wfo}-{kind}-{etn}.json")
        for x in [d.get("report")] + (d.get("svs") or []):
            if x and x.get("valid"):
                m = parse_motion(x["text"], iso(x["valid"]))
                if m:
                    out.append(dict(m, kind=kind, etn=etn, wfo=wfo, issued=iso(x["valid"])))
    return sorted(out, key=lambda m: m["time"])


def chains(ms: list[dict], reach_km=15, gap=timedelta(minutes=30)) -> list[list[dict]]:
    """Link typed motions into storms by where each should be by the next time."""
    out: list[list[dict]] = []
    for m in ms:
        best = None
        for c in out:
            p = c[-1]
            dt = (m["time"] - p["time"]).total_seconds()
            if not 0 <= dt <= gap.total_seconds():
                continue
            f = geo.Flat(p["lat"], p["lon"])
            a = math.radians(p["toward"])
            x, y = f.xy(m["lon"], m["lat"])
            d = math.hypot(x - math.sin(a) * p["kt"] * geo.KT * dt / 1000, y - math.cos(a) * p["kt"] * geo.KT * dt / 1000)
            if d <= reach_km and (best is None or d < best[0]):
                best = d, c
        if best:
            best[1].append(m)
        else:
            out.append([m])
    return out
