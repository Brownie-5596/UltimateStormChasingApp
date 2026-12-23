"""Scores the forecast on the archived days in cases/cases.json, by the plan in cases/PROTOCOL.md.

Every field, setting and baseline here is described there. Model files uploaded after 15Z on the day aren't used.
"""
from __future__ import annotations

import json
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from itertools import product
from pathlib import Path
from statistics import median

import numpy as np

from . import cases, net
from .detect import COMPOSITE, Rule, cap_break, model_first, radar_first, radar_storm
from .forecast import Forecast, Settings, combine, trend_hours
from .geo import ModelWindow
from .net import NotThere
from .sources import HOUR, HRRR, MEMBERS, NAM, REFS, RRFS, ModelData, Radar

ROOT = Path(__file__).resolve().parent.parent
RESULTS = ROOT / "results"
RULES = [Rule(n, v, p) for (n, v), p in product([("refc", 40), ("ref10c", 35)], [4, 9])]
SHARES = [0.25, 0.5, 0.75]
WIDTHS = [0, 0.5, 1, 1.5, 2, 3]
WORST = 4.0
BOXES = (100, 200)


def hours_of(day: str) -> tuple[datetime, datetime]:
    d = datetime.fromisoformat(day).replace(tzinfo=timezone.utc)
    return d + 15 * HOUR, d + 28 * HOUR


def _iso(t: datetime | None) -> str | None:
    return t.strftime("%Y-%m-%dT%H:%MZ") if t else None


def _when(s: str | None) -> datetime | None:
    return datetime.strptime(s, "%Y-%m-%dT%H:%MZ").replace(tzinfo=timezone.utc) if s else None


def check_case(case: dict, cache: Path) -> str | None:
    """A reason to replace the day, using only what the protocol allows, or None."""
    start, end = hours_of(case["day"])
    radar = Radar(*cases.TOWNS[case["town"]], cache=cache)
    for m in (30, 15, 0):
        try:
            if radar_storm(radar, start - timedelta(minutes=m), 100):
                return "storm already in the box by 15Z"
        except NotThere:
            return "radar missing before 15Z"
    data = ModelData(ModelWindow(*cases.TOWNS[case["town"]]), cache)
    for h in (10, 11, 12, 13):
        run = start.replace(hour=h)
        if not (data.has(HRRR, run, start) and data.has(HRRR, run, end)):
            return f"HRRR {h}Z missing"
    return None


def run_case(case: dict, cache: Path, rules: list[Rule]) -> dict:
    """Every number the scoring needs for one day."""
    start, end = hours_of(case["day"])
    place = cases.TOWNS[case["town"]]
    data = ModelData(ModelWindow(*place), cache, deadline=start)
    radar = Radar(*place, cache=cache)
    runs = [(HRRR, h) for h in (10, 11, 12, 13)] + [(NAM, 12)]
    if case["set"] == "rrfs":
        runs += [(RRFS, 11), (RRFS, 12)] + [(m, 12) for m in MEMBERS]
    out = dict(case, truth={}, runs={}, gaps=[])
    for box in BOXES:
        seen = radar_first(radar, start + timedelta(minutes=15), end, box)
        out["truth"][str(box)] = _iso(seen.time)
        out["gaps"] += [f"radar {m}" for m in seen.missing if f"radar {m}" not in out["gaps"]]
        for model, h in runs:
            for rule in rules + ([COMPOSITE] if COMPOSITE not in rules else []):
                if rule.name == "ref10c" and model in MEMBERS:
                    continue
                got = model_first(data, model, start.replace(hour=h), start, end, rule, box)
                key = f"{model.name} {h}Z|{rule.name}|{rule.pixels}|{box}"
                hours = min(end, start.replace(hour=h) + model.length(start.replace(hour=h)) * HOUR) - start
                if len(got.missing) > 0.1 * (hours / HOUR + 1):
                    gap = f"{model.name} {h}Z: {len(got.missing)} hours missing"
                    out["gaps"] += [gap] * (gap not in out["gaps"])
                    out["runs"][key] = "missing"
                else:
                    out["runs"][key] = _iso(got.time)
    out["cap"] = _iso(cap_break(data, HRRR, start.replace(hour=13), start, end, 100))
    if case["set"] == "rrfs":
        out["refs_peak"] = refs_peak(data, start, end)
    out["late"] = sorted(set(data.late))
    return out


def refs_peak(data: ModelData, start: datetime, end: datetime) -> dict:
    """Highest REFS chance of 40 dBZ in the 100 km box, and the first hour it reaches half."""
    inside, best, first = data.window.inside(100), 0.0, None
    t = start
    while t <= end:
        try:
            p = float(data.field(REFS, start.replace(hour=12), t, "chance40")[inside].max())
        except NotThere:
            p = np.nan
        if p > best:
            best = p
        if first is None and p >= 50:
            first = t
        t += HOUR
    return {"peak": round(best), "half": _iso(first)}


def collect(name: str, cache: Path, rules: list[Rule], workers: int = 3) -> list[dict]:
    chosen = [c for c in cases.load()["cases"] if c["set"] == name]
    with ThreadPoolExecutor(workers) as pool:
        rows = []
        for row in pool.map(lambda c: run_case(c, cache, rules), chosen):
            rows.append(row)
            print(f"{row['day']} {row['town']} done ({net.bytes_read / 1e9:.2f} GB so far)", flush=True)
    RESULTS.mkdir(exist_ok=True)
    (RESULTS / f"{name}.json").write_text(json.dumps(rows, indent=1) + "\n", encoding="utf-8")
    return rows


def rows_of(name: str) -> list[dict]:
    return json.loads((RESULTS / f"{name}.json").read_text(encoding="utf-8"))


# ---- scoring ----
def cost(forecast: datetime | None, truth: datetime | None) -> float:
    if forecast is None and truth is None:
        return 0.0
    if forecast is None or truth is None:
        return WORST
    return min(WORST, abs((forecast - truth).total_seconds()) / 3600)


def times(row: dict, names: list[str], rule: Rule, box: int) -> list[datetime | None]:
    got = [row["runs"].get(f"{n}|{rule.name}|{rule.pixels}|{box}", "missing") for n in names]
    return [_when(g) for g in got if g != "missing"]


HRRR_RUNS = [f"HRRR {h}Z" for h in (10, 11, 12, 13)]
RRFS_RUNS = ["RRFS 11Z", "RRFS 12Z"] + [f"{m.name} 12Z" for m in MEMBERS]


def ours(row: dict, s: Settings, box: int = 100, names: list[str] = HRRR_RUNS) -> Forecast:
    return combine(times(row, names, s.rule, box), s)


def usual(tune: list[dict], box: int, day: str) -> datetime:
    """The median first storm time in the tuning set, put on another day."""
    since = [(_when(r["truth"][str(box)]) - hours_of(r["day"])[0]).total_seconds() for r in tune if r["truth"][str(box)]]
    return hours_of(day)[0] + timedelta(seconds=median(since))


def stormy_groups(tune: list[dict], box: int) -> set[str]:
    out = set()
    for g in "ABC":
        days = [r for r in tune if r["group"] == g]
        if days and sum(bool(r["truth"][str(box)]) for r in days) * 2 >= len(days):
            out.add(g)
    return out


def choose(tune: list[dict]) -> tuple[Settings, list[dict]]:
    """The settings with the lowest cost on the tuning days, and the whole table."""
    table = []
    for rule, share in product(RULES, SHARES):
        s = Settings(rule.name, rule.limit, rule.pixels, share, 0, 0)
        table.append({"settings": s, "cost": float(np.mean([cost(ours(r, s).time, _when(r["truth"]["100"])) for r in tune]))})
    best = min(table, key=lambda x: round(x["cost"], 6))["settings"]
    pairs = [(ours(r, best).time, _when(r["truth"]["100"])) for r in tune]
    errors = [(t - f).total_seconds() / 60 if f and t else None for f, t in pairs]

    def fix(skip: int | None) -> int:
        known = [e for k, e in enumerate(errors) if e is not None and k != skip]
        return round(median(known) / 15) * 15 if known else 0

    plain = np.mean([cost(f, t) for f, t in pairs])
    fixed = np.mean([cost(f and f + timedelta(minutes=fix(k)), t) for k, (f, t) in enumerate(pairs)])
    minutes = fix(None) if fixed < plain else 0
    for wide in WIDTHS:
        s = Settings(best.field, best.limit, best.pixels, best.share, minutes, wide)
        if (inside_window(tune, s)[2] or 0) >= 0.7:
            break
    return s, [dict(t, settings=t["settings"].__dict__) for t in table]


def inside_window(rows: list[dict], s: Settings, box: int = 100, names=HRRR_RUNS) -> tuple[int, int, float | None]:
    both = [(f, t) for r in rows if (f := ours(r, s, box, names)).storm and (t := _when(r["truth"][str(box)]))]
    n = sum(f.early <= t <= f.late for f, t in both)
    return n, len(both), n / len(both) if both else None


def methods(tune: list[dict], s: Settings, box: int) -> dict:
    """name -> function giving a time or None for a row."""
    groups = stormy_groups(tune, box)
    alone = lambda name: lambda r: (times(r, [name], COMPOSITE, box) or [None])[0]
    return {
        "Our forecast (4 HRRR runs)": lambda r: ours(r, s, box).time,
        "Usual time by risk": lambda r: usual(tune, box, r["day"]) if r["group"] in groups else None,
        "Usual time, every day": lambda r: usual(tune, box, r["day"]),
        "Newest HRRR alone": alone("HRRR 13Z"),
        "NAM 3 km alone": alone("NAM 3 km 12Z"),
    }


def score(rows: list[dict], method, box: int) -> dict:
    pairs = [(method(r), _when(r["truth"][str(box)])) for r in rows]
    err = [(f - t).total_seconds() / 3600 for f, t in pairs if f and t]
    return {
        "cost": round(float(np.mean([cost(f, t) for f, t in pairs])), 2),
        "hits": len(err), "misses": sum(t is not None and f is None for f, t in pairs),
        "false_alarms": sum(f is not None and t is None for f, t in pairs),
        "quiet_right": sum(f is None and t is None for f, t in pairs),
        "mean_size_of_error": round(float(np.mean(np.abs(err))), 2) if err else None,
        "median_error": round(float(np.median(err)), 2) if err else None,
        "within_1h": sum(abs(e) <= 1 for e in err),
    }


def difference(rows: list[dict], a, b, box: int, draws: int = 10_000) -> dict:
    """Cost of a minus cost of b, with a 95% range from resampling days. Below zero = a is better."""
    d = np.array([cost(a(r), _when(r["truth"][str(box)])) - cost(b(r), _when(r["truth"][str(box)])) for r in rows])
    picks = np.random.default_rng(15).integers(0, len(d), (draws, len(d)))
    low, high = np.percentile(d[picks].mean(axis=1), [2.5, 97.5])
    return {"difference": round(float(d.mean()), 2), "low": round(float(low), 2), "high": round(float(high), 2)}


def evaluate(name: str, s: Settings) -> dict:
    tune, rows = rows_of("tune"), rows_of(name)
    out = {"set": name, "cases": len(rows), "settings": s.__dict__, "boxes": {}}
    for box in BOXES:
        m = methods(tune, s, box)
        if name == "rrfs":
            m["HRRR plus RRFS"] = lambda r: ours(r, s, box, HRRR_RUNS + RRFS_RUNS).time
            m["Newest RRFS alone"] = lambda r: (times(r, ["RRFS 12Z"], COMPOSITE, box) or [None])[0]
        first = next(iter(m))
        n, of, _ = inside_window(rows, s, box)
        out["boxes"][str(box)] = {
            "storm_days": sum(bool(r["truth"][str(box)]) for r in rows),
            "scores": {k: score(rows, f, box) for k, f in m.items()},
            "ours_minus": {k: difference(rows, m[first], f, box) for k, f in m.items() if k != first},
            "first_storm_inside_window": f"{n} of {of}",
        }
    out["trend"] = trend_check(rows, s)
    out["cap"] = cap_check(rows)
    return out


def trend_check(rows: list[dict], s: Settings) -> dict:
    """Days when the runs moved an hour or more: did the real storm come further along the way the trend pointed?"""
    n = right = 0
    for r in rows:
        got = list(zip(range(4), times(r, HRRR_RUNS, s.rule, 100)))
        move = trend_hours(got) if len(got) == 4 else None
        truth, newest = _when(r["truth"]["100"]), got[-1][1] if got else None
        if move is None or abs(move) < 1 or not truth or not newest or truth == newest:
            continue
        n += 1
        right += (truth > newest) == (move > 0)
    return {"days": n, "trend_pointed_right": right}


def cap_check(rows: list[dict]) -> dict:
    both = [(_when(r["truth"]["100"]) - _when(r["cap"])).total_seconds() / 3600 for r in rows if r["cap"] and r["truth"]["100"]]
    return {
        "cap_broke_and_storm": len(both),
        "cap_broke_no_storm": sum(bool(r["cap"]) and not r["truth"]["100"] for r in rows),
        "cap_held_but_storm": sum(not r["cap"] and bool(r["truth"]["100"]) for r in rows),
        "cap_held_no_storm": sum(not r["cap"] and not r["truth"]["100"] for r in rows),
        "median_hours_from_cap_to_storm": round(median(both), 2) if both else None,
    }
