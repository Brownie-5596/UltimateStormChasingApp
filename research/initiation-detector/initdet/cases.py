"""Draws the case days by the rule in cases/PROTOCOL.md. Uses forecasts only, never what happened."""
from __future__ import annotations

import hashlib
import json
import math
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from .net import get

HERE = Path(__file__).resolve().parent.parent
CASES = HERE / "cases" / "cases.json"
TOWNS = {"Grand Forks ND": (47.92, -97.03), "Huron SD": (44.36, -98.21),
         "Kearney NE": (40.70, -99.08), "Omaha NE": (41.26, -95.94)}
SEED = "initiation-detector-v1"
RANK = {"MRGL": 1, "SLGT": 2, "ENH": 3, "MDT": 4, "HIGH": 5}
PLAN = [("tune", (2023,), {"A": 3, "B": 2, "C": 1}),
        ("test", (2024, 2025, 2026), {"A": 6, "B": 4, "C": 4}),
        ("night", (2024, 2025, 2026), {"AB": 3})]


def outlook_groups(rows: list[dict]) -> tuple[dict[str, str], set[str]]:
    """{day: A|B} for days with a severe outlook at the point, and the days to leave out (issued after 17Z)."""
    best: dict[str, int] = {}
    late: set[str] = set()
    for r in rows:
        day = (datetime.fromisoformat(r["utc_expire"].replace("Z", "+00:00")) - timedelta(days=1)).date()
        issued = datetime.fromisoformat(r["utc_product_issue"].replace("Z", "+00:00"))
        if issued >= datetime(day.year, day.month, day.day, 17, tzinfo=timezone.utc):
            late.add(day.isoformat())
        best[day.isoformat()] = max(best.get(day.isoformat(), 0), RANK.get(r["threshold"], 0))
    return {d: ("A" if v >= 2 else "B") for d, v in best.items() if v}, late


def draw(groups: dict[str, dict[str, str]], late: dict[str, set[str]], unusable: set[tuple[str, str, str]] = frozenset()):
    """groups[town][day] = A or B; anything else is C. unusable = {(set, day, town)} with too much missing data."""
    taken: list[dict] = []
    for name, years, wanted in PLAN:
        per_town: dict[str, int] = {}
        share = math.ceil(sum(wanted.values()) / len(TOWNS)) + 1
        for group, count in wanted.items():
            pairs = []
            for town in TOWNS:
                for y in years:
                    d = date(y, 5, 1)
                    while d <= date(y, 8, 31):
                        s = d.isoformat()
                        if s not in late[town] and groups[town].get(s, "C") in group:
                            h = hashlib.sha256(f"{SEED}|{name}|{group}|{s}|{town}".encode()).hexdigest()
                            pairs.append((h, d, town))
                        d += timedelta(days=1)
            got = 0
            for _, d, town in sorted(pairs):
                if got == count:
                    break
                if (name, d.isoformat(), town) in unusable or per_town.get(town, 0) >= share:
                    continue
                if any(abs((date.fromisoformat(t["day"]) - d).days) <= 2 for t in taken):
                    continue
                taken.append({"id": f"{name}-{d.isoformat()}-{town.split()[0].lower()}", "set": name, "group":
                              groups[town].get(d.isoformat(), "C"), "day": d.isoformat(), "town": town,
                              "lat": TOWNS[town][0], "lon": TOWNS[town][1]})
                got += 1
                per_town[town] = per_town.get(town, 0) + 1
    return taken


def select() -> list[dict]:
    old = json.loads(CASES.read_text()) if CASES.exists() else {"replaced": []}
    groups, late = {}, {}
    for town, (lat, lon) in TOWNS.items():
        rows = json.loads(get("https://mesonet.agron.iastate.edu/json/spcoutlook.py",
                              {"lat": lat, "lon": lon, "last": 0, "day": 1, "cat": "categorical"}))["outlooks"]
        groups[town], late[town] = outlook_groups([r for r in rows if r["utc_issue"] >= "2022-12"])
    cases = draw(groups, late, {(r["set"], r["day"], r["town"]) for r in old["replaced"]})
    CASES.parent.mkdir(exist_ok=True)
    CASES.write_text(json.dumps({"seed": SEED, "replaced": old["replaced"], "cases": cases}, indent=1) + "\n",
                     encoding="utf-8")
    return cases


def load() -> list[dict]:
    return json.loads(CASES.read_text(encoding="utf-8"))["cases"]


def window(case: dict) -> dict[str, datetime]:
    """The hours from PROTOCOL.md: history starts, pings start, pings end, truth ends."""
    d = datetime.fromisoformat(case["day"]).replace(tzinfo=timezone.utc)
    if case["set"] == "night":
        start, hours = d + timedelta(days=1, hours=2), 5
    else:
        start, hours = d + timedelta(hours=17), 7
    return {"history": start - timedelta(minutes=30), "start": start, "end": start + timedelta(hours=hours),
            "truth_end": start + timedelta(hours=hours + 1)}
