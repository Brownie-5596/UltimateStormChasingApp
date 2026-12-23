import json
from datetime import datetime, timedelta

import numpy as np
import pytest

from driftmap import fetch, hrrr, land, model, outputs, risk, verify
from driftmap.snowpack import Snowpack


# --- HRRR -----------------------------------------------------------------------------------------------------------
IDX = """1:0:d=2026122300:TMP:2 m above ground:12 hour fcst:
2:100:d=2026122300:WEASD:surface:12 hour fcst:
3:250:d=2026122300:ASNOW:surface:0-12 hour acc fcst:
4:400:d=2026122300:WEASD:surface:0-12 hour acc fcst:
5:500:d=2026122300:WEASD:surface:11-12 hour acc fcst:
"""


def test_pick_chooses_the_right_message():
    assert hrrr.pick(IDX, "t2", 12) == (0, 99)
    assert hrrr.pick(IDX, "swe", 12) == (100, 249)        # on the ground, not the accumulation
    assert hrrr.pick(IDX, "asnow", 12) == (250, 399)
    with pytest.raises(LookupError):
        hrrr.pick(IDX, "gust", 12)


def test_grid_corner_and_window():
    i, j = hrrr.cell(-122.719528, 21.138123)
    assert abs(i) < 1e-3 and abs(j) < 1e-3
    i, j = hrrr.cell(-60.917, 47.842)                     # far corner of the published grid
    assert abs(i - 1798) < 1.5 and abs(j - 1058) < 1.5
    w = hrrr.Window.around(-97, 41, -93, 43)
    lon, lat = w.lonlat()
    r, c = w.index(lon[5, 7], lat[5, 7])
    assert (r, c) == (5, 7)
    assert w.index(-80, 30)[0] == -1


def test_wind_direction():
    # On the grid's own centre line grid north is true north: wind blowing south comes from the north.
    for u, v, want in ((0, -10, 0), (-10, 0, 90), (0, 10, 180), (10, 0, 270)):
        spd, d = hrrr.earth_wind(np.array(u), np.array(v), -97.5)
        assert spd == 10 and min(abs(d - want), 360 - abs(d - want)) < 1e-6
    # East of it the grid leans clockwise, so a grid-northerly wind is really from a little east of north.
    _, d = hrrr.earth_wind(np.array(0.0), np.array(-10.0), -90.0)
    assert d == pytest.approx(7.5 * np.sin(np.radians(38.5)), abs=0.01)


# --- Snowpack -------------------------------------------------------------------------------------------------------
def one(v):
    return np.array([float(v)])


def test_new_snow_is_loose_and_ages():
    p = Snowpack.start(one(0), one(0))
    p.step(one(3), one(263), one(0.2), one(0))
    for _ in range(5):
        p.step(one(0), one(263), one(0.2), one(0))
    assert p.age_h[0] == 5 and 2.7 < p.loose_in[0] < 3


def test_thaw_or_rain_makes_a_crust_and_new_snow_covers_it():
    for t, wet in ((275.0, 0), (271.0, 0.5)):
        p = Snowpack.start(one(0), one(0))
        p.step(one(3), one(268), one(0.2), one(0))
        p.step(one(0), one(t), one(0.2), one(wet))
        assert p.loose_in[0] == 0 and p.crusted_in[0] > 2.9
        p.step(one(2), one(265), one(0.2), one(0))
        assert p.loose_in[0] == pytest.approx(2)


def test_never_more_snow_than_the_model_has():
    p = Snowpack.start(one(0), one(0))
    p.step(one(5), one(268), one(0.0254), one(0))
    assert p.loose_in[0] == pytest.approx(1, abs=0.01)


def test_old_dense_snow_starts_crusted():
    p = Snowpack.start(np.array([0.2, 0.2, 0.0]), np.array([70.0, 20.0, 0.0]))
    assert p.loose_in[0] == 0 and p.crusted_in[0] > 7
    assert p.loose_in[1] > 7 and p.loose_in[2] == 0 == p.crusted_in[2]


# --- Fetch ----------------------------------------------------------------------------------------------------------
def test_open_fetch_finds_a_windbreak_to_the_north():
    blocked = np.zeros((500, 500), bool)
    blocked[200, :] = True                                 # a tree row
    y0 = 15000.0
    # A point 1,500 m south of the row's southern edge (rows count down from the north).
    x, y = np.array([7500.0]), np.array([y0 - 201 * 30 - 1500])
    f = fetch.open_fetch(blocked, 0.0, y0, 30.0, x, y)[0]
    assert f[0] == pytest.approx(1500, abs=40)             # wind from the north
    assert f[2] == pytest.approx(1500 * 2 ** .5, abs=60)   # north-east: longer diagonal
    assert f[8] == 5000 and f[4] == 5000                   # south and east stay open
    assert fetch.at_direction(np.array([f]), [11.25])[0] == pytest.approx((f[0] + f[1]) / 2)
    assert np.isnan(fetch.at_direction(np.array([f]), [np.nan])[0])


def test_convergence_turns_the_ray():
    blocked = np.zeros((400, 400), bool)
    blocked[:, 200] = True                                 # a wall due (grid) east of the point
    pt = (np.array([4000.0]), np.array([6000.0]))
    square = fetch.open_fetch(blocked, 0, 12000, 30, *pt)[0, 4]
    turned = fetch.open_fetch(blocked, 0, 12000, 30, *pt, convergence=45.0)[0, 6]   # true 135 = grid 90
    assert turned == square


def test_a_road_is_not_a_windbreak_but_a_town_is():
    nlcd = np.full((60, 60), 82, "u1")
    nlcd[:, 10:12] = 23                                    # highway, two cells wide
    nlcd[20:40, 30:50] = 23                                # town
    nlcd[5, 20] = 41                                       # a clump of trees
    b = fetch.obstacles(nlcd)
    assert not b[:, 10:12].any() and b[25:35, 35:45].all() and b[5, 20]
    trees = np.zeros((60, 60), "f4")
    trees[50, :] = 0.4                                     # shelterbelt only the canopy data sees
    assert fetch.obstacles(nlcd, trees)[50].all()


# --- Risk -----------------------------------------------------------------------------------------------------------
def test_tabler_numbers():
    # docs/research/17: 18 % at 300 m, 48 % at 1 km, 73 % at 2 km.
    assert risk.fetch_factor([300, 1000, 2000]) == pytest.approx([.18, .48, .73], abs=.01)


def test_cross_wind():
    assert risk.cross_wind(90, 0) == pytest.approx(1)
    assert risk.cross_wind(0, 180) == pytest.approx(0, abs=1e-9)


def test_transport_needs_wind_and_snow():
    assert risk.transport(5, 263, 1) == 0
    assert risk.transport(12, 263, 0) == 0
    assert 150 < risk.transport(12, 263, 1) < 250          # 12^3.8 / 233847 * 3600


def test_missing_is_never_no_risk():
    assert list(risk.level([np.nan, 0, .3, .9], risk.VIS_LEVELS)) == [-1, 0, 2, 4]


# --- Whole chain on a made-up storm (test data only) -----------------------------------------------------------------
@pytest.fixture
def storm():
    win = hrrr.Window.around(-95, 42, -94, 43)
    full = lambda v: np.full((6, *win.shape), v, "f4")
    cyc = datetime(2020, 1, 1)
    return model.Weather(cyc, [cyc + timedelta(hours=h) for h in range(1, 7)], win, wind=full(14), wind_dir=full(0),
                         gust=full(20), t2=full(260), snow_in=full(0), loose_in=full(4), age_h=full(3),
                         crusted_in=full(0), loose_swe=full(10), p_half=full(.9), p_ground=full(.9), mobile=full(1),
                         history_hours=48, history_missing=0)


def roads_for():
    lines = [("East-west", 1, "IA", [(-94.8, 42.5), (-94.2, 42.5)]), ("North-south", 1, "IA", [(-94.5, 42.3), (-94.5, 42.7)])]
    return land.segment(lines, (-95, 42, -94, 43))


def test_segments():
    r = roads_for()
    assert 80 < r.bearing[r.name == "East-west"][0] < 100
    ns = r.bearing[r.name == "North-south"][0]
    assert min(ns, 180 - ns) < 0.5
    assert abs(r.length - 500).max() < 10


def test_divided_highway_counted_once():
    a = [(-94.8, 42.5), (-94.2, 42.5)]
    two = land.segment([("I- 80", 0, "IA", a), ("I- 80", 0, "IA", [(x, y + .0003) for x, y in a])], (-95, 42, -94, 43))
    single = land.segment([("I- 80", 0, "IA", a)], (-95, 42, -94, 43))
    assert two.miles.sum() == pytest.approx(single.miles.sum(), rel=.03)


def test_crossing_roads_drift_and_sheltered_roads_do_not(storm):
    r = roads_for()
    ew = r.name == "East-west"
    rr = model.road_risk(storm, r, np.full((len(r), 16), 3000.0))
    assert rr.load[-1, ew].min() > 10 * rr.load[-1, ~ew].max()      # wind along the road drifts far less
    assert (rr.vis_level[:, :] == 4).all()                          # but the whiteout is as bad
    calm = model.road_risk(storm, r, np.zeros((len(r), 16)))
    assert calm.level.max() == 0


def test_ping_item(storm):
    r = roads_for()
    rr = model.road_risk(storm, r, np.full((len(r), 16), 3000.0))
    feed = outputs.ping_items(storm, r, rr, slice(None), datetime(2020, 1, 1, 1))
    json.dumps(feed)
    it = feed["items"][0]
    assert feed["format"] == "ultimate-chase-feed" and it["kind"] == "ground-blizzard"
    assert it["start"] == "2020-01-01T01:00:00Z" and it["end"] == "2020-01-01T06:00:00Z"
    assert {t["road"] for t in it["topRoads"]} == {"East-west", "North-south"}
    storm.p_ground[:] = 0.1                                # the same odds, but from falling snow
    assert outputs.ping_items(storm, r, rr, slice(None), datetime(2020, 1, 1, 1))["items"][0]["kind"] == "blowing-snow"
    storm.p_half[:] = 0
    assert outputs.ping_items(storm, r, rr, slice(None), datetime(2020, 1, 1, 1))["items"] == []


def test_too_much_missing_history_stops_the_run(monkeypatch, tmp_path):
    def gone(*a, **k):
        raise FileNotFoundError("x")
    monkeypatch.setattr(hrrr, "load", gone)
    with pytest.raises(RuntimeError, match="snow age"):
        model.load_weather(datetime(2020, 1, 1), 6, 48, hrrr.Window.around(-95, 42, -94, 43), tmp_path)


def test_scores():
    p, v = np.array([.9, .9, 0, 0]), np.array([.25, 10, .25, 10])
    s = verify.scores(p, v)
    assert (s["pod"], s["far"], s["n"], s["observed"]) == (.5, .5, 4, 2)
