"""Pick the test days by the rule in PROTOCOL.md. Uses only counts of surveys and reports, never the finder's output.

    python -m verify.select_events --cache work > results/events.json
"""
from __future__ import annotations

import argparse
import json
import random
import sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from damagefinder import net  # noqa: E402

OFFICES = "FGF BIS ABR FSD MPX DLH OAX LBF GID DMX ARX DVN TOP ICT EAX".split()
YEARS = range(2021, 2027)
SEED = 16  # the spec's number
DAT = "https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/DamageViewer/MapServer"


def conv_day(t: datetime) -> str:
    return (t - timedelta(hours=12)).strftime("%Y-%m-%d")


def dat_track_days(cache: Path):
    days = defaultdict(list)
    for office in OFFICES:
        offset = 0
        while True:
            d = net.get_json(DAT + "/1/query", {
                "where": f"wfo='{office}' AND stormdate >= DATE '2021-01-01'", "outFields": "stormdate,starttime,efscale",
                "returnGeometry": "false", "orderByFields": "objectid", "resultOffset": offset, "f": "json"},
                cache / f"dat-{office}-{offset}.json")
            rows = d["features"]
            for r in rows:
                a = r["attributes"]
                ms = a["starttime"] or a["stormdate"]
                if ms and str(a["efscale"]).startswith("EF"):
                    days[office, conv_day(datetime.fromtimestamp(ms / 1000, timezone.utc))].append(a["efscale"])
            offset += len(rows)
            if not d.get("exceededTransferLimit"):
                break
    return days


def lsr_days(cache: Path):
    out = defaultdict(lambda: dict(hail=0, wind=0, tor=0))
    for office in OFFICES:
        for y in YEARS:
            # split in two-month pieces: long spans can hit the server's row limit
            for m in (3, 5, 7, 9):
                d = net.get_json("https://mesonet.agron.iastate.edu/geojson/lsr.geojson", {
                    "sts": f"{y}{m:02d}011200", "ets": f"{y}{m + 2:02d}011200", "wfos": office},
                    cache / f"lsr-{office}-{y}-{m}.json")
                for f in d["features"]:
                    p = f["properties"]
                    k = office, conv_day(datetime.fromisoformat(p["valid"].replace("Z", "+00:00")))
                    mag = p["magf"] or 0
                    if p["typetext"] == "TORNADO":
                        out[k]["tor"] += 1
                    elif p["typetext"] == "HAIL" and mag >= 1.75:
                        out[k]["hail"] += 1
                    elif p["typetext"] == "TSTM WND DMG" or (p["typetext"] == "TSTM WND GST" and mag * (
                            1.15078 if p["unit"] in ("KTS", "KT") else 1) >= 58):
                        out[k]["wind"] += 1
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    cache = ap.parse_args().cache / "select"
    rng = random.Random(SEED)
    tor, lsr = dat_track_days(cache), lsr_days(cache)
    events, used = [], set()

    def take(pool, kind, n, split):
        pool = sorted(pool)
        rng.shuffle(pool)
        print(f"{kind}: {len(pool)} candidate days", file=sys.stderr)
        got = 0
        for office, day in pool:
            if office in used or got == n:
                continue
            used.add(office)
            events.append(dict(id=f"{day}-{office}", office=office, day=day, kind=kind, split=split[got]))
            got += 1

    for y in YEARS:
        pool = [k for k, v in tor.items() if k[1][:4] == str(y) and len(v) >= 3 and any(e[2:].isdigit() and int(e[2:]) >= 1 for e in v)]
        take(pool, "tornado", 1, ["tuning" if y % 2 else "held-out"])
    used = set()
    quiet = [k for k, v in lsr.items() if v["tor"] == 0 and k not in tor]
    take([k for k in quiet if lsr[k]["hail"] >= 5], "hail", 2, ["tuning", "held-out"])
    picked = {(e["office"], e["day"]) for e in events}
    take([k for k in quiet if lsr[k]["wind"] >= 10 and k not in picked], "wind", 2, ["tuning", "held-out"])
    json.dump(events, sys.stdout, indent=1)


if __name__ == "__main__":
    main()
