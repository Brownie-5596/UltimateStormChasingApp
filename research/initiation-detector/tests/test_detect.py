import math

import numpy as np
import pytest
from conftest import T0, Made, simple_score

from initdet.detect import RADAR_DELAY_S, Detector
from initdet.replay import play, rescore
from initdet.verify import compare, detector_pings, radar_events


def test_a_growing_tower_pings_once_before_radar(made):
    rows, det = play(made, simple_score, 0.5)
    assert len(det.pings) == 1
    p = det.pings[0]
    events = radar_events(made.radar)
    assert len(events) == 1
    # Parallax-corrected place is within one satellite pixel or two of the true one.
    dt = p["time"] - T0
    assert math.hypot(p["east"] + 40 - .010 * dt, p["north"] + 20 - .004 * dt) < 5
    r = compare(detector_pings(rows, det.pings), events, {"start": T0, "end": T0 + 1e5})
    assert (r["hits"], r["misses"], r["false"]) == (1, 0, 0)
    assert 5 < r["leads"][0] < 35


def test_follows_the_same_tower(made):
    rows, _ = play(made, simple_score, 0.5)
    ids = {r["tower"] for r in rows if math.hypot(r["east"] + 40 - .010 * (r["time"] - T0),
                                                  r["north"] + 20 - .004 * (r["time"] - T0)) < 6}
    assert len(ids) == 1


def test_later_data_never_changes_earlier_decisions(made):
    """Cut the day off at any point: everything decided before the cut must come out the same."""
    rows, _ = play(made, simple_score, 0.5)
    for n in (8, 14, 20):
        cut = Made([(-40, -20, 40, 225, 75), (30, 30, 1000, 225, None), (0, 50, 1000, 225, None)])
        end = cut.frames[n - 1].in_hand
        cut.frames = cut.frames[:n]
        cut.radar = [r for r in cut.radar if r.time <= end]
        short, _ = play(cut, simple_score, 0.5)
        same = [r for r in rows if r["in_hand"] <= end]
        assert len(short) == len(same)
        for a, b in zip(short, same):
            assert all(a[k] == b[k] or (a[k] != a[k] and b[k] != b[k]) for k in a)


def test_radar_from_the_future_is_refused(made):
    det = Detector(made.box, simple_score, 0.5)
    f = made.frames[5]
    with pytest.raises(AssertionError, match="future"):
        det.step(f, [r for r in made.radar if r.time <= f.in_hand])     # valid, but not published yet
    det.step(f, [r for r in made.radar if r.time + RADAR_DELAY_S <= f.in_hand])


def test_no_ping_where_there_is_already_a_storm():
    m = Made([(-40, -20, 60, 225, 20)])
    _, det = play(m, simple_score, 0.5)
    assert det.pings == []


def test_quiet_day_has_no_pings():
    _, det = play(Made([(0, 0, 1000, 225, None)]), simple_score, 0.5)
    assert det.pings == []


def test_broken_scan_is_skipped(made):
    made.frames[10].bands["C13"][:, :40] = np.nan
    rows, det = play(made, simple_score, 0.5)
    assert not [r for r in rows if r["time"] == made.frames[10].time]
    assert len(det.pings) == 1


def test_visible_can_be_turned_off(made):
    rows, _ = play(made, simple_score, 0.5, use_visible=False)
    assert all(math.isnan(r["bright"]) for r in rows)


def test_rescoring_gives_the_same_pings_as_a_full_run(made):
    rows, det = play(made, simple_score, 0.5)
    again = rescore(made, rows, simple_score, 0.5)
    assert [(p["tower"], p["time"]) for p in again] == [(p["tower"], p["time"]) for p in det.pings]
