"""Fits the score on the tuning days. Never opens a test day."""
from __future__ import annotations

import json
from collections import Counter
from datetime import datetime, timezone

from . import geo
from .replay import Day, play, rescore
from .score import IR, SETTINGS, VISIBLE, Scorer, fit_sensible
from .verify import (AHEAD_S, compare, detector_pings, first_event, paths_of, radar_events, spread,
                     totals)

THRESHOLDS = [round(0.1 + 0.025 * i, 3) for i in range(17)]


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
    return fit_sensible([a for a, _, _ in s], [b for _, b, _ in s], [c for _, _, c in s],
                        VISIBLE if use_visible else IR)


def trials(d: dict, model: dict, use_visible: bool) -> dict[float, dict]:
    """The result of one day at every threshold."""
    rows = d["rows_vis" if use_visible else "rows_ir"]
    scorer = Scorer({"visible" if use_visible else "infrared": model})
    scored = [{**r, "score": scorer(r)} for r in rows]
    out = {}
    for t in THRESHOLDS:
        pings = rescore(d["day"], scored, lambda r: r["score"], t)
        out[t] = compare(detector_pings(rows, pings), d["events"], d["day"].window)
    return out


def only_early(r: dict, minutes: float = 10) -> dict:
    """The same result with catches less than `minutes` ahead counted as misses and their pings as wasted."""
    leads = [v for v in r["leads"] if v >= minutes]
    good = sum(1 for kind, lead in r["details"] if kind == "good" and lead >= minutes * 60)
    return {**r, "hits": len(leads), "misses": r["events"] - len(leads), "leads": leads, "good": good,
            "false": r["false"] + r["good"] - good}


def pick(by_threshold: dict, days) -> float:
    early = [totals([only_early(by_threshold[t][i]) for i in days])["csi"] for t in THRESHOLDS]
    smooth = [sum(early[max(0, i - 1):i + 2]) / len(early[max(0, i - 1):i + 2]) for i in range(len(early))]
    return THRESHOLDS[max(range(len(smooth)), key=smooth.__getitem__)]


def tune(paths: list, log=print) -> dict:
    data = []
    for p in paths:
        day = Day(p)
        events = radar_events(day.radar)
        d = {"day": day, "events": events, "path": str(p),
             "night": geo.cos_sun(day.box.lat, day.box.lon, datetime.fromtimestamp(day.window["end"], timezone.utc)) < 0.2}
        for name, vis in (("samples_vis", True), ("samples_ir", False)):
            rows, _ = play(day, use_visible=vis)
            d[name], d[name.replace("samples", "rows")] = samples(day, rows, events), rows
        data.append(d)
        log(f"{p}: {len(d['samples_vis'])} tower scans, {sum(b for _, b, _ in d['samples_vis'])} before a storm")
    out = {"models": {}, "threshold": {}, "tuning": {}}
    for name, vis in (("visible", True), ("infrared", False)):
        # Leave one day out: each day is scored by a model that never saw it.
        use = [d for d in data if not (vis and d["night"])]
        by_threshold = {t: [] for t in THRESHOLDS}
        for i, d in enumerate(use):
            for t, r in trials(d, fit_days(use[:i] + use[i + 1:], vis), vis).items():
                by_threshold[t].append(r)
        table = {t: totals(r) for t, r in by_threshold.items()}
        for t, r in table.items():
            log(f"  {name} {t:.3f}: caught {r['hits']}/{r['events']}, pings {r['pings']} (false {r['false']}), "
                f"POD {r['pod']:.2f} FAR {r['far']:.2f} CSI {r['csi']:.2f} lead {r['median_lead']:.0f} min")
        # The best trade-off counting only storms caught 10 or more minutes ahead: a ping 2 minutes before radar is no
        # use. Averaged with the thresholds next to it, so one lucky number doesn't decide.
        best = pick(by_threshold, range(len(use)))
        # An honest guess at how it does on a new day: neither the weights nor the threshold saw the day being scored.
        out.setdefault("unseen", {})[name] = {
            d["path"]: by_threshold[pick(by_threshold, [j for j in range(len(use)) if j != i])][i]
            for i, d in enumerate(use)}
        out["models"][name] = fit_days(use, vis)
        out["threshold"][name] = best
        out["tuning"][name] = {k: (round(v, 3) if isinstance(v, float) else v) for k, v in table[best].items()}
        log(f"  {name}: threshold {best}, weights {out['models'][name]}")
    return out


def second_look(paths: dict[str, str], log=print) -> dict:
    """Would more days help? Fits on every case day, scoring each day with weights and a threshold that never saw it.

    paths = {case id: file}. This was done after the test days had been opened, so it isn't a fresh test.
    """
    ids = {str(p): i for i, p in paths.items()}
    fitted = tune(list(paths.values()), log)
    out = {"models": fitted["models"], "threshold": fitted["threshold"], "results": {}}
    for name, days in fitted["unseen"].items():
        for part in ("test", "night"):
            res = [r for p, r in days.items() if ids[p].startswith(part)]
            if res:
                out["results"][f"{name}, {part} days"] = {**totals(res), "range": spread(res)}
    return out


def save(settings: dict) -> None:
    settings = {k: v for k, v in settings.items() if k != "unseen"}
    SETTINGS.write_text(json.dumps(settings, indent=1) + "\n", encoding="utf-8")
