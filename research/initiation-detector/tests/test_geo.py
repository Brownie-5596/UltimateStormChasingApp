import math
from datetime import datetime, timezone

import numpy as np
import pytest

from initdet import geo


def test_navigation_matches_the_goes_users_guide_example():
    # GOES-R Product User's Guide vol. 3, 5.1.2.8: x -0.024052, y 0.095340, satellite at -75 -> 33.846162, -84.690932.
    lon, lat = geo.lonlat_from_scan(-0.024052, 0.095340, -75.0)
    assert lat == pytest.approx(33.846162, abs=1e-3)
    assert lon == pytest.approx(-84.690932, abs=1e-3)


@pytest.mark.parametrize("h", [0.0, 5.0, 12.0])
def test_there_and_back(h):
    x, y = geo.scan_from_lonlat(-97.0, 48.0, -75.0, h)
    lon, lat = geo.lonlat_from_scan(x, y, -75.0, h)
    assert (lon, lat) == (pytest.approx(-97.0, abs=1e-4), pytest.approx(48.0, abs=1e-3))


def test_parallax_size_and_direction():
    """A 12 km top over ND looks about 20 km too far north and west (away from the point under the satellite)."""
    x, y = geo.scan_from_lonlat(-97.0, 48.0, -75.0, 12.0)
    lon, lat = geo.lonlat_from_scan(x, y, -75.0, 0.0)
    e, n = geo.to_km(lat, lon, 48.0, -97.0)
    assert 17 < math.hypot(e, n) < 23
    assert n > 0 and e < 0


def test_km_round_trip_and_distance():
    lat, lon = geo.from_km(120.0, -80.0, 41.26, -95.94)
    e, n = geo.to_km(lat, lon, 41.26, -95.94)
    assert (float(e), float(n)) == (pytest.approx(120, abs=1e-6), pytest.approx(-80, abs=1e-6))
    assert geo.miles_and_direction(41.0, -97.0, 41.0, -96.0)[1] == "W"
    assert geo.miles_and_direction(42.0, -96.0, 41.0, -96.0)[0] == pytest.approx(69.1, abs=0.3)


def test_sun_height():
    noon = geo.cos_sun(41.26, -95.94, datetime(2024, 6, 20, 18, 25, tzinfo=timezone.utc))
    assert noon == pytest.approx(math.cos(math.radians(41.26 - 23.44)), abs=0.01)
    assert geo.cos_sun(41.26, -95.94, datetime(2024, 6, 21, 6, 0, tzinfo=timezone.utc)) < -0.3
    # Omaha sunset on June 20 is 8:59 PM Central (01:59 UTC).
    assert abs(geo.cos_sun(41.26, -95.94, datetime(2024, 6, 21, 1, 59, tzinfo=timezone.utc))) < 0.03


def test_arrays_work():
    lat, lon = geo.from_km(np.array([0.0, 10.0]), np.array([0.0, 0.0]), 41.0, -96.0)
    assert lat.shape == (2,)
