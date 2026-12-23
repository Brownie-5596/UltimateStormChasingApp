"""Find couplets and debris candidates in the saved sweeps.   python -m verify.run_radar --cache work --split tune

Several debris settings are run side by side on the same velocity work, because that is the slow part.
"""
from __future__ import annotations

import argparse
import json
import pickle
import sys
from dataclasses import replace
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stormwatch import debris, radars, sounding, windfarm  # noqa: E402
from verify.get_data import area, cases  # noqa: E402

BASE = debris.DebrisSettings()


def settings():
    """Kept wide open on the slow parts; limits applied to a finished detection are tuned afterward."""
    return {(cc, z): replace(BASE, cc_max=cc, dbz_min=z, shear_min=0.005, vrot_min=8.0, area_min_km2=0.3, gates_min=4)
            for cc in (0.70, 0.75, 0.80, 0.85) for z in (20.0, 30.0)}


def radar_for(c, cache: Path, wanted=None, fresh=False):
    """{setting: [spots]} and couplets for one day, each sweep on its own."""
    f = cache / "found" / f"{c['id']}{'' if wanted is None else '-final'}.pkl"
    if f.exists() and not fresh:
        return pickle.loads(f.read_bytes())
    wanted = wanted or settings()
    clutter = {k: debris.Clutter() for k in wanted}
    spots, couplets, freeze = {k: [] for k in wanted}, [], {}
    w, s, e, n = area(c["office"], cache)
    farms = windfarm.turbines((w, s, e, n), int(c["day"][:4]), cache)
    for path in radars.saved(cache / "radar" / c["id"]):
        p = radars.unpack(path)
        hour = datetime.fromtimestamp(p.time, timezone.utc).replace(minute=0, second=0, microsecond=0)
        if hour not in freeze:
            snd = sounding.nearest((s + n) / 2, (w + e) / 2, hour, cache)
            freeze[hour] = snd and snd["freezing_km"]
        field2 = debris.rotation_field(p)
        if p.elev < 0.75:
            couplets += debris.couplets(p, *field2)
        for k, st in wanted.items():
            spots[k] += debris.find(p, st, clutter[k], freeze[hour], field2, farms)
    f.parent.mkdir(exist_ok=True)
    f.write_bytes(pickle.dumps((spots, couplets)))
    return spots, couplets


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--split", default="tune")
    ap.add_argument("--fresh", action="store_true")
    a = ap.parse_args()
    done = json.loads((a.cache / "radar.json").read_text())  # only days whose download has finished
    for c in cases():
        if c["split"] == a.split and c["id"] in done:
            sp, cp = radar_for(c, a.cache, fresh=a.fresh)
            print(c["id"], "couplets", len(cp), "low-CC spots at rotation", {k: len(v) for k, v in sp.items()}, flush=True)
