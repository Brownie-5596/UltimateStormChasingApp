"""The report item the engine publishes (matches FEED_FORMAT.md and spec 04's LocalCore item)."""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from typing import Any

from .util import iso, parse_iso


@dataclass
class Place:
    name: str                      # what to show, e.g. "3 mi SW of Larimore, ND"
    lat: float
    lon: float
    precision: str                 # offset | town | county | area
    town: str | None = None
    county: str | None = None
    county_fips: str | None = None
    state: str | None = None

    def to_feed(self) -> dict[str, Any]:
        d: dict[str, Any] = {"name": self.name, "lat": round(self.lat, 4), "lon": round(self.lon, 4),
                             "precision": self.precision}
        if self.town:
            d["town"] = self.town
        if self.county:
            d["county"] = self.county
        if self.county_fips:
            d["countyFIPS"] = self.county_fips
        if self.state:
            d["state"] = self.state
        return d

    @classmethod
    def from_feed(cls, d: dict[str, Any] | None) -> "Place | None":
        if not d:
            return None
        try:
            return cls(name=d.get("name", ""), lat=float(d["lat"]), lon=float(d["lon"]),
                       precision=d.get("precision", "town"), town=d.get("town"), county=d.get("county"),
                       county_fips=d.get("countyFIPS"), state=d.get("state"))
        except (KeyError, TypeError, ValueError):
            return None


URGENCY_LABELS = {3: "top", 2: "high", 1: "weather", 0: "other"}


@dataclass
class Item:
    id: str                        # stable: "<kind>:<source's own id or a hash>"
    source: str                    # who posted it, as the owner would say it ("Omaha Scanner", "Cass County Sheriff")
    source_kind: str               # x | facebook | bluesky | email | rss | engine
    source_id: str                 # which engine source found it (config id)
    text: str
    posted_at: datetime
    fetched_at: datetime
    url: str | None = None
    author: str | None = None      # handle or address when it differs from `source`
    has_photo: bool = False
    has_video: bool = False
    time_approximate: bool = False # True when the site hid the exact time (Facebook)
    time_unknown: bool = False     # no readable time at all: posted_at is only when it was found, never "just now"
    place: Place | None = None
    urgency: int = 0
    keywords_matched: list[str] = field(default_factory=list)
    cluster_id: str | None = None
    also_from: list[dict[str, Any]] = field(default_factory=list)
    # Trust (trust.py)
    trust: str = ""                # official | known | unconfirmed
    source_type: str = ""          # sheriff, emergency, roads, nws, scanner… when the source is on a list
    source_key: str | None = None  # the account that posted it ("x:omaha_scanner")
    origin_key: str | None = None  # who it really comes from (the same for all accounts of one agency)
    origin: dict[str, Any] | None = None   # what it quotes or mentions: kind, source, url, postedAt. Lends no trust.
    repeats: str | None = None     # the account it quotes or mentions, so the two don't count as separate sources
    reposted_by: str | None = None
    independent_sources: int = 1
    old: bool = False
    old_why: str | None = None
    media: list[dict[str, str]] = field(default_factory=list)   # photo ids (engine only, to spot reused photos)
    from_list: bool = False        # found through the source lists, not a source the owner added
    track: dict[str, int] | None = None
    verdict: str | None = None     # true | false (your tap) | backed (another source)
    # What it's about (extract.py)
    topics: list[str] = field(default_factory=list)
    road: dict[str, Any] | None = None
    damage: dict[str, Any] | None = None
    stay_clear: bool = False

    def to_feed(self) -> dict[str, Any]:
        d: dict[str, Any] = {
            "id": self.id,
            "source": self.source,
            "sourceKind": self.source_kind,
            "sourceId": self.source_id,
            "text": self.text,
            "postedAt": iso(self.posted_at),
            "fetchedAt": iso(self.fetched_at),
            "hasPhoto": self.has_photo,
            "hasVideo": self.has_video,
            "urgency": self.urgency,
            "urgencyLabel": URGENCY_LABELS.get(self.urgency, "other"),
            "keywordsMatched": list(self.keywords_matched),
            "clusterId": self.cluster_id or self.id,
        }
        if self.url:
            d["url"] = self.url
        if self.author:
            d["author"] = self.author
        if self.time_approximate:
            d["timeApproximate"] = True
        if self.time_unknown:
            d["timeUnknown"] = True
        if self.place:
            d["place"] = self.place.to_feed()
        if self.also_from:
            d["alsoFrom"] = list(self.also_from)
        d["trust"] = self.trust or "unconfirmed"
        d["independentSources"] = self.independent_sources
        for key, value in (("sourceType", self.source_type), ("origin", self.origin), ("repostedBy", self.reposted_by),
                           ("oldWhy", self.old_why), ("topics", self.topics), ("road", self.road),
                           ("damage", self.damage), ("trackRecord", self.track), ("verdict", self.verdict)):
            if value:
                d[key] = value
        if self.old:
            d["old"] = True
        if self.stay_clear:
            d["stayClear"] = True
        return d

    def to_store(self) -> dict[str, Any]:
        """The feed item plus what only the engine needs to remember."""
        d = self.to_feed()
        d["_engine"] = {"sourceKey": self.source_key, "originKey": self.origin_key, "media": self.media,
                        "fromList": self.from_list, "repeats": self.repeats}
        return d

    @classmethod
    def from_feed(cls, d: dict[str, Any]) -> "Item":
        own = d.get("_engine") or {}
        return cls(
            id=d["id"], source=d.get("source", ""), source_kind=d.get("sourceKind", ""),
            source_id=d.get("sourceId", ""), text=d.get("text", ""),
            posted_at=parse_iso(d.get("postedAt")) or parse_iso(d.get("fetchedAt")),  # type: ignore[arg-type]
            fetched_at=parse_iso(d.get("fetchedAt")) or parse_iso(d.get("postedAt")),  # type: ignore[arg-type]
            url=d.get("url"), author=d.get("author"), has_photo=bool(d.get("hasPhoto")),
            has_video=bool(d.get("hasVideo")), time_approximate=bool(d.get("timeApproximate")),
            time_unknown=bool(d.get("timeUnknown")), repeats=own.get("repeats"),
            place=Place.from_feed(d.get("place")), urgency=int(d.get("urgency", 0)),
            keywords_matched=list(d.get("keywordsMatched", [])), cluster_id=d.get("clusterId"),
            also_from=list(d.get("alsoFrom", [])),
            trust=str(d.get("trust") or ""), source_type=str(d.get("sourceType") or ""),
            source_key=own.get("sourceKey"), origin_key=own.get("originKey"), origin=d.get("origin"),
            reposted_by=d.get("repostedBy"), independent_sources=int(d.get("independentSources") or 1),
            old=bool(d.get("old")), old_why=d.get("oldWhy"), media=list(own.get("media") or []),
            from_list=bool(own.get("fromList")), track=d.get("trackRecord"), verdict=d.get("verdict"),
            topics=list(d.get("topics") or []), road=d.get("road"), damage=d.get("damage"),
            stay_clear=bool(d.get("stayClear")),
        )


def is_open(it: Item) -> bool:
    """A post that says a road reopened."""
    return bool(it.road) and it.road.get("status") == "reopened"   # type: ignore[union-attr]


def is_closure(it: Item) -> bool:
    """Any road post that isn't a reopening: closed, blocked, no travel advised, water, power lines."""
    return bool(it.road) and not is_open(it)
