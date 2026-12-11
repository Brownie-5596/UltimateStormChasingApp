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
    place: Place | None = None
    urgency: int = 0
    keywords_matched: list[str] = field(default_factory=list)
    cluster_id: str | None = None
    also_from: list[dict[str, Any]] = field(default_factory=list)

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
        if self.place:
            d["place"] = self.place.to_feed()
        if self.also_from:
            d["alsoFrom"] = list(self.also_from)
        return d

    @classmethod
    def from_feed(cls, d: dict[str, Any]) -> "Item":
        return cls(
            id=d["id"], source=d.get("source", ""), source_kind=d.get("sourceKind", ""),
            source_id=d.get("sourceId", ""), text=d.get("text", ""),
            posted_at=parse_iso(d.get("postedAt")) or parse_iso(d.get("fetchedAt")),  # type: ignore[arg-type]
            fetched_at=parse_iso(d.get("fetchedAt")) or parse_iso(d.get("postedAt")),  # type: ignore[arg-type]
            url=d.get("url"), author=d.get("author"), has_photo=bool(d.get("hasPhoto")),
            has_video=bool(d.get("hasVideo")), time_approximate=bool(d.get("timeApproximate")),
            place=Place.from_feed(d.get("place")), urgency=int(d.get("urgency", 0)),
            keywords_matched=list(d.get("keywordsMatched", [])), cluster_id=d.get("clusterId"),
            also_from=list(d.get("alsoFrom", [])),
        )
