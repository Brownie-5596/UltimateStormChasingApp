"""Turns blowing-snow odds, wind, fetch and road direction into a 0-4 risk for each piece of road."""
from __future__ import annotations

import numpy as np

T_FETCH_M = 3000.0          # Tabler's maximum transport distance
DRIFT_PRONE_FETCH_M = 300.0  # about 1,000 ft, MnDOT's rule for a drift-prone road
KNOTS = 1.943844

VIS_LEVELS = (0.10, 0.25, 0.50, 0.80)     # 25/50/80 % follow NWS Aberdeen's headline guide
LOAD_LEVELS = (100.0, 300.0, 1000.0, 3000.0)  # kg of blown snow reaching each metre of road (our own steps)
NAMES = ("Little or none", "Low", "Moderate", "High", "Very high")


def fetch_factor(fetch_m):
    """Share of the possible transport that has built up after this much open ground (Tabler 2003, Eq. 3.9)."""
    return 1.0 - 0.14 ** (np.asarray(fetch_m, float) / T_FETCH_M)


def exposure(fetch_m):
    """0-1 weight on whiteout odds. Low-level blowing snow fills in faster than total transport does, so this rises to
    63 % at 1,000 ft and 96 % at 1 km (our assumption, see README)."""
    return 1.0 - np.exp(-np.asarray(fetch_m, float) / DRIFT_PRONE_FETCH_M)


def cross_wind(road_bearing_deg, wind_from_deg):
    """1 when the wind crosses the road squarely, 0 when it blows along it."""
    return np.abs(np.sin(np.radians(np.asarray(wind_from_deg, float) - np.asarray(road_bearing_deg, float))))


def threshold_wind(temp_k):
    """10 m wind (m/s) that starts moving loose dry snow (fit quoted from Li & Pomeroy 1997)."""
    c = np.clip(np.asarray(temp_k, float) - 273.15, -27.0, 0.0)
    return 9.43 + 0.18 * c + 0.0033 * c * c


def transport(wind_ms, temp_k, mobile):
    """Blown snow in the lowest 5 m, kg per metre of width per hour (Tabler: Q = U^3.8 / 233847 kg/m/s).
    `mobile` is 1 for loose snow, the crust-break chance for crusted snow, 0 with no snow."""
    w = np.asarray(wind_ms, float)
    return np.where(w >= threshold_wind(temp_k), w ** 3.8 / 233847.0 * 3600.0, 0.0) * mobile


def supply(swe_mm, fetch_m):
    """Most snow the upwind ground can give, kg per metre of road (Tabler: 0.5 T Swe (1 - 0.14^(F/T)))."""
    return 0.5 * T_FETCH_M * np.asarray(swe_mm, float) * fetch_factor(fetch_m)


def level(value, steps):
    """0-4 from four rising steps. Missing input stays missing (-1), never 0."""
    v = np.asarray(value, float)
    return np.where(np.isnan(v), -1, np.digitize(np.nan_to_num(v), steps))
