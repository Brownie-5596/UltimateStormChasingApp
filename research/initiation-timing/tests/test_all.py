import json
from datetime import date, datetime, timedelta, timezone

import numpy as np
import pytest

from timing import backtest as bt
from timing import cases, chart, cli, detect, geo, live, sources
from timing.forecast import Settings, clock, combine, span, summary, trend_hours, trend_words
from timing.net import NoConnection, NotThere
from timing.sources import HOUR, HRRR, MEMBERS

UTC = timezone.utc
T = lambda h, m=0, d=15: datetime(2026, 7, d, h, m, tzinfo=UTC)


# ---- places and grids ----
def test_grid_matches_the_files_own_corner_and_centre():
    x, y = geo.grid_xy(*geo.FIRST)
    assert abs(x) < 1e-6 and abs(y) < 1e-6
    x, y = geo.grid_xy(38.5, -97.5)         # on the grid's central meridian
    assert abs(x - 899) < 0.2
    # eccodes says point j=880, i=911 of a real HRRR file is 47.92166 N 97.03062 W
    x, y = geo.grid_xy(47.92166136, -97.03061766)
    assert abs(x - 911) < 0.01 and abs(y - 880) < 0.01


def test_box_sizes():
    w = geo.ModelWindow(42.03, -97.42)
    assert 33 ** 2 <= w.inside(100).sum() <= 34 ** 2
    r = geo.RadarWindow(42.03, -97.42, 100)
    n = (r.rows.stop - r.rows.start) * (r.cols.stop - r.cols.start) * r.pixel_km2
    assert abs(n - 10_000) < 250
    with pytest.raises(ValueError):
        geo.ModelWindow(60, -97)


def test_places():
    name, lat, lon = geo.find_place("norfolk, ne")
    assert name == "Norfolk, NE" and abs(lat - 42.03) < 0.05 and abs(lon + 97.42) < 0.05
    assert geo.find_place("42.03,-97.42")[1:] == (42.03, -97.42)
    for bad in ("97.42, 42.03", "Nowhere, NE", "42.03, 97.42"):
        with pytest.raises(ValueError):
            geo.find_place(bad)


# ---- file index ----
INDEX = [(0, 9, "1:0:d=2026061512:REFC:entire atmosphere:315 min fcst:"), (10, 19, "2:10:d=2026061512:REFC:entire atmosphere:330 min fcst:"),
         (20, 29, "3:20:d=2026061512:REFD:263 K level:6 hour fcst:"), (30, None, "4:30:d=2026061512:REFD:263 K level:5-6 hour max fcst:")]


def test_find_record():
    assert sources.find_record(INDEX, "refc", 330) == (10, 19)
    assert sources.find_record(INDEX, "ref10c") == (30, None)       # the hourly highest wins over the snapshot
    assert sources.find_record(INDEX[:3], "ref10c") == (20, 29)     # RRFS only has the snapshot
    assert sources.find_record(INDEX, "uh") is None
    rrfs = [(0, 9, "1:0:d=2026091512:REFC:entire atmosphere (considered as a single layer):18 hour fcst:ENS=+3")]
    assert sources.find_record(rrfs, "refc") == (0, 9)


def test_index_parsing(monkeypatch):
    text = "1:0:d=1:A:x:1 hour fcst:\n2:100:d=1:B:x:1 hour fcst:\n3:100:d=1:C:x:1 hour fcst:\n4:250:d=1:D:x:1 hour fcst:\n"
    monkeypatch.setattr(sources, "fetch", lambda url: (text.encode(), None))
    sources.index.cache_clear()
    sources._index_file.cache_clear()
    assert [r[:2] for r in sources.index("u")] == [(0, 99), (100, 249), (100, 249), (250, None)]


# ---- first storm ----
class Fake:
    """Model fields from a table {valid time: size of the storm in pixels}."""
    window = geo.ModelWindow(42.03, -97.42)

    def __init__(self, storms, gone=()):
        self.storms, self.gone = storms, gone

    def field(self, model, run, valid, name):
        if valid in self.gone or (valid.minute and not model.quarter):
            raise NotThere("x")
        out = np.zeros((73, 73), np.float32)
        out[36, 30:30 + self.storms.get(valid, 0)] = 80
        return out


def first(storms, model=HRRR, start=T(15), end=T(4, d=16), gone=(), rule=detect.COMPOSITE, run=T(12)):
    return detect.model_first(Fake(storms, gone), model, run, start, end, rule, 100)


def test_model_first_needs_size_and_staying_power():
    assert first({}).time is None
    assert first({T(20): 5}).time is None                       # gone an hour later
    assert first({T(20): 3, T(21): 3}).time is None             # too small
    assert first({T(20): 4, T(21): 4, T(19, 45): 4}).time == T(19, 45)
    assert first({T(20): 4, T(21): 4, T(19, 30): 4}).time == T(20)      # a break before it
    assert first({T(18): 4, T(20): 4, T(21): 4}).time == T(20)
    assert first({T(4, d=16): 4}).time == T(4, d=16)            # last hour can't be checked, so it counts
    got = first({T(15): 4, T(16): 4})
    assert got.at_start and got.time == T(15)


def test_hourly_models_use_the_middle_of_the_hour():
    assert first({T(20): 4, T(21): 4}, model=MEMBERS[0]).time == T(19, 30)


def test_missing_hours_are_reported_not_called_quiet():
    got = first({}, gone={T(20), T(21)})
    assert got.time is None and got.missing == ["20Z", "21Z"]


def test_short_runs_stop_at_their_end():
    got = first({T(6, d=16): 9, T(7, d=16): 9}, run=T(11), end=T(12, d=16))    # the 11Z HRRR ends at 05Z
    assert got.time is None and not got.missing


class FakeRadar:
    window, keep_km = geo.RadarWindow(42.03, -97.42, 200), 200

    def __init__(self, storms, gone=(), value=45):
        self.storms, self.gone, self.value = storms, gone, value

    def at(self, when):
        if when in self.gone:
            raise NotThere("x")
        out = np.full((180, 242), -99.0, np.float32)
        n = self.storms.get(when, 0)
        out[80:80 + n, 100:100 + n] = self.value
        return out


def test_radar_first():
    f = lambda storms, **k: detect.radar_first(FakeRadar(storms, **k), T(15, 15), T(4, d=16), 100)
    assert f({T(20): 8, T(20, 15): 8}).time == T(20)
    assert f({T(20): 8}).time is None
    assert f({T(20): 5, T(20, 15): 5}).time is None                         # 25 pixels is about 23 square km
    assert f({T(4, d=16): 8, T(4, 15, d=16): 8}).time == T(4, d=16)
    assert f({T(4, 15, d=16): 8, T(4, 30, d=16): 8}).time is None           # after the window
    got = f({T(20): 8, T(20, 30): 8}, gone={T(20, 15)})
    assert got.time == T(20) and got.missing == ["20:15Z"]
    with pytest.raises(NotThere):                                           # no radar coverage isn't "no storm"
        radar = FakeRadar({})
        radar.at = lambda when: np.full((180, 242), -999.0, np.float32)
        detect.radar_storm(radar, T(20), 100)


# ---- putting runs together ----
def test_combine():
    s = Settings(share=0.5, correction_minutes=30, widen_hours=1)
    f = combine([T(20), T(22), T(23), None], s)
    assert f.storm and f.time == T(22, 30) and f.early == T(19, 30) and f.late == T(0, 30, d=16)
    assert not combine([T(20), None, None, None], s).storm
    assert not combine([], s).storm


def test_trend():
    runs = [(T(10), T(20)), (T(11), None), (T(12), T(21)), (T(13), T(22))]
    assert trend_hours(runs) == 2 and trend_words(2) == "moved later by about 2 h"
    assert trend_hours(runs[:2]) is None and trend_words(None) == ""
    assert trend_words(-1.5).startswith("moved earlier") and trend_words(0.5) == "held steady"


def test_times_are_said_in_both_clocks():
    assert clock(T(21)) == "21Z (4 PM CDT)"
    assert clock(datetime(2026, 12, 23, 21, tzinfo=UTC)) == "21Z (3 PM CST)"
    assert span(T(23), T(1, d=16)) == "23Z to 01Z (6 PM to 8 PM CDT)"


def test_summary_always_carries_its_own_time():
    s = Settings(widen_hours=0)
    for times in ([T(20), T(21)], [None, None], [None, None, T(20)], []):
        text = summary(combine(times, s), T(4, d=16), None, T(15, 20), T(13))
        assert "Checked" in text and "10:20 AM CDT" in text
    assert "No model run" in summary(combine([], s), T(4, d=16), None, T(15), None)
    assert "already" in summary(combine([T(15)], s), T(4, d=16), None, T(15), T(13), already=1)


# ---- the live check ----
def test_window_follows_central_evening():
    assert live.chase_day(T(3, 59, d=16)) == date(2026, 7, 15)
    assert live.chase_day(T(4, d=16)) == date(2026, 7, 16)
    assert live.hours(date(2026, 7, 15), T(12)) == (T(15), T(4, d=16))
    assert live.hours(date(2026, 7, 15), T(20, 40)) == (T(20), T(4, d=16))
    with pytest.raises(live.WindowOver):
        live.hours(date(2026, 7, 15), T(5, d=16))


class FakeData(Fake):
    late: list = []

    def __init__(self, window, cache, deadline=None):
        self.window, self.gone, self.storms = window, (), {T(20): 6, T(21): 6}

    def has(self, model, run, valid):
        return model.name != "REFS chance"


def test_check_builds_what_the_dashboard_reads(monkeypatch, tmp_path):
    monkeypatch.setattr(live, "ModelData", FakeData)
    item = live.check("Test box", 42.03, -97.42, 100, date(2026, 7, 15), T(15, 20), tmp_path, Settings(widen_hours=0))
    assert item["generated_at"] == "2026-07-15T15:20:00Z"
    hrrr = [m for m in item["models"] if m["model"] == "HRRR"]
    assert [m["run"] for m in hrrr] == ["14Z", "13Z", "12Z", "11Z"]
    assert hrrr[0]["ci_time_40dbz"] == "2026-07-15T20:00:00Z"
    assert item["forecast"]["runs"] == 4 and "20Z" in item["summary"]
    assert "NaN" not in json.dumps(item) and '"_time"' not in json.dumps(item)
    picture = chart.png(item)
    assert picture[:4] == b"\x89PNG"
    cli.publish(item, picture, tmp_path / "out", tmp_path / "feeds")
    feed = json.loads((tmp_path / "feeds" / "initiation-timing.json").read_text())
    assert feed["format"] == "ultimate-chase-feed" and feed["version"] == 1
    assert feed["items"][0]["image_url"].startswith("data:image/png;base64,")


def test_window_shown_stays_inside_the_hours_checked(monkeypatch, tmp_path):
    monkeypatch.setattr(live, "ModelData", FakeData)
    f = live.check("x", 42.03, -97.42, 100, date(2026, 7, 15), T(19, 20), tmp_path, Settings(widen_hours=9))["forecast"]
    assert f["early"] == "2026-07-15T19:00:00Z" and f["late"] == "2026-07-16T04:00:00Z"


def test_no_connection_is_never_a_quiet_day(monkeypatch, tmp_path):
    class Down(FakeData):
        def has(self, *a):
            raise NoConnection("x")
    monkeypatch.setattr(live, "ModelData", Down)
    item = live.check("Test box", 42.03, -97.42, 100, date(2026, 7, 15), T(15, 20), tmp_path, Settings())
    assert item["summary"].startswith("Couldn't reach the model files") and item["models"] == []
    assert chart.png(item)[:4] == b"\x89PNG"


@pytest.mark.parametrize("problem", [NoConnection, NotThere])
def test_listed_but_unreadable_runs_say_so(monkeypatch, tmp_path, problem):
    class Broken(FakeData):
        def field(self, *a):
            raise problem("x")
    monkeypatch.setattr(live, "ModelData", Broken)
    item = live.check("Test box", 42.03, -97.42, 100, date(2026, 7, 15), T(15, 20), tmp_path, Settings())
    assert {m["status"] for m in item["models"]} == {"missing"} and item["forecast"]["runs"] == 0
    assert item["summary"] == ("The HRRR runs are listed but couldn't be read, so there's no answer. "
                               "Checked Wed 1520Z (10:20 AM CDT).")


def test_no_run_up_yet_is_not_a_failure(monkeypatch, tmp_path):
    class Early(FakeData):
        def has(self, model, run, valid):
            if model.name == "RRFS":
                raise NoConnection("x")
            return False
    monkeypatch.setattr(live, "ModelData", Early)
    item = live.check("Test box", 42.03, -97.42, 100, date(2026, 7, 15), T(15, 20), tmp_path, Settings())
    assert item["summary"].startswith("No model run covers these hours yet.")


# ---- the test's own rules ----
def test_outlook_groups_only_use_the_morning():
    row = lambda t, issued: {"threshold": t, "utc_expire": "2026-06-02T12:00:00Z", "utc_product_issue": issued}
    assert cases.outlook_groups([row("SLGT", "2026-06-01T12:50:00Z")]) == ({"2026-06-01": "A"}, set())
    assert cases.outlook_groups([row("SLGT", "2026-06-01T16:20:00Z")]) == ({}, {"2026-06-01"})
    assert cases.outlook_groups([row("MRGL", "2026-06-01T05:50:00Z"), row("ENH", "2026-06-01T16:20:00Z")])[0] == {"2026-06-01": "B"}


def test_sets_never_share_days():
    book = cases.load()
    span_of = {n: {c["day"] for c in book["cases"] if c["set"] == n} for n in cases.PLAN}
    assert [len(span_of[n]) for n in ("tune", "test", "rrfs")] == [20, 28, 10]
    assert max(span_of["tune"]) < min(span_of["test"]) and max(span_of["test"]) < min(span_of["rrfs"])


def test_cost():
    assert bt.cost(None, None) == 0 and bt.cost(T(20), None) == 4 and bt.cost(None, T(20)) == 4
    assert bt.cost(T(20), T(21, 30)) == 1.5 and bt.cost(T(15), T(23)) == 4


def test_late_files_are_refused(tmp_path):
    data = sources.ModelData(geo.ModelWindow(42.03, -97.42), tmp_path, deadline=T(15))
    w = data.window
    path = tmp_path / f"HRRR-{T(13):%Y%m%d%H}-420-refc-{w.i}-{w.j}-36.npz"
    for stamp, ok in ((T(14, 30), True), (T(15, 30), False)):
        np.savez(path, part=np.zeros((73, 73)), uploaded=stamp.timestamp())
        if ok:
            assert data.field(HRRR, T(13), T(20), "refc").shape == (73, 73)
        else:
            with pytest.raises(NotThere):
                data.field(HRRR, T(13), T(20), "refc")


def test_replays_skip_runs_that_were_not_up_yet(monkeypatch):
    monkeypatch.setattr(sources, "fetch", lambda url: (b"1:0:d=1:A:x:1 hour fcst:", T(15, 28)))
    sources._index_file.cache_clear()
    w = geo.ModelWindow(42.03, -97.42)
    assert sources.ModelData(w).has(HRRR, T(14), T(4, d=16))
    assert not sources.ModelData(w, deadline=T(15)).has(HRRR, T(14), T(4, d=16))
    sources._index_file.cache_clear()


def test_rrfs_runs_with_only_15_minute_files(monkeypatch):
    line = b"1:0:d=1:REFC:entire atmosphere:375 min fcst:\n2:50:d=1:REFC:entire atmosphere:7 hour fcst:"
    asked = []

    def fake(url, params=None, start=None, end=None):
        if ".subh." not in url:
            raise NotThere(url)
        if start is None:
            return line, T(12)
        asked.append(start)
        return b"", T(12)
    monkeypatch.setattr(sources, "fetch", fake)
    monkeypatch.setattr(sources, "_values", lambda *a: np.zeros((geo.NY, geo.NX)))
    sources._index_file.cache_clear(), sources.index.cache_clear()
    data = sources.ModelData(geo.ModelWindow(42.03, -97.42))
    assert data.has(sources.RRFS, T(11), T(18))
    data.field(sources.RRFS, T(11), T(18), "refc")
    assert asked == [50]
    sources._index_file.cache_clear(), sources.index.cache_clear()
