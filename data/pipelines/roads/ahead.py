"""The driving-alert index the app downloads next to the tiles: `roads-<st>-ahead.json`.

Every record is a point where something applies to travel in one direction (`bearing`, the direction you'd be
driving), or both ways. The app (RoadsCore `AheadIndex`) loads it once and answers "what's on the road ahead".

{"format": "ultimate-chase-roads-ahead", "version": 1, "state": "ND", "dataVersion": "2026-12-12",
 "kinds": ["stop", …], "strings": ["County Road 5", …], "count": N,
 "lat": [Δ int 1e-5 °], "lon": [Δ int 1e-5 °],          sorted by lat then lon, each value minus the one before
 "kind": [index into kinds], "bearing": [whole degrees, -1 = none], "flags": [bits, see network.py],
 "value": [kind-specific number], "text": [index into strings, -1 = none]}
"""
from __future__ import annotations

import json
from pathlib import Path

from .network import KINDS, AheadRecord

FORMAT = "ultimate-chase-roads-ahead"
VERSION = 1


def encode(records: list[AheadRecord], state: str, data_version: str) -> dict:
    recs = sorted(records, key=lambda r: (round(r.lat * 1e5), round(r.lon * 1e5), KINDS.index(r.kind)))
    strings: list[str] = []
    sidx: dict[str, int] = {}
    lat, lon, kind, brg, flags, value, text = [], [], [], [], [], [], []
    plat = plon = 0
    seen = set()
    for r in recs:
        ilat, ilon = round(r.lat * 1e5), round(r.lon * 1e5)
        b = -1 if r.bearing is None else int(round(r.bearing)) % 360
        key = (ilat, ilon, r.kind, b)
        if key in seen:
            continue
        seen.add(key)
        lat.append(ilat - plat)
        lon.append(ilon - plon)
        plat, plon = ilat, ilon
        kind.append(KINDS.index(r.kind))
        brg.append(b)
        flags.append(int(r.flags))
        value.append(int(r.value))
        if r.text:
            if r.text not in sidx:
                sidx[r.text] = len(strings)
                strings.append(r.text)
            text.append(sidx[r.text])
        else:
            text.append(-1)
    return {"format": FORMAT, "version": VERSION, "state": state, "dataVersion": data_version, "kinds": KINDS,
            "strings": strings, "count": len(lat), "lat": lat, "lon": lon, "kind": kind, "bearing": brg,
            "flags": flags, "value": value, "text": text}


def decode(d: dict) -> list[tuple[float, float, str, int, int, int, str | None]]:
    """Back to (lat, lon, kind, bearing, flags, value, text) — used by the tests."""
    out = []
    la = lo = 0
    for i in range(d["count"]):
        la += d["lat"][i]
        lo += d["lon"][i]
        t = d["text"][i]
        out.append((la / 1e5, lo / 1e5, d["kinds"][d["kind"][i]], d["bearing"][i], d["flags"][i], d["value"][i],
                    d["strings"][t] if t >= 0 else None))
    return out


def write(path: Path, records: list[AheadRecord], state: str, data_version: str) -> dict:
    d = encode(records, state, data_version)
    path.write_text(json.dumps(d, separators=(",", ":")))
    return d
