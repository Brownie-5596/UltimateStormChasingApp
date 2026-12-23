import numpy as np
import pytest

pytest.importorskip("scipy")
from damagefinder import satellite  # noqa: E402


def scene():
    return np.random.default_rng(1).normal(0.1, 0.03, (500, 500))  # everything greened up a little


def test_streak_along_the_storm_is_found():
    d = scene()
    for i in range(200):  # 200 m wide, about 5.7 km long, toward the northeast
        d[350 - i:360 - i, 150 + i] -= 0.4
    s = satellite.streaks(d, 45)
    assert len(s) == 1 and s[0]["length_km"] == pytest.approx(5.7, rel=.15) and abs(s[0]["heading"] - 45) < 5
    assert satellite.streaks(d, 135) == []


def test_square_field_and_noise_are_not_streaks():
    d = scene()
    d[200:240, 200:240] -= 0.5
    assert satellite.streaks(d, None) == []
