"""Plow recorder: reads each state's live plow positions and remembers which bit of highway was driven when
(plowlog.py does the working out). Served at /feeds/plow-log.json. All free and without a login.

Each state is asked on its own: every 3 to 4 minutes while its plows are moving, about every 18 when none are, and less
and less often when it doesn't answer. South Dakota publishes no plow positions.
"""
from __future__ import annotations

import asyncio
import logging
import random
import time
from typing import Any, Callable

import aiohttp

from ..models import Item
from ..plowlog import (GAP, BadAnswer, PlowLog, Roads, Trucks, parse_511, parse_ia, parse_ia_photos, parse_mn, parse_nd,
                       road_lines)
from ..util import iso, read_json, utcnow, write_json_atomic
from .base import Source, register

log = logging.getLogger("engine.plows")

ARCGIS = "https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/"
MN = "https://api-511x-mn.carsprogram.org/"
ND = "https://travelfiles.dot.nd.gov/geojson/"
ALL = {"where": "1=1", "outFields": "*", "outSR": "4326", "f": "json"}
SITES = {"NE": ("https://511.nebraska.gov/api/graphql", (43.1, 39.9, -95.2, -104.2)),
         "KS": ("https://www.kandrive.gov/api/graphql", (40.1, 36.9, -94.5, -102.1))}
QUERY = ("query MapFeatures($input: MapFeaturesArgs!){ mapFeaturesQuery(input:$input){ mapFeatures{ title uri __typename "
         "features{ id geometry properties } ... on Plow { heading lastUpdated{ timestamp } } } error{ message type } } }")
NAMES = {"ND": "North Dakota", "MN": "Minnesota", "IA": "Iowa", "NE": "Nebraska", "KS": "Kansas", "SD": "South Dakota"}
PACKING = ("gzip", "gzip, deflate", "identity", "deflate")
NO_FEED = "South Dakota doesn't publish where its plows are"
ROADS_EVERY = 24 * 3600
ROADS_FROM_SCRATCH = 30 * 24 * 3600     # drops roads that moved or were renumbered


@register("plows")
class PlowSource(Source):
    default_every = 3.5

    def check_config(self) -> None:
        wanted = [str(s).upper() for s in self.cfg.get("states") or NAMES]
        self.states = [s for s in NAMES if s in wanted and s != "SD"]
        self.folder = self.engine.data_dir / "plows"
        self.log = PlowLog(self.folder, self.states)
        self.roads: dict[str, Roads] = {}
        self._built: dict[str, float] = {}
        self.roads_due = dict.fromkeys(self.states, 0.0)
        self.due = dict.fromkeys(self.states, 0.0)
        self.fails = dict.fromkeys(self.states, 0)
        self.asked = 0.0
        self.turn = -1
        self.first = set(self.states)

    # ---- the network ----
    async def _json(self, url: str, params: dict[str, str] | None = None, body: Any = None,
                    headers: dict[str, str] | None = None) -> Any:
        async with self.engine.session.request("POST" if body else "GET", url, params=params, json=body, headers=headers,
                                               timeout=aiohttp.ClientTimeout(total=60)) as r:
            r.raise_for_status()
            try:
                return await r.json(content_type=None)
            except ValueError:
                raise BadAnswer from None

    async def _511(self, state: str, layer: str) -> Any:
        url, (n, s, e, w) = SITES[state]
        return await self._json(url, body={"query": QUERY, "variables": {"input": {
            "north": n, "south": s, "east": e, "west": w, "zoom": 14, "layerSlugs": [layer],
            "nonClusterableUris": ["dashboard"]}}})

    async def _pages(self, url: str, params: dict[str, str], parse: Callable[[Any], Any], add: Callable[[Any], None]) -> None:
        for page in range(6):
            d = await self._json(url, {**ALL, "orderByFields": "OBJECTID", **params, "resultOffset": str(page * 2000),
                                       "resultRecordCount": "2000"})
            add(parse(d))
            if not d.get("exceededTransferLimit"):
                return

    async def _trucks(self, state: str) -> Trucks:
        if state == "ND":
            # Their servers keep handing out the same copy for 15 minutes or more, one per kind of compression, and the
            # trails in it are no longer than that. Taking turns gets a newer copy; an older one does no harm.
            self.turn = (self.turn + 1) % len(PACKING)
            return parse_nd(await self._json(ND + "trucks/trucks_trails.json", headers={"Accept-Encoding": PACKING[self.turn]}))
        if state == "MN":
            return parse_mn(await self._json(MN + "avl/map-features"))
        if state in SITES:
            return parse_511(await self._511(state, "plowCameras"), state)
        out: Trucks = {}

        def add(more: Trucks) -> None:
            for k, v in more.items():
                out.setdefault(k, []).extend(v)

        await self._pages(ARCGIS + "AVL_Direct_View/FeatureServer/0/query", {}, parse_ia, add)
        ok = self.log.states[state]["ok"]
        if state in self.first and (not ok or time.time() - ok > 600) or ok and time.time() - ok > GAP:
            try:    # the hour before now, from the trucks' photos
                await self._pages(ARCGIS + "AVL_Images_Past_1HR_View/FeatureServer/0/query",
                                  {"outFields": "PHOTO_ANUMBER,PHOTO_LATITUDE,PHOTO_LONGITUDE,PHOTO_FILEDATE,PHOTO_SPEED,"
                                                "PHOTO_BEARING,ROUTE_NAME", "returnGeometry": "false"}, parse_ia_photos, add)
            except (aiohttp.ClientError, TimeoutError, BadAnswer) as e:
                log.info("Iowa's plow photos: %s", _why(e))
        return out

    async def _road_answers(self, state: str) -> list[tuple[str, Any]]:
        if state == "ND":
            return road_lines(state, await self._json(ND + "roads/roads.json"))
        if state == "MN":
            data = await self._json(MN + "events/map-features", {"eventClassifications": "winterDriving"})
            return await asyncio.to_thread(road_lines, state, data)
        if state in SITES:
            data = await self._511(state, "winterDriving")
            return await asyncio.to_thread(road_lines, state, data)
        out: list[tuple[str, Any]] = []
        await self._pages(ARCGIS + "511_IA_Road_Conditions_View/FeatureServer/0/query",
                          {"outFields": "OBJECTID,ROUTE_NAME", "maxAllowableOffset": "0.0001", "geometryPrecision": "5"},
                          lambda d: road_lines(state, d), out.extend)
        return out

    async def _roads(self, state: str) -> Roads:
        """The state's highways: from disk, and asked for again once a day."""
        now, path = time.time(), self.folder / f"roads-{state}.json"
        if state not in self.roads:
            d = await asyncio.to_thread(read_json, path, {})
            fresh = isinstance(d, dict) and now - d.get("built", 0) < ROADS_FROM_SCRATCH
            self.roads[state] = await asyncio.to_thread(Roads.load, d.get("pieces")) if fresh else Roads()
            self._built[state] = d["built"] if fresh else now
            self.roads_due[state] = d.get("checked", 0) + ROADS_EVERY if fresh else 0
        roads = self.roads[state]
        if now >= self.roads_due[state]:
            self.roads_due[state] = now + 3600
            try:
                await asyncio.to_thread(roads.add, await self._road_answers(state))
                if roads.pieces:
                    self.roads_due[state] = now + ROADS_EVERY
                    await asyncio.to_thread(write_json_atomic, path, {"built": self._built[state], "checked": now,
                                                                      "pieces": roads.dump()}, compact=True)
            except (aiohttp.ClientError, TimeoutError, BadAnswer, OSError) as e:
                log.info("%s's road map: %s", NAMES[state], _why(e))
        return roads

    # ---- the schedule ----
    async def _state(self, state: str) -> None:
        try:
            roads = await self._roads(state)
            trucks = await self._trucks(state)
            now = time.time()
            got = self.log.record(state, trucks, roads, now)
            # The first look can't tell who's moving, so a second one follows soon.
            busy = got["moved"] or state in self.first and got["seen"]
            self.first.discard(state)
            self.fails[state] = 0
            self.found_total += got["passes"]
            wait = random.uniform(190, 235) if busy else random.uniform(1020, 1140)
        except asyncio.CancelledError:
            raise
        except Exception as e:
            self.log.states[state]["error"] = f"{NAMES[state]}'s plow list {_why(e)}"
            log.warning("%s", self.log.states[state]["error"], exc_info=log.isEnabledFor(logging.DEBUG))
            self.fails[state] += 1
            wait = min(3600, 215 * 2 ** min(self.fails[state], 5)) * random.uniform(0.9, 1.1)
        self.due[state] = time.time() + wait

    async def poll(self) -> list[Item]:
        now = time.time()
        due = [s for s in self.states if self.due[s] <= now + 5]
        if not due and now - self.asked > 60:   # "Check now" on the status page
            due = self.states
        if due:
            self.asked = now
            await asyncio.gather(*(self._state(s) for s in due))
        bad = [s for s in self.states if self.log.states[s]["error"]]
        self.note = f"{sum(st['trucks'] for st in self.log.states.values())} trucks" + \
            (f"; no answer from {', '.join(bad)}" if bad else "")
        if bad and len(bad) == len(self.states):
            raise RuntimeError("No state's plow list answers.")
        return []

    def next_delay(self) -> float:
        return max(20.0, min(self.due.values(), default=3600) - time.time())

    backoff_delay = next_delay      # every state has its own back-off

    def feed(self, **filters: Any) -> dict[str, Any]:
        d = self.log.feed(utcnow().timestamp(), **filters)
        d["states"]["SD"] = {"okAt": None, "error": NO_FEED, "trucks": 0}
        return d

    def overview(self) -> list[dict[str, Any]]:
        """For the status page."""
        d = self.feed(after=float("inf"))
        return [{"state": NAMES[s], "since": d["recordingSince"].get(s), "gaps": len(d["gaps"].get(s, [])), **v,
                 "pieces": len(self.log.states[s]["passes"]) if s in self.log.states else 0} for s, v in d["states"].items()]


def _why(e: BaseException) -> str:
    if isinstance(e, TimeoutError):
        return "didn't answer in time"
    if isinstance(e, aiohttp.ClientResponseError):
        return f"isn't working right now (error {e.status})"
    if isinstance(e, aiohttp.ClientError):
        return "couldn't be reached"
    return "sent something the engine doesn't understand"
