"""Radar wind and roads on made-up data."""
import io
import zipfile
from datetime import datetime, timezone

import numpy as np
import pytest
import shapefile

from damagefinder import roads, velocity
from damagefinder.area import Flat


def sweep(vfun, nyq=26.0, elev=0.5):
    """A radar at 41.32, -96.37; vfun(x east km, y north km) gives the wind toward or away from it."""
    az = np.arange(0.25, 360, 0.5)
    r = 2.125 + 0.25 * np.arange(500)
    a = np.radians(az)[:, None]
    v = vfun(r * np.sin(a), r * np.cos(a)).astype(np.float32)
    v = (v + nyq) % (2 * nyq) - nyq
    return velocity.Sweep(datetime(2023, 5, 12, tzinfo=timezone.utc), 41.32, -96.37, elev, az, v, 2.125, 0.25, nyq)


def couplet(speed, x0=0.0, y0=40.0, core=0.8):
    """Counterclockwise vortex straight north of the radar: inbound on the left (west), outbound on the right."""
    def f(x, y):
        d = np.hypot(x - x0, y - y0)
        s = np.where(d < core, d / core, core / np.maximum(d, .01))
        return speed * s * (x - x0) / np.maximum(d, .01)
    return f


def at(x, y):
    lon, lat = Flat(41.32, -96.37).lonlat(x, y)
    return float(lat), float(lon)


@pytest.mark.parametrize("speed", [15, 24])
def test_couplet_strength_and_direction(speed):
    m = velocity.measure(sweep(couplet(speed)), *at(0, 40))
    assert m["vrot"] == pytest.approx(speed, rel=.3)
    assert m["range_km"] == pytest.approx(40, abs=.3) and 0.3 < m["beam_km"] < 0.6
    back = velocity.measure(sweep(lambda x, y: -couplet(speed)(x, y)), *at(0, 40))
    assert back["vrot"] < speed / 2  # clockwise spin is not counted


def test_folded_wind_is_unfolded():
    m = velocity.measure(sweep(lambda x, y: np.where(np.hypot(x, y - 40) < 2.5, 34.0, 20.0)), *at(0, 40))
    assert m["top"] == pytest.approx(34, abs=1)


def test_steady_wind_has_no_rotation_and_no_data_gives_nothing():
    assert velocity.measure(sweep(lambda x, y: 0 * x + 15), *at(0, 40))["vrot"] < 1
    assert velocity.measure(sweep(lambda x, y: 0 * x + np.nan), *at(0, 40)) is None
    assert velocity.measure(sweep(lambda x, y: 0 * x), *at(0, 200)) is None


def test_beam_height():
    assert velocity.beam_height_km(100, 0.5) == pytest.approx(1.46, abs=.02)


def _zip(kind, fields, rows):
    b = {k: io.BytesIO() for k in ("shp", "shx", "dbf")}
    w = shapefile.Writer(**b, shapeType=kind)
    for f in fields:
        w.field(f, "C", 60)
    for geom, rec in rows:
        (w.poly if kind == shapefile.POLYGON else w.line)([geom])
        w.record(*rec)
    w.close()
    z = io.BytesIO()
    with zipfile.ZipFile(z, "w") as f:
        for k, v in b.items():
            f.writestr("x." + k, v.getvalue())
    return z.getvalue()


def test_nearest_public_road(monkeypatch):
    county = _zip(shapefile.POLYGON, ["GEOID"], [([[-97, 41], [-97, 42], [-96, 42], [-96, 41], [-97, 41]], ["31053"])])
    lines = _zip(shapefile.POLYLINE, ["FULLNAME", "MTFCC"], [
        ([[-97, 41.501], [-96, 41.501]], ["Farm Ln", "S1740"]),          # private: never used
        ([[-97, 41.505], [-96, 41.505]], ["I- 80", "S1100"]),            # freeway: only when nothing else is near
        ([[-97, 41.510], [-96, 41.510]], ["County Rd 5", "S1400"])])
    monkeypatch.setattr(roads.net, "get", lambda url, cache=None: county if "county" in url else lines)
    r = roads.Roads(None)
    got = r.nearest(41.5, -96.5, 3)
    assert got["name"] == "County Rd 5" and got["km"] == pytest.approx(1.11, abs=.01) and got["lat"] == pytest.approx(41.51)
    assert r.nearest(41.5, -96.5, 0.8)["kind"] == "freeway"
    assert r.nearest(41.7, -96.5, 3) is None
