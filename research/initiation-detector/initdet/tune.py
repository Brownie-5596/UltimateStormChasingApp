"""Fits the score on the tuning days. Never opens a test day."""
from __future__ import annotations

import json
from collections import Counter

from .replay import Day, play, rescore
from .score import IR, SETTINGS, VISIBLE, Scorer, fit
from .verify import (AHEAD_S, compare, detector_pings, first_event, paths_of, radar_events, totals)

THRESHOLDS = [round(0.1 + 0.05 * i, 2) for i in range(17)]


def samples(day: Day, rows: list[dict], events) -> list[tuple[dict, bool, float]]:
    """(row, did a storm start there within the hour, weight). Only rows that could have pinged."""
    paths = paths_of(rows)
    use = [r for r in rows if r["inside"] and not r["storm_near"] and r["cool15"] == r["cool15"]
           and day.window["start"] <= r["in_hand"] <= day.window["end"]]
    count = Counter(r["tower"] for r in use)
    out = []
    for r in use:
        path, motion = paths[r["tower"]]
        out.append((r, first_event(r["in_hand"], path, motion, events, 0, AHEAD_S) is not None, 1 / count[r["tower"]]))
    return out


def fit_days(data: list, use_visible: bool) -> dict:
    s = [x for d in data for x in d["samples_vis" if use_visible else "samples_ir"]]
    return fit([a for a, _, _ in s], [b for _, b, _ in s], [c for _, _, c in s], VISIBLE if use_visible else IR)


def trial(d: dict, model: dict, use_visible: bool, threshold: float) -> dict:
    rows = d["rows_vis" if use_visible else "rows_ir"]
    pings = rescore(d["day"], rows, Scorer({"visible" if use_visible else "infrared": model}), threshold)
    return compare(detector_pings(rows, pings), d["events"], d["day"].window)


def tune(paths: list, log=print) -> dict:
    data = []
    for p in paths:
        day = Day(p)
        events = radar_events(day.radar)
        d = {"day": day, "events": events}
        for name, vis in (("samples_vis", True), ("samples_ir", False)):
            rows, _ = play(day, use_visible=vis)
            d[name], d[name.replace("samples", "rows")] = samples(day, rows, events), rows
        data.append(d)
        log(f"{p}: {len(d['samples_vis'])} tower scans, {sum(b for _, b, _ in d['samples_vis'])} before a storm")
    out = {"models": {}, "threshold": {}, "tuning": {}}
    for name, vis in (("visible", True), ("infrared", False)):
        # Leave one day out: each day is scored by a model that never saw it.
        by_threshold = {t: [] for t in THRESHOLDS}
        for i, d in enumerate(data):
            m = fit_days(data[:i] + data[i + 1:], vis)
            for t in THRESHOLDS:
                by_threshold[t].append(trial(d, m, vis, t))
        table = {t: totals(r) for t, r in by_threshold.items()}
        for t, r in table.items():
            log(f"  {name} {t:.2f}: caught {r['hits']}/{r['events']}, pings {r['pings']} (false {r['false']}), "
                f"POD {r['pod']:.2f} FAR {r['far']:.2f} CSI {r['csi']:.2f} lead {r['median_lead']:.0f} min")
        best = max(THRESHOLDS, key=lambda t: (table[t]["csi"], t))
        out["models"][name] = fit_days(data, vis)
        out["threshold"][name] = best
        out["tuning"][name] = {k: (round(v, 3) if isinstance(v, float) else v) for k, v in table[best].items()}
        log(f"  {name}: threshold {best}, weights {out['models'][name]}")
    return out


def save(settings: dict) -> None:
    SETTINGS.write_text(json.dumps(settings, indent=1) + "\n", encoding="utf-8")
