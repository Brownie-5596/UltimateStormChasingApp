"""How much loose snow is lying around, how old it is, and whether it has crusted over, hour by hour.

Nobody publishes snow age (see docs/research/17-drift-map.md), so it is worked out from HRRR: past hours come from each
hour's one-hour forecast, future hours from the chosen cycle.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

M_TO_IN = 39.3701
MIN_NEW_IN = 0.02          # inches in an hour that count as snowfall (resets the age)
MELT_K = 273.15
CRUST_DEGREE_HOURS = 1.0   # above-freezing warmth (deg C x hours) that turns loose snow into crust
RAIN_MM_H = 0.1            # rain or freezing rain that glazes the surface
DENSE_KG_M3 = 250.0        # older snow denser than this is taken as wind-packed or refrozen
SETTLE = 0.99              # loose snow left after each hour of settling


@dataclass
class Snowpack:
    loose_in: np.ndarray     # loose, blowable snow (inches)
    age_h: np.ndarray        # hours since it last snowed on it
    crusted_in: np.ndarray   # snow under a crust (inches)
    warmth: np.ndarray       # deg C hours above freezing since the last snowfall

    @classmethod
    def start(cls, snod_m, swe_mm):
        """Snow already down when the history begins. Loose only if the model says it is light."""
        depth = np.nan_to_num(snod_m) * M_TO_IN
        with np.errstate(divide="ignore", invalid="ignore"):
            density = np.where(snod_m > 0.005, swe_mm / snod_m, 0.0)
        loose = (density > 0) & (density < DENSE_KG_M3)
        z = np.zeros(depth.shape)
        return cls(np.where(loose, depth, 0.0), z + 72.0, np.where(loose, 0.0, depth), z.copy())

    def step(self, snow_in, t2_k, snod_m, rain_mm_h):
        """Advance one hour."""
        snow_in = np.nan_to_num(snow_in)
        new = snow_in >= MIN_NEW_IN
        self.age_h = np.where(new, 0.0, self.age_h + 1.0)
        # Snow landing on a crust starts a new loose layer; warmth counts from the last snowfall on cold ground.
        self.warmth = np.where(new & (t2_k <= MELT_K), 0.0, self.warmth) + np.maximum(t2_k - MELT_K, 0.0)
        self.loose_in = self.loose_in * SETTLE + snow_in
        crusts = (self.warmth >= CRUST_DEGREE_HOURS) | (rain_mm_h >= RAIN_MM_H)
        self.crusted_in = self.crusted_in + np.where(crusts, self.loose_in, 0.0)
        self.loose_in = np.where(crusts, 0.0, self.loose_in)
        # Never more snow than the model has on the ground.
        depth = np.nan_to_num(snod_m) * M_TO_IN
        self.loose_in = np.minimum(self.loose_in, depth)
        self.crusted_in = np.minimum(self.crusted_in, np.maximum(depth - self.loose_in, 0.0))
