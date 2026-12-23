"""Makes the drift map. Example:
    python run.py --states IA NE MN SD KS --box -97.6 40.0 -91.6 44.2 --start 2026-12-23T06 --end 2026-12-24T12
Times are UTC. Without --cycle it uses the newest complete HRRR run."""
from __future__ import annotations

import argparse
import json
import logging
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

from driftmap import fetch, hrrr, land, model, outputs, risk

HERE = Path(__file__).resolve().parent
log = logging.getLogger("driftmap")


def static(box, states, work: Path, trees=True):
    """Roads and their 16-direction open fetch; made once per box."""
    roads = land.segment(land.road_lines(states, work), box)
    grid = land.Grid.around(*box)
    keys = list(land.quadkeys(*box)) if trees else []
    have = [k for k in keys if (work / "trees" / f"{k}.tif").exists()]
    if trees and len(have) < len(keys):
        for k in keys:
            try:
                land.tree_tile(k, work)
            except Exception as e:   # one missing tile falls back to land cover there, and is reported
                log.warning("No tree data for tile %s: %s", k, e)
        have = [k for k in keys if (work / "trees" / f"{k}.tif").exists()]
    tag = f"{'_'.join(str(b) for b in box)}_{'-'.join(states)}_{len(have)}of{len(keys)}"
    f = work / f"fetch_{tag}.npy"
    if f.exists():
        fetch16 = np.load(f)
        if len(fetch16) == len(roads):
            return roads, fetch16, len(have), len(keys)
    frac = land.tree_fraction(grid, have, work)[0] if have else None
    blocked = fetch.obstacles(np.asarray(land.nlcd(grid, work)), frac)
    log.info("%d road pieces; %.1f %% of the ground is a windbreak", len(roads), blocked.mean() * 100)
    fetch16 = fetch.open_fetch(blocked, grid.x0, grid.y0, land.CELL, roads.x, roads.y, roads.convergence)
    np.save(f, fetch16)
    return roads, fetch16, len(have), len(keys)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--box", nargs=4, type=float, required=True, metavar=("WEST", "SOUTH", "EAST", "NORTH"))
    p.add_argument("--states", nargs="+", required=True, choices=sorted(land.FIPS))
    when = lambda s: datetime.strptime(s, "%Y-%m-%dT%H")
    p.add_argument("--start", type=when, required=True)
    p.add_argument("--end", type=when, required=True)
    p.add_argument("--cycle", type=when)
    p.add_argument("--history", type=int, default=48, help="past hours used for snow age")
    p.add_argument("--no-trees", action="store_true", help="skip the big canopy download; use land cover only")
    p.add_argument("--work", type=Path, default=HERE / "work")
    p.add_argument("--out", type=Path, default=HERE / "out")
    a = p.parse_args(argv)
    logging.basicConfig(level="INFO", format="%(message)s")
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    cycle = a.cycle
    if cycle is None:
        reach = int((a.end - now).total_seconds() // 3600) + 7
        cycle = hrrr.latest_cycle(now, max(1, min(reach, 48)))
    last = int((a.end - cycle).total_seconds() // 3600)
    first = max(1, int((a.start - cycle).total_seconds() // 3600) + 1)
    if not first <= last <= 48:
        raise SystemExit(f"The {cycle:%Y-%m-%d %H}Z run doesn't cover that time")
    win = hrrr.Window.around(a.box[0] - .3, a.box[1] - .3, a.box[2] + .3, a.box[3] + .3)
    w = model.load_weather(cycle, last, a.history, win, a.work / "hrrr")
    roads, fetch16, have, want = static(tuple(a.box), a.states, a.work, not a.no_trees)
    hours = slice(first - 1, last)
    rr = model.road_risk(w, roads, fetch16, hours)
    a.out.mkdir(parents=True, exist_ok=True)
    outputs.write_grid(a.out / "drift_grid.tif", w, hours)
    outputs.write_roads(a.out / "drift_roads.geojsonl", w, roads, rr, hours)
    feed = outputs.ping_items(w, roads, rr, hours, now)
    (a.out / "ground_blizzard.json").write_text(json.dumps(feed, indent=1), encoding="utf-8")
    outputs.picture(a.out / "drift_map.png", w, roads, rr, hours, a.box, a.work, trees=have > 0)
    miles = lambda lv: {risk.NAMES[k]: round(float(roads.miles[lv == k].sum())) for k in range(5)}
    info = {"label": outputs.LABEL, "cycle": outputs.z(cycle), "made": outputs.z(now), "start": outputs.z(a.start),
            "end": outputs.z(a.end), "box": a.box, "history_hours": w.history_hours,
            "history_hours_missing": w.history_missing, "tree_tiles": f"{have} of {want}",
            "miles_by_worst_risk": miles(rr.level.max(0)), "miles_by_whiteout_risk": miles(rr.vis_level.max(0)),
            "miles_by_drifting_risk": miles(rr.drift_level.max(0)),
            "miles_drift_prone_for_this_wind": round(float(roads.miles[np.nanmax(rr.fetch, 0) >= 300].sum())),
            "miles_total": round(float(roads.miles.sum()))}
    (a.out / "run.json").write_text(json.dumps(info, indent=1), encoding="utf-8")
    log.info(json.dumps(info, indent=1))
    for it in feed["items"]:
        log.info("%s near %s, %s to %s, peak chance %d%%: %s", it["kind"], it["near"], it["start"], it["end"],
                 it["peakChance"] * 100, "; ".join(f"{t['road']} ({t['state']}) {t['miles']} mi, worst near {t['worstNear']}"
                                                   for t in it["topRoads"]))


if __name__ == "__main__":
    main()
