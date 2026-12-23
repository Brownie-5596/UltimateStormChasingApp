"""The run: HRRR history and forecast -> hourly driftability grid -> risk for every piece of road."""
from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np

from . import blsn, hrrr, risk
from .fetch import at_direction
from .snowpack import M_TO_IN, Snowpack

log = logging.getLogger("driftmap")
SNOW_FIELDS = ["t2", "asnow", "prate", "csnow", "snod", "swe"]
WIND_FIELDS = ["u", "v", "gust"]
MAX_MISSING_HISTORY = 6


@dataclass
class Weather:
    """Hourly grids, first axis = forecast hours 1..N of `cycle`."""
    cycle: datetime
    times: list            # valid times, UTC
    window: hrrr.Window
    wind: np.ndarray       # m/s
    wind_dir: np.ndarray   # degrees true, from
    gust: np.ndarray
    t2: np.ndarray
    snow_in: np.ndarray    # new snow in the hour
    loose_in: np.ndarray
    age_h: np.ndarray
    crusted_in: np.ndarray
    loose_swe: np.ndarray  # mm of water in the loose snow
    p_half: np.ndarray     # P(visibility < 1/2 mile) over open ground
    p_ground: np.ndarray   # the same from snow already down (no falling snow needed)
    mobile: np.ndarray     # 0-1, share of the ground snow the wind can move
    history_hours: int
    history_missing: int


def rain(f):
    """Rain or freezing rain, mm/h."""
    return np.where(np.nan_to_num(f["csnow"]) < 0.5, np.nan_to_num(f["prate"]) * 3600, 0.0)


def load_weather(cycle: datetime, hours: int, history: int, win: hrrr.Window, cache: Path) -> Weather:
    past = [cycle - timedelta(hours=k) for k in range(history, 0, -1)]
    pack, missing = None, 0
    for c in past:
        try:
            f = hrrr.load(c, 1, SNOW_FIELDS, win, cache)
        except (FileNotFoundError, LookupError) as e:
            log.warning("Past hour missing: %s", e)
            missing += 1
            continue
        if pack is None:
            pack = Snowpack.start(f["snod"], f["swe"])
            continue
        pack.step(f["asnow"] * M_TO_IN, f["t2"], f["snod"], rain(f))
    if pack is None or missing > MAX_MISSING_HISTORY:
        raise RuntimeError(f"{missing} of {history} past hours are missing: snow age can't be worked out")
    out = {k: [] for k in ("wind", "wind_dir", "gust", "t2", "snow_in", "loose_in", "age_h", "crusted_in", "loose_swe",
                           "p_half", "p_ground", "mobile")}
    lon, _ = win.lonlat()
    fc = hrrr.load_many([(cycle, h) for h in range(1, hours + 1)], SNOW_FIELDS + WIND_FIELDS, win, cache)
    before = np.zeros(win.shape)
    for f in fc:
        total = np.nan_to_num(f["asnow"]) * M_TO_IN
        snow = np.maximum(total - before, 0.0)
        before = np.maximum(total, before)
        pack.step(snow, f["t2"], f["snod"], rain(f))
        spd, frm = hrrr.earth_wind(f["u"], f["v"], lon)
        crust_break = blsn.prob_crust_break(spd)
        falling = blsn.prob_with_falling_snow(f["t2"], spd, snow, pack.loose_in)
        loose = blsn.prob_ground_blizzard(f["t2"], spd, np.maximum(pack.age_h, 1.0), pack.loose_in)
        crust = blsn.prob_ground_blizzard(f["t2"], spd, 72.0, pack.crusted_in) * crust_break
        ground = np.maximum(loose, crust)
        density = np.where(f["snod"] > 0.005, f["swe"] / np.maximum(f["snod"], 0.005), 100.0)
        # New snow is lighter than the whole pack; 60-200 kg/m3 bounds the loose layer.
        swe = pack.loose_in / M_TO_IN * np.clip(density, 60.0, 200.0)
        row = dict(wind=spd, wind_dir=frm, gust=f["gust"], t2=f["t2"], snow_in=snow, loose_in=pack.loose_in,
                   age_h=pack.age_h, crusted_in=pack.crusted_in, loose_swe=swe, p_half=np.maximum(falling, ground),
                   p_ground=ground, mobile=np.where(pack.loose_in >= 0.5, 1.0,
                                                    np.where(pack.crusted_in >= 1.0, crust_break, 0.0)))
        for k, v in row.items():
            out[k].append(np.asarray(v, "f4").copy())
    return Weather(cycle, [cycle + timedelta(hours=h) for h in range(1, hours + 1)], win,
                   **{k: np.stack(v) for k, v in out.items()}, history_hours=history, history_missing=missing)


@dataclass
class RoadRisk:
    times: list
    vis: np.ndarray        # hours x roads: whiteout chance after sheltering
    load: np.ndarray       # hours x roads: running total of blown snow, kg per metre of road
    fetch: np.ndarray      # hours x roads: open ground upwind, m
    level: np.ndarray      # hours x roads: 0-4, -1 = no data
    vis_level: np.ndarray
    drift_level: np.ndarray
    cell: tuple            # (row, column) of each road's weather


def road_risk(w: Weather, roads, fetch16: np.ndarray, hours=slice(None)) -> RoadRisk:
    r, c = w.window.index(roads.lon, roads.lat)
    off = r < 0
    times = w.times[hours]
    at = lambda a: np.where(off, np.nan, a[hours][:, r, c])
    wind, frm, t2 = at(w.wind), at(w.wind_dir), at(w.t2)
    p, mobile, swe = at(w.p_half), at(w.mobile), at(w.loose_swe)
    fet = np.stack([at_direction(fetch16, d) for d in frm])
    vis = p * risk.exposure(fet)
    q = risk.transport(wind, t2, mobile) * risk.fetch_factor(fet) * risk.cross_wind(roads.bearing, frm)
    # The ground upwind can't give more than its loose snow. Crusted snow that breaks up is counted at 10 mm of water.
    most = risk.supply(np.where(swe > 0, np.fmax.accumulate(swe), 10.0), fet)
    load = np.minimum(np.cumsum(q, axis=0), most)
    load = np.maximum.accumulate(load, axis=0)
    vl, dl = risk.level(vis, risk.VIS_LEVELS), risk.level(load, risk.LOAD_LEVELS)
    return RoadRisk(times, vis, load, fet, np.maximum(vl, dl), vl, dl, (r, c))
