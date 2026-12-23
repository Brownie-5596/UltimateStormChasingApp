"""The settings in use. Tuned on the tuning days only (PROTOCOL.md), then frozen."""
from .debris import DebrisSettings
from .rotation import Rule
from .turns import TurnSettings

TURN = TurnSettings(degrees=20, each=10, methods=2, recent_min=12, before_min=40, hold=3, sure=1.0, fit_km=4.0,
                    label_guard_min=15, peers=0)
RISE = Rule(60, 10, "shear", 1.0)   # ProbTor 60% alone, or 10% with M R M S low-level rotation rising by 0.001 per second
DEBRIS = DebrisSettings(cc_max=0.70, dbz_min=30.0, vrot_min=10.0, area_min_km2=0.8, fixed_max=0.2)
DEBRIS_KEY = (DEBRIS.cc_max, DEBRIS.dbz_min)
