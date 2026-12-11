import io
import json

import pytest

from conftest import FIXTURES
from stormengine.sources.base import Area
from stormengine.sources.glm_lightning import file_start
from stormengine.sources.nws_alerts import NWSAlertsSource, parse_alerts
from stormengine.warnings import WarningIndex


def _alerts(gaz):
    data = json.loads((FIXTURES / "nws_alerts.json").read_text())

    def cent(f):
        c = gaz.county_by_fips(f)
        return (c.lat, c.lon) if c else None
    return parse_alerts(data, cent)


def test_parse_alerts(gaz):
    alerts = _alerts(gaz)
    assert [a.event for a in alerts][:2] == ["Blizzard Warning", "Tornado Warning"]
    assert alerts[0].fips == {"38035", "27119"} and len(alerts[0].centroids) == 2
    assert alerts[1].polygons and alerts[1].distance_miles(41.26, -96.05) == 0
    assert alerts[1].distance_miles(41.26, -97.2) > 30


def test_warnings_wake_watchers_in_their_area(gaz):
    idx = WarningIndex()
    idx.update(_alerts(gaz), {"Tornado Warning", "Blizzard Warning"})
    om = gaz.town("Omaha, NE")
    assert idx.covers(Area(center=(om.lat, om.lon), radius_miles=30))
    assert idx.covers(Area(county_fips={"38035"}))
    assert not idx.covers(Area(center=(44.37, -100.35), radius_miles=30))  # Pierre, SD


def test_winter_ping_rules(gaz):
    class Fake:
        pass
    src = NWSAlertsSource.__new__(NWSAlertsSource)
    src.winter_events = {"Blizzard Warning", "Snow Squall Warning"}
    src.winter_text_events = {"Winter Weather Advisory", "Special Weather Statement"}
    src.winter_words = ["ground blizzard", "blowing snow"]
    alerts = {a.id: a for a in _alerts(gaz)}
    assert src.is_winter_ping(alerts["urn:oid:1"])
    assert not src.is_winter_ping(alerts["urn:oid:2"])
    assert not src.is_winter_ping(alerts["urn:oid:3"])   # plain advisory, no ground blizzard wording
    assert src.is_winter_ping(alerts["urn:oid:4"])       # statement mentioning a ground blizzard


def test_glm_file_time():
    t = file_start("GLM-L2-LCFA/2026/345/20/OR_GLM-L2-LCFA_G19_s20263452000200_e20263452000400_c2026.nc")
    assert t.isoformat() == "2026-12-11T20:00:20+00:00"


def test_glm_reader():
    h5py = pytest.importorskip("h5py")
    from stormengine.sources.glm_lightning import read_flashes
    buf = io.BytesIO()
    with h5py.File(buf, "w") as f:
        f["flash_lat"] = [41.3, 47.9]
        f["flash_lon"] = [-96.1, -97.6]
    pts = read_flashes(buf.getvalue())
    assert [(round(a, 1), round(b, 1)) for a, b in pts] == [(41.3, -96.1), (47.9, -97.6)]
