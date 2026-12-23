import math
import random

from initdet.score import IR, Scorer, fit, ingredients


def row(**k):
    base = dict(top_k=275.0, cool15=5.0, cool5=2.0, bump=8.0, wv=-35.0, co2_rise15=1.0, dbz=0.0, cape=1500.0, cin=-20.0,
                bright=0.6, ice=0.6)
    return {**base, **k}


def test_missing_values_are_neutral_not_a_crash():
    nan = math.nan
    x = ingredients(row(cool15=nan, cool5=nan, dbz=nan, cape=nan, cin=nan, bright=nan, ice=nan, co2_rise15=nan))
    assert all(math.isfinite(v) for v in x.values())


def test_fit_learns_that_cooling_matters():
    rng = random.Random(3)
    rows = [row(cool15=rng.uniform(-5, 35)) for _ in range(400)]
    m = fit(rows, [r["cool15"] > 15 for r in rows], [1.0] * 400, IR, ridge=0.5)
    s = Scorer({"infrared": m, "visible": m})
    assert s(row(cool15=30)) > 0.8 > 0.2 > s(row(cool15=0))


def test_night_uses_the_infrared_model():
    ones = {"constant": 5.0, "weights": {}}
    zero = {"constant": -5.0, "weights": {}}
    s = Scorer({"visible": ones, "infrared": zero})
    assert s(row()) > 0.9 and s(row(bright=math.nan)) < 0.1
