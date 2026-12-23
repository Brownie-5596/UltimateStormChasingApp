"""Turns a tower's measurements into one number, 0 to 1: how likely 35 dBZ is there within the hour.

A small logistic model with a handful of plain ingredients, fitted on the tuning days only. The weights live in
settings.json so anyone can read them. Without daylight (or with --no-visible) a second set without the visible bands
is used.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np

SETTINGS = Path(__file__).resolve().parent.parent / "settings.json"

IR = ("cold", "cooling 15 min", "cooling 5 min", "stands out", "moist column", "depth trend", "weak echo", "CAPE", "CIN")
VISIBLE = IR + ("bright", "ice")


def _n(v: float, lo: float, hi: float, missing: float) -> float:
    if v is None or math.isnan(v):
        return missing
    return min(max(v, lo), hi)


def ingredients(row: dict) -> dict[str, float]:
    """Each one roughly 0 to a few, with a neutral value when it isn't known."""
    return {
        "cold": (283 - _n(row["top_k"], 213, 283, 283)) / 20,
        "cooling 15 min": _n(row["cool15"], -5, 40, 0) / 10,
        "cooling 5 min": _n(row["cool5"], -5, 20, 0) / 10,
        "stands out": _n(row["bump"], 0, 40, 4) / 10,
        "moist column": (_n(row["wv"], -60, 0, -35) + 60) / 20,
        "depth trend": _n(row["co2_rise15"], -5, 15, 0) / 10,
        "weak echo": _n(row["dbz"], 0, 35, 0) / 10,
        "CAPE": math.sqrt(_n(row["cape"], 0, 4000, 500) / 1000),
        "CIN": _n(-row["cin"] if row["cin"] is not None else math.nan, 0, 200, 50) / 100,
        "bright": _n(row["bright"], 0, 1.1, 0.4),
        "ice": _n(row["ice"], 0, 1.5, 0.6),
    }


def has_visible(row: dict) -> bool:
    return not math.isnan(row["bright"])


class Scorer:
    def __init__(self, models: dict):
        self.models = models

    def __call__(self, row: dict) -> float:
        m = self.models["visible" if has_visible(row) and "visible" in self.models else "infrared"]
        x = ingredients(row)
        z = m["constant"] + sum(w * x[k] for k, w in m["weights"].items())
        return 1 / (1 + math.exp(-min(max(z, -30), 30)))


# With a handful of days the fit can pick up accidents ("more cap, more storms"). These must have the sign physics gives
# them, or they are dropped and the rest is fitted again.
SIGN = {"cooling 15 min": 1, "cooling 5 min": 1, "stands out": 1, "depth trend": 1, "weak echo": 1, "CAPE": 1, "CIN": -1}


def fit_sensible(rows, answers, weights, names, ridge: float = 3.0) -> dict:
    names = list(names)
    while True:
        m = fit(rows, answers, weights, names, ridge)
        wrong = {k: v for k, v in m["weights"].items() if v * SIGN.get(k, 0) < 0}
        if not wrong:
            return m
        names.remove(max(wrong, key=lambda k: abs(wrong[k])))


def fit(rows: list[dict], answers: list[bool], weights: list[float], names, ridge: float = 3.0) -> dict:
    """Penalised logistic regression (Newton's method). `weights` lets every tower count once, not every scan."""
    x = np.array([[1.0] + [ingredients(r)[k] for k in names] for r in rows])
    y, w = np.array(answers, float), np.array(weights, float)
    b = np.zeros(x.shape[1])
    pen = np.diag([0.0] + [ridge] * len(names))
    for _ in range(50):
        p = 1 / (1 + np.exp(-np.clip(x @ b, -30, 30)))
        g = x.T @ (w * (y - p)) - pen @ b
        h = (x * (w * p * (1 - p))[:, None]).T @ x + pen + 1e-9 * np.eye(len(b))
        step = np.linalg.solve(h, g)
        b += step
        if np.abs(step).max() < 1e-8:
            break
    return {"constant": round(float(b[0]), 4), "weights": {k: round(float(v), 4) for k, v in zip(names, b[1:])}}


def load(path: Path = SETTINGS) -> tuple[Scorer, dict]:
    s = json.loads(path.read_text(encoding="utf-8"))
    return Scorer(s["models"]), s
