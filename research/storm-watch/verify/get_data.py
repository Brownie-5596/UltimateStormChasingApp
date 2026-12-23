"""Download the small MRMS copies for the test days.   python -m verify.get_data --cache work [--only ID]"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import geo, mrms, net  # noqa: E402
from verify.truth import iso  # noqa: E402

HERE = Path(__file__).resolve().parents[1]
CWA = "https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/CWA/MapServer/0/query"
BEFORE, AFTER = timedelta(minutes=60), timedelta(minutes=40)  # run-up for the trackers; hindsight after the last hour


def cases():
    return json.loads((HERE / "results" / "cases.json").read_text())


def area(office: str, cache: Path, pad_km=50):
    d = net.get_json(CWA, {"where": f"wfo='{office}'", "outFields": "wfo", "outSR": "4326", "f": "json"},
                     cache / "select" / f"cwa-{office}.json")
    pts = [p for f in d["features"] for r in f["geometry"]["rings"] for p in r]
    lon, lat = [p[0] for p in pts], [p[1] for p in pts]
    s, n = min(lat) - pad_km / geo.KM_PER_DEG, max(lat) + pad_km / geo.KM_PER_DEG
    f = geo.Flat((s + n) / 2, 0)
    return min(lon) - pad_km / f.kx, s, max(lon) + pad_km / f.kx, n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--only")
    ap.add_argument("--reverse", action="store_true", help="work from the other end, beside a first run")
    a = ap.parse_args()
    share_file = a.cache / "present.json"

    def share():
        return json.loads(share_file.read_text()) if share_file.exists() else {}

    for c in sorted(cases(), key=lambda c: c["split"] != "tune", reverse=a.reverse):
        if (a.only and c["id"] != a.only) or c["id"] in share():
            continue
        got = mrms.fetch(iso(c["start"]) - BEFORE, iso(c["end"]) + AFTER, area(c["office"], a.cache),
                         a.cache / "mrms" / c["id"], log=lambda s: print(s, flush=True))
        share_file.write_text(json.dumps({**share(), c["id"]: got}, indent=1))


if __name__ == "__main__":
    main()
