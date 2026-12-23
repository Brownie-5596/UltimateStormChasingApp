"""Checks every run that covers a target box for one chase day, and builds the result the chart and feed use."""
from __future__ import annotations

from dataclasses import replace
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import numpy as np

from .detect import Rule, cap_break, model_first, rotation_first
from .forecast import Settings, combine, summary, trend_hours
from .geo import ModelWindow
from .net import NoConnection, NotThere
from .sources import HOUR, HRRR, MEMBERS, REFS, RRFS, Model, ModelData

HRRR_COUNT, RRFS_COUNT = 4, 3


class WindowOver(ValueError):
    """The hours asked for have passed."""


LOOK_BACK = 12      # hours of older runs to try


def iso(t: datetime | None) -> str | None:
    return t.strftime("%Y-%m-%dT%H:%M:%SZ") if t else None


def chase_day(now: datetime) -> date:
    """The day a check belongs to: until 04Z (11 PM Central in summer) it's still the day before."""
    return (now - 4 * HOUR).date()


def hours(day: date, now: datetime, until: int = 4) -> tuple[datetime, datetime]:
    """Whole hours to look at: 15Z (or the current hour, if later) to `until` Z the next night."""
    midnight = datetime(day.year, day.month, day.day, tzinfo=timezone.utc)
    end = midnight + (24 + until) * HOUR
    start = max(midnight + 15 * HOUR, now.replace(minute=0, second=0, microsecond=0))
    if start >= end:
        raise WindowOver("Those hours are already over. Pick a later day, or a later --until hour.")
    return start, end


def newest_runs(data: ModelData, model: Model, now: datetime, end: datetime, count: int) -> list[datetime]:
    """The newest runs that reach the end of the window and are completely up, newest first."""
    out = []
    run = now.replace(minute=0, second=0, microsecond=0)
    for _ in range(LOOK_BACK + 1):
        if model.length(run) and run + timedelta(minutes=model.ready_minutes) <= now \
                and run + model.length(run) * HOUR >= end and data.has(model, run, end):
            out.append(run)
            if len(out) == count:
                break
        run -= HOUR
    return out


def _row(data: ModelData, model: Model, run: datetime, start: datetime, end: datetime, box_km: float, s: Settings) -> dict:
    row = {"model": model.name, "run": f"{run:%H}Z", "run_time": iso(run), "status": "quiet", "ci_time_40dbz": None,
           "ci_time_kain": None, "uh_time": None, "cap_break_time": None}
    try:
        spec = model_first(data, model, run, start, end, Rule("refc", 40, s.pixels), box_km)
        if len(spec.missing) > 0.1 * ((end - start) / HOUR + 1):
            return dict(row, status="missing", note="Hours missing: " + " ".join(spec.missing))
        used = spec if s.field == "refc" else model_first(data, model, run, start, end, s.rule, box_km)
        row["ci_time_40dbz"] = iso(spec.time)
        if model not in MEMBERS:        # the members' files have no -10 C reflectivity and no CAPE
            row["ci_time_kain"] = iso(model_first(data, model, run, start, end, Rule("ref10c", 35, s.pixels), box_km).time)
            row["cap_break_time"] = iso(cap_break(data, model, run, start, end, box_km))
        row["uh_time"] = iso(rotation_first(data, model, run, start, end, box_km))
        if used.time:
            row["status"] = "already" if used.at_start else "storm"
        row["_time"] = used.time
        if model is RRFS and run.hour % 3:
            row["note"] = "This run's files only have reflectivity: no rotation, cap or -10 C time."
    except (NoConnection, NotThere) as e:
        return dict(row, status="missing", note=f"Couldn't be read ({type(e).__name__}).")
    return row


def _chances(data: ModelData, start: datetime, end: datetime, now: datetime, box_km: float) -> dict | None:
    """REFS: highest chance of 40 dBZ close to any point of the box, hour by hour."""
    runs = newest_runs(data, REFS, now, end, 1)
    if not runs:
        return None
    inside, out = data.window.inside(box_km), []
    t = max(start, runs[0] + HOUR)
    while t <= end:
        try:
            out.append({"time": iso(t), "percent": round(float(np.max(data.field(REFS, runs[0], t, "chance40")[inside])))})
        except NotThere:
            pass
        t += HOUR
    return {"run": f"{runs[0]:%H}Z", "run_time": iso(runs[0]), "hours": out}


def check(name: str, lat: float, lon: float, box_km: float, day: date, now: datetime, cache: Path,
          s: Settings, until: int = 4, replay: bool = False) -> dict:
    start, end = hours(day, now, until)
    half = max(36, int(box_km / 6) + 3)
    data = ModelData(ModelWindow(lat, lon, half), cache, deadline=now if replay else None)
    rows, down, absent = [], [], []
    for model, count in [(HRRR, HRRR_COUNT), (RRFS, RRFS_COUNT)] + [(m, 1) for m in MEMBERS]:
        try:
            runs = newest_runs(data, model, now, end, count)
        except NoConnection:
            down.append(model.name)
            continue
        if not runs:
            absent.append(model.name)
        rows += [_row(data, model, r, start, end, box_km, s) for r in runs]
    try:
        chances = _chances(data, start, end, now, box_km)
    except NoConnection:
        chances = None
        down.append("REFS")
    problems = [f"Couldn't be reached: {', '.join(down)}."] * bool(down) \
        + [f"No run up yet that reaches {end:%H}Z: {', '.join(absent)}."] * bool(absent)

    counted = [r for r in rows if r["model"] == "HRRR" and r["status"] != "missing"]
    result = combine([r["_time"] for r in counted], s)
    if result.storm:
        result = replace(result, early=max(result.early, start), late=min(result.late, end))
    trend = trend_hours([(r["run_time"], r["_time"]) for r in counted])
    newest = max((r["run_time"] for r in counted), default=None)
    line = summary(result, end, trend, now, datetime.strptime(newest, "%Y-%m-%dT%H:%M:%SZ") if newest else None,
                   sum(r["status"] == "already" for r in counted))
    if not counted and ("HRRR" in down or any(r["model"] == "HRRR" for r in rows)):
        why = "Couldn't reach the model files" if "HRRR" in down else "The HRRR runs are listed but couldn't be read"
        line = f"{why}, so there's no answer. " + line.split(". ", 1)[-1]
    for r in rows:
        r.pop("_time", None)
    return {
        "id": f"initiation:{day}:{lat:.2f},{lon:.2f}", "target": {"name": name, "lat": round(lat, 3), "lon": round(lon, 3), "box_km": box_km},
        "generated_at": iso(now), "window_start": iso(start), "window_end": iso(end), "summary": line,
        "forecast": {"storm": result.storm, "time": iso(result.time), "early": iso(result.early), "late": iso(result.late),
                     "runs_with_storm": result.with_storm, "runs": result.runs, "from": "the newest HRRR runs"},
        "trend_hours": trend, "models": rows, "refs_chance": chances, "problems": problems, "replay": replay,
    }
