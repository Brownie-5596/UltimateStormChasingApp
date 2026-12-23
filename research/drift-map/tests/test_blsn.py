import json
from pathlib import Path

import numpy as np

from driftmap import blsn

REF = json.loads((Path(__file__).parent / "blsn_reference.json").read_text())


def _cols():
    a = np.array(REF["rows"], float)
    return (a[:, 0] - 32) * 5 / 9 + 273.15, a[:, 1] / 1.942615, a[:, 2], a[:, 3], a[:, 4:] / 100


def test_matches_nws_code_with_falling_snow():
    t, w, d, r, p = _cols()
    mine = blsn.prob_with_falling_snow(t, w, r, d)
    snowing = r > 0
    diff = np.abs(mine - p[:, 0])[snowing]
    # NWS's page rounds down at every step and moves in 0.1 inch steps, so a few points of difference are expected.
    assert diff.max() < 0.06, diff.max()
    assert diff.mean() < 0.01


def test_matches_nws_code_ground_blizzard():
    t, w, d, r, p = _cols()
    for k, age in enumerate((3, 6, 12, 24, 48)):
        diff = np.abs(blsn.prob_ground_blizzard(t, w, age, d) - p[:, k + 1])
        assert diff.max() < 0.07, (age, diff.max())


def test_crust_break_matches_nws():
    for kt, pct in REF["crust"]:
        assert abs(blsn.prob_crust_break(kt / 1.942615) * 100 - pct) < 1.01


def test_basic_behaviour():
    cold = 258.0
    assert blsn.prob_ground_blizzard(cold, 5, 3, 4) == 0
    assert blsn.prob_ground_blizzard(cold, 25, 3, 4) == 1
    assert blsn.prob_ground_blizzard(cold, 25, 3, 0.5) == 0          # under an inch of loose snow
    assert blsn.prob_ground_blizzard(277.0, 25, 3, 4) == 0            # warmer than 37 F
    young, old = blsn.prob_ground_blizzard(cold, 13, [2, 60], 4)
    assert young >= old
    assert blsn.prob_with_falling_snow(cold, 25, 0, 4) == 0
