"""The settings in use. Tuned on the tuning days only (PROTOCOL.md), then frozen."""
from .debris import DebrisSettings
from .rotation import Rule
from .turns import TurnSettings

TURN = TurnSettings()
RISE = Rule()
DEBRIS = DebrisSettings()
