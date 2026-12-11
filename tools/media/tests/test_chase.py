from datetime import datetime, timezone

import pytest

from chasemedia.chase import distance_km, parse_offset, parse_time, read_export

GPX = """<?xml version="1.0"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <wpt lat="41.30" lon="-96.10"><time>2025-05-20T23:10:00Z</time><name>Mark 1</name><type>tornado</type></wpt>
  <trk><trkseg>
    <trkpt lat="41.00" lon="-96.00"><ele>330</ele><time>2025-05-20T23:00:00Z</time></trkpt>
    <trkpt lat="41.10" lon="-96.20"><ele>340</ele><time>2025-05-20T23:10:00Z</time></trkpt>
    <trkpt lat="41.20" lon="-96.40"><time>2025-05-20T23:20:00Z</time></trkpt>
    <trkpt lat="41.60" lon="-96.40"><time>2025-05-21T01:00:00Z</time></trkpt>
  </trkseg></trk>
</gpx>"""


@pytest.mark.parametrize("text,expected", [
    ("2025-05-20T23:00:00Z", datetime(2025, 5, 20, 23, tzinfo=timezone.utc)),
    ("2025-05-20T18:00:00-0500", datetime(2025, 5, 20, 23, tzinfo=timezone.utc)),
    ("2025:05:20 18:00:00", datetime(2025, 5, 20, 23, tzinfo=timezone.utc)),  # local (Chicago, CDT)
    ("2025:05:20 18:00:00.45-05:00", datetime(2025, 5, 20, 23, 0, 0, 450000, tzinfo=timezone.utc)),
    ("1747782000", datetime(2025, 5, 20, 23, tzinfo=timezone.utc)),
    ("1747782000000", datetime(2025, 5, 20, 23, tzinfo=timezone.utc)),
])
def test_parse_time(text, expected):
    assert parse_time(text, "America/Chicago") == expected


def test_parse_offset():
    assert parse_offset("90") == 90
    assert parse_offset("-30.5") == -30.5
    assert parse_offset("+0:01:30") == 90
    assert parse_offset("-1:02") == -62


def test_gpx_track_and_interpolation(tmp_path):
    f = tmp_path / "chase.gpx"
    f.write_text(GPX)
    ex = read_export(f)
    assert len(ex.track) == 4 and len(ex.marks) == 1
    assert ex.marks[0].label == "tornado"
    p, how = ex.track.position(parse_time("2025-05-20T23:05:00Z"))
    assert how == "interpolated"
    assert abs(p.lat - 41.05) < 1e-9 and abs(p.lon + 96.10) < 1e-9 and abs(p.ele - 335) < 1e-9
    # Just outside the track: nearest point within 5 minutes, nothing beyond.
    p, how = ex.track.position(parse_time("2025-05-20T22:57:00Z"))
    assert how == "nearest" and p.lat == 41.0
    p, how = ex.track.position(parse_time("2025-05-20T22:30:00Z"))
    assert p is None and "before" in how
    # Inside a 100 minute gap: refused with the default 30 minute limit.
    p, how = ex.track.position(parse_time("2025-05-21T00:10:00Z"))
    assert p is None and "gap" in how


def test_json_and_csv_exports(tmp_path):
    (tmp_path / "marks.csv").write_text("Timestamp,Latitude,Longitude,Label,Notes\n2025-05-20 18:10:00,41.3,-96.1,hail,quarters\n")
    (tmp_path / "chase.json").write_text(
        '{"marks": [{"t": "2025-05-20T23:20:00Z", "lat": 41, "lng": -96}],'
        ' "track": [{"time": "2025-05-20T23:00:00Z", "lat": 41, "lon": -96}, {"time": "2025-05-20T23:30:00Z", "lat": 41.5, "lon": -96}]}')
    ex = read_export(tmp_path, "America/Chicago")
    assert len(ex.marks) == 2 and len(ex.track) == 2
    assert ex.marks[0].time == parse_time("2025-05-20T23:10:00Z")
    assert ex.marks[0].note == "quarters"


def test_distance():
    # Grand Forks to Omaha is roughly 590 km.
    assert 560 < distance_km(47.92, -97.03, 41.26, -95.94) < 760
