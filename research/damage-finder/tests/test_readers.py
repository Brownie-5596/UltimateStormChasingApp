"""File readers, with made-up files built here (no network)."""
import io
import struct
from datetime import datetime, timedelta, timezone

import numpy as np
import pytest
from PIL import Image

from damagefinder import grib, mrms, reports, storms

U = timezone.utc


def make_grib(vals, lat0=45.0, lon0=-98.0, step=0.01, ref=-999.0, dscale=1, t=(2023, 5, 13, 0, 30, 0)):
    """A tiny MRMS-style GRIB2 file: values = (ref + x) / 10**dscale, 16-bit PNG."""
    x = np.rint(np.asarray(vals) * 10 ** dscale - ref).astype(np.uint16)
    b = io.BytesIO()
    Image.fromarray(x).save(b, "PNG")
    nj, ni = x.shape

    def sec(n, body):
        return struct.pack(">IB", len(body) + 5, n) + body
    s1 = sec(1, b"\0" * 7 + struct.pack(">H5B", *t) + b"\0\0")
    g = bytearray(72 - 5)
    g[25:33] = struct.pack(">II", ni, nj)
    g[41:49] = struct.pack(">iI", round(lat0 * 1e6), round((lon0 + 360) * 1e6))
    g[58:66] = struct.pack(">II", round(step * 1e6), round(step * 1e6))
    s5 = struct.pack(">IH", x.size, 41) + struct.pack(">f", ref) + struct.pack(">HH", 0, dscale) + bytes([16, 0])
    body = s1 + sec(3, bytes(g)) + sec(4, b"\0" * 29) + sec(5, s5) + sec(6, b"\xff") + sec(7, b.getvalue())
    return b"GRIB\0\0\0\x02" + struct.pack(">Q", 16 + len(body) + 4) + body + b"7777"


def test_grib_values_place_and_time():
    v = np.arange(12, dtype=float).reshape(3, 4) / 10
    g = grib.decode(make_grib(v))
    assert np.allclose(g.values, v, atol=1e-5)
    assert (g.lat0, g.lon0, g.step) == (45.0, -98.0, 0.01)
    assert g.time == datetime(2023, 5, 13, 0, 30, tzinfo=U)
    assert [int(i) for i in g.cell(44.98, -97.97)] == [2, 3]
    c = grib.decode(make_grib(np.arange(100.).reshape(10, 10)), box=(-97.9601, 44.9299, -97.9399, 44.9501))
    r, k = c.cell(44.95, -97.96)  # the same place holds the same value after cutting
    assert c.values.shape[0] <= 5 and c.values[r, k] == pytest.approx(54)


def test_grib_refuses_what_it_does_not_know():
    with pytest.raises(ValueError):
        grib.decode(b"not a grib file at all")


def test_peak_keeps_strongest_and_its_half_hour(monkeypatch):
    s, e = datetime(2023, 5, 12, 22, tzinfo=U), datetime(2023, 5, 13, 0, tzinfo=U)
    files = {22.5: 5, 23.0: 12, 23.5: None, 24.0: -999}

    def fake(product, t, cache, box, **k):
        v = files[(t - datetime(2023, 5, 12, tzinfo=U)) / timedelta(hours=1)]
        return None if v is None else grib.Grid(np.full((2, 2), float(v), np.float32), 45, -98, 0.01, t)
    monkeypatch.setattr(mrms, "fetch", fake)
    p = mrms.peak("x", s, e, None, None)
    assert p.grid.values[0, 0] == 12
    assert p.time_at(0, 0) == datetime(2023, 5, 12, 22, 45, tzinfo=U)
    assert p.missing == [datetime(2023, 5, 12, 23, 30, tzinfo=U)]


def test_fetch_never_takes_a_file_from_the_future(monkeypatch):
    t = datetime(2023, 5, 13, 0, 30, tzinfo=U)
    monkeypatch.setattr(mrms, "list_day", lambda p, d, c: [(t + timedelta(minutes=2), "a_20230513-003200.grib2.gz")])
    assert mrms.fetch("x", t, None, (-98, 44, -97, 45)) is None


BULLETIN = """
{hour:03d} 
NWUS53 KOAX 13{hhmm}
LSROAX

PRELIMINARY LOCAL STORM REPORT
NATIONAL WEATHER SERVICE OMAHA/VALLEY NE
730 PM CDT FRI MAY 12 2023

..TIME...   ...EVENT...      ...CITY LOCATION...     ...LAT.LON...
..DATE...   ....MAG....      ..COUNTY LOCATION..ST.. ...SOURCE....
            ..REMARKS..

{rows}

&&

$$
"""


def row(time="0615 PM", event="TORNADO", city="4 E SCRIBNER", lat="41.67", lon="96.57", mag="", source="STORM CHASER", remark="FARMSTEAD DAMAGED."):
    return (f"{time}     {event:<16} {city:<23} {lat}N {lon}W\n05/12/2023  {mag:<16} {'DODGE':<18} NE   {source:<17}\n\n"
            f"            {remark}\n\n")


def read(rows, hhmm="0030", as_of=datetime(2023, 5, 13, 12, tzinfo=U)):
    s = datetime(2023, 5, 12, 12, tzinfo=U)
    return reports.parse(BULLETIN.format(hour=1, hhmm=hhmm, rows=rows), s, s + timedelta(days=1), as_of, s + timedelta(hours=12))


def test_report_time_is_turned_into_utc():
    got, skipped = read(row())
    r = got[0]
    assert (r.time, r.lat, r.lon, r.kind) == (datetime(2023, 5, 12, 23, 15, tzinfo=U), 41.67, -96.57, "tornado")
    assert r.issued == datetime(2023, 5, 13, 0, 30, tzinfo=U) and r.text == "FARMSTEAD DAMAGED."
    assert skipped == dict(survey=0, too_late=0, unread=0)


def test_midnight_and_noon():
    got, _ = read(row(time="1205 PM") + row(time="1210 AM").replace("05/12/2023", "05/13/2023"))
    assert [r.time.strftime("%d %H:%M") for r in got] == ["12 17:05", "13 05:10"]


def test_mixed_case_offices_are_read_too():
    text = row(event="Tstm Wnd Gst", mag="M60 Knots", city="1 S Augusta", source="Public", remark="Report.")
    got, skipped = read(text.replace("TORNADO", "Tornado"))
    assert got[0].kind == "gust" and got[0].size == pytest.approx(69, abs=.1) and skipped["unread"] == 0


def test_survey_results_never_reach_the_ranking():
    rows = "".join(row(city=f"{i} N TOWN", lat=f"41.{i}0", **k) for i, k in enumerate((
        dict(source="NWS STORM SURVEY"), dict(remark="NWS SURVEY FOUND A PATH."), dict(remark="RATED EF2."), dict(remark="AN EF-1 TORNADO."),
        dict(remark="BARN DESTROYED.")), 1))
    got, skipped = read(rows)
    assert [r.text for r in got] == ["BARN DESTROYED."] and skipped["survey"] == 4


def test_reports_sent_after_the_cutoff_are_left_out():
    got, skipped = read(row(), hhmm="0930", as_of=datetime(2023, 5, 13, 9, tzinfo=U))
    assert not got and skipped["too_late"] == 1


def test_same_report_sent_twice_counts_once_and_weak_gusts_do_not_count():
    got, _ = read(row() + row() + row(event="TSTM WND GST", mag="M50 MPH") + row(event="HAIL", mag="E1.75 INCH"))
    assert [(r.kind, r.size) for r in got] == [("tornado", 0.0), ("hail", 1.75)]


def test_unreadable_reports_are_counted():
    _, skipped = read("SOMETHING ODD   41.67N 96.57W\nno date line\n")
    assert skipped["unread"] == 1


def test_storm_objects():
    ring = [[-97, 41], [-96.8, 41], [-96.8, 41.2], [-97, 41]]
    d = dict(features=[dict(geometry=dict(type="Polygon", coordinates=[ring]), models=dict(probtor=dict(PROB="62"), probwind=dict(PROB="N/A")),
                            properties=dict(ID="7", MOTION_EAST="1.3", MOTION_SOUTH="-10.9")),
                       dict(geometry=dict(type="Polygon", coordinates=[[[x - 20, y] for x, y in ring]]), properties={})])
    got = storms.parse(d, datetime(2023, 5, 12, tzinfo=U), (-98, 40, -96, 42))
    assert len(got) == 1 and got[0].prob_tor == 62 and got[0].prob_wind == 0 and got[0].south == -10.9
