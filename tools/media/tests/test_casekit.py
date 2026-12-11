import json
import os
from argparse import Namespace
from datetime import datetime, timezone

import pytest

from chasemedia import casekit
from chasemedia.chase import Point, parse_time

S3 = """<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"><Name>b</Name><IsTruncated>false</IsTruncated>
<Contents><Key>2024/05/21/KOAX/KOAX20240521_170001_V06</Key><Size>100</Size></Contents>
<Contents><Key>2024/05/21/KOAX/KOAX20240521_175840_V06</Key><Size>110</Size></Contents>
<Contents><Key>2024/05/21/KOAX/KOAX20240521_180421_V06</Key><Size>120</Size></Contents>
<Contents><Key>2024/05/21/KOAX/KOAX20240521_180421_V06_MDM</Key><Size>5</Size></Contents>
<Contents><Key>2024/05/21/KOAX/KOAX20240521_190000_V06</Key><Size>130</Size></Contents>
</ListBucketResult>"""

SPC = """Time,F_Scale,Location,County,State,Lat,Lon,Comments
1744,UNK,2 E Ithaca,Saunders,NE,41.16,-96.51,Tornado (OAX)
Time,Speed,Location,County,State,Lat,Lon,Comments
1740,65,1 NNW Fremont,Dodge,NE,41.45,-96.50,(OAX)
0130,UNK,Far Away,Somewhere,KS,38.0,-99.0,(DDC)
Time,Size,Location,County,State,Lat,Lon,Comments
1815,175,Bennington,Douglas,NE,41.37,-96.16,(OAX)
"""

LSR = {"type": "FeatureCollection", "features": [
    {"type": "Feature", "properties": {"valid": "2024-05-21T17:29:00Z", "typetext": "HAIL", "magf": 1.75, "unit": "Inch",
                                       "city": "Inglewood", "county": "Saunders", "state": "NE", "source": "NWS Employee",
                                       "wfo": "OAX", "remark": ""},
     "geometry": {"type": "Point", "coordinates": [-96.51, 41.40]}},
    {"type": "Feature", "properties": {"valid": "2024-05-21T18:00:00Z", "typetext": "TSTM WND DMG"},
     "geometry": {"type": "Point", "coordinates": [-90.0, 35.0]}},
]}

RAOB = {"profiles": [{"station": "KOAX", "valid": "2024-05-22T00:00:00Z", "profile": [
    {"pres": p, "hght": h, "tmpc": t, "dwpc": d, "drct": 180, "sknt": 20}
    for p, h, t, d in ((962, 352, 27, 20), (925, 700, 24, 18), (850, 1450, 18, 12), (700, 3100, 6, -2), (500, 5800, -10, -25))]}]}

ASOS = {"features": [{"id": "OMA", "properties": {"sname": "Omaha"}, "geometry": {"coordinates": [-95.89, 41.31]}},
                     {"id": "1BW", "properties": {}, "geometry": {"coordinates": [-104, 41.5]}}]}


class FakeFetcher:
    def __init__(self):
        self.urls = []

    def text(self, url, timeout=60):
        self.urls.append(url)
        if "s3.amazonaws.com/?list-type=2" in url:
            return S3 if "KOAX" in url and "2024/05/21" in url else S3.replace("<Contents>", "<X>").replace("</Contents>", "</X>")
        if "raob.py" in url:
            return json.dumps(RAOB) if "station=KOAX" in url and "202405220000" in url else json.dumps({"profiles": []})
        if "network.py" in url:
            return json.dumps(ASOS) if "NE_ASOS" in url else json.dumps({"features": []})
        if "bufkit" in url:
            model = url.rstrip("/").rsplit("/", 1)[-1]
            return f'<a href="{model}_koma.buf">x</a> <a href="{model}_oax.buf">y</a> <a href="{model}_kict.buf">z</a>'
        if "rpts_filtered" in url:
            return SPC if "240521" in url else None
        if "lsr.php" in url:
            return json.dumps(LSR)
        return None

    def download(self, url, dest, size=None):
        self.urls.append(url)
        dest.write_bytes(b"x" * (size or 10))
        return True


def _case():
    pts = [Point(parse_time("2024-05-21T17:00:00Z"), 41.30, -96.40), Point(parse_time("2024-05-21T18:30:00Z"), 41.35, -96.30)]
    return casekit.Case(parse_time("2024-05-21T17:30:00Z"), parse_time("2024-05-21T18:30:00Z"), pts, [])


def test_nearest_radars(settings):
    case = _case()
    radars = casekit.nearest_sites(case.points, casekit.load_sites("nexrad_sites.csv"), 230, 2)
    assert [r.id for r in radars] == ["KOAX", "KUEX"]


def test_radar_listing_filters_by_time():
    files = casekit.list_radar(FakeFetcher(), "bucket", "KOAX", parse_time("2024-05-21T18:00:00Z"), parse_time("2024-05-21T18:30:00Z"))
    # The volume just before the window, then the ones inside it; no _MDM files.
    assert [f.name for f in files] == ["KOAX20240521_175840_V06", "KOAX20240521_180421_V06"]


def test_convective_days():
    days = casekit.convective_days(parse_time("2024-05-21T17:00:00Z"), parse_time("2024-05-22T03:00:00Z"))
    assert [d.strftime("%y%m%d") for d in days] == ["240521"]
    days = casekit.convective_days(parse_time("2024-05-21T17:00:00Z"), parse_time("2024-05-22T13:00:00Z"))
    assert len(days) == 2


def test_spc_csv_sections():
    rows = casekit.parse_spc_csv(SPC, datetime(2024, 5, 21, 12, tzinfo=timezone.utc))
    assert [r["type"] for r in rows] == ["tornado", "wind", "wind", "hail"]
    assert rows[2]["time_utc"] == "2024-05-22 01:30Z"  # after midnight UTC belongs to the next date


def test_build_case_folder(tmp_path, settings):
    fake = FakeFetcher()
    settings["casekit"]["sounding_sites"] = 2
    folder = casekit.build(_case(), settings, tmp_path, fetch=fake)
    assert folder.name == "2024-05-21_KOAX-KUEX"
    assert sorted(p.name for p in (folder / "radar" / "KOAX").iterdir()) == ["KOAX20240521_170001_V06", "KOAX20240521_175840_V06", "KOAX20240521_180421_V06"]
    obs = sorted(p.name for p in (folder / "soundings" / "observed").iterdir())  # only KOAX 00Z exists in the fake
    assert obs == ["KOAX_2024-05-22_00Z.csv", "KOAX_2024-05-22_00Z.txt"]
    sharppy = (folder / "soundings" / "observed" / "KOAX_2024-05-22_00Z.txt").read_text()
    assert sharppy.startswith("%TITLE%") and "%RAW%" in sharppy and sharppy.rstrip().endswith("%END%")
    models = sorted(p.name for p in (folder / "soundings" / "model").iterdir())
    # Two sites wanted: Omaha airport (koma) and Valley (oax) are closest; Wichita is further.
    assert any("_koma.buf" in m for m in models) and any("_oax.buf" in m for m in models)
    assert not any("kict" in m for m in models)
    spc_near = (folder / "reports" / "spc_reports_near_track.csv").read_text(encoding="utf-8-sig").splitlines()
    assert len(spc_near) == 1 + 3  # tornado, Fremont wind, Bennington hail; not the Kansas report
    lsr_near = (folder / "reports" / "lsr_near_track.csv").read_text(encoding="utf-8-sig").splitlines()
    assert len(lsr_near) == 2 and "Inglewood" in lsr_near[1]
    meta = json.loads((folder / "case.json").read_text())
    assert meta["radar_files"]["KOAX"] == 3
    assert (folder / "README.txt").is_file()


def test_dry_run_writes_nothing(tmp_path, settings):
    folder = casekit.build(_case(), settings, tmp_path, fetch=FakeFetcher(), dry_run=True)
    assert not folder.exists()


def test_case_from_near(settings):
    args = Namespace(inputs=[], near="41.3,-96.4", date="2024-05-21", start="13:00", end="16:00", pad_hours=1.0)
    case = casekit.case_from_args(args, settings)
    assert case.start == parse_time("2024-05-21T17:00:00Z")
    assert case.end == parse_time("2024-05-21T22:00:00Z")


@pytest.mark.network
@pytest.mark.skipif(not os.environ.get("CHASEMEDIA_NETWORK_TESTS"), reason="set CHASEMEDIA_NETWORK_TESTS=1 to test the real sources")
def test_real_sources_dry_listing(settings):
    files = casekit.list_radar(casekit.Fetcher(), settings["casekit"]["nexrad_bucket"], "KOAX",
                               parse_time("2024-05-21T18:00:00Z"), parse_time("2024-05-21T18:12:00Z"))
    assert len(files) >= 2 and all(f.size > 1_000_000 for f in files)
