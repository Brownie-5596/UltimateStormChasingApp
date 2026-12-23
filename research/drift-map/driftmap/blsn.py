"""Blowing-snow probability, ported from the NWS Aberdeen blowing snow tool.

Source: the `BlowingSnow()` and `CrustBreaker()` functions in the page source of https://www.weather.gov/abr/BLSN-Model
(a U.S. Government work), which implement Baggaley & Hanesiak 2005 (Wea. Forecasting 20:51-62). Only the 1/2 mile
visibility threshold is ported. `tests/blsn_reference.json` holds values produced by running NWS's own code; the tests
check this port against them.

Differences from the page, all on purpose:
  * no rounding down to whole percent at each step (results can differ from the page by about 2 points);
  * the depth reduction is a smooth line instead of 0.1 inch steps;
  * the page's "at least 1 %" for drifting without visibility loss is left out (transport is handled in risk.py).
"""
from __future__ import annotations

import numpy as np

IN_TO_CM = 2.54

# (A, B, C) for wind = A + B*T + C*T^2 (m/s, T in kelvin) at the 5 % and 95 % probability levels.
_SNOW_1KM = ((135.5781, -1.0567, 0.002178), (545.7681, -4.41531, 0.009132))
_SNOW_8KM = ((333.511324, -2.616279, 0.005218), (625.451921, -5.043698, 0.010354))
# No falling snow: upper edge of the snow-age bin in hours -> coefficients.
_AGE = (
    (3.0, (722.5678, -5.73729, 0.01153), (413.0132, -3.44011, 0.007376)),
    (6.0, (402.3755, -3.21806, 0.006583), (391.6439, -3.29534, 0.007136)),
    (12.0, (485.0122, -3.88134, 0.007915), (445.6496, -3.64166, 0.00766)),
    (24.0, (411.4914, -3.36769, 0.007039), (-48.261, 0.293256, -0.00016)),
    (np.inf, (466.1447, -3.85486, 0.008115), (627.8094, -5.13465, 0.010726)),
)
MAX_TEMP_K = (37.0 - 32) * 5 / 9 + 273.15  # 37 F: no blowing snow at or above this


def _poly(c, t):
    return c[0] + c[1] * t + c[2] * t * t


def _ramp(wind, w5, w95):
    """5 % at w5, 95 % at w95, 0 below w5 and 100 % above w95."""
    w95 = np.where(w95 <= w5, w5 + 1.0, w95)
    p = (wind - w5) / (w95 - w5) * 0.90 + 0.05
    return np.where(wind > w95, 1.0, np.where(wind < w5, 0.0, p))


def prob_with_falling_snow(temp_k, wind_ms, rate_in_hr, depth_in):
    """P(visibility < 1/2 mile) while snow is falling."""
    t, w, r, d = np.broadcast_arrays(*(np.asarray(x, float) for x in (temp_k, wind_ms, rate_in_hr, depth_in)))
    cm = np.maximum(r * IN_TO_CM, 1e-5)
    vis_snow = np.clip((-1.6 / 1.35) * np.log(cm / 2.55), 0.8, 8.0)   # km, from falling snow alone
    with np.errstate(divide="ignore"):
        vis_blow = np.where(vis_snow <= 0.8, 8.0, 1.0 / np.maximum(1 / 0.8 - 1 / vis_snow, 1e-9))
    ratio = 1.0 - (8.0 - np.minimum(vis_blow, 8.0)) / 7.0
    w5 = ratio * _poly(_SNOW_8KM[0], t) + (1 - ratio) * _poly(_SNOW_1KM[0], t)
    w95 = ratio * _poly(_SNOW_8KM[1], t) + (1 - ratio) * _poly(_SNOW_1KM[1], t)
    p = _ramp(w, w5, w95)
    p = np.where(t >= MAX_TEMP_K, 0.0, p)

    # NWS adjustment for snowfall heavier than 0.5 in/hr.
    heavy = r > 0.5
    boosted = p + (1 - p) * np.clip(r / 0.5 - 1, None, 1.0)
    light = np.where(p <= 0.25, (boosted + 2 * p) / 3, (boosted + p) / 2)
    p = np.where(heavy & (w > 11.3), boosted, np.where(heavy & (p > 0), light, p))

    # Less than 2 inches of loose snow: scale down to 24 % (not when it's snowing hard).
    scale = np.where(r < 0.5, np.clip(0.24 + 0.38 * d, 0.24, 1.0), 1.0)
    return np.where(r > 0, np.clip(p * scale, 0, 1), 0.0)


def prob_ground_blizzard(temp_k, wind_ms, age_h, depth_in):
    """P(visibility < 1/2 mile) from snow already on the ground, by hours since the last snowfall."""
    t, w, a, d = np.broadcast_arrays(*(np.asarray(x, float) for x in (temp_k, wind_ms, age_h, depth_in)))
    out = np.zeros(t.shape)
    prev = np.ones(t.shape)
    lo = -np.inf
    for hi, c5, c95 in _AGE:
        # NWS's integrity check: older snow never blows more easily than younger snow.
        prev = np.minimum(prev, _ramp(w, _poly(c5, t), _poly(c95, t)))
        out = np.where((a > lo) & (a <= hi), prev, out)
        lo = hi
    out = np.where(t >= MAX_TEMP_K, 0.0, out)
    scale = np.where(d < 1.0, 0.0, np.clip(0.24 + 0.76 * (d - 1.0), 0.24, 1.0))
    return out * scale


def prob_crust_break(wind_ms):
    """P(wind breaks a wet or icy crust), after Essery et al. 1999 (NWS Aberdeen's CrustBreaker)."""
    return 1.0 / (1.0 + np.exp(np.sqrt(np.pi) * (21.0 - np.asarray(wind_ms, float)) / 7.0))
