"""Pings about new National Weather Service graphics."""
import copy
import json
from datetime import timedelta

import pytest

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.pings import Pinger
from stormengine.position import Position
from stormengine.sources.nws_graphics import KIND, NWSGraphicsSource, nearest_offices, read_stories
from stormengine.util import iso, parse_iso, utcnow

REAL = json.loads((FIXTURES / "nws_weatherstories.json").read_text())
THEN = parse_iso("2026-12-23T12:00:00Z")


def story(title, minutes_ago=1, **k):
    now = utcnow()
    return {"officeId": "OAX", "startTime": iso(now), "endTime": iso(now + timedelta(hours=9)), "title": title,
            "updateTime": iso(now - timedelta(minutes=minutes_ago)), "description": "Heavy snow. " * 60, "altText": "",
            "priority": False, "order": 1, "download": f"https://api.weather.gov/{title.replace(' ', '')}", **k}


@pytest.fixture
def src(tmp_path):
    eng = Engine(make_config('home: {places: ["Omaha, NE"]}'), data_dir=tmp_path)
    eng.pinger = Pinger(eng.cfg.get("pings"), FakeNtfy(), eng.store, eng.budget, "p")
    s = NWSGraphicsSource({"id": "g", "name": "NWS graphics"}, eng)
    s.up = {"OAX": []}

    async def get(office):
        if isinstance(s.up.get(office), Exception):
            raise s.up[office]
        return {"stories": s.up.get(office, [])}
    s._get = get
    s.sent = eng.pinger.ntfy.sent
    return s


def later(src):
    """The 10 minutes since the last ping are over."""
    src.engine.store.state["pinged"].clear()


def test_real_answer():
    a, b = read_stories(REAL, THEN)
    assert a["title"] == "Snowfall Totals - Tonight & Wednesday" and a["picture"].startswith("https://api.weather.gov/offices/OAX/")
    assert b["title"].startswith("Brisk Wind Chills")
    assert read_stories(REAL, parse_iso("2026-12-24T12:00:00Z")) == []      # expired
    changed = copy.deepcopy(REAL)
    changed["stories"][0]["updateTime"] = "2026-12-23T11:00:00+00:00"
    assert [s["sig"] for s in read_stories(changed, THEN)] == [read_stories(changed, THEN)[0]["sig"], b["sig"]]
    assert read_stories(changed, THEN)[0]["sig"] != a["sig"]


def test_empty_null_and_repeated():
    for d in (None, [], {}, {"stories": None}, {"stories": [None, {}, {"title": None, "description": None}]}):
        assert read_stories(d, THEN) == []
    bare = dict.fromkeys(REAL["stories"][0], None) | {"title": "Snow"}
    (one,) = read_stories({"stories": [bare, dict(bare)]}, THEN)
    assert one["title"] == "Snow" and one["picture"] is None and one["when"] is None


def test_offices():
    assert nearest_offices([(47.9, -97.1)])[0] == "FGF" and len(nearest_offices([(47.9, -97.1)])) == 4
    assert set(nearest_offices([(47.92, -97.03), (41.26, -95.93)])[:2]) == {"FGF", "OAX"}
    assert nearest_offices([]) == []


async def test_pings_only_what_is_new(src):
    src.up["OAX"] = [story("Old one")]
    await src.poll()
    await src.poll()
    assert src.sent == []
    src.up["OAX"] = [story("Old one"), story("Snow totals")]
    src.up["OAX"][0]["updateTime"] = src.up["OAX"][0]["updateTime"]
    await src.poll()
    (p,) = src.sent
    assert p["title"] == "NWS Omaha: Snow totals" and p["priority"] == 3 and len(p["message"]) <= 300
    assert p["click"] == "https://www.weather.gov/oax/weatherstory" and p["attach"] == "https://api.weather.gov/Snowtotals"
    later(src)
    await src.poll()
    assert len(src.sent) == 1


async def test_updates_are_combined_and_ten_minutes_apart(src):
    await src.poll()
    src.up["OAX"] = [story("A")]
    await src.poll()
    src.up["OAX"] = [story("A", 0, updateTime=iso(utcnow() + timedelta(seconds=5))), story("B"), story("C", download=None)]
    await src.poll()
    assert len(src.sent) == 1       # too soon
    later(src)
    await src.poll()
    assert src.sent[1]["title"] == "NWS Omaha: 3 new graphics" and "• B:" in src.sent[1]["message"] and src.sent[1]["attach"]
    later(src)
    await src.poll()
    assert len(src.sent) == 2


async def test_limits(src):
    src.max_a_day = 2
    await src.poll()
    for n in range(4):
        src.up["OAX"] = [story(f"N{n}")]
        await src.poll()
        later(src)
    assert len(src.sent) == 2 and src.engine.store.count(KIND) == 2
    # From before the PC was switched on: no news.
    src.max_a_day = 12
    src.up["OAX"] = [story("Stale", 60 * 8)]
    await src.poll()
    assert len(src.sent) == 2
    src.engine.pinger.cfg["types"]["nws-graphics"]["on"] = False
    src.up["OAX"] = [story("Off")]
    await src.poll()
    src.engine.pinger.cfg["types"]["nws-graphics"]["on"] = True
    await src.poll()
    assert len(src.sent) == 2


async def test_quiet_hours(src):
    await src.poll()
    now = utcnow().astimezone()
    src.engine.pinger.cfg["quiet_hours"] = {"start": f"{now - timedelta(hours=1):%H:%M}", "end": f"{now + timedelta(hours=1):%H:%M}",
                                            "let_through_priority": 5}
    src.up["OAX"] = [story("Night")]
    await src.poll()
    src.engine.pinger.cfg["quiet_hours"] = {}
    later(src)
    await src.poll()
    assert src.sent == []


async def test_follows_the_app_and_survives_one_broken_office(src):
    src.engine.positions.update(Position(46.8, -100.8, utcnow(), True, "app"))
    src.up["ABR"] = TimeoutError("slow")
    await src.poll()
    assert src.note.startswith("watching Bismarck") and "Omaha" not in src.note
    src.up = dict.fromkeys(src.offices(), TimeoutError("slow"))
    with pytest.raises(TimeoutError):
        await src.poll()


async def test_graphics_never_use_up_the_warnings_share(src):
    engine = src.engine
    before = engine.store.count("pings")
    r = await engine.pinger.send("nws-graphics", "NWS Omaha: Snow", "Snow", priority=3)
    assert r.sent and engine.store.count("pings") == before
    r = await engine.pinger.send("nws-winter", "Blizzard Warning", "Now", priority=4)
    assert r.sent and engine.store.count("pings") == before + 1
