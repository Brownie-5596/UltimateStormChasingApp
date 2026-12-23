"""Download the lowest Level II sweeps near storms for the test days.   python -m verify.get_radar --cache work

Raw volumes stay in memory only; what is saved is the low sweeps within 30 km of storms.
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from datetime import timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import mrms, net, radars  # noqa: E402
from verify.get_data import cases  # noqa: E402
from verify.truth import iso  # noqa: E402


def case_radar(c, cache: Path):
    folder = cache / "radar" / c["id"]
    folder.mkdir(parents=True, exist_ok=True)
    start, end = iso(c["start"]) - timedelta(minutes=15), iso(c["end"]) + timedelta(minutes=20)
    objs = [(s.time["probsevere"].timestamp(), s.objects) for s in mrms.steps(cache / "mrms" / c["id"])
            if "probsevere" in s.time and start <= s.slot < end]
    log = {}
    for site, spots in sorted(radars.wanted(objs).items()):
        vols = radars.volumes(site, start, end)
        used = bad = 0
        for t, key in vols:
            t0 = t.timestamp()
            if not any(t0 - 120 <= q[0] <= t0 + 420 for q in spots):
                continue
            mark = folder / f"{key.rsplit('/', 1)[1]}.done"
            if mark.exists():
                used += 1
                continue
            try:
                radars.save_volume(net.get(radars.BUCKET + key), key, spots, folder)
                used += 1
            except (ValueError, net.SourceDown) as e:
                bad += 1
                print(f"  {key}: {e}", flush=True)
            mark.touch()
        log[site] = dict(volumes=len(vols), used=used, unreadable=bad)
    print(c["id"], log, flush=True)
    return log


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--wait", action="store_true", help="wait for get_data to finish each day")
    ap.add_argument("--reverse", action="store_true", help="work from the other end, beside a first run")
    a = ap.parse_args()
    done_file = a.cache / "radar.json"

    def done():
        return json.loads(done_file.read_text()) if done_file.exists() else {}

    for c in sorted(cases(), key=lambda c: c["split"] != "tune", reverse=a.reverse):
        if c["id"] in done():
            continue
        while a.wait and c["id"] not in (json.loads((a.cache / "present.json").read_text())
                                         if (a.cache / "present.json").exists() else {}):
            time.sleep(20)
        got = case_radar(c, a.cache)
        done_file.write_text(json.dumps({**done(), c["id"]: got}, indent=1))


if __name__ == "__main__":
    main()
