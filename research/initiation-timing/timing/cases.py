"""The list of test days: drawn by the rule in cases/PROTOCOL.md, never by what happened."""
from __future__ import annotations

import hashlib
import json
import math
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from .net import fetch

FILE = Path(__file__).resolve().parent.parent / "cases" / "cases.json"
SEED = "initiation-timing-v1"
TOWNS = {
    "Grand Forks, ND": (47.925, -97.033), "Minot, ND": (48.232, -101.296), "Huron, SD": (44.363, -98.214),
    "Norfolk, NE": (42.028, -97.417), "North Platte, NE": (41.124, -100.765), "Omaha, NE": (41.257, -95.934),
    "Marshall, MN": (44.447, -95.788), "Mason City, IA": (43.154, -93.201), "Salina, KS": (38.840, -97.611),
}
PLAN = {
    "tune": ([(date(2023, 5, 1), date(2023, 8, 31)), (date(2024, 5, 1), date(2024, 8, 31))], {"A": 9, "B": 6, "C": 5}),
    "test": ([(date(2025, 5, 1), date(2025, 8, 31)), (date(2026, 5, 1), date(2026, 8, 11))], {"A": 12, "B": 9, "C": 7}),
    "rrfs": ([(date(2026, 8, 14), date(2026, 9, 30))], {"A": 4, "B": 3, "C": 3}),
}
RANK = {"TSTM": 0, "MRGL": 1, "SLGT": 2, "ENH": 3, "MDT": 4, "HIGH": 5}


def outlook_groups(rows: list[dict]) -> tuple[dict[str, str], set[str]]:
    """({day: A or B}, days that can't be used) from the outlook rows at one spot. Other days are group C."""
    best: dict[str, int] = {}
    later: set[str] = set()
    for r in rows:
        rank = RANK.get(r["threshold"], 0)
        if rank == 0:
            continue
        day = (datetime.fromisoformat(r["utc_expire"].replace("Z", "+00:00")) - timedelta(days=1)).date()
        issued = datetime.fromisoformat(r["utc_product_issue"].replace("Z", "+00:00"))
        midnight = datetime(day.year, day.month, day.day, tzinfo=timezone.utc)
        if midnight + timedelta(hours=4) <= issued < midnight + timedelta(hours=14):
            best[day.isoformat()] = max(best.get(day.isoformat(), 0), rank)
        elif issued >= midnight + timedelta(hours=14):
            later.add(day.isoformat())
    return {d: ("A" if v >= 2 else "B") for d, v in best.items()}, later - set(best)


def draw(groups: dict[str, dict[str, str]], unusable: dict[str, set[str]],
         replaced: list[dict] = ()) -> list[dict]:
    """groups[town][day] = A or B, anything else C. `replaced` pairs are passed over; the draw then goes on."""
    skip = {(r["set"], r["day"], r["town"]) for r in replaced}
    out: list[dict] = []
    for name, (spans, wanted) in PLAN.items():
        share = math.ceil(sum(wanted.values()) / len(TOWNS))
        taken: list[tuple[date, str]] = []
        for group, count in wanted.items():
            pairs = []
            for town in TOWNS:
                for first, last in spans:
                    d = first
                    while d <= last:
                        s = d.isoformat()
                        if s not in unusable[town] and groups[town].get(s, "C") == group:
                            key = hashlib.sha256(f"{SEED}|{name}|{group}|{s}|{town}".encode()).hexdigest()
                            pairs.append((key, d, town))
                        d += timedelta(days=1)
            got = 0
            for _, d, town in sorted(pairs):
                if got == count:
                    break
                if (name, d.isoformat(), town) in skip or any(abs((d - t).days) <= 2 for t, _ in taken) \
                        or sum(t == town for _, t in taken) >= share:
                    continue
                taken.append((d, town))
                out.append({"set": name, "day": d.isoformat(), "town": town, "group": group})
                got += 1
            if got < count:
                raise RuntimeError(f"Only {got} of {count} days found for {name} group {group}.")
    return out


def make(replaced: list[dict] = ()) -> dict:
    groups, unusable = {}, {}
    for town, (lat, lon) in TOWNS.items():
        rows = json.loads(fetch("https://mesonet.agron.iastate.edu/json/spcoutlook.py",
                                {"lat": lat, "lon": lon, "last": 0, "day": 1, "cat": "categorical"})[0])["outlooks"]
        groups[town], unusable[town] = outlook_groups([r for r in rows if r["utc_issue"] >= "2023"])
    book = {"seed": SEED, "replaced": list(replaced), "cases": draw(groups, unusable, replaced)}
    FILE.write_text(json.dumps(book, indent=1) + "\n", encoding="utf-8")
    return book


def load() -> dict:
    return json.loads(FILE.read_text(encoding="utf-8"))
