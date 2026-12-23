"""The ranking, the optional inputs, and the promises: no survey leak, a missing debris file never lowers a spot."""
import ast
import json
import math
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np
import pytest
from shapely.geometry import box

from damagefinder import area as ar
from damagefinder import hail, inputs, output, rank
from damagefinder.mrms import Grid, Peak
from damagefinder.reports import Report
from damagefinder.settings import DEFAULT

U = timezone.utc
T = datetime(2023, 5, 12, 23, 15, tzinfo=U)
ROOT = Path(__file__).resolve().parents[1]


def field(rot=16.0, prob=60.0):
    """One north-south rotation track through 41.5, -96.5."""
    n = 200
    z = lambda: np.zeros((n, n), np.float32)  # noqa: E731
    r = z()
    r[60:140, 99:102] = rot
    w = np.where(r > 0, 0, -1).astype(np.int16)
    return rank.Field(Grid(r, 42.0, -97.0, 0.005), np.where(r > 0, prob, 0).astype(np.float32), r, w, z(), np.where(r > 0, -10, 0), [T + timedelta(minutes=15)], r)


def test_ranking_code_never_reads_the_survey():
    for f in (ROOT / "damagefinder").glob("*.py"):
        src = f.read_text(encoding="utf-8")
        for node in ast.walk(ast.parse(src)):
            names = [a.name for a in node.names] if isinstance(node, ast.Import) else [node.module or ""] if isinstance(node, ast.ImportFrom) else []
            assert not any(n.split(".")[0] == "verify" for n in names), f.name
        assert "DamageViewer" not in src, f.name


def spot(**kw):
    s = rank.Spot(41.5, -96.5, T)
    rank.score(s, field(), kw.pop("reps", []), kw.pop("debris", []), kw.pop("posts", []), DEFAULT, kw.pop("vel", None))
    return s


def test_missing_debris_never_lowers_a_spot(tmp_path):
    none, note = inputs.load_debris(None)
    assert none == [] and "No debris file" in note
    far = tmp_path / "d.geojson"
    far.write_text(json.dumps(dict(type="FeatureCollection", features=[dict(type="Feature", geometry=dict(type="Point", coordinates=[-99, 44]),
                                   properties=dict(time="2023-05-12T23:15:00Z", confidence="high"))])))
    elsewhere, _ = inputs.load_debris(far)
    assert spot(debris=none).score == spot(debris=elsewhere).score == spot().score
    near = [inputs.Debris(box(-96.52, 41.49, -96.5, 41.51), T, 1.0)]
    assert spot(debris=near).score > spot().score
    assert "debris" in " ".join(spot(debris=near).why)


def test_debris_area_counts_for_its_whole_time_span():
    a = box(-96.52, 41.49, -96.5, 41.51)
    early = T - timedelta(minutes=90)
    assert spot(debris=[inputs.Debris(a, early, 1.0)]).score == spot().score
    assert spot(debris=[inputs.Debris(a, early, 1.0, end=T)]).score > spot().score


def test_reports_must_match_in_time_and_place():
    def rep(minutes=0, lat=41.5):
        return [Report(T + timedelta(minutes=minutes), T, lat, -96.5, "tornado", 0, "", "PUBLIC", "")]
    base = spot().score
    assert spot(reps=rep()).score > base + 30
    assert spot(reps=rep(minutes=90)).score == base and spot(reps=rep(lat=41.7)).score == base


def test_close_radar_that_sees_nothing_lowers_rotation_but_a_high_beam_does_not():
    v = dict(radar="KOAX", vrot=3.0, top=5.0, beam_km=0.5, scans=5)
    assert spot(vel=v).score < spot().score
    assert spot(vel=dict(v, beam_km=3.0)).score == spot().score


def test_wind_day_is_not_called_a_tornado():
    s = rank.Spot(41.5, -96.5, T)
    rank.score(s, field(prob=2), [Report(T, T, 41.5, -96.5, "wind damage", 0, "", "PUBLIC", "")], [], [], DEFAULT)
    assert s.kind == "wind"


def test_along_track_likes_tracks_and_not_stripes():
    v = np.zeros((101, 101), np.float32)
    v[:, 50] = 10
    north, zero, all_ = np.ones_like(v), np.zeros_like(v), np.ones(v.shape, bool)
    along = rank.along_track(v, zero, north, 41, 0.005, 4, all_)[50, 50]
    across = rank.along_track(v, north, zero, 41, 0.005, 4, all_)[50, 50]
    assert along == pytest.approx(10) and across < 1.5


def test_surroundings_removes_a_wide_patch():
    v = np.full((80, 80), 7, np.float32)
    assert np.allclose(rank.surroundings(v, 10, 10), 7)


def test_spots_are_spread_out_and_other_storms_get_a_turn():
    f = field()
    got = rank.peaks(f, box(-97, 41, -96, 42), DEFAULT, 10)
    assert len(got) >= 3
    assert all(ar.km(a.lat, a.lon, b.lat, b.lon) >= DEFAULT.spacing_km for a in got for b in got if a is not b)
    same = [rank.Spot(41.5 + i * .06, -96.5, T, 100 - i) for i in range(3)]
    other = rank.Spot(42.5, -97.5, T, 80)
    order, _ = rank.to_roads(same + [other], None, DEFAULT, 4, spread=True)
    assert order.index(other) == 2


def test_places_without_a_road_are_set_aside():
    class NoRoads:
        def nearest(self, *a):
            return None
    kept, off = rank.to_roads([rank.Spot(41.5, -96.5, T, 90)], NoRoads(), DEFAULT, 5)
    assert not kept and len(off) == 1


def test_damage_posts_file(tmp_path):
    item = dict(id="a", text="Barn down", time="2023-05-12T23:40:00Z", trust="official", independentSources=2, links=["https://example.org/1"],
                place=dict(lat=41.5, lon=-96.5, precision="town"))
    p = tmp_path / "p.json"
    p.write_text(json.dumps(dict(format="ultimate-chase-feed", version=1, feed="damage-events",
                                 items=[item, dict(item, isSurvey=True), dict(item, trust="??"), dict(item, postedAt="2023-05-13T18:00:00Z")])))
    got, note = inputs.load_damage(p, as_of=datetime(2023, 5, 13, 12, tzinfo=U))
    assert len(got) == 1 and "1 survey" in note and "1 rows could not be read" in note and "1 came after" in note
    assert spot(posts=got).score > spot().score
    p.write_text(json.dumps(dict(format="ultimate-chase-feed", version=2, feed="damage-events", items=[])))
    with pytest.raises(ValueError):
        inputs.load_damage(p)


def test_debris_rows_without_a_time_zone_are_skipped(tmp_path):
    p = tmp_path / "d.geojson"
    p.write_text(json.dumps(dict(type="FeatureCollection", features=[dict(type="Feature", geometry=dict(type="Point", coordinates=[-96.5, 41.5]),
                                 properties=dict(time="2023-05-12T23:15:00", confidence="high"))])))
    got, note = inputs.load_debris(p)
    assert got == [] and "1 rows could not be read" in note


def test_output_is_utc_and_has_the_caution():
    s = spot()
    s.road = dict(lat=41.5, lon=-96.49, name="Rd 5", kind="local road", km=0.4)
    res = rank.Result([s], [], None, None, [], ["n"], [s])
    d = output.geojson(res, T, T)
    p = d["features"][0]["properties"]
    assert p["time"] == "2023-05-12T23:15:00Z" and p["rank"] == 1 and "not a survey" in d["caution"]
    json.dumps(d)
    assert "6:15 PM Central" in output.text(res, T, T)


def test_hail_melts_with_time_and_warmth():
    assert hail.left_mm(45, 0, 25) == 45
    assert hail.left_mm(45, 60, 25) < hail.left_mm(45, 60, 10) < hail.left_mm(45, 60, -5) == 45
    v = np.zeros((50, 50), np.float32)
    v[20, 20], v[40, 40] = 50.8, 20
    pk = Peak(Grid(v, 42, -97, 0.01), np.zeros((50, 50), np.int16), [T])
    got = hail.biggest(pk, box(-97, 41, -96, 42), None)
    assert len(got) == 1 and got[0]["radarHailInches"] == 2.0


def test_distance():
    assert ar.km(41, -96, 42, -96) == pytest.approx(111.2, abs=.1)
    x, y = ar.Flat(41, -96).xy(-95, 41)
    assert float(x) == pytest.approx(111.195 * math.cos(math.radians(41)), rel=1e-6) and float(y) == 0
