"""The engine: runs every source on its own schedule, turns what they find into ranked, placed, de-duplicated
items, publishes the feeds and sends pings."""
from __future__ import annotations

import asyncio
import logging
import random
from dataclasses import replace
from datetime import datetime, timedelta
from typing import Any

import aiohttp

from . import __version__
from .browser import BrowserManager
from .config import Config, load_config
from .dedupe import Deduper
from .events import EXACT, damage_events, find_event, in_danger, joinable, ping_memory, pinged_before, sides
from .extract import plain
from .extract import read as read_post
from .geocode import Gazetteer, GeoHint
from .feedlog import FeedLog
from .models import Item, Place, is_closure, is_open
from .ntfy import Ntfy
from .pings import NtfyBudget, Pinger
from .position import PositionTracker, parse_position_message
from .privacy import scrub
from .publish import Publisher
from .registry import Entry, SourceRegistry
from .sources import REGISTRY, SiteWarning, Source, load_plugins
from .sources.base import plain_error
from .store import Store
from .stormday import StormDay
from .trust import Trust
from .urgency import UrgencyRules
from .util import ENGINE_DIR, bearing_degrees, iso, miles_between, short_hash, trim, utcnow, web_link
from .warnings import WarningIndex

log = logging.getLogger("engine")

USER_AGENT = f"UltimateStormChasingApp-engine/{__version__} (personal use)"


DANGER = " !"      # in what's remembered of a post: people in danger


def _said(text: str) -> str:
    """What a post says about a road, in one word to compare: "closed I29 fargo hillsboro"."""
    r = read_post(text or "").road
    if not r:
        return ""
    kind = r["status"] if r["status"] in ("reopened", "noTravel") else "closed"
    return " ".join([kind, r.get("routeKey") or "", *sorted([r.get("from") or "", r.get("to") or ""])]).lower().strip()


class Engine:
    def __init__(self, cfg: Config, data_dir=None):
        self.cfg = cfg
        self.data_dir = data_dir or ENGINE_DIR / "data"
        self.started = utcnow()
        self.gazetteer = Gazetteer(home_states=cfg.get("home", "states"))
        self.store = Store(self.data_dir, keep_hours=float(cfg.get("publish", "keep_hours", default=24)),
                           max_items=int(cfg.get("publish", "max_items", default=300)))
        self.positions = PositionTracker(cfg.get("chasing", "position_max_age_minutes", default=30))
        self.positions.manual_chasing = bool(self.store.bookmark("manual_chasing", False))
        self.warnings = WarningIndex()
        self.storm_day = StormDay()
        self.trust = Trust(SourceRegistry.load(self.gazetteer), self.store)
        self.feedlog = FeedLog()
        self.app_seen = None                     # when the app last read a feed
        self.session: aiohttp.ClientSession | None = None
        self.ntfy: Ntfy | None = None
        self.budget = NtfyBudget(self.store, int(cfg.get("ntfy", "daily_budget", default=220)),
                                 int(cfg.get("ntfy", "reserve_for_pings", default=40)))
        self.pinger: Pinger = None  # type: ignore[assignment]
        self.publisher: Publisher = None  # type: ignore[assignment]
        self.browser: BrowserManager | None = None
        self.sources: list[Source] = []
        self.tasks: list[asyncio.Task] = []
        self.background: list[asyncio.Task] = []
        self.stopping = asyncio.Event()
        self.paused_all = False
        self.lightning: list[dict[str, Any]] = []
        self.events: list[str] = []
        self._dirty = True
        self._apply_config(cfg)

    # ---- setup ----
    def _apply_config(self, cfg: Config) -> None:
        self.cfg = cfg
        self.urgency = UrgencyRules.from_config(cfg.get("urgency"))
        d = cfg.get("dedupe")
        self.deduper = Deduper(d.get("window_minutes", 30), d.get("distance_miles", 6), d.get("similarity", 0.5))
        self.positions.max_age = timedelta(minutes=float(cfg.get("chasing", "position_max_age_minutes", default=30)))
        self.budget.daily_budget = int(cfg.get("ntfy", "daily_budget", default=220))
        self.budget.reserve = int(cfg.get("ntfy", "reserve_for_pings", default=40))
        self._home: list[tuple[str, float, float]] = []
        cfg.warnings.extend(self.trust.registry.warnings)
        for name in cfg.get("home", "places", default=[]) or []:
            t = self.gazetteer.town(str(name))
            if t:
                self._home.append((f"{t.name}, {t.state}", t.lat, t.lon))
            else:
                cfg.warnings.append(f"home.places: couldn't find the town '{name}'.")

    def home_points(self) -> list[tuple[str, float, float]]:
        return list(self._home)

    def note(self, text: str) -> None:
        stamp = utcnow().astimezone().strftime("%H:%M")
        self.events.append(f"{stamp}  {text}")
        self.events = self.events[-60:]
        log.info(text)

    def get_browser(self) -> BrowserManager:
        if self.browser is None:
            self.browser = BrowserManager(self.cfg.get("browser"))
        return self.browser

    def _build_sources(self) -> list[Source]:
        load_plugins()
        out: list[Source] = []
        for sc in self.cfg.sources:
            cls = REGISTRY.get(sc["kind"])
            if cls is None:
                self.cfg.warnings.append(f"Source '{sc['id']}': unknown kind '{sc['kind']}'.")
                continue
            src = cls(sc, self)
            if not sc.get("enabled", True):
                src.state, src.note = "off", "turned off in config"
            elif src.problem:
                src.state, src.note = "needs setup", src.problem
            out.append(src)
        return out

    async def start(self) -> None:
        self.session = aiohttp.ClientSession(headers={"User-Agent": USER_AGENT})
        self.ntfy = Ntfy(self.session, self.cfg.secret("NTFY_SERVER") or "https://ntfy.sh", self.cfg.secret("NTFY_TOKEN"))
        self.pinger = Pinger(self.cfg.get("pings"), self.ntfy, self.store, self.budget,
                             self.cfg.secret("NTFY_PING_TOPIC"))
        self.pinger.on_ping = self._on_ping
        self.publisher = Publisher(self.cfg.get("publish"), self.data_dir, self.ntfy, self.budget,
                                   self.cfg.secret("NTFY_FEED_TOPIC"))
        self.publisher.on_write = self.feedlog.update
        for w in self.cfg.warnings:
            self.note(f"Settings: {w}")
        self._start_sources()
        self.background = [asyncio.create_task(self._housekeeping(), name="housekeeping"),
                           asyncio.create_task(self._position_loop(), name="position")]
        self.write_feeds()
        self.note(f"Engine started with {len(self.sources)} sources.")

    def _start_sources(self) -> None:
        self.sources = self._build_sources()
        self.tasks = [asyncio.create_task(self._run_source(s), name=f"source:{s.id}") for s in self.sources
                      if s.state not in ("off", "needs setup")]

    async def reload(self, cfg: Config | None = None) -> None:
        cfg = cfg or load_config()
        for t in self.tasks:
            t.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        for s in self.sources:
            await s.close()
        self.trust.registry = SourceRegistry.load(self.gazetteer)
        self._apply_config(cfg)
        self.pinger.cfg = cfg.get("pings")
        self.pinger.topic = cfg.secret("NTFY_PING_TOPIC")
        self.publisher.cfg = cfg.get("publish")
        self.publisher.topic = cfg.secret("NTFY_FEED_TOPIC")
        if self.browser:
            self.browser.cfg = cfg.get("browser")
            self.browser.min_gap = float(cfg.get("browser", "min_seconds_between_loads", default=75))
            self.browser.idle_close = float(cfg.get("browser", "idle_close_minutes", default=20)) * 60
        self._start_sources()
        for w in cfg.warnings:
            self.note(f"Settings: {w}")
        self.note(f"Settings reloaded: {len(self.sources)} sources.")
        self._dirty = True

    async def stop(self) -> None:
        self.stopping.set()
        for t in self.tasks + self.background:
            t.cancel()
        await asyncio.gather(*self.tasks, *self.background, return_exceptions=True)
        for s in self.sources:
            await s.close()
        if self.browser:
            await self.browser.close()
        if self.publisher:
            try:
                await asyncio.wait_for(self.publisher.flush(force=True), 15)
            except Exception:
                pass
        self.store.save()
        self.write_feeds()
        if self.session:
            await self.session.close()
        log.info("Engine stopped.")

    # ---- running sources ----
    async def _sleep(self, src: Source, seconds: float) -> None:
        src.next_run = utcnow() + timedelta(seconds=seconds)
        src.wake.clear()
        try:
            await asyncio.wait_for(src.wake.wait(), timeout=seconds)
        except asyncio.TimeoutError:
            pass

    def _site_pause(self, src: Source):
        return self.store.paused_until(f"site:{src.site}") if src.site else None

    def _browser_hours_ok(self) -> bool:
        from .pings import in_quiet_hours
        h = self.cfg.get("browser", "active_hours", default={}) or {}
        start, end = h.get("start", ""), h.get("end", "")
        if not start or not end:
            return True
        return in_quiet_hours(utcnow().astimezone(), start, end)  # "inside the window"

    async def _run_source(self, src: Source) -> None:
        await asyncio.sleep(random.uniform(1, 6))
        while not self.stopping.is_set():
            if self.paused_all or src.manually_paused:
                src.state, src.note = "paused", "paused by you"
                await self._sleep(src, 30)
                continue
            until = self._site_pause(src) or self.store.paused_until(f"source:{src.id}")
            if until:
                src.state = "paused"
                src.note = f"stopped after a warning until {until.astimezone():%H:%M}"
                await self._sleep(src, min(300.0, max(30.0, (until - utcnow()).total_seconds())))
                continue
            if src.uses_browser and not self._browser_hours_ok():
                src.state, src.note = "waiting", "outside the browser's hours"
                await self._sleep(src, 120)
                continue
            active, why = src.is_active()
            if not active:
                src.state, src.note = "waiting", why
                await self._sleep(src, 30)
                continue
            src.state, src.last_run = "checking", utcnow()
            try:
                items = await src.poll()
                src.last_ok, src.last_error, src.errors_in_row = utcnow(), None, 0
                src.state = "ok"
                new = await self.ingest(src, items)
                src.found_total += len(new)
                delay = src.next_delay()
            except asyncio.CancelledError:
                raise
            except SiteWarning as w:
                await self._site_warning(src, w)
                delay = 60
            except Exception as e:
                src.errors_in_row += 1
                src.last_error = plain_error(e)
                src.state = "problem"
                log.warning("%s: %s", src.id, src.last_error, exc_info=log.isEnabledFor(logging.DEBUG))
                if src.errors_in_row == 5:
                    await self.pinger.send("engine-health", f"{src.name} keeps failing",
                                           f"The engine couldn't check {src.name} 5 times in a row: {src.last_error}",
                                           priority=2, key=f"health:{src.id}", cooldown_minutes=360)
                delay = src.backoff_delay()
            await self._sleep(src, delay)

    async def _site_warning(self, src: Source, w: SiteWarning) -> None:
        hours = float(self.cfg.get("browser", "pause_hours_on_warning", default=2))
        if w.logged_out:
            hours = max(hours, 12)
        until = utcnow() + timedelta(hours=hours)
        self.store.pause(f"site:{w.site}", until)
        self.store.save()
        site = {"x": "X", "facebook": "Facebook"}.get(w.site, w.site)
        what = "Log in again with 'Log In To X and Facebook', then press Resume on the engine page." if w.logged_out \
            else f"The engine stopped reading {site} for {hours:g} hours to be safe."
        src.state, src.last_error = "paused", w.reason
        self.note(f"{site}: {w.reason} Stopped until {until.astimezone():%H:%M}.")
        await self.pinger.send("engine-health", f"{site} watcher stopped", f"{w.reason}\n{what}", priority=3,
                               key=f"health:site:{w.site}:{w.logged_out}", cooldown_minutes=360)
        if self.browser:
            await self.browser.close()

    def resume_site(self, site: str) -> None:
        self.store.resume(f"site:{site}")
        for s in self.sources:
            if s.site == site:
                s.wake.set()
        self.note(f"{site} resumed by you.")

    # ---- items ----
    def locate(self, text: str, hint: GeoHint, src: Source | None = None) -> Place | None:
        pos = self.positions.current(max_age=timedelta(hours=3))
        if hint.center is None and pos:
            hint = GeoHint(states=hint.states, center=(pos.lat, pos.lon), radius_miles=hint.radius_miles,
                           area_place=hint.area_place)
        return self.gazetteer.locate(text, hint)

    async def ingest(self, src: Source, items: list[Item]) -> list[Item]:
        now = utcnow()
        keep = timedelta(hours=float(self.cfg.get("publish", "keep_hours", default=24)))
        new: list[Item] = []
        recent = self.store.recent()
        for it in items:
            if self.store.seen(it.id):
                it = self._edited(it, now)
                if it is None:
                    continue
            self.store.mark_seen(it.id)
            raw = it.text
            self.store.state["read"].setdefault(it.id, [short_hash(raw or ""), self._told(raw)])
            self.trust.label(it, src.cfg)
            if it.posted_at > now + timedelta(minutes=10):
                it.posted_at, it.time_unknown = now, True   # a wrong clock or a date of something to come
            it.url = web_link(it.url)
            if it.origin and it.origin.get("url"):
                it.origin = {k: v for k, v in it.origin.items() if k != "url" or web_link(v)}
            if it.posted_at < now - keep or not src.wants(it.text):
                continue
            if it.place is None:
                it.place = self.locate(plain(it.text), src.area.hint(), src)
            it.text = scrub(it.text)
            found = read_post(it.text, it.place.state if it.place else None, sure=bool(it.place and it.place.precision != "area"))
            it.topics, it.road, it.damage, it.stay_clear = found.topics, found.road, found.damage, found.stay_clear
            self.trust.check_age(it, now, raw)
            if found.where and it.place and it.place.precision in EXACT:
                # Half reopened: the pin belongs on the part that's still closed.
                there = self.locate(plain(found.where), src.area.hint(), src)
                if there and there.precision in EXACT:
                    it.place = there
            it.urgency, it.keywords_matched = self.urgency.rank(it.text)
            if it.from_list and not (it.topics or it.urgency >= 2 or it.trust == "official" and it.urgency):
                continue   # a TV station's sports news isn't what the lists are for
            if it.road and it.road["status"] == "reopened":
                it.urgency = min(it.urgency, 1)
            pool = joinable(it, self.store.items.values(), recent + new)
            dup = find_event(it, pool) or self.deduper.find_cluster(it, pool)
            if dup:
                it.cluster_id = dup.cluster_id or dup.id
                summary = {"id": it.id, "source": it.source, "sourceKind": it.source_kind,
                           "postedAt": iso(it.posted_at)}
                if it.url:
                    summary["url"] = it.url
                if all(a.get("id") != it.id for a in dup.also_from):
                    dup.also_from.append(summary)
            else:
                it.cluster_id = it.id
            self.store.add(it)
            new.append(it)
            self.refresh_cluster(it.cluster_id)
        if new:
            self._dirty = True
            self.publisher.queue("local-reports", [i.to_feed() for i in new],
                                 urgent=any(i.urgency >= 3 for i in new))
            top = max(new, key=lambda i: i.urgency)
            self.note(f"{src.name}: {len(new)} new" + (f" (top: {trim(top.text, 60)})" if top.urgency >= 2 else ""))
            for it in sorted(new, key=lambda i: i.posted_at):
                await self._consider_ping(it)
        return new

    def _told(self, text: str | None) -> str:
        return _said(text or "") + (DANGER if self.urgency.rank(text or "")[0] >= 3 else "")

    def _edited(self, it: Item, now: datetime) -> Item | None:
        """A post seen before. When its words were changed and now say something else about a road, or that people are
        in danger (an agency that updates one post), it comes in as a new post of this moment; the earlier one stays as it was."""
        before = self.store.state["read"].get(it.id)
        digest = short_hash(it.text or "")
        if before and before[0] == digest:
            return None
        said = self._told(it.text)
        self.store.state["read"][it.id] = [digest, said]
        trapped = said.endswith(DANGER) and before and not before[1].endswith(DANGER)
        if not before or not trapped and said.removesuffix(DANGER) in ("", before[1].removesuffix(DANGER)):
            return None
        n = 2
        while self.store.seen(f"{it.id}#{n}"):
            n += 1
        return replace(it, id=f"{it.id}#{n}", posted_at=now, fetched_at=now, time_approximate=True, time_unknown=False)

    def cluster(self, cluster_id: str | None) -> list[Item]:
        return [i for i in self.store.items.values() if (i.cluster_id or i.id) == cluster_id]

    def refresh_cluster(self, cluster_id: str | None) -> None:
        """Counts a group's independent sources, and lets an official post back up the others."""
        for group in sides(self.cluster(cluster_id)):
            count = self.trust.count_independent(group)
            backers = {i.origin_key for i in group if i.trust == "official" and not i.old and not i.time_unknown}
            for i in group:
                i.independent_sources = count
                if i.trust != "official" and not i.old and backers - {i.origin_key, i.repeats}:
                    self.trust.record(i, True, "official")
                i.track, i.verdict = self.trust.track_record(i), self.trust.verdict(i)

    def vote(self, item_id: str, verdict: str) -> bool:
        """Your own true / false tap in the app. "" takes it back."""
        it = self.store.items.get(item_id)
        if not it:
            return False
        if verdict in ("true", "false"):
            self.trust.record(it, verdict == "true", "owner")
        else:
            self.trust.forget(it)
        for i in self.store.items.values():
            if i.origin_key == it.origin_key:
                i.track, i.verdict = self.trust.track_record(i), self.trust.verdict(i)
        self._dirty = True
        return True

    # ---- the source lists ----
    def listed_sources(self) -> list[tuple[Entry, str]]:
        """Confirmed list entries worth following now, nearest first: near you, ahead of you, under a warning, or
        (official ones only) in a storm day."""
        cfg = self.cfg.get("trusted_sources", default={}) or {}
        states = {str(s).upper() for s in cfg.get("states") or []}
        near, ahead = float(cfg.get("near_miles", 45)), float(cfg.get("ahead_miles", 100))
        chasing = self.positions.is_chasing()
        pos = self.positions.current() if chasing else None
        anchors = [(la, lo) for _, la, lo in self._home] + ([(pos.lat, pos.lon)] if pos else [])
        here = self.gazetteer.nearest_town(pos.lat, pos.lon) if pos else None
        out: list[tuple[float, Entry, str]] = []
        for e in self.trust.registry.entries:
            if not e.verified or (states and e.state not in states):
                continue
            if e.center is None:      # a whole state: follow it when you're in that state
                if here and here[0].state == e.state:
                    out.append((near, e, "near"))
                elif cfg.get("storm_day", True) and e.trust == "official" and any(
                        h[0].endswith(f", {e.state}") and self._storm_day(h[1], h[2]) for h in self._home):
                    out.append((900.0, e, "storm day"))
                continue
            d = miles_between(pos.lat, pos.lon, *e.center) if pos else None
            why = None
            if d is not None and pos:
                if d <= near + e.radius_miles / 2:
                    why = "near"
                elif d <= ahead and self.positions.heading is not None:
                    off = abs((bearing_degrees(pos.lat, pos.lon, *e.center) - self.positions.heading + 180) % 360 - 180)
                    why = "ahead" if off <= 50 else None
            if why is None and self._near_anchor(e, anchors, cfg):
                if self._under_warning(e):
                    why = "warning"
                elif cfg.get("storm_day", True) and e.trust == "official" and self._storm_day(*e.center, e.fips):
                    why = "storm day"
            if why:
                rank = {"near": 0, "ahead": 200, "warning": 400, "storm day": 900}[why]
                out.append((rank + (d if d is not None else 0), e, why))
        return [(e, why) for _, e, why in sorted(out, key=lambda x: x[0])]

    def _near_anchor(self, e: Entry, anchors: list[tuple[float, float]], cfg: dict[str, Any]) -> bool:
        limit = float(cfg.get("home_radius_miles", 150))
        return e.center is not None and any(miles_between(la, lo, *e.center) <= limit for la, lo in anchors)

    def _under_warning(self, e: Entry) -> bool:
        return any(e.fips & a.fips or (e.center and a.distance_miles(*e.center) == 0) for a in self.warnings.gating())

    def _storm_day(self, lat: float, lon: float, fips: set[str] | None = None) -> str | None:
        return self.storm_day.reason(lat, lon, self.warnings, fips)

    def _distance_from_you(self, place: Place | None) -> float | None:
        pos = self.positions.current(max_age=timedelta(hours=3))
        if not pos or not place:
            return None
        return miles_between(pos.lat, pos.lon, place.lat, place.lon)

    async def _consider_ping(self, it: Item) -> None:
        if is_open(it):
            return   # a post that says a road reopened never pings
        closed = is_closure(it)
        if (it.urgency < 2 and not (it.from_list and closed)) or it.old or it.time_unknown:
            return
        max_age = float(self.cfg.get("pings", "max_age_minutes", default=60))
        if utcnow() - it.posted_at > timedelta(minutes=max_age):
            return
        danger = in_danger(it)
        kind = "local-urgent" if danger else "local-damage"
        if it.from_list:   # found through the source lists: these pings are off until you turn them on
            kind = "trusted-urgent" if danger else "road-closed" if closed else "trusted-damage"
            if danger and closed and not self.pinger.type_settings(kind).get("on", True):
                kind = "road-closed"     # people trapped on a closed road is still a closed road
        settings = self.pinger.type_settings(kind)
        near_miles = float(settings.get("near_miles", 30))
        dist = self._distance_from_you(it.place)
        near_home = None
        if it.place and self._home:
            near_home = min(((n, miles_between(la, lo, it.place.lat, it.place.lon)) for n, la, lo in self._home),
                            key=lambda x: x[1])
        if dist is not None:
            if dist > near_miles:
                return
            where = f"{dist:.0f} mi from you"
        elif near_home is not None:
            if near_home[1] > max(near_miles, float(self.cfg.get("home", "near_home_miles", default=40))):
                return
            where = f"{near_home[1]:.0f} mi from {near_home[0]}"
        else:
            where = ""
        if kind in ("local-damage", "trusted-damage", "road-closed") and dist is None:
            return  # damage pings only when the app has told the engine where you are
        place = it.place.name if it.place else ""
        words = ", ".join(it.keywords_matched[:3]) or "road closed"
        title = f"{words.capitalize()}: {place}" if place else words.capitalize()
        if where:
            title += f" ({where})"
        ago = max(0, int((utcnow() - it.posted_at).total_seconds() // 60))
        body = f"{trim(it.text, 600)}\n— {it.source}, {'about ' if it.time_approximate else ''}{ago} min ago"
        prio = 3
        if it.urgency >= 3:
            prio = 5 if dist is not None and dist <= near_miles else 4
        at = {"lat": it.place.lat if it.place else None, "lon": it.place.lon if it.place else None}
        if (closed or danger) and pinged_before(it, self.store.state["road_pings"], self.store.items.values()):
            return   # one ping for one road and place, however many post it
        group = f"local:{it.cluster_id}"
        r = await self.pinger.send(kind, title, body, priority=prio, click=it.url,
                                   key=f"post:{it.id}" if closed or danger else group,
                                   tags=["rotating_light"] if prio == 5 else ["warning"], closure=closed or danger, **at)
        if (closed or danger) and (r.sent or r.reason == "quiet hours"):
            self.store.state["road_pings"].append(ping_memory(it, utcnow(), **at))
            if not closed:
                self.store.state["pinged"][group] = iso(utcnow())   # damage in the same group is no news after this

    # ---- feeds ----
    def _on_ping(self, rec: dict[str, Any]) -> None:
        self._dirty = True
        if rec.get("sent") and rec.get("type") not in ("engine-health", "test"):
            self.publisher.queue("engine-pings", [rec])

    def publish_lightning(self, flashes: list[dict[str, Any]]) -> None:
        self.lightning = list(flashes)
        self.publisher.write_feed("lightning", self.lightning)

    def status(self) -> dict[str, Any]:
        """For the feed file and the app: nothing about where you are (that stays in memory, see `whereabouts`)."""
        return {k: v for k, v in self._status().items() if k not in ("positionNear", "positionAgeMinutes")}

    def whereabouts(self) -> dict[str, Any]:
        """Only for the engine's own page on this PC."""
        st = self._status()
        return {k: st[k] for k in ("positionNear", "positionAgeMinutes")}

    def _status(self) -> dict[str, Any]:
        pos = self.positions.last
        near = None
        if pos:
            nt = self.gazetteer.nearest_town(pos.lat, pos.lon)
            if nt:
                near = f"{nt[1]:.0f} mi from {nt[0].name}, {nt[0].state}" if nt[1] >= 1 else f"in {nt[0].name}, {nt[0].state}"
        return {
            "id": "engine-status", "engineVersion": __version__, "startedAt": iso(self.started),
            "generated": iso(utcnow()), "chasing": self.positions.is_chasing(),
            "manualChasing": self.positions.manual_chasing,
            "positionAgeMinutes": round(self.positions.age_minutes(), 1) if pos else None,
            "positionNear": near, "pausedAll": self.paused_all,
            "ntfyMessagesLeftToday": self.budget.remaining(),
            "pingsToday": self.store.count("pings"),
            "activeWarnings": len(self.warnings.gating()),
            "itemsLast24h": len(self.store.recent()),
            "sitePauses": {k.split(":", 1)[1]: v for k, v in self.store.state["paused"].items() if k.startswith("site:")},
            "listedSources": len([e for e in self.trust.registry.entries if e.verified]),
            "listedSourcesActive": len(self.listed_sources()),
            "stormDay": next((f"{r} near {n}" for n, la, lo in self._home if (r := self._storm_day(la, lo))), None),
            "sources": [s.status() for s in self.sources],
        }

    def compact_status(self) -> dict[str, Any]:
        st = self.status()
        st["sources"] = [{"id": s["id"], "kind": s["kind"], "state": s["state"], "lastOk": s["lastOk"],
                          **({"problem": trim(s.get("lastError") or s.get("problem") or "", 120)}
                             if s.get("lastError") or s.get("problem") else {})}
                         for s in st["sources"][:15]]
        return st

    def write_feeds(self) -> None:
        if not self.publisher:
            return
        self.publisher.write_feed("local-reports", [i.to_feed() for i in self.store.recent()])
        self.publisher.write_feed("damage-events", damage_events(self.store.recent()))
        self.publisher.write_feed("engine-pings", [p for p in reversed(self.store.state["pings"]) if p.get("sent")])
        self.publisher.write_feed("engine-status", [self.status()])
        self.publisher.write_feed("lightning", self.lightning)
        self._dirty = False

    # ---- background loops ----
    async def _housekeeping(self) -> None:
        tick = 0
        while not self.stopping.is_set():
            await asyncio.sleep(5)
            tick += 1
            try:
                await self.publisher.flush()
                if self._dirty or tick % 6 == 0:
                    self.write_feeds()
                if tick % 12 == 0:
                    self.store.prune()
                    self.trust.prune()
                    self.store.save()
                    if self.browser:
                        await self.browser.close_if_idle()
                if tick % 12 == 3 and self.cfg.get("trusted_sources", "storm_day", default=True) and self.session \
                        and any(s.kind == "trusted" and s.state != "off" for s in self.sources):
                    await self.storm_day.refresh(self.session)
                if tick % 180 == 1 and self.ntfy:  # every 15 min
                    rem = await self.ntfy.messages_remaining()
                    if rem is not None:
                        self.budget.server_remaining = rem
                if tick % 12 == 2:
                    await self.publisher.maybe_send_status(self.compact_status())
            except asyncio.CancelledError:
                raise
            except Exception as e:
                log.warning("Housekeeping problem: %s", plain_error(e))

    async def _position_loop(self) -> None:
        topic = self.cfg.secret("NTFY_POSITION_TOPIC")
        if not topic or not self.cfg.get("chasing", "position_via_ntfy", default=False):
            return
        since = "1h"
        while not self.stopping.is_set():
            try:
                msgs = await self.ntfy.poll(topic, since)  # type: ignore[union-attr]
                for m in msgs:
                    since = m.get("id") or since
                    from datetime import datetime, timezone
                    received = datetime.fromtimestamp(int(m.get("time", 0)), tz=timezone.utc) if m.get("time") else utcnow()
                    pos = parse_position_message(m.get("message", ""), received)
                    if pos:
                        was = self.positions.is_chasing()
                        self.positions.update(pos)
                        if self.positions.is_chasing() and not was:
                            self.note("Chasing mode on (position from the app).")
                            for s in self.sources:
                                s.wake.set()
            except asyncio.CancelledError:
                raise
            except Exception as e:
                log.debug("Position topic: %s", plain_error(e))
            await asyncio.sleep(60)

    # ---- actions from the web page / tray ----
    def set_manual_chasing(self, on: bool) -> None:
        self.positions.manual_chasing = on
        self.store.set_bookmark("manual_chasing", on)
        self.note("Chasing mode " + ("on" if on else "off") + " (set by you).")
        for s in self.sources:
            s.wake.set()
        self._dirty = True

    def set_position_from_town(self, text: str) -> str:
        t = self.gazetteer.town(text)
        if not t:
            return f"Couldn't find '{text}'. Try 'Town, ST'."
        from .position import Position
        self.positions.update(Position(t.lat, t.lon, utcnow(), True, "web page"))
        for s in self.sources:
            s.wake.set()
        self.note("Position set by you.")   # the log is a file, so not where
        return f"Position set to {t.name}, {t.state}."

    def run_now(self, source_id: str) -> bool:
        for s in self.sources:
            if s.id == source_id:
                s.wake.set()
                return True
        return False

    def toggle_source(self, source_id: str) -> bool:
        for s in self.sources:
            if s.id == source_id:
                s.manually_paused = not s.manually_paused
                s.wake.set()
                return True
        return False

    def set_paused_all(self, on: bool) -> None:
        self.paused_all = on
        for s in self.sources:
            s.wake.set()
        self.note("Everything paused." if on else "Everything resumed.")

    async def test_ping(self) -> str:
        r = await self.pinger.send("test", "Test ping from the storm chase engine",
                                   "If you can read this on your phone, pings work.", priority=4, force=True,
                                   tags=["white_check_mark"])
        self.note(f"Test ping: {r.reason}.")
        return r.reason
