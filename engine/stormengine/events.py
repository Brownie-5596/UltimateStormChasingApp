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


def pinged_before(it: Item, pings: list[dict[str, Any]], everyone: Iterable[Item]) -> bool:
    """Was there a ping about this closure already: the same road, within 15 miles, and no word
    since that the road reopened (or you called that post false)? People in danger on a road that's only been pinged as closed still ping."""
    keys = road_keys(it)
    if not keys or not it.place:
        return any(p.get("cluster") == (it.cluster_id or it.id) for p in pings)
    left = set(keys)
    posts = {i.id: i for i in everyone}
    for p in pings:
        when = parse_iso(p.get("time"))
        if when is None or utcnow() - when > PING_ROAD_WINDOW or p.get("lat") is None or it.urgency >= 3 > int(p.get("urgency", 0)):
            continue
        if miles_between(it.place.lat, it.place.lon, p["lat"], p["lon"]) > ROAD_MILES:
            continue
        was = posts.get(p.get("id", ""))
        if was and was.verdict == "false":
            continue
        for k in left & set(p.get("keys") or []):
            again = any(is_open(o) and (o.road or {}).get("routeKey") == k and when < max(o.posted_at, o.fetched_at)
                        and o.posted_at <= it.posted_at and o.place
                        and miles_between(o.place.lat, o.place.lon, it.place.lat, it.place.lon) <= ROAD_MILES for o in posts.values())
            # A stranger's "it's open" can't make the phone buzz over and over: at most once in half an hour.
            if not again or utcnow() - when < timedelta(minutes=30):
                left.discard(k)
    return not left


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
