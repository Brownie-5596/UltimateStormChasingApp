import math
from datetime import datetime, timedelta, timezone

import numpy as np

from initdet import live
from initdet.live import Live, spaced

NOW = datetime(2026, 7, 3, 20, 10, tzinfo=timezone.utc)
SETTINGS = {"threshold": {"visible": 0.5, "infrared": 0.5}}


def scan(t: datetime, kind="C"):
    s = lambda x: f"{x:%Y}{x.timetuple().tm_yday:03d}{x:%H%M%S}0"
    return ("b", f"ABI-L2-MCMIP{kind[0]}/OR_ABI-L2-MCMIP{kind}-M6_G19_s{s(t)}_e{s(t + timedelta(minutes=2))}_c"
                 f"{s(t + timedelta(minutes=3))}.nc", 1)


def watcher(said):
    return Live(41.26, -95.94, SETTINGS, lambda r: 0.0, clock=lambda: NOW, say=said.append)


def row(**k):
    return {"lat": 41.0, "lon": -96.3, "time": NOW.timestamp() - 300, "top_k": 253.15, "cool15": 18.0, "score": 0.72,
            "radar_age_min": 2.0, "tower": 7, **k}


def test_ping_text():
    said = []
    p = watcher(said).announce(row())
    assert p["title"] == "Tower going up 26 mi SW of the middle of your box"
    assert "Top -20 °C, cooled 18 °C in 15 min, score 72 of 100, satellite scan 5 min old" in p["message"]
    assert p["type"] == "first-storm" and "Not a warning" in p["message"]


def test_ping_text_without_radar_or_history():
    p = watcher([]).announce(row(cool15=math.nan, radar_age_min=None))
    assert "no fresh radar" in p["message"] and "nan" not in p["message"]


def test_says_when_data_stops():
    said = []
    w = watcher(said)
    w.check_fresh([])
    assert "NO NEW SATELLITE SCANS" in said[0] and "No fresh radar" in said[0]
    w.check_fresh([])
    assert len(said) == 1                       # said once, not every minute


def test_status_line_only_with_fresh_data_and_every_ten_minutes():
    said = []
    w = watcher(said)
    w.status()
    assert said == []
    w.det.frames.append((NOW.timestamp() - 240, None, None, None))
    w.status()
    w.status()
    assert len(said) == 1 and "Satellite 4 min old, radar missing." in said[0]


def test_old_scans_never_ping(monkeypatch):
    """After a gap, scans over 15 minutes old are only used as history."""
    w = watcher([])
    old = scan(NOW - timedelta(minutes=25))
    monkeypatch.setattr(w, "update_radar", lambda: None)
    monkeypatch.setattr(w, "update_env", lambda: None)
    monkeypatch.setattr(w, "new_scans", lambda after: [old])
    bands = {b: np.full((len(w.box.y), len(w.box.x)), 290.0) for b in ("C02", "C05", "C08", "C13", "C16")}
    from initdet.net import goes_times
    t = goes_times(old[1])
    monkeypatch.setattr(live, "read_abi", lambda *a: {"bands": bands, "time": t["s"] + timedelta(minutes=1), "start": t["s"],
                                                      "end": t["e"], "created": t["c"]})
    w.round()
    assert w.det.live is False


def test_one_minute_scans_are_only_used_for_freshness(monkeypatch):
    w = watcher([])
    w.det.frames.append((NOW.timestamp() - 600, None, None, None))
    conus = [scan(NOW - timedelta(minutes=m)) for m in (14, 9)]
    meso = [scan(NOW - timedelta(minutes=m), "M1") for m in (6, 5, 4, 3)]
    monkeypatch.setattr(live, "list_goes", lambda product, a, b, contains="": conus if "MCMIPC" in product else
                        meso if "M1" in contains else [])
    assert w.new_scans(NOW.timestamp() - 600) == [meso[-1]]


def test_spacing_after_a_gap():
    s = [scan(NOW + timedelta(minutes=m), "M1") for m in range(12)]
    got = spaced(s, (NOW - timedelta(minutes=4)).timestamp())
    assert len(got) == 3
