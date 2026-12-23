"""Groups posts about the same closed road or the same damaged place into one event, and builds the damage file that
spec 16's damage finder reads (research/damage-finder: feed "damage-events").
"""
from __future__ import annotations

import re
from datetime import timedelta
from typing import Any, Iterable

from .extract import routes
from .models import Item, is_closure, is_open
from .registry import TRUST_ORDER
from .trust import Trust
from .util import iso, miles_between, parse_iso, trim, utcnow

ROAD_WINDOW = timedelta(hours=12)
ROAD_MILES = 15
DAMAGE_WINDOW = timedelta(hours=24)   # the paper's story the next day is still the same tornado
DAMAGE_MILES = 3
EXACT = ("offset", "town")


def _ends(road: dict[str, Any]) -> set[str]:
    out = set()
    for k in ("from", "to"):
        name = re.sub(r"\b(?:highway|hwy|exit|junction)\b|[^a-z0-9 ]", " ", str(road.get(k) or "").lower())
        if name.strip():
            out.add(" ".join(name.split()))
    return out


def _words(text: str) -> str:
    return " ".join(re.findall(r"[a-z0-9]+", re.sub(r"https?://\S+", " ", text or "").lower()))


def may_join(a: Item, b: Item) -> bool:
    """May these two be shown as one item? Two road posts only when they name the same road, and say nothing that makes
    them two closures: other roads named as well, another stretch, or "closed" and "no travel advised". Without a
    road's name, only when they say the same words. The app does the same (LocalCore Trust.swift `mayJoin`)."""
    ra, rb = a.road, b.road
    if not ra or not rb:
        return True
    if ra.get("routeKey") != rb.get("routeKey"):
        return False
    if not ra.get("routeKey"):
        return _words(a.text) == _words(b.text)
    ea, eb = _ends(ra), _ends(rb)
    if len(ea) == 2 and len(eb) == 2 and ea != eb:
        return False          # "Fargo to Grand Forks" and "Grand Forks to the border" are two closures
    if is_open(a) or is_open(b):
        return True
    return (set(ra.get("alsoRoutes") or []) == set(rb.get("alsoRoutes") or [])
            and (ra.get("status") == "noTravel") == (rb.get("status") == "noTravel"))


def joinable(it: Item, everyone: Iterable[Item], recent: list[Item]) -> list[Item]:
    """The recent posts whose whole group `it` may join."""
    if not it.road:
        return recent
    no = {o.cluster_id or o.id for o in everyone if o.id != it.id and not may_join(it, o)}
    return [o for o in recent if (o.cluster_id or o.id) not in no]


def same_road(a: Item, b: Item) -> bool:
    ra, rb = a.road, b.road
    if not ra or not rb or not ra.get("routeKey") or not may_join(a, b):
        return False
    if abs(a.posted_at - b.posted_at) > ROAD_WINDOW:
        return False
    ea, eb = _ends(ra), _ends(rb)
    if len(ea) == 2 and len(eb) == 2:
        return ea == eb
    if not a.place or not b.place:
        return False
    if "area" in (a.place.precision, b.place.precision):
        # That's only the source's own area: can't tell which stretch, unless it's that source's own follow-up.
        return "reopened" in (ra.get("status"), rb.get("status")) and bool(a.source_key) and a.source_key == b.source_key
    if "county" in (a.place.precision, b.place.precision):
        return bool(a.place.county_fips) and a.place.county_fips == b.place.county_fips
    return miles_between(a.place.lat, a.place.lon, b.place.lat, b.place.lon) <= ROAD_MILES


def same_damage(a: Item, b: Item) -> bool:
    if not a.damage or not b.damage or not a.place or not b.place:
        return False
    if a.place.precision not in EXACT or b.place.precision not in EXACT:
        return False
    if abs(a.posted_at - b.posted_at) > DAMAGE_WINDOW:
        return False
    return miles_between(a.place.lat, a.place.lon, b.place.lat, b.place.lon) <= DAMAGE_MILES


def find_event(it: Item, recent: list[Item]) -> Item | None:
    """An earlier post about the same closure or the same damaged place."""
    if it.old:
        return None
    for test in (same_road, same_damage):
        near = [o for o in recent if o.id != it.id and not o.old and test(it, o)]
        if near:
            return min(near, key=lambda o: abs(o.posted_at - it.posted_at))
    return None


def road_word(items: list[Item]) -> Item | None:
    """The road post that's shown: the newest closure from the most trusted source. A post that says the road reopened
    never replaces a closure, whoever wrote it. Posts with no readable time never replace a
    dated one. The app does the same (LocalCore Trust.swift `roadReport`)."""
    roads = [i for i in items if i.road and not i.old]
    roads = [i for i in roads if i.verdict != "false"] or roads      # your "false" is about the posts you tapped
    word: Item | None = None
    for it in sorted([i for i in roads if not is_open(i)] or roads, key=lambda i: (not i.time_unknown, i.posted_at)):
        if word is None or TRUST_ORDER.get(it.trust, 0) >= TRUST_ORDER.get(word.trust, 0):
            word = it
    return word


PING_ROAD_WINDOW = timedelta(hours=12)


def road_keys(it: Item) -> set[str]:
    """Every road the post says is closed."""
    r = it.road or {}
    state = it.place.state if it.place else None
    return {k for k in [r.get("routeKey"), *(k for n in r.get("alsoRoutes") or [] for _, k in routes(n, state))] if k}


PING_DANGER_WINDOW = timedelta(minutes=30)
_WEATHER = re.compile(r"\b(?:blizzard|snow\w*|whiteouts?|white\s+out|ic[ey]|drift\w*|visibility|winds?|windy|weather|winter\w*|storms?|flood\w*|"
                      r"water|tornado\w*|dust|sleet|freezing|no\s+travel|travel\s+(?:is\s+)?not\s+advised|conditions)\b", re.I)
_OTHER_CAUSE = re.compile(r"\b(?:crash\w*|accidents?|wrecks?|collisions?|collided|pile-?\s?ups?|roll-?\s?overs?|rolled|overturned|jackknif\w*|semis?|"
                          r"trucks?|vehicles?|hazmat|spill\w*|fires?|grassfires?|police|construction|roadworks?|bridge\s+work|repairs?)\b", re.I)


def in_danger(it: Item) -> bool:
    """People trapped or hurt, lines down, a tornado on the ground."""
    return it.urgency >= 3


def ping_memory(it: Item, now: datetime, lat: float | None, lon: float | None) -> dict[str, Any]:
    """What to remember about a ping for a closure or people in danger."""
    r = it.road or {}
    text = it.text or ""
    weather = r.get("status") == "noTravel" or bool(_WEATHER.search(text))
    return {"id": it.id, "cluster": it.cluster_id or it.id, "keys": sorted(road_keys(it)), "closure": is_closure(it),
            "danger": in_danger(it), "full": r.get("status") in ("closed", "noTravel") and not r.get("partly"),
            "cause": "weather" if weather else "other" if _OTHER_CAUSE.search(text) else "",
            "time": iso(now), "lat": lat, "lon": lon}


def pinged_before(it: Item, pings: list[dict[str, Any]], everyone: Iterable[Item]) -> bool:
    """Was there a ping about this already?

    People in danger: only a ping about people in danger, on the same road within 15 miles or in the same group, in the
    last 30 minutes. A ping that the road is closed never counts, so a second rescue hours later isn't silent.
    A closure: the same road within 15 miles, in the last 12 hours, with no word since that it reopened (or you called
    that post false). A full closure is news after a blocked lane, and so is the weather after a crash."""
    now = utcnow()
    me = ping_memory(it, now, None, None)
    keys = set(me["keys"])
    left = set(keys)
    posts = {i.id: i for i in everyone}
    for p in pings:
        when = parse_iso(p.get("time"))
        was = posts.get(p.get("id", ""))
        if when is None or now - when > (PING_DANGER_WINDOW if me["danger"] else PING_ROAD_WINDOW) or was and was.verdict == "false":
            continue
        group = p.get("cluster") == me["cluster"]
        near = bool(it.place) and p.get("lat") is not None and miles_between(it.place.lat, it.place.lon, p["lat"], p["lon"]) <= ROAD_MILES
        same = keys & set(p.get("keys") or []) if near else set()
        if me["danger"]:
            if p.get("danger") and (group or same):
                return True
            continue
        if not p.get("closure", True) or me["full"] and not p.get("full", True) or me["cause"] == "weather" and p.get("cause") == "other":
            continue
        if not keys or not it.place:
            if group:
                return True
            continue
        for k in left & same:
            again = any(is_open(o) and (o.road or {}).get("routeKey") == k and when < max(o.posted_at, o.fetched_at)
                        and o.posted_at <= it.posted_at and o.place
                        and miles_between(o.place.lat, o.place.lon, it.place.lat, it.place.lon) <= ROAD_MILES for o in posts.values())
            # A stranger's "it's open" can't make the phone buzz over and over: at most once in half an hour.
            if not again or now - when < timedelta(minutes=30):
                left.discard(k)
    return bool(keys) and not left


def sides(items: list[Item]) -> list[list[Item]]:
    """The group split into posts that agree: "closed" and "open again" never back each other up."""
    if len({is_open(i) for i in items if i.road and not i.old}) < 2:
        return [items]
    word = road_word(items)
    shown = is_open(word) if word else False
    return [[i for i in items if not i.road or is_open(i) == shown], [i for i in items if i.road and is_open(i) != shown]]


def best(items: list[Item]) -> Item:
    """The post to show first: the most trusted source, then the most exact place, then the newest."""
    return max(items, key=lambda i: (TRUST_ORDER.get(i.trust, 0), not i.time_unknown,
                                     bool(i.place and i.place.precision in EXACT), i.posted_at))


def damage_events(items: list[Item]) -> list[dict[str, Any]]:
    """One entry per damaged place. Old posts, posts you marked false and posts without a town are left out."""
    groups: dict[str, list[Item]] = {}
    for it in items:
        # A county's middle point says nothing about where the damage is, so those stay out of this file.
        if it.damage and not it.old and it.verdict != "false" and it.place and it.place.precision in EXACT:
            groups.setdefault(it.cluster_id or it.id, []).append(it)
    out = []
    for cid, group in groups.items():
        lead = best(group)
        first = min(group, key=lambda i: i.posted_at)
        kinds = sorted({k for i in group for k in i.damage.get("kinds", [])})  # type: ignore[union-attr]
        surveys = {i.damage.get("survey") for i in group}                       # type: ignore[union-attr]
        place = lead.place
        assert place is not None
        ev: dict[str, Any] = {
            "id": f"damage:{cid}", "clusterId": cid, "time": iso(first.posted_at),
            "postedAt": iso(max(i.posted_at for i in group)), "text": trim(lead.text, 500), "source": lead.source,
            "trust": lead.trust or "unconfirmed",
            "independentSources": Trust.count_independent(group), "posts": len(group), "kinds": kinds,
            "links": [u for u in dict.fromkeys(i.url for i in sorted(group, key=lambda i: i.posted_at)) if u][:10],
            "isSurvey": "result" in surveys, "surveyPlanned": "planned" in surveys and "result" not in surveys,
            "place": {"name": place.name, "lat": round(place.lat, 3), "lon": round(place.lon, 3),
                      "precision": place.precision},
        }
        out.append(ev)
    return sorted(out, key=lambda e: str(e["postedAt"]), reverse=True)
