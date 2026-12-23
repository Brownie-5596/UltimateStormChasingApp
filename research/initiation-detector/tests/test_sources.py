import io
import json
from datetime import datetime, timezone

import h5py
import numpy as np
import pytest

from initdet import cases, geo, net, sources

UTC = timezone.utc


def test_times_come_from_the_right_part_of_the_name():
    t = net.goes_times("ABI-L2-MCMIPC/2023/200/20/OR_ABI-L2-MCMIPC-M6_G16_s20232002001179_e20232002003564_c20232002004063.nc")
    assert t["s"] == datetime(2023, 7, 19, 20, 1, 17, 900000, tzinfo=UTC)
    assert t["e"] == datetime(2023, 7, 19, 20, 3, 56, 400000, tzinfo=UTC)
    assert t["c"] == datetime(2023, 7, 19, 20, 4, 6, 300000, tzinfo=UTC)
    assert net.mrms_time("x/MRMS_Reflectivity_-10C_00.50_20230719-000039.grib2.gz") == datetime(2023, 7, 19, 0, 0, 39, tzinfo=UTC)


def test_goes_east_changed_satellites():
    assert sources.goes_bucket(datetime(2025, 4, 7, 15, 0, tzinfo=UTC)) == "noaa-goes16"
    assert sources.goes_bucket(datetime(2025, 4, 7, 16, 0, tzinfo=UTC)) == "noaa-goes19"


def fake_abi(x_first: int, y_first: int, nx=400, ny=300) -> bytes:
    """A small file laid out like NOAA's. Every pixel's C13 holds its own column number, so shifts show up."""
    buf = io.BytesIO()
    with h5py.File(buf, "w") as f:
        for name, first, sign, n in (("x", x_first, 1, nx), ("y", y_first, -1, ny)):
            d = f.create_dataset(name, data=np.arange(n, dtype="int16"))
            d.attrs["scale_factor"] = np.array([sign * geo.PIXEL])
            d.attrs["add_offset"] = np.array([(first + 0.5) * geo.PIXEL])
        f.create_dataset("goes_imager_projection", data=0).attrs["longitude_of_projection_origin"] = np.array([-75.0])
        for b in sources.BANDS:
            v = np.tile(np.arange(nx, dtype="int16"), (ny, 1))
            v[0, 0] = -1
            d = f.create_dataset("CMI_" + b, data=v, chunks=(100, 100), compression="gzip")
            d.attrs["scale_factor"], d.attrs["add_offset"] = np.array([0.5]), np.array([100.0])
            d.attrs["_FillValue"], d.attrs["_Unsigned"] = np.array([-1], "int16"), b"true"
    return buf.getvalue()


def serve(monkeypatch, data: bytes):
    asked = []

    def get(url, params=None, byte_range=None, tries=4):
        asked.append(byte_range)
        return data[byte_range[0]:byte_range[1] + 1]
    monkeypatch.setattr(net, "get", get)
    return asked


NAME = "OR_ABI-L2-MCMIPC-M6_G16_s20232002001179_e20232002003564_c20232002004063.nc"


def test_reads_the_right_pixels(monkeypatch):
    box = sources.Box(47.92, -97.03)
    data = fake_abi(box.i0 - 30, box.j1 + 19)
    serve(monkeypatch, data)
    r = sources.read_abi("b", NAME, len(data), box)
    assert r["bands"]["C13"].shape == (len(box.y), len(box.x))
    assert r["bands"]["C13"][5, 0] == pytest.approx(100 + 0.5 * 30)
    assert r["bands"]["C13"][5, 7] == pytest.approx(100 + 0.5 * 37)


def test_a_sector_that_misses_the_box_is_refused(monkeypatch):
    box = sources.Box(47.92, -97.03)
    data = fake_abi(box.i0 + 50, box.j1 + 19)
    serve(monkeypatch, data)
    with pytest.raises(sources.NotCovered):
        sources.read_abi("b", NAME, len(data), box)


def test_range_file_reads_like_a_normal_file(monkeypatch):
    data = bytes(range(256)) * 40
    asked = serve(monkeypatch, data)
    f = net.RangeFile("u", len(data), block=1000, head=1500)
    f.seek(3990)
    assert f.read(30) == data[3990:4020]
    f.seek(-5, 2)
    assert f.read() == data[-5:]
    assert asked[0] == (0, 1999)
    assert sum(b - a + 1 for a, b in asked) < len(data)


def test_thinning_keeps_about_every_four_minutes():
    keys = [f"MRMS_X_20230719-00{m:02d}39.grib2.gz" for m in range(0, 20, 2)]
    assert [k[-13:-11] for k in sources.thin(keys, 4)] == ["00", "04", "08", "12", "16"]


def outlook(day, level, issued="06:00"):
    from datetime import date, timedelta
    end = date.fromisoformat(day) + timedelta(days=1)
    return {"utc_expire": f"{end}T12:00:00Z", "utc_product_issue": f"{day}T{issued}:00Z", "threshold": level}


def test_outlook_groups():
    g, late = cases.outlook_groups([outlook("2024-06-01", "MRGL"), outlook("2024-06-02", "MRGL"),
                                    outlook("2024-06-02", "ENH"), outlook("2024-06-03", "SLGT", "20:00")])
    assert g == {"2024-06-01": "B", "2024-06-02": "A", "2024-06-03": "A"}
    assert late == {"2024-06-03"}


def test_the_saved_days_follow_the_plan():
    saved = json.loads(cases.CASES.read_text())["cases"]
    for name, years, wanted in cases.PLAN:
        mine = [c for c in saved if c["set"] == name]
        assert len(mine) == sum(wanted.values())
        assert all(int(c["day"][:4]) in years for c in mine)
    assert not {c["day"] for c in saved if c["set"] == "tune"} & {c["day"] for c in saved if c["set"] != "tune"}


def test_drawing_is_repeatable_and_spaced():
    groups = {t: {f"{y}-06-{d:02d}": "A" for y in (2023, 2024, 2025, 2026) for d in range(1, 30)} for t in cases.TOWNS}
    groups = {t: {**g, **{f"{y}-07-{d:02d}": "B" for y in (2023, 2024, 2025, 2026) for d in range(1, 30)}}
              for t, g in groups.items()}
    late = {t: set() for t in cases.TOWNS}
    a, b = cases.draw(groups, late), cases.draw(groups, late)
    assert a == b and len(a) == 23
    c = cases.draw(groups, late, {(a[0]["set"], a[0]["day"], a[0]["town"])})
    assert (a[0]["day"], a[0]["town"]) not in {(x["day"], x["town"]) for x in c if x["set"] == a[0]["set"]}
