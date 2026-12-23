"""Replays past blizzards and compares the forecast chance of visibility under 1/2 mile with what airports reported.
    python verify_cases.py            (about 1 GB of downloads the first time)
Only the weather half is checked: airports are open ground, so road sheltering and drift depth are not tested here."""
import logging
from datetime import datetime, timedelta
from pathlib import Path

from driftmap import hrrr, model, verify

CASES = [("Feb 12, 2020, North Dakota ground blizzard", "2020021212", 18),
         ("Jan 14-15, 2021, Iowa and Minnesota blizzard", "2021011412", 36),
         ("Dec 22-23, 2022, Plains and Midwest Arctic blizzard", "2022122212", 36)]
STATES = ["ND", "SD", "NE", "MN", "IA", "KS"]
SIX_STATES = (-104.1, 36.9, -89.4, 49.5)
WORK = Path(__file__).resolve().parent / "work"

if __name__ == "__main__":
    logging.basicConfig(level="WARNING")
    win = hrrr.Window.around(*SIX_STATES)
    for name, cyc, hours in CASES:
        cycle = datetime.strptime(cyc, "%Y%m%d%H")
        w = model.load_weather(cycle, hours, 48, win, WORK / "hrrr")
        obs = verify.observations(STATES, w.times[0], w.times[-1], WORK)
        for label, box in (("six states", SIX_STATES), ("Iowa box", (-97.6, 40.0, -91.6, 44.2))):
            part = {t: [o for o in v if box[0] < o[0] < box[2] and box[1] < o[1] < box[3]] for t, v in obs.items()}
            p, vis, *_ = verify.pairs(w, part)
            s = verify.scores(p, vis)
            print(f"\n{name} [{label}], HRRR {cycle:%HZ}, hours 1-{hours}: {s['n']} readings, {s['observed']} at 1/2 mile or less")
            if s["observed"] < 20:
                print("  too few to score")
                continue
            print(f"  at 25 %: caught {s['pod']:.0%}, false alarms {s['far']:.0%}; Brier skill {s['brier_skill']:+.2f}; "
                  f"average chance {s['mean_chance']:.1%}, happened {s['observed_rate']:.1%}")
            for lo, hi, n, mean, real in verify.reliability(p, vis):
                print(f"  {lo:4.0%}-{hi:4.0%}: {n:5d} forecasts, happened {real:.0%}")
