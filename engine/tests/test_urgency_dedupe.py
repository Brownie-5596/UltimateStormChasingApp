from datetime import timedelta

from stormengine.config import DEFAULTS
from stormengine.dedupe import Deduper
from stormengine.models import Item, Place
from stormengine.urgency import UrgencyRules
from stormengine.util import utcnow

RULES = UrgencyRules.from_config(DEFAULTS["urgency"])


def test_tiers():
    assert RULES.rank("Two people trapped in vehicle") == (3, ["trapped"])
    assert RULES.rank("Power lines down on Dodge St")[0] == 3
    assert RULES.rank("tornado on the ground near Hooper")[0] == 3
    assert RULES.rank("Golf ball hail in Fremont") == (2, ["hail"])
    assert RULES.rank("Flooding on Hwy 75")[0] == 2
    assert RULES.rank("Rain moving in")[0] == 1
    assert RULES.rank("Car fire on I-80")[0] == 0


def test_negations():
    assert RULES.rank("Non-injury accident on I-80")[0] == 0
    assert RULES.rank("No injuries reported, trees down") == (2, ["trees down"])
    assert RULES.rank("driver was not injured")[0] == 0


def test_stems():
    assert RULES.rank("several people injured")[0] == 3
    assert RULES.rank("barn collapsed")[0] == 3


def _item(i, text, minutes=0, place=None, kind="x"):
    now = utcnow()
    return Item(id=f"t:{i}", source=f"S{i}", source_kind=kind, source_id="s", text=text,
                posted_at=now - timedelta(minutes=minutes), fetched_at=now, place=place)


def test_same_event_from_two_sources_merges():
    p1 = Place("Larimore, ND", 47.909, -97.627, "town", county_fips="38035")
    p2 = Place("2 mi N of Larimore, ND", 47.94, -97.627, "offset", county_fips="38035")
    a = _item(1, "Large tree down blocking Highway 2 near Larimore, power lines down", 10, p1)
    b = _item(2, "Power lines down and a large tree across Highway 2 north of Larimore", 0, p2)
    assert Deduper().find_cluster(b, [a]) is a


def test_different_places_or_numbers_or_times_do_not_merge():
    d = Deduper()
    a = _item(1, "Crash with injuries at 72nd and Dodge", 5)
    b = _item(2, "Crash with injuries at 120th and Maple", 0)
    assert d.find_cluster(b, [a]) is None
    om = Place("Omaha, NE", 41.26, -96.05, "town", county_fips="31055")
    gf = Place("Grand Forks, ND", 47.92, -97.09, "town", county_fips="38035")
    assert d.find_cluster(_item(3, "Trees down in town, power out", 0, gf), [_item(4, "Trees down in town, power out", 0, om)]) is None
    old = _item(5, "Large tree down blocking Highway 2 near Larimore", 120, gf)
    assert d.find_cluster(_item(6, "Large tree down blocking Highway 2 near Larimore", 0, gf), [old]) is None


def test_templated_bot_posts_from_two_offices_do_not_merge():
    d = Deduper()
    a = _item(1, "OAX issues Area Forecast Discussion (AFD) at Dec 11, 12:24 PM CST via IEMbot Additional Details Here.")
    b = _item(2, "FGF issues Area Forecast Discussion (AFD) at Dec 11, 11:56 AM CST via IEMbot Additional Details Here.")
    assert d.find_cluster(b, [a]) is None


def test_repost_with_no_place_merges():
    d = Deduper()
    a = _item(1, "Confirmed tornado on the ground moving northeast toward the river crossing", 3)
    b = _item(2, "Confirmed tornado on the ground moving northeast toward the river crossing", 0)
    assert d.find_cluster(b, [a]) is a
