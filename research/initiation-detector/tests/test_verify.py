import math

import numpy as np

from initdet.detect import RadarFrame
from initdet.verify import compare, countable, flash_events, place_at, radar_events, totals

GRID = np.arange(-60, 60.1, 1.0)
PTS = np.stack(np.meshgrid(GRID, GRID[::-1]), axis=-1)


def radar(*cells):
    """cells per frame: [(east, north, dBZ)]"""
    out = []
    for i, frame in enumerate(cells):
        v = np.zeros(PTS.shape[:2], "float32")
        for e, n, z in frame:
            v[np.hypot(PTS[..., 0] - e, PTS[..., 1] - n) < 2.5] = z
        out.append(RadarFrame(i * 240.0, v, PTS))
    return out


def test_one_storm_that_moves_is_one_event():
    assert len(radar_events(radar([], [(0, 0, 40)], [(4, 0, 50)], [(8, 0, 50)], [(12, 0, 50)]))) == 1


def test_weak_or_brief_echo_is_not_an_event():
    assert radar_events(radar([], [(0, 0, 34)], [(0, 0, 34)])) == []
    assert radar_events(radar([], [(0, 0, 45)], [], [])) == []


def test_far_apart_storms_are_two_events_and_close_ones_are_one():
    assert len(radar_events(radar([], [(0, 0, 40), (30, 0, 40)], [(0, 0, 40), (30, 0, 40)]))) == 2
    assert len(radar_events(radar([], [(0, 0, 40), (12, 0, 40)], [(0, 0, 40), (12, 0, 40)]))) == 1


def test_flash_events():
    f = np.array([(0, 0, 0), (60, 1, 1), (1200, 2, 0), (1000, 50, 50.0)])
    assert flash_events(f) == [(0, 0, 0)]             # the lone flash at 50,50 has no second flash


def test_place_follows_then_carries_on():
    path = [(0, 0.0, 0.0), (100, 1.0, 0.0)]
    assert place_at(path, (0.02, 0), 50) == (0.5, 0)
    assert place_at(path, (0.02, 0), 200) == (3.0, 0)


def ping(t, e=0.0, n=0.0):
    return {"in_hand": t, "path": [(t, e, n)], "motion": (0.0, 0.0)}


def test_hits_misses_false_and_late():
    w = {"start": 0, "end": 20000}
    events = [(5000, 0, 0), (9000, 40, 0)]
    r = compare([ping(3800), ping(4400), ping(5100), ping(3000, -50)], events, w)
    assert (r["events"], r["hits"], r["misses"]) == (2, 1, 1)
    assert (r["good"], r["false"], r["late"]) == (2, 1, 1)
    assert r["leads"] == [20.0]                                # the earliest ping counts
    t = totals([r])
    assert t["pod"] == 0.5 and math.isclose(t["far"], 1 / 3)
    assert compare([ping(1300)], events, w)["false"] == 1      # more than 60 minutes ahead


def test_only_events_in_the_box_and_hours_count():
    w = {"start": 0, "end": 10000}
    assert countable([(100, 0, 0), (5000, 0, 0), (5000, 160, 0), (11000, 0, 0)], w) == [(5000, 0, 0)]


def test_a_storm_that_grows_from_one_pixel_is_still_new():
    frames = radar([], [], [(0, 0, 40)], [(0, 0, 45)])
    frames[1].dbz[60, 60] = 36                                  # one pixel, 4 minutes earlier
    assert [ev[0] for ev in radar_events(frames)] == [480.0]


def test_a_lone_flash_does_not_hide_the_first_lightning():
    f = np.array([(0, 0, 0), (1200, 0, 0), (1260, 0, 0), (1320, 0, 0.0)])
    assert flash_events(f) == [(1200, 0, 0)]
