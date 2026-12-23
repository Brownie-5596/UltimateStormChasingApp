"""Builds the small bridge list that ships inside the app (spec 08, "black ice likely on the bridge ahead").

The roads package's bridges are map tiles, which the app can draw but not search, and they need a download. This file
has every highway bridge of the six chase states from the same source (National Bridge Inventory), without the
culverts (they sit under the road and don't freeze first).

  cd data && python -m pipelines.hazards.bridges_file

writes Packages/HazardsCore/Sources/HazardsCore/Resources/bridges.bin. Run it again about once a year.

Format (little-endian): b"HZB1", u32 number of names, u32 bytes of names, the names joined by newlines (UTF-8), then for
each bridge i32 latitude x 1e5, i32 longitude x 1e5, u32 name number. Sorted by latitude.
"""
from __future__ import annotations

import argparse
import logging
import struct
import sys
from pathlib import Path

from factory import arcgis
from pipelines.roads import sources
from pipelines.roads.bridges import clean

log = logging.getLogger("hazards")

FIPS = {"ND": "38", "NE": "31", "SD": "46", "MN": "27", "IA": "19", "KS": "20"}
FIELDS = ["FACILITY_CARRIED_007", "STRUCTURE_TYPE_043B", "RECORD_TYPE_005A", "OPEN_CLOSED_POSTED_041", "LATDD", "LONGDD"]
OUT = Path(__file__).resolve().parents[3] / "Packages/HazardsCore/Sources/HazardsCore/Resources/bridges.bin"
MAGIC = b"HZB1"


def bridge(p: dict) -> tuple[float, float, str] | None:
    """(lat, lon, road carried), or None for culverts, closed bridges, "road under" records and bad positions."""
    if str(p.get("STRUCTURE_TYPE_043B") or "").strip() == "19":
        return None
    if str(p.get("RECORD_TYPE_005A") or "1").strip() != "1" or str(p.get("OPEN_CLOSED_POSTED_041") or "").strip() == "K":
        return None
    try:
        lat, lon = float(p["LATDD"]), float(p["LONGDD"])
    except (KeyError, TypeError, ValueError):
        return None
    if not (36 < lat < 50 and -105 < lon < -89):
        return None
    return lat, lon, clean(p.get("FACILITY_CARRIED_007"))


def pack(bridges: list[tuple[float, float, str]]) -> bytes:
    names = sorted({b[2] for b in bridges})
    number = {n: i for i, n in enumerate(names)}
    blob = "\n".join(names).encode()
    rows = sorted({(round(lat * 1e5), round(lon * 1e5), number[n]) for lat, lon, n in bridges})
    return MAGIC + struct.pack("<II", len(names), len(blob)) + blob + b"".join(struct.pack("<iiI", *r) for r in rows)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    out: list[tuple[float, float, str]] = []
    for state, fips in FIPS.items():
        got = [b for f in arcgis.features(sources.BRIDGES, f"STATE_CODE_001='{fips}'", FIELDS) if (b := bridge(f.get("properties") or {}))]
        log.info("%s: %d bridges", state, len(got))
        if len(got) < 1000:
            raise SystemExit(f"{state} has only {len(got)} bridges; the source looks wrong, so nothing was written.")
        out += got
    data = pack(out)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(data)
    log.info("%s: %d KB", args.out, len(data) // 1024)
    return 0


if __name__ == "__main__":
    sys.exit(main())
