"""Turns the runs' first storm times into one forecast, a trend and a plain sentence."""
from __future__ import annotations

import json
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta
from pathlib import Path
from statistics import median
from zoneinfo import ZoneInfo

from .detect import Rule

CENTRAL = ZoneInfo("America/Chicago")
SETTINGS = Path(__file__).with_name("settings.json")
TREND_HOURS = 1.0


@dataclass(frozen=True)
class Settings:
    field: str = "refc"
    limit: float = 40
    pixels: int = 4
    share: float = 0.5              # share of runs that must have a storm
    correction_minutes: int = 0     # added to the middle time
    widen_hours: float = 1.0        # added on each side of the runs' earliest and latest

    @property
    def rule(self) -> Rule:
        return Rule(self.field, self.limit, self.pixels)

    @staticmethod
    def load() -> "Settings":
        return Settings(**json.loads(SETTINGS.read_text(encoding="utf-8"))) if SETTINGS.exists() else Settings()

    def save(self) -> None:
        SETTINGS.write_text(json.dumps(asdict(self), indent=1) + "\n", encoding="utf-8")


@dataclass(frozen=True)
class Forecast:
    storm: bool
    time: datetime | None = None
    early: datetime | None = None
    late: datetime | None = None
    with_storm: int = 0
    runs: int = 0


def combine(times: list[datetime | None], s: Settings) -> Forecast:
    """times: one per run, None for a run that covers the whole window without a storm."""
    hits = sorted(t for t in times if t)
    if not times or not hits or len(hits) / len(times) < s.share:
        return Forecast(False, with_storm=len(hits), runs=len(times))
    base = hits[0]
    fix = timedelta(minutes=s.correction_minutes)
    middle = base + timedelta(minutes=median((t - base).total_seconds() / 60 for t in hits)) + fix
    wide = timedelta(hours=s.widen_hours)
    return Forecast(True, middle, hits[0] + fix - wide, hits[-1] + fix + wide, len(hits), len(times))


def trend_hours(runs: list[tuple[datetime, datetime | None]]) -> float | None:
    """Hours the first storm moved from the oldest to the newest run (plus = later). None with fewer than 3 times."""
    got = sorted((r, t) for r, t in runs if t)
    return (got[-1][1] - got[0][1]).total_seconds() / 3600 if len(got) >= 3 else None


def trend_words(hours: float | None) -> str:
    if hours is None:
        return ""
    if abs(hours) < TREND_HOURS:
        return "held steady"
    return f"moved {'later' if hours > 0 else 'earlier'} by about {abs(hours):.0f} h"


def _z(t: datetime) -> str:
    return f"{t:%H}Z" if t.minute == 0 else f"{t:%H%M}Z"


def _local(t: datetime) -> str:
    t = t.astimezone(CENTRAL)
    return f"{t:%I}".lstrip("0") + (f":{t:%M}" if t.minute else "") + f" {t:%p}"


def clock(t: datetime) -> str:
    """21Z (4 PM CDT)"""
    return f"{_z(t)} ({_local(t)} {t.astimezone(CENTRAL):%Z})"


def round_to(t: datetime, minutes: int) -> datetime:
    day = t.replace(hour=0, minute=0, second=0, microsecond=0)
    return day + timedelta(minutes=round((t - day).total_seconds() / 60 / minutes) * minutes)


def span(a: datetime, b: datetime) -> str:
    """21Z to 23Z (4 PM to 6 PM CDT)"""
    a, b = round_to(a, 30), round_to(b, 30)
    if a == b:
        return "around " + clock(a)
    return f"{_z(a)} to {_z(b)} ({_local(a)} to {_local(b)} {b.astimezone(CENTRAL):%Z})"


def summary(f: Forecast, end: datetime, trend: float | None, checked: datetime, newest: datetime | None,
            already: int = 0) -> str:
    """One plain line. It carries its own time, because it may be read long after it was made."""
    if not f.runs:
        return f"No model run covers these hours yet. Checked {checked.astimezone(CENTRAL):%a} {clock(checked)}."
    count = f"{f.with_storm} of {f.runs} runs"
    if already and already * 2 >= f.runs:
        text = f"Models already have storms in the box now ({already} of {f.runs} runs)."
    elif f.storm:
        text = f"Models start storms {span(f.early, f.late)}, most likely {_near(f.time)}. {count} have one."
    elif f.with_storm:
        text = f"Most runs keep the box quiet through {clock(end)}. {count} {'has' if f.with_storm == 1 else 'have'} a storm."
    else:
        text = f"No run puts a storm in the box through {clock(end)} ({f.runs} runs)."
    words = trend_words(trend)
    if words and f.storm:
        text += f" Over the last runs HRRR has {words}."
    return text + (f" Newest run {newest:%H}Z." if newest else "") + f" Checked {checked.astimezone(CENTRAL):%a} {clock(checked)}."


def _near(t: datetime) -> str:
    return "near " + _z(round_to(t, 30))
