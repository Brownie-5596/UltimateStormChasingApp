"""Close lightning from the GOES-East Geostationary Lightning Mapper (NOAA open data on AWS, free, no key).

Runs only while you're chasing and the app has sent a position. Every minute it downloads the newest 20-second
GLM files (about 0.4 MB each, roughly 70–90 MB an hour on the PC's internet, not the hotspot), keeps the flashes
within `within_miles` of you, publishes them in the "lightning" feed, and pings when one is within `ping_miles`.
GLM places flashes to within a few miles and misses some weak ones: treat it as "lightning is close", not exact.
Needs the optional h5py package (setup installs it).
"""
from __future__ import annotations

import asyncio
import importlib.util
import io
import logging
import re
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from typing import Any

import aiohttp

from ..models import Item
from ..util import COMPASS_WORDS, bearing_degrees, compass, iso, miles_between, utcnow
from .base import Source, SourceProblem, register

log = logging.getLogger("engine.glm")

S3_NS = "{http://s3.amazonaws.com/doc/2006-03-01/}"
NAME_TIME = re.compile(r"_s(\d{4})(\d{3})(\d{2})(\d{2})(\d{2})")


def file_start(key: str) -> datetime | None:
    m = NAME_TIME.search(key)
    if not m:
        return None
    y, doy, hh, mm, ss = (int(g) for g in m.groups())
    return datetime(y, 1, 1, tzinfo=timezone.utc) + timedelta(days=doy - 1, hours=hh, minutes=mm, seconds=ss)


def read_flashes(data: bytes) -> list[tuple[float, float]]:
    import h5py  # optional dependency
    import numpy as np

    def var(f, name):
        v = f[name]
        arr = v[:].astype("float64")
        if "scale_factor" in v.attrs:
            arr = arr * float(np.ravel(v.attrs["scale_factor"])[0]) + float(np.ravel(v.attrs.get("add_offset", 0))[0])
        return arr

    with h5py.File(io.BytesIO(data), "r") as f:
        lat, lon = var(f, "flash_lat"), var(f, "flash_lon")
    return [(float(a), float(b)) for a, b in zip(lat, lon)]


@register("glm")
class GLMLightningSource(Source):
    default_every = 1.0
    default_active_when = "chasing"

    def check_config(self) -> None:
        if importlib.util.find_spec("h5py") is None:
            raise SourceProblem("The h5py package isn't installed. Run setup again.")
        self.bucket = str(self.cfg.get("satellite") or "goes19")
        self.within = float(self.cfg.get("within_miles", 30))
        self.ping_miles = float(self.cfg.get("ping_miles", 10))
        self.window = timedelta(minutes=float(self.cfg.get("keep_minutes", 15)))
        self.cooldown = float(self.cfg.get("ping_cooldown_minutes", 15))
        self.flashes: list[dict[str, Any]] = []
        self.done_keys: set[str] = set()

    async def _list(self, hour: datetime) -> list[str]:
        prefix = f"GLM-L2-LCFA/{hour:%Y}/{hour.timetuple().tm_yday:03d}/{hour:%H}/"
        url = f"https://noaa-{self.bucket}.s3.amazonaws.com/"
        async with self.engine.session.get(url, params={"list-type": "2", "prefix": prefix},
                                           timeout=aiohttp.ClientTimeout(total=30)) as r:
            r.raise_for_status()
            root = ET.fromstring(await r.read())
        return [c.findtext(f"{S3_NS}Key") or "" for c in root.iter(f"{S3_NS}Contents")]

    async def poll(self) -> list[Item]:
        pos = self.engine.positions.current()
        if not pos:
            self.note = "waiting for a position from the app"
            return []
        now = utcnow()
        keys: list[str] = []
        for hour in sorted({now.replace(minute=0, second=0, microsecond=0),
                            (now - timedelta(minutes=6)).replace(minute=0, second=0, microsecond=0)}):
            keys += await self._list(hour)
        fresh = [k for k in keys if k not in self.done_keys and (file_start(k) or now) > now - timedelta(minutes=6)]
        fresh = sorted(fresh)[-18:]
        for key in fresh:
            async with self.engine.session.get(f"https://noaa-{self.bucket}.s3.amazonaws.com/{key}",
                                               timeout=aiohttp.ClientTimeout(total=60)) as r:
                r.raise_for_status()
                data = await r.read()
            start = file_start(key) or now
            points = await asyncio.to_thread(read_flashes, data)
            for lat, lon in points:
                d = miles_between(pos.lat, pos.lon, lat, lon)
                if d <= self.within:
                    b = bearing_degrees(pos.lat, pos.lon, lat, lon)
                    self.flashes.append({"id": f"glm:{iso(start)}:{lat:.3f}:{lon:.3f}", "time": iso(start),
                                         "lat": round(lat, 3), "lon": round(lon, 3),
                                         "distanceMiles": round(d, 1), "direction": compass(b)})
            self.done_keys.add(key)
        if len(self.done_keys) > 2000:
            self.done_keys = set(sorted(self.done_keys)[-500:])
        cutoff = iso(now - self.window) or ""
        self.flashes = [f for f in self.flashes if f["time"] >= cutoff]
        self.engine.publish_lightning(self.flashes)
        self.note = f"{len(self.flashes)} flashes within {self.within:g} mi in the last {self.window.seconds // 60} min"
        recent = [f for f in self.flashes if f["time"] >= (iso(now - timedelta(minutes=5)) or "")
                  and f["distanceMiles"] <= self.ping_miles]
        if recent:
            closest = min(recent, key=lambda f: f["distanceMiles"])
            await self.engine.pinger.send(
                "lightning", f"Lightning {closest['distanceMiles']:.0f} mi {COMPASS_WORDS[closest['direction']]} of you",
                f"{len(recent)} flash{'es' if len(recent) != 1 else ''} within {self.ping_miles:g} mi in the last "
                f"5 minutes (GOES lightning mapper).", priority=4, key="lightning", cooldown_minutes=self.cooldown,
                tags=["zap"])
        return []
