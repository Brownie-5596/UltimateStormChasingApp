"""Does the satellite streak check tell surveyed tornado places from the others? Written per spot, for one split.

    python -m verify.satellite_check --cache work --split tuning
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from shapely.geometry import Point

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from damagefinder import area as ar  # noqa: E402
from damagefinder import net, satellite  # noqa: E402
from damagefinder.__main__ import when  # noqa: E402
from verify import truth  # noqa: E402

HERE = Path(__file__).resolve().parents[1]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--cache", type=Path, required=True)
    p.add_argument("--split", choices=["tuning", "held-out"], required=True)
    p.add_argument("--out", type=Path, default=HERE / "results")
    a = p.parse_args()
    rows = []
    for e in json.loads((HERE / "results" / "events.json").read_text()):
        if e["split"] != a.split:
            continue
        d = json.loads((a.out / f"{e['id']}.geojson").read_text())
        area = ar.office_area(e["office"], a.cache)
        start, end = truth.day_window(e["day"])
        sv = truth.surveys(start, end, ar.bounds(area), a.cache)
        for f in d["features"]:
            q = f["properties"]
            if q["kind"] != "damage-spot":
                continue
            lon, lat = q["radarPeak"]
            flat = ar.Flat(lat, lon)
            near = min((flat.geom(r["geom"]).distance(Point(0, 0)) for r in sv["lines"] if truth.is_tornado(r)), default=None)
            try:
                got = satellite.check(lat, lon, when(q["time"]), q.get("storm_heading"))
            except net.SourceDown as x:
                got = dict(result=f"source down: {x}")
            except Exception as x:  # noqa: BLE001  one unreadable picture must not end the run; it is written down
                got = dict(result=f"failed: {type(x).__name__}")
            rows.append(dict(id=e["id"], rank=q["rank"], survey_km=None if near is None else round(near, 1), **got))
        mine = [r for r in rows if r["id"] == e["id"]]
        print(e["id"], {k: sum(r["result"] == k for r in mine) for k in sorted({r["result"] for r in mine})}, flush=True)
    (a.out / f"satellite-{a.split}.json").write_text(json.dumps(rows, indent=1))
    for name, sel in (("within 3 km of a surveyed tornado", lambda r: r["survey_km"] is not None and r["survey_km"] <= 3),
                      ("not near one", lambda r: r["survey_km"] is None or r["survey_km"] > 3)):
        s = [r["result"] for r in rows if sel(r)]
        print(name, {k: s.count(k) for k in sorted(set(s))})


if __name__ == "__main__":
    main()
