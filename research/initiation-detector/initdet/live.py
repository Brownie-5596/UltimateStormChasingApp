"""Live mode: watches one box now, prints a line for every tower that's going up, and can pass it to the chase engine."""
from __future__ import annotations

import os
import time
from collections import OrderedDict
from datetime import datetime, timedelta, timezone

import numpy as np
import requests

from .detect import RADAR_DELAY_S, SAT_DELAY_S, Detector, Environment, Frame, RadarFrame
from .geo import cos_sun, miles_and_direction, to_km
from .net import get, goes_times, list_bucket, mrms_time
from .sources import REFL, Box, NotCovered, list_goes, list_mrms, read_abi, read_hrrr, read_mrms

STALE_S = 15 * 60
STEP_S = 270                # keep scans about 5 minutes apart, the spacing the settings were tuned on


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


class Live:
    def __init__(self, lat: float, lon: float, settings: dict, scorer, place: str = "the middle of your box", engine: str | None = None,
                 token: str | None = None, clock=now_utc, say=print):
        self.box = Box(lat, lon)
        self.place, self.engine, self.token, self.clock, self.say = place, engine, token, clock, say
        self.settings = settings
        self.det = Detector(self.box, scorer, 2.0)
        self.radar: OrderedDict[str, RadarFrame] = OrderedDict()
        self.env_hours: dict = {}
        self.env_tried: dict = {}
        self.not_covering: dict[str, datetime] = {}
        self.warned: str | None = None
        self.last_status = -1e9
        self.latest: list[dict] = []

    # Newest data

    def new_scans(self, after: float) -> list[tuple[str, str, int]]:
        """Scans to read next, oldest first. A 1-minute sector is only used to get a fresher scan, never for spacing."""
        now = self.clock()
        out = list_goes("ABI-L2-MCMIPC", now - timedelta(minutes=50), now)
        for sector in ("M1", "M2"):
            if now - self.not_covering.get(sector, now - timedelta(days=1)) > timedelta(minutes=20):
                out += list_goes("ABI-L2-MCMIPM", now - timedelta(minutes=8), now, f"MCMIP{sector}-")
        out.sort(key=lambda s: goes_times(s[1])["s"])
        fresh = [s for s in out if mid(s[1]) > after]
        if not self.det.frames:                     # just started: take the 5-minute scans as history
            return [s for s in fresh if "MCMIPC" in s[1]]
        late_enough = [s for s in fresh if mid(s[1]) - after >= STEP_S]
        return late_enough[-1:] if late_enough and mid(late_enough[-1][1]) - after < 2 * STEP_S else \
            spaced(late_enough, after)

    def update_radar(self) -> None:
        now = self.clock()
        keys = list_mrms(REFL, now - timedelta(minutes=36), now)
        wanted = [k for i, k in enumerate(keys) if i % 2 == len(keys) % 2 or i >= len(keys) - 2]
        for k in wanted:
            if k not in self.radar:
                v, la, lo = read_mrms(get("https://noaa-mrms-pds.s3.amazonaws.com/" + k), self.box)
                glon, glat = np.meshgrid(lo, la)
                self.radar[k] = RadarFrame(mrms_time(k).timestamp(), v,
                                           np.stack(to_km(glat, glon, self.box.lat, self.box.lon), axis=-1))
        old = (now - timedelta(minutes=45)).timestamp()
        for k in [k for k, r in self.radar.items() if r.time < old]:
            del self.radar[k]

    def update_env(self) -> None:
        now = self.clock()
        hour = now.replace(minute=0, second=0, microsecond=0)
        if hour.timestamp() in self.env_hours or now - self.env_tried.get(hour, now - timedelta(days=1)) < timedelta(
                minutes=10):
            return
        self.env_tried[hour] = now
        got = read_hrrr(hour, self.box)
        self.env_hours = {t: h for t, h in self.env_hours.items() if t > hour.timestamp() - 7200}
        self.env_hours[hour.timestamp()] = got

    # One round

    def round(self) -> list[dict]:
        problems = []
        for name, fn in (("radar", self.update_radar), ("instability", self.update_env)):
            try:
                fn()
            except Exception as e:          # a missing helper must not stop the satellite watch
                problems.append(f"{name}: {type(e).__name__}")
        last = self.det.frames[-1][0] if self.det.frames else 0.0
        pings = []
        for bucket, key, size in self.new_scans(last):
            try:
                g = read_abi(bucket, key, size, self.box)
            except NotCovered:
                sector = "M1" if "MCMIPM1" in key else "M2" if "MCMIPM2" in key else None
                if sector is None:
                    raise SystemExit("That box isn't covered by the GOES-East CONUS scan.")
                self.not_covering[sector] = self.clock()
                continue
            now = self.clock().timestamp()
            usual = g["created"].timestamp() + SAT_DELAY_S
            history = now - g["time"].timestamp() > STALE_S
            in_hand = usual if history else max(now, usual)
            frame = Frame(g["time"].timestamp(), in_hand, g["bands"])
            ready = sorted((r for r in self.radar.values() if r.time + RADAR_DELAY_S <= in_hand), key=lambda r: r.time)
            night = cos_sun(self.box.lat, self.box.lon, g["time"]) <= 0.2
            self.det.pinger.threshold = self.settings["threshold"]["infrared" if night else "visible"]
            self.det.live = not history
            rows = self.det.step(frame, ready, Environment(self.env_hours) if self.env_hours else None)
            self.latest = [r for r in rows if r["inside"]]
            newest = ready[-1].time if ready else None
            pings += [{**r, "radar_age_min": (in_hand - newest) / 60 if newest else None} for r in rows if r["ping"]]
        self.check_fresh(problems)
        for p in pings:
            self.announce(p)
        self.status()
        return pings

    def status(self) -> None:
        """A line every 10 minutes, so silence can be told apart from a stopped program."""
        now = self.clock().timestamp()
        if now - self.last_status < 600 or not self.det.frames or now - self.det.frames[-1][0] > STALE_S:
            return
        self.last_status = now
        radar = max((r.time for r in self.radar.values()), default=None)
        best = max((r["score"] for r in self.latest if not r["storm_near"]), default=0)
        self.say(f"{self.clock():%H:%M}Z  Watching {len(self.latest)} cloud tops, highest score {best * 100:.0f} of 100. "
                 f"Satellite {(now - self.det.frames[-1][0]) / 60:.0f} min old, radar "
                 + (f"{(now - radar) / 60:.0f} min old." if radar else "missing."))

    def check_fresh(self, problems: list[str]) -> None:
        now = self.clock().timestamp()
        last = self.det.frames[-1][0] if self.det.frames else None
        radar = max((r.time for r in self.radar.values()), default=None)
        parts = []
        if last is None or now - last > STALE_S:
            parts.append("NO NEW SATELLITE SCANS" + (f" for {(now - last) / 60:.0f} minutes" if last else "") +
                         ". Nothing can be spotted until they're back.")
        if radar is None or now - radar > STALE_S:
            parts.append("No fresh radar: pings may be for storms that already exist.")
        text = " ".join(parts + problems)
        if text != (self.warned or ""):
            self.say(f"{self.clock():%H:%M}Z  " + (text or "Data is coming in again."))
            self.warned = text

    def announce(self, p: dict) -> dict:
        miles, way = miles_and_direction(p["lat"], p["lon"], self.box.lat, self.box.lon)
        where = f"right over {self.place}" if miles < 2 else f"{miles:.0f} mi {way} of {self.place}"
        age = (self.clock().timestamp() - p["time"]) / 60
        cooling = p["cool15"]
        bits = [f"Top {p['top_k'] - 273.15:.0f} °C"]
        if cooling == cooling and cooling >= 1:
            bits.append(f"cooled {cooling:.0f} °C in 15 min")
        bits.append(f"score {p['score'] * 100:.0f} of 100")
        bits.append(f"satellite scan {age:.0f} min old")
        if p["radar_age_min"] is None or p["radar_age_min"] > 15:
            bits.append("no fresh radar to check against")
        ping = {"type": "first-storm", "title": f"Tower going up {where}", "message": ", ".join(bits) +
                ". Best guess, not a warning.", "priority": 4, "lat": round(p["lat"], 3), "lon": round(p["lon"], 3),
                "key": f"tower-{datetime.fromtimestamp(p['time'], timezone.utc):%Y-%m-%d-%H%M}-{p['tower']}",
                "cooldownMinutes": 30}
        self.say(f"{self.clock():%H:%M}Z  {ping['title']}. {ping['message']}")
        if self.engine:
            try:
                r = requests.post(self.engine.rstrip("/") + "/api/ping", json=ping, timeout=15,
                                  headers={"Authorization": f"Bearer {self.token or ''}"})
                answer = r.json() if r.ok else {"sent": False, "reason": f"the engine answered {r.status_code}"}
            except (requests.RequestException, ValueError) as e:
                answer = {"sent": False, "reason": f"couldn't reach the engine ({type(e).__name__})"}
            if not answer.get("sent"):
                self.say(f"        Not sent to your phone: {answer.get('reason')}")
        return ping

    def run(self, minutes: float | None = None, every: float = 60) -> None:
        stop = time.monotonic() + minutes * 60 if minutes is not None else None
        while True:
            began = time.monotonic()
            try:
                self.round()
            except requests.RequestException as e:
                self.check_fresh([f"Download problem ({type(e).__name__}), trying again."])
            if stop is not None and time.monotonic() >= stop:
                return
            time.sleep(max(5.0, every - (time.monotonic() - began)))


def mid(key: str) -> float:
    t = goes_times(key)
    return (t["s"] + (t["e"] - t["s"]) / 2).timestamp()


def spaced(scans: list, after: float) -> list:
    """After a gap: scans at least STEP_S apart, oldest first."""
    out = []
    for s in scans:
        if mid(s[1]) - after >= STEP_S:
            out.append(s)
            after = mid(s[1])
    return out


def token_from_env() -> str | None:
    return os.environ.get("ENGINE_API_TOKEN")


# LightningCast has no public archive, so this saves the public placefile as it comes out, to compare with later.
LIGHTNINGCAST_URL = "https://cimss.ssec.wisc.edu/severe_conv/NOAACIMSS_PLTG_GOES-East_CONUS_LOOP"


def save_lightningcast(folder) -> str:
    from pathlib import Path
    data = get(LIGHTNINGCAST_URL)
    path = Path(folder) / f"lightningcast_{now_utc():%Y%m%d_%H%M%S}Z.txt"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return str(path)
