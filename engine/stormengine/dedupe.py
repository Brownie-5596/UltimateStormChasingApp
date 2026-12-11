"""Groups reports of the same thing from different sources into one cluster (spec 04's merge rule):
close in time, close in place (or no place to compare), and similar words. Reposts with near-identical text merge
whatever the place.
"""
from __future__ import annotations

import re
from datetime import timedelta

from .models import Item
from .util import miles_between

STOP = set("""
the a an and or of in on at to for from by with near is are was were be been has have had this that it its as
just now our we you your they their there here into out up down per via after before over under about
""".split())
_URL = re.compile(r"https?://\S+")


def tokens(text: str) -> set[str]:
    text = _URL.sub(" ", (text or "").lower())
    return {w for w in re.findall(r"[a-z0-9]+", text) if len(w) >= 3 and w not in STOP}


def numbers(text: str) -> set[str]:
    """Numbers that tell events apart (times, addresses, highway numbers), not years."""
    found = set(re.findall(r"\d+", _URL.sub(" ", text or "")))
    return {n for n in found if not re.fullmatch(r"(19|20)\d\d", n)}


def similarity(a: set[str], b: set[str]) -> float:
    """Overlap of the smaller word set (1.0 = one post's words all appear in the other)."""
    if not a or not b:
        return 0.0
    return len(a & b) / min(len(a), len(b))


class Deduper:
    def __init__(self, window_minutes: float = 30, distance_miles: float = 6, threshold: float = 0.5):
        self.window = timedelta(minutes=window_minutes)
        self.distance = distance_miles
        self.threshold = threshold

    def find_cluster(self, item: Item, recent: list[Item]) -> Item | None:
        """Returns the earlier item `item` duplicates, or None."""
        tk, nums = tokens(item.text), numbers(item.text)
        best: tuple[float, Item] | None = None
        for other in recent:
            if other.id == item.id or abs(other.posted_at - item.posted_at) > self.window:
                continue
            ot = tokens(other.text)
            onums = numbers(other.text)
            if (nums - onums) and (onums - nums):
                continue  # "72nd and Dodge" vs "120th and Maple", or two products issued at different times
            sim, shared = similarity(tk, ot), len(tk & ot)
            place = self._place_match(item, other)
            if place is False:
                continue
            if place is True:
                ok = sim >= self.threshold and shared >= 3
            else:  # no places to compare: the words have to be much closer
                ok = sim >= max(0.9, self.threshold) and shared >= 4
            if ok and (best is None or sim > best[0]):
                best = (sim, other)
        return best[1] if best else None

    def _place_match(self, a: Item, b: Item) -> bool | None:
        """True = same area, False = clearly different places, None = can't tell."""
        pa, pb = a.place, b.place
        if not pa or not pb or pa.precision == "area" or pb.precision == "area":
            return None
        if pa.county_fips and pa.county_fips == pb.county_fips:
            return True
        return miles_between(pa.lat, pa.lon, pb.lat, pb.lon) <= self.distance
