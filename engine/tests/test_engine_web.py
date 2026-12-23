import json
from datetime import timedelta

from aiohttp.test_utils import TestClient, TestServer

from conftest import FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.models import Item
from stormengine.position import Position
from stormengine.sources.base import Source
from stormengine.util import utcnow
from stormengine.web import WebApp

CFG = """
home: {places: ["Omaha, NE"]}
pings: {types: {local-urgent: {on: true, near_miles: 30}}}
sources:
  - kind: rss
    name: Test feed
    url: https://example.com/feed.xml
    area: {near: "Omaha, NE"}
    exclude_keywords: [ignore me]
"""
ENV = {"NTFY_PING_TOPIC": "p", "NTFY_FEED_TOPIC": "f", "NTFY_POSITION_TOPIC": "", "ENGINE_API_TOKEN": "secret"}


async def _engine(tmp_path):
    eng = Engine(make_config(CFG, ENV), data_dir=tmp_path)
    await eng.start()
    for t in eng.tasks:  # don't really poll the example feed
        t.cancel()
    fake = FakeNtfy()
    eng.ntfy = eng.pinger.ntfy = eng.publisher.ntfy = fake
    return eng, fake


def _item(i, text, minutes=1):
    now = utcnow()
    return Item(id=f"rss:{i}", source="Omaha Scanner", source_kind="rss", source_id="test-feed", text=text,
                posted_at=now - timedelta(minutes=minutes), fetched_at=now, url=f"https://example.com/{i}")


async def test_ingest_places_ranks_merges_and_pings(tmp_path):
    eng, fake = await _engine(tmp_path)
    try:
        src: Source = eng.sources[0]
        eng.positions.update(Position(41.26, -96.05, utcnow(), True, "app"))
        new = await eng.ingest(src, [
            _item(1, "Two people trapped after a rollover at 72nd and Dodge"),
            _item(2, "Rollover at 72nd and Dodge, two people trapped in the vehicle", 0),
            _item(3, "ignore me please"),
            _item(4, "Old post about hail", minutes=60 * 30),
        ])
        assert [i.id for i in new] == ["rss:1", "rss:2"]
        a, b = new
        assert a.urgency == 3 and a.keywords_matched == ["trapped", "rollover"]
        assert a.place.precision == "area" and a.place.name == "near Omaha, NE"
        assert b.cluster_id == a.id and a.also_from[0]["id"] == "rss:2"
        pings = [m for m in fake.sent if m["topic"] == "p"]
        assert len(pings) == 1 and pings[0]["priority"] == 5 and pings[0]["click"] == "https://example.com/1"
        assert "0 mi from you" in pings[0]["title"]
        # Same items again: nothing new.
        assert await eng.ingest(src, [_item(1, "x")]) == []
        # The feed topic gets the new items right away (urgent), in the documented envelope.
        await eng.publisher.flush()
        feed_msgs = [json.loads(m["message"]) for m in fake.sent if m["topic"] == "f"]
        reports = [e for e in feed_msgs if e["feed"] == "local-reports"]
        assert reports and {i["id"] for i in reports[0]["items"]} == {"rss:1", "rss:2"}
        eng.write_feeds()
        env = json.loads((tmp_path / "feeds" / "local-reports.json").read_text())
        assert env["format"] == "ultimate-chase-feed" and env["version"] == 1
        item = next(i for i in env["items"] if i["id"] == "rss:1")
        for key in ("source", "sourceKind", "text", "postedAt", "fetchedAt", "urgency", "urgencyLabel",
                    "clusterId", "place", "hasPhoto", "hasVideo", "keywordsMatched"):
            assert key in item
        pings_feed = json.loads((tmp_path / "feeds" / "engine-pings.json").read_text())
        assert pings_feed["items"][0]["type"] == "local-urgent"
    finally:
        await eng.stop()


async def test_far_away_urgent_reports_do_not_ping(tmp_path):
    eng, fake = await _engine(tmp_path)
    try:
        eng.positions.update(Position(47.92, -97.09, utcnow(), True, "app"))  # Grand Forks
        await eng.ingest(eng.sources[0], [_item(9, "People trapped in Lincoln, NE after a collapse")])
        assert not [m for m in fake.sent if m["topic"] == "p"]
    finally:
        await eng.stop()


async def test_web_access_rules(tmp_path):
    eng, fake = await _engine(tmp_path)
    web = WebApp(eng)
    client = TestClient(TestServer(web.app))
    await client.start_server()
    try:
        r = await client.get("/feeds/local-reports.json")
        assert r.status == 200 and (await r.json())["feed"] == "local-reports"
        assert (await client.get("/feeds/secret.json")).status == 404
        # Written by the initiation timing tool (spec 15): missing until that has run, then handed out as is.
        assert (await client.get("/feeds/initiation-timing.json")).status == 404
        (eng.publisher.dir / "initiation-timing.json").write_text('{"feed": "initiation-timing", "items": []}')
        assert (await (await client.get("/feeds/initiation-timing.json")).json())["feed"] == "initiation-timing"
        # Through a proxy (Tailscale serve), the admin page and API need the password / token.
        assert (await client.get("/", headers={"X-Forwarded-For": "100.1.2.3"})).status == 401
        r = await client.post("/api/ping", json={"title": "Hi"}, headers={"X-Forwarded-For": "100.1.2.3"})
        assert r.status == 401
        r = await client.post("/api/ping", json={"type": "first-storm", "title": "Tower going up W of you"},
                              headers={"Authorization": "Bearer secret", "X-Forwarded-For": "100.1.2.3"})
        assert (await r.json())["sent"] is True
        r = await client.post("/api/position", json={"lat": 41.2627, "lon": -96.0535},
                              headers={"Authorization": "Bearer secret"})
        assert (await r.json())["ok"] and eng.positions.last.lat == 41.26
        # From this PC: the page opens, but buttons need the page's form code.
        assert (await client.get("/")).status == 200
        r = await client.post("/do/test-ping", data={"form": "wrong"})
        assert r.status == 403
        r = await client.post("/do/chasing", data={"form": web.form_token, "on": "1"}, allow_redirects=False)
        assert r.status == 303 and eng.positions.manual_chasing
        r = await client.post("/config", data={"form": web.form_token, "text": "sources: [oops"})
        assert "Not saved" in await r.text()
    finally:
        await client.close()
        await eng.stop()
