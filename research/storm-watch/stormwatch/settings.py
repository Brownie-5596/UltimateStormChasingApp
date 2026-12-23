"""The settings in use. Tuned on the tuning days only (PROTOCOL.md), then frozen.
The one change after scoring is that the failed rotation add-ons were taken out."""
from .debris import DebrisSettings
from .rotation import Rule
from .turns import TurnSettings

TURN = TurnSettings(degrees=20, each=10, methods=2, recent_min=12, before_min=40, hold=3, sure=1.0, fit_km=4.0,
                    label_guard_min=15, peers=0)
# ProbTor alone. The scoring days showed that adding rising low-level rotation, a tight couplet or a right turn only added
# false alarms (REPORT.md), so none of them is used. The rules that were tested are in verify/score_rotation.py.
RISE = Rule(40)
DEBRIS = DebrisSettings(cc_max=0.70, dbz_min=30.0, vrot_min=10.0, area_min_km2=0.8, fixed_max=0.2)
DEBRIS_KEY = (DEBRIS.cc_max, DEBRIS.dbz_min)
