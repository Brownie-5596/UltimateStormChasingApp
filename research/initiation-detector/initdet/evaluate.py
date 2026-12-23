"""Runs the case days with fixed settings and compares the detector with radar, lightning and simpler methods."""
from __future__ import annotations

import csv
import json
import math
from datetime import datetime, timezone
from pathlib import Path

from . import cases, geo
from .replay import Day, play
from .score import Scorer
from .verify import (chance, cold_top_pings, compare, countable, detector_pings, flash_events, probability_pings,
                     radar_events, spread, totals)

METHODS = {"detector": "This detector, with visible light", "infrared": "This detector, infrared only (in use)",
           "cold": "Plain rule: top colder than -20 C", "prob25": "NSSL lightning chance reaches 25%",
           "prob50": "NSSL lightning chance reaches 50%",
           "prob25any": "NSSL 25%, also at storms radar already has"}
TRUTHS = {"radar": "first 35 dBZ at -10 C", "lightning": "first lightning"}


def utc(t: float) -> datetime:
    return datetime.fromtimestamp(t, timezone.utc)


def run_day(day: Day, settings: dict) -> dict:
    scorer, thr = Scorer(settings["models"]), settings["threshold"]
    ir = Scorer({"infrared": settings["models"]["infrared"]})
    night = geo.cos_sun(day.box.lat, day.box.lon, utc((day.window["start"] + day.window["end"]) / 2)) < 0.2
    rows, det = play(day, scorer, thr["infrared" if night else "visible"], use_visible=not night)
    rows_ir, det_ir = (rows, det) if night else play(day, ir, thr["infrared"], use_visible=False)
    pings = {"detector": detector_pings(rows, det.pings), "infrared": detector_pings(rows_ir, det_ir.pings),
             "cold": cold_top_pings(rows, day.window),
             "prob25": probability_pings(day.prob, day.radar, day.window, 25, det.flow),
             "prob50": probability_pings(day.prob, day.radar, day.window, 50, det.flow),
             "prob25any": probability_pings(day.prob, day.radar, day.window, 25, det.flow, near_storms=True)}
    events = {"radar": radar_events(day.radar), "lightning": flash_events(day.flashes)}
    out = {"night": night, "missing": day.meta["missing"], "events": events, "pings": pings, "results": {},
           "chance": {}, "ever_storm": bool(countable(events["radar"], day.window))}
    for truth, ev in events.items():
        out["results"][truth] = {m: compare(p, ev, day.window) for m, p in pings.items()}
        out["chance"][truth] = chance(rows, pings["detector"], ev, day.window)
    return out


def evaluate(names: list[dict], cache: Path, settings: dict, out_dir: Path, label: str, log=print) -> dict:
    days = {}
    for c in names:
        day = Day(cache / f"{c['id']}.npz")
        r = days[c["id"]] = run_day(day, settings)
        d = r["results"]["radar"]["detector"]
        log(f"{c['id']}: starts {d['events']}, caught {d['hits']}, pings {d['pings']}, false {d['false']}, late "
            f"{d['late']}, leads {d['leads']}")
    out_dir.mkdir(parents=True, exist_ok=True)
    summary: dict = {"label": label, "days": len(days), "settings": settings, "methods": {}, "chance": {}, "per_day": {}}
    for truth in TRUTHS:
        summary["methods"][truth] = {}
        for m in METHODS:
            res = [d["results"][truth][m] for d in days.values()]
            summary["methods"][truth][m] = {**totals(res), "range": spread(res) if len(res) > 1 else {}}
        tries = [totals([d["chance"][truth][i] for d in days.values()]) for i in range(20)]
        summary["chance"][truth] = {k: sum(t[k] for t in tries if not math.isnan(t[k])) /
                                    max(1, sum(not math.isnan(t[k]) for t in tries)) for k in ("pod", "far", "csi")}
    for c in names:
        d = days[c["id"]]
        summary["per_day"][c["id"]] = {
            "group": c["group"], "town": c["town"], "day": c["day"], "missing": d["missing"],
            **{t: {m: {k: v for k, v in d["results"][t][m].items() if k != "details"} for m in METHODS} for t in TRUTHS}}
    (out_dir / "summary.json").write_text(json.dumps(summary, indent=1) + "\n", encoding="utf-8")
    write_tables(days, names, out_dir)
    return {"summary": summary, "days": days}


def write_tables(days: dict, names: list[dict], out_dir: Path) -> None:
    where = {c["id"]: c for c in names}
    with open(out_dir / "pings.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["case", "method", "ping_time_utc", "scan_time_utc", "lat", "lon", "score", "top_c", "cooling_15min_k",
                    "against_radar", "lead_min_radar", "against_lightning", "lead_min_lightning"])
        for cid, d in days.items():
            c = where[cid]
            for m, pings in d["pings"].items():
                a, b = (d["results"][t][m]["details"] for t in TRUTHS)
                for p, (ra, la), (rb, lb) in zip(pings, a, b):
                    lat, lon = geo.from_km(p["east"], p["north"], c["lat"], c["lon"])
                    fmt = lambda v, n=1: "" if v is None or (isinstance(v, float) and math.isnan(v)) else round(v, n)
                    ours = m in ("detector", "infrared")
                    w.writerow([cid, m, f"{utc(p['in_hand']):%Y-%m-%d %H:%M:%S}", f"{utc(p['time']):%Y-%m-%d %H:%M:%S}",
                                round(float(lat), 3), round(float(lon), 3), fmt(p["score"], 3) if ours else "",
                                fmt(p["top_k"] - 273.15) if "top_k" in p else "", fmt(p.get("cool15")),
                                ra, fmt(la and la / 60), rb, fmt(lb and lb / 60)])
    with open(out_dir / "events.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["case", "kind", "time_utc", "lat", "lon", "counted", "detector_lead_min"])
        for cid, d in days.items():
            c = where[cid]
            win = {k: v.timestamp() for k, v in cases.window(c).items()}
            for truth, evs in d["events"].items():
                counted = set(countable(evs, win))
                for ev in evs:
                    lat, lon = geo.from_km(ev[1], ev[2], c["lat"], c["lon"])
                    r = compare(d["pings"]["detector"], [ev], win)
                    lead = r["leads"][0] if r["leads"] else ""
                    w.writerow([cid, truth, f"{utc(ev[0]):%Y-%m-%d %H:%M:%S}", round(float(lat), 3), round(float(lon), 3),
                                "yes" if ev in counted else "no", lead])
