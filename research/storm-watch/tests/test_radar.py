import json
import math

import numpy as np
import pytest

from stormwatch import debris, geo, level2, output, sounding
from stormwatch.level2 import GATES, RAYS, Pair

R = (np.arange(GATES) + 0.5) * 0.25
AZ = np.radians(np.arange(RAYS) / 2 + 0.25)[:, None]


def scene(tx=30.0, ty=30.0, spin=40.0, cc_core=0.5, core_km=1.2, wind=(12.0, 15.0), nyq=28.0, cc_all=0.98, t=0.0):
    """A tornado-like vortex in steady wind, folded velocity, with a round area of low CC on top of it."""
    x, y = R * np.sin(AZ), R * np.cos(AZ)
    dx, dy = x - tx, y - ty
    d = np.hypot(dx, dy) + 1e-6
    vt = spin * np.where(d < 1.0, d, 1 / d)
    u, v = wind[0] - vt * dy / d, wind[1] + vt * dx / d
    vr = u * np.sin(AZ) + v * np.cos(AZ)
    fold = (vr + nyq) % (2 * nyq) - nyq
    keep = d < 25
    cc = np.where(d < core_km, cc_core, cc_all)
    f = lambda a: np.where(keep, a, np.nan).astype(np.float32)
    return Pair("KTST", 42.0, -96.0, 300, 0.5, t, t + 15, t + 300, nyq, f(np.full(d.shape, 45.0)), f(cc),
                f(np.full(d.shape, 0.5)), f(fold)), vr


def test_unfolding_gives_back_the_true_velocity():
    p, true = scene()
    v = debris.unfold(p)
    ok = np.isfinite(v)
    assert (np.abs(v[ok] - true[ok]) < 1).mean() > 0.995


def test_shear_is_positive_for_counterclockwise_and_negative_for_clockwise():
    for spin, sign in ((30, 1), (-30, -1)):
        p, _ = scene(spin=spin)
        s = debris.rotation_field(p)[1]
        ray, gate = int(45 * 2), int(math.hypot(30, 30) / 0.25)
        assert s[ray, gate] * sign > 0.01


def test_solid_rotation_has_the_right_shear():
    """Inside solid rotation dv/ds equals v/r: 20 m/s at 5 km is 0.004 per second."""
    x, y = R * np.sin(AZ), R * np.cos(AZ)
    u, v = -(y - 40) * 4, x * 4.0
    vr = (u * np.sin(AZ) + v * np.cos(AZ)) * np.ones((RAYS, GATES))
    s = debris.azimuthal_shear(vr.astype(float), R)
    assert s[0, 160] == pytest.approx(0.004, rel=0.05)


def test_finds_debris_at_the_vortex_and_not_without_low_cc():
    st = debris.DebrisSettings()
    hits = [s for s in debris.find(scene()[0], st) if not s.reject]
    assert len(hits) == 1
    f = geo.Flat(42.0, -96.0)
    x, y = f.xy(hits[0].lon, hits[0].lat)
    assert math.hypot(x - 30, y - 30) < 1 and hits[0].shear > 0.008 and hits[0].cc == pytest.approx(0.5, abs=0.05)
    assert debris.find(scene(cc_core=0.97)[0], st) == []


def test_low_cc_without_rotation_or_all_around_is_refused():
    st = debris.DebrisSettings()
    assert not [s for s in debris.find(scene(spin=1.0)[0], st) if not s.reject]
    wide = debris.find(scene(cc_all=0.6)[0], st)
    assert all(s.reject for s in wide)


def test_melting_layer_is_refused():
    hits = debris.find(scene()[0], debris.DebrisSettings(), freezing_km=1.0)
    assert hits and all("melting" in s.reject for s in hits)


def test_fixed_low_cc_is_learned_as_clutter():
    st, c = debris.DebrisSettings(), debris.Clutter()
    got = [[s.reject for s in debris.find(scene(t=k * 300.0)[0], st, c)] for k in range(10)]
    assert got[0] == [""] and "earlier scans" in got[-1][0]


def test_second_look_raises_confidence_but_a_far_one_does_not():
    st = debris.DebrisSettings()
    a = debris.find(scene()[0], st)
    b = debris.find(scene(tx=34.5, t=300)[0], st)
    c = debris.find(scene(tx=60, t=600)[0], st)
    paths = debris.follow(a + b + c, lambda *q: (0.015, 0.0), st)
    assert sorted(len(p.spots) for p in paths) == [1, 2]
    p = max(paths, key=lambda p: len(p.spots))
    assert p.spots[0].confidence == "low" and p.confidence in ("medium", "high")


def test_debris_file_has_what_the_damage_finder_reads():
    st = debris.DebrisSettings()
    paths = debris.follow(debris.find(scene(t=1.7e9)[0], st), lambda *q: (0, 0), st)
    d = json.loads(json.dumps(output.debris_file(paths, {}), allow_nan=False))
    assert d["type"] == "FeatureCollection" and {f["geometry"]["type"] for f in d["features"]} == {"Polygon", "Point"}
    for f in d["features"]:
        p = f["properties"]
        assert p["confidence"] in ("high", "medium", "low") and p["time"].endswith("Z") and p["detected"] > p["time"]
        assert p["radar"] == "KTST" and p["beamHeightM"] > 0
    ring = np.array(next(f for f in d["features"] if f["geometry"]["type"] == "Polygon")["geometry"]["coordinates"][0])
    assert (ring[0] == ring[-1]).all()
    s = paths[0].spots[0]
    f = geo.Flat(s.lat, s.lon)
    far = np.hypot(*f.xy(ring[:, 0], ring[:, 1]))
    assert np.allclose(far, output.area_radius_km(s), atol=0.15)


def test_beam_height():
    assert float(level2.beam_height_km(100, 0.5)) == pytest.approx(1.46, abs=0.03)


def test_bunkers_right_mover_is_right_of_the_mean_wind():
    prof = [dict(hght=300 + z, tmpc=20 - z * 0.007, drct=180 + z / 6000 * 90, sknt=20 + z / 6000 * 40)
            for z in range(0, 7001, 250)]
    r, l, m = sounding.bunkers(prof)
    assert geo.turn(geo.toward(*m), geo.toward(*r)) > 10 and geo.turn(geo.toward(*m), geo.toward(*l)) < -10
    assert np.hypot(*(r - m)) == pytest.approx(7.5)
    assert sounding.freezing_km(prof) == pytest.approx(0.3 + 20 / 7, abs=0.02)


def test_not_a_level2_file():
    with pytest.raises(ValueError):
        level2.read(b"nope" * 20)
