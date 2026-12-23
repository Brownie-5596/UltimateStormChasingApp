"""The lookup the app reads for the driving alerts and cards: `hazards-<st>-ahead.json`.

{"format": "ultimate-chase-hazards", "version": 1, "state": "ND", "dataVersion": "2026-12-23",
 "names": ["", "366th Avenue", …],
 "soil": {"west", "north", "step", "cols", "rows", "cells": one letter per cell, see soil.py},
 "crossings": {"kind": [0 possible, 1 ford], "cls": [index in classes], "dry": [0/1], "road": [name], "stream": [name],
               "bear": [which way the road runs, 0-179 °, or -1], "lat": [Δ 1e-5 °], "lon": [Δ 1e-5 °]},
 "classes": ["paved", "gravel", …],
 "deer": {"level": [1/2], "n": [points per line], "lat": [Δ], "lon": [Δ]},
 "paved": {"freeway": [0/1], "n": [points per line], "lat": [Δ], "lon": [Δ]}}
"paved" is the paved highways, so a mud or ford alert can tell that you're on one of them and not on the road it's about.
Δ: each value minus the one before.
"""
from __future__ import annotations

import json
from pathlib import Path

from pipelines.roads.classify import CLASSES

FORMAT, VERSION = "ultimate-chase-hazards", 1


def _delta(values: list[float]) -> list[int]:
    out, last = [], 0
    for v in values:
        i = round(v * 1e5)
        out.append(i - last)
        last = i
    return out


def encode(state: str, version: str, soil: dict, crossings: list[dict], deer: list, paved: list) -> dict:
    names, index = [""], {"": 0}

    def name(s: str) -> int:
        if s not in index:
            index[s] = len(names)
            names.append(s)
        return index[s]

    deer = sorted(deer, key=lambda p: (round(p.coords[0][1], 2), p.coords[0][0]))
    points = [c for p in deer for c in p.coords]
    paved = sorted(paved, key=lambda p: (round(p[1][0][1], 2), p[1][0][0]))
    road = [c for p in paved for c in p[1]]
    return {
        "format": FORMAT, "version": VERSION, "state": state, "dataVersion": version, "classes": CLASSES,
        "soil": soil,
        "crossings": {"kind": [1 if c["kind"] == "ford" else 0 for c in crossings], "cls": [CLASSES.index(c["cls"]) for c in crossings],
                      "dry": [c["dry"] for c in crossings], "road": [name(c["road"]) for c in crossings],
                      "stream": [name(c["stream"]) for c in crossings], "bear": [c["bear"] for c in crossings], "lat": _delta([c["lat"] for c in crossings]),
                      "lon": _delta([c["lon"] for c in crossings])},
        "deer": {"level": [p.level for p in deer], "n": [len(p.coords) for p in deer],
                 "lat": _delta([c[1] for c in points]), "lon": _delta([c[0] for c in points])},
        "paved": {"freeway": [1 if f else 0 for f, _ in paved], "n": [len(p) for _, p in paved],
                  "lat": _delta([c[1] for c in road]), "lon": _delta([c[0] for c in road])},
        "names": names,
    }


def write(path: Path, d: dict) -> None:
    path.write_text(json.dumps(d, separators=(",", ":"), ensure_ascii=False))
