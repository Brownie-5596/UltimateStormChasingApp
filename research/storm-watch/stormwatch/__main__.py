"""Run storm watch for a past date, or on what is happening now.

    python -m stormwatch --date 2024-04-26 --start 18:00 --hours 6 --office OAX --out out
    python -m stormwatch --now --box=-98,40,-93,44 --out out
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from . import debris, geo, mrms, net, output, radars, rotation, sounding, track, turns, windfarm
from .settings import DEBRIS, RISE, TURN

UTC = timezone.utc
CWA = "https://services.dat.noaa.gov/arcgis/rest/services/nws_damageassessmenttoolkit/CWA/MapServer/0/query"
RUN_UP = timedelta(minutes=60)


def office_box(office: str, pad_km=50):
    if not re.fullmatch(r"[A-Z]{3}", office):
        raise SystemExit("An office is three letters, like FGF or OAX.")
    d = net.get_json(CWA, {"where": f"wfo='{office}'", "outFields": "wfo", "outSR": "4326", "f": "json"})
    pts = np.array([p for f in d["features"] for r in f["geometry"]["rings"] for p in r])
    if not len(pts):
        raise SystemExit(f"No N W S office called {office}.")
    (w, s), (e, n) = pts.min(0), pts.max(0)
    dy = pad_km / geo.KM_PER_DEG
    dx = pad_km / geo.Flat((s + n) / 2, 0).kx
    return w - dx, s - dy, e + dx, n + dy


def run(start: datetime, end: datetime, box, out: Path, work: Path, here=None, log=print) -> dict:
    """Everything known by end. Data newer than end is not used, and each source counts only after its normal delay."""
    w, s, e, n = box
    flat = geo.Flat((s + n) / 2, (w + e) / 2)
    problems = []
    share = mrms.fetch(start - RUN_UP, end, box, work / "mrms", log=log)
    for k, v in share.items():
        if v < 0.9:
            problems.append(f"{k}: only {round(v * 100)}% of the files were there")
    saved = list(mrms.steps(work / "mrms"))
    tk = track.follow(saved, flat, mrms.DELAY)
    top = None
    for st in saved:
        if "low" in st.grid and st.slot >= start and st.time["low"] + mrms.DELAY["low"] <= end:
            g = st.grid["low"]
            top = g if top is None else top
            np.maximum(top.values, g.values, out=top.values)

    snd = None
    try:
        snd = sounding.nearest(flat.lat0, flat.lon0, end)
    except net.SourceDown as err:
        problems.append(f"soundings: {err}")
    objs = [(q.time["probsevere"].timestamp(), q.objects) for q in saved if "probsevere" in q.time and q.slot >= start]
    (work / "radar").mkdir(parents=True, exist_ok=True)
    used = []
    for site, spots in sorted(radars.wanted(objs).items()):
        got = 0
        try:
            for t, key in radars.volumes(site, start - timedelta(minutes=6), end):
                t0 = t.timestamp()
                if any(t0 - 120 <= q[0] <= t0 + 420 for q in spots):
                    try:
                        radars.save_volume(net.get(radars.BUCKET + key), key, spots, work / "radar")
                        got += 1
                    except ValueError as err:
                        problems.append(f"{key}: {err}")
        except net.SourceDown as err:
            problems.append(f"radar {site}: {err}")
        if got:
            used.append(site)
        else:
            problems.append(f"radar {site}: no scans yet at the time of the storm, so debris was not checked there")
        log(f"{site}: {got} volumes")
    farms = None
    if used:
        try:
            farms = windfarm.turbines(box, end.year)
        except net.SourceDown as err:
            problems.append(f"wind turbine list: {err}. Wind farms may show up as debris")
    clutter, spots, couplets = debris.Clutter(), [], []
    for f in radars.saved(work / "radar"):
        p = radars.unpack(f)
        if p.ready > end.timestamp():
            continue
        both = debris.rotation_field(p)
        couplets += debris.couplets(p, *both) if p.elev < 0.75 else []
        spots += debris.find(p, DEBRIS, clutter, snd and snd["freezing_km"], both, farms)

    def motion(lat, lon, t):
        best, (x, y) = None, map(float, flat.xy(lon, lat))
        for o in tk.outline:
            i = int(np.searchsorted(o.t, t, side="right")) - 1
            if i >= 0 and t - o.t[i] <= 600:
                d = float(np.hypot(o.x[i] - x, o.y[i] - y))
                if best is None or d < best[0]:
                    best = d, o.info[i]
        return (best[1]["u"] / 1000, best[1]["v"] / 1000) if best else (0.0, 0.0)

    paths = debris.follow(spots, motion, DEBRIS)
    t0, t1 = start.timestamp(), end.timestamp()
    calls = turns.detect(tk, TURN, t0, t1, right_mover=(lambda now: snd["right_toward"]) if snd else None)
    sr = rotation.series(tk, couplets, calls)
    rises = []
    for a in rotation.alerts(sr, RISE):
        if t0 <= a.start <= t1:
            lon, lat = map(float, flat.lonlat(a.x, a.y))
            trend = rotation.arrow(a.series, a.index)
            rises.append(dict(time=a.start, lat=lat, lon=lon, probtor=a.probtor, trend=trend,
                              shear=float(a.series.shear[a.index]), rise=float(a.series.rise[a.index]),
                              text=output.rotation_text(lat, lon, a.probtor, trend, a.start, here)))
    info = dict(experimental=True, start=output.z(t0), end=output.z(t1), written=output.z(datetime.now(UTC).timestamp()),
                radars=used, probSevere=tk.product, problems=problems)
    sure = [p for p in paths if p.confidence != "low"]
    output.write(out / "debris.geojson", output.debris_file(sure, info))
    # seen once, or among wind turbines: mostly wrong in the test, so kept apart and never given to the damage finder
    output.write(out / "debris-unconfirmed.geojson", output.debris_file([p for p in paths if p.confidence == "low"], info))
    output.write(out / "rotation-track.geojson", output.rotation_file(top, info))
    output.write(out / "storms.geojson", output.storms_file(calls, rises, info))
    lines = sorted([(c.time, c.message(here)) for c in calls] + [(r["time"], r["text"]) for r in rises] +
                   [(p.spots[0].ready, f"Possible debris signature, {p.confidence} confidence, radar {p.spots[0].site}, beam "
                     f"{round(p.spots[0].beam_agl_km * 3280.84, -2):.0f} ft above ground. {output.NEVER}")
                    for p in paths if p.confidence != "low"])
    summary = dict(info, storms=sum(1 for o in tk.outline if o.t[-1] >= t1 - 600), stormsFollowed=len(tk.outline),
                   turns=len(calls), rotationIncreasing=len(rises), debris=len(sure), messages=[m for _, m in lines])
    output.write(out / "summary.json", summary)
    return summary


def main(argv=None):
    ap = argparse.ArgumentParser(prog="python -m stormwatch", description="Turning storms, rotation and debris. Experimental.")
    ap.add_argument("--date", help="a past day, like 2024-04-26 (UTC)")
    ap.add_argument("--start", default="18:00", help="UTC hour and minute, like 18:00")
    ap.add_argument("--now", action="store_true", help="the last hours up to this minute")
    ap.add_argument("--hours", type=float, default=2)
    ap.add_argument("--office", help="N W S office, like OAX")
    ap.add_argument("--box", help="west,south,east,north, written --box=-98,40,-93,44")
    ap.add_argument("--here", help="lat,lon to measure distances from (never saved)")
    ap.add_argument("--out", type=Path, default=Path("out"))
    ap.add_argument("--keep", type=Path, help="keep the small working files here instead of deleting them")
    a = ap.parse_args(argv)
    if a.now == bool(a.date):
        ap.error("give --date or --now")
    if bool(a.office) == bool(a.box):
        ap.error("give --office or --box")
    if a.now:
        end = datetime.now(UTC).replace(second=0, microsecond=0)
        start = end - timedelta(hours=a.hours)
    else:
        start = datetime.strptime(f"{a.date} {a.start}", "%Y-%m-%d %H:%M").replace(tzinfo=UTC)
        end = start + timedelta(hours=a.hours)
    if not 0 < a.hours <= 12:
        ap.error("--hours is from 0 to 12")
    if a.box:
        box = tuple(float(q) for q in a.box.split(","))
        if len(box) != 4 or not (-130 <= box[0] < box[2] <= -60 and 20 <= box[1] < box[3] <= 55):
            ap.error("--box is west,south,east,north")
    else:
        box = office_box(a.office.upper())
    here = tuple(float(q) for q in a.here.split(",")) if a.here else None
    work = a.keep or Path(tempfile.mkdtemp(prefix="stormwatch-"))
    try:
        r = run(start, end, box, a.out, work, here)
    except net.SourceDown as err:
        print(f"A source could not be reached, so nothing was written: {err}", file=sys.stderr)
        return 1
    finally:
        if not a.keep:
            shutil.rmtree(work, ignore_errors=True)
    for m in r["messages"]:
        print(" ", m)
    print(json.dumps({k: v for k, v in r.items() if k != "messages"}, indent=1))
    if not r["storms"]:
        print("ProbSevere is missing or incomplete, so this run can't say whether there are storms."
              if any(p.startswith("probsevere") for p in r["problems"])
              else "ProbSevere lists no storms in this area at the end of this period. That never means it is safe.")
    print(f"Written to {a.out}. {output.EXPERIMENTAL}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
