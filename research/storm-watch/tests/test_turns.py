import math

import numpy as np
import pytest

from stormwatch import geo, turns
from stormwatch.track import Outlines, Track, Tracks, _inside
from stormwatch.turns import Motion, TurnSettings, detect, fit

FLAT = geo.Flat(42, -96)


def square(x, y, r=8):
    return np.array([[x - r, y - r], [x + r, y - r], [x + r, y + r], [x - r, y + r], [x - r, y - r]], float)


def storm(turn_deg, minutes=100, at=50, toward=45, speed=15, noise=0.0, seed=1, outline_events=()):
    """Three trackers on one storm that changes direction once."""
    rng = np.random.default_rng(seed)
    t = np.arange(0, minutes * 60 + 1, 120.0)
    x = y = 0.0
    xs, ys = [], []
    for s in t:
        xs.append(x), ys.append(y)
        a = math.radians(toward + (turn_deg if s >= at * 60 else 0))
        x, y = x + math.sin(a) * speed * 0.12, y + math.cos(a) * speed * 0.12
    out = []
    for k, kind in enumerate(("rotation", "echo", "outline")):
        tr = Track(kind, 1)
        for s, a, b in zip(t, xs, ys):
            a, b = a + rng.normal(0, noise), b + rng.normal(0, noise)
            info = dict(ring=square(a, b), id=7, probtor=20, u=speed * .7, v=speed * .7, size=200, maxll=.01) if kind == "outline" else None
            tr.add(s, s + 120, a, b, 5.0, info)
        out.append(tr)
    out[2].events += list(outline_events)
    return Tracks(FLAT, [out[0]], [out[1]], [out[2]], "ProbSevere 3.0", {})


def test_calls_a_right_turn_once_and_not_before_it_happens():
    c = detect(storm(35), TurnSettings(), 0, 6000)
    assert len(c) == 1 and 25 <= c[0].turn <= 40
    assert 50 * 60 < c[0].time <= 70 * 60
    assert geo.compass(c[0].before.toward) == "NE" and geo.compass(c[0].after.toward) in ("E", "ENE")


def test_left_turn_is_negative():
    c = detect(storm(-35), TurnSettings(), 0, 6000)
    assert len(c) == 1 and c[0].turn < -20


@pytest.mark.parametrize("seed", range(5))
def test_straight_storm_with_noise_is_quiet(seed):
    assert detect(storm(0, noise=1.0, seed=seed), TurnSettings(), 0, 6000) == []


def test_never_uses_positions_before_they_could_be_seen():
    tk = storm(35)
    for now in range(3600, 4800, 120):
        for tr in (*tk.rotation, *tk.echo, *tk.outline):
            i = turns.last_seen(tr, now)
            assert tr.seen[i] <= now and (i + 1 == len(tr.t) or tr.seen[i + 1] > now)


def test_one_method_alone_is_not_enough():
    tk = storm(35)
    steady = storm(0)
    tk.echo, tk.outline = steady.echo, steady.outline
    assert detect(tk, TurnSettings(), 0, 6000) == []


def test_a_split_takes_away_the_outline_vote():
    tk = storm(35, outline_events=[(50 * 60, "split")])
    tk.echo = []
    assert detect(tk, TurnSettings(), 0, 64 * 60) == []


def test_fit_and_message():
    t = np.arange(0, 900, 120.0)
    m = fit(t, 0.01 * t, 0.0 * t)
    assert m.speed == pytest.approx(10) and m.toward == pytest.approx(90)
    c = turns.Call(0, 41.8, -96.3, 0, 0, 45, Motion(11, 11, 0, 0), Motion(11, 0, 0, 0), [], None, 1, 1, 0, "high")
    text = c.message((42, -96))
    assert "SW of you turned right: was moving NE at 35, now E at 25" in text and "Experimental" in text


def test_turn_wraps_through_north():
    assert geo.turn(350, 20) == 30 and geo.turn(20, 350) == -30


def obj(i, x, y, size=200, r=8):
    lon, lat = FLAT.lonlat(x, y)
    q = square(x, y, r)
    a, b = FLAT.lonlat(q[:, 0], q[:, 1])
    return dict(id=i, lat=float(lat), lon=float(lon), u=10.0, v=0.0, size=size, probtor=5, maxll=.005, p98ll=.004,
                ring=np.column_stack([a, b]).tolist())


def test_relabeled_storm_stays_one_storm_and_split_is_two():
    o = Outlines()
    for k in range(10):
        o.step(k * 120, k * 120, [obj(1 if k < 5 else 2, k * 1.2, 0)], FLAT)
    assert len(o.all()) == 1 and o.all()[0].events[0][1] == "new label"
    o = Outlines()
    for k in range(10):
        o.step(k * 120, k * 120, [obj(1, k * 1.2, 0)] + ([obj(3, k * 1.2, 5 + k, 60, 3)] if k >= 5 else []), FLAT)
    a, b = sorted(o.all(), key=lambda t: t.id)
    assert len(o.all()) == 2 and b.parent == a.id and a.events[0][1] == "split"


def test_inside():
    assert _inside(square(0, 0), 1, 1) and not _inside(square(0, 0), 20, 0)
