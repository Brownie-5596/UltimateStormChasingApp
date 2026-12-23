import json
from datetime import timedelta

import pytest

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.models import Item
from stormengine.position import Position
from stormengine.registry import Entry, SourceRegistry, account_key
from stormengine.sources.bluesky import post_to_item
from stormengine.sources.x_web import media_made, parse_timeline
from stormengine.stormday import StormDay, parse_outlook
from stormengine.trust import newest_date
from stormengine.util import iso, parse_iso, utcnow
from stormengine.warnings import ActiveAlert

CFG = """
home: {places: ["Omaha, NE"]}
sources:
  - {kind: bluesky, name: Test, accounts: [x.example], area: {states: [NE]}}
"""


def entry(name, url, type_, state="NE", counties=(), platform="x", status="verified", **kw):
    return Entry(name=name, platform=platform, url=url, type=type_, state=state, counties=list(counties), status=status,
                 confirmed="https://example.gov", checked="2026-12-23", **kw)


@pytest.fixture
async def eng(tmp_path):
    e = Engine(make_config(CFG, {"NTFY_PING_TOPIC": "p", "NTFY_FEED_TOPIC": "f"}), data_dir=tmp_path)
    reg = SourceRegistry([
        entry("Howard County Sheriff", "https://x.com/HowardSO", "sheriff", counties=["Howard"], center=(41.22, -98.52)),
        entry("Howard County Sheriff", "https://www.facebook.com/HowardSO/", "sheriff", platform="facebook", counties=["Howard"],
              center=(41.22, -98.52)),
        entry("Iowa DOT", "https://x.com/iowadot", "roads", state="IA"),
        entry("Omaha Scanner", "https://x.com/omaha_scanner", "scanner"),
        entry("Maybe Sheriff", "https://x.com/maybe", "sheriff", status="unverified")])
    e.trust.registry = reg
    await e.start()
    for t in e.tasks:
        t.cancel()
    e.ntfy = e.pinger.ntfy = e.publisher.ntfy = FakeNtfy()
    yield e
    await e.stop()


def x(i, handle, text, minutes=5, **kw):
    now = utcnow()
    return Item(id=f"x:{i}", source=handle, source_kind="x", source_id="test", text=text, author=f"@{handle}",
                posted_at=now - timedelta(minutes=minutes), fetched_at=now, url=f"https://x.com/{handle}/status/{i}", **kw)


def test_account_keys():
    assert account_key("https://twitter.com/NWSOmaha?lang=en") == "x:nwsomaha"
    assert account_key("https://www.facebook.com/Adams-County-Emergency-Management-276541543068/") == "facebook:276541543068"
    assert account_key("https://www.facebook.com/people/City-of-Blair-Nebraska/100092227759083/") == "facebook:100092227759083"
    assert account_key("https://facebook.com/profile.php?id=100064702119595") == "facebook:100064702119595"
    assert account_key("https://www.facebook.com/groups/12345") is None
    assert account_key("omaha_scanner", "x") == "x:omaha_scanner"


async def test_trust_labels_and_unverified_entries_do_not_count(eng):
    items = await eng.ingest(eng.sources[0], [
        x(1, "HowardSO", "Highway 281 closed near St. Paul, NE"), x(2, "omaha_scanner", "Crash blocking I-80 at 72nd"),
        x(3, "maybe", "Trees down in Lincoln, NE"), x(4, "someone", "Hail in Norfolk, NE")])
    assert [i.trust for i in items] == ["official", "known", "unconfirmed", "unconfirmed"]
    assert items[0].source == "Howard County Sheriff" and items[0].to_feed()["sourceType"] == "sheriff"


async def test_one_agency_on_two_sites_and_copies_are_one_source(eng):
    a = x(1, "HowardSO", "Two homes destroyed by the tornado near St. Libory, NE. Stay away from the area.", 20)
    b = Item(id="facebook:9", source="page", source_kind="facebook", source_id="fb", source_key="facebook:howardso",
             text="Two homes destroyed by the tornado near St. Libory, NE.", posted_at=utcnow() - timedelta(minutes=15),
             fetched_at=utcnow())
    c = x(3, "copycat", "Two homes destroyed by the tornado near St. Libory, NE. Stay away from the area.", 10)
    await eng.ingest(eng.sources[0], [a, b, c])
    assert {i.cluster_id for i in (a, b, c)} == {a.id} and a.independent_sources == 1
    d = x(4, "omaha_scanner", "Tornado damage near St. Libory NE, several barns gone, crews en route", 5)
    await eng.ingest(eng.sources[0], [d])
    assert d.cluster_id == a.id and a.independent_sources == 2 == d.independent_sources
    # The sheriff backed the scanner up: one checked report, not shown until there are ten.
    assert d.verdict == "backed" and d.track is None
    ev = eng.feedlog
    eng.write_feeds()
    events = ev.since("damage-events", None)["items"]
    assert len(events) == 1 and events[0]["trust"] == "official" and events[0]["posts"] == 4
    assert events[0]["independentSources"] == 2 and events[0]["place"]["precision"] in ("town", "offset")
    assert events[0]["isSurvey"] is False and len(events[0]["links"]) == 3


async def test_repost_counts_as_the_original(eng):
    rt = x(1, "iowadot", "I-29 is closed between Sloan and Onawa", reposted_by="Omaha Scanner")
    via = x(2, "omaha_scanner", "I-29 closed between Sloan and Onawa, via @iowadot")
    await eng.ingest(eng.sources[0], [rt, via])
    assert rt.trust == "official" and via.origin == {"source": "Iowa DOT", "trust": "official"}
    assert rt.cluster_id == via.cluster_id and rt.independent_sources == 1
    assert rt.to_feed()["repostedBy"] == "Omaha Scanner"


def test_x_repost_keeps_who_shared_it_and_hides_unknown_people():
    def tweet(i, handle, text, extra=None):
        return {"__typename": "Tweet", "rest_id": str(i), "core": {"user_results": {"result": {"core": {
            "screen_name": handle, "name": handle.title()}}}}, "legacy": {
                "full_text": text, "created_at": "Tue May 19 01:00:00 +0000 2026", **(extra or {})}}
    orig = tweet(5, "iowadot", "I-29 closed")
    posts = parse_timeline([{"a": tweet(6, "omaha_scanner", "RT", {"retweeted_status_result": {"result": orig}})}])
    assert len(posts) == 1 and posts[0]["handle"] == "iowadot" and posts[0]["reposted_by"] == "Omaha_Scanner"
    post = {"uri": "at://did:plc:abc/app.bsky.feed.post/1", "author": {"did": "did:plc:abc", "handle": "pat.example",
            "displayName": "Pat Example"}, "record": {"text": "Trees down", "createdAt": iso(utcnow())}}
    it = post_to_item(post, "s", "KTIV", listed=False)
    assert it.source == "A post on Bluesky" and it.author is None and "pat" not in json.dumps(it.to_feed()).lower()


async def test_old_posts(eng):
    made = media_made({"id_str": "1866000000000000001"})
    assert made["made"].startswith("2024-12-")
    old_photo = x(1, "a1", "Tornado on the ground near Fremont, NE", media=[made])
    tbt = x(2, "a2", "Throwback to this damage in Blair, NE")
    dated = x(3, "a3", "Storm damage in Wahoo, NE on June 17, 2014")
    first = x(4, "a4", "Roof torn off the machine shed east of Tekamah by strong winds tonight", 60)
    items = await eng.ingest(eng.sources[0], [old_photo, tbt, dated, first])
    assert [i.old for i in items] == [True, True, True, False]
    assert "photo or video is from December" in old_photo.old_why and "June 17, 2014" in dated.old_why
    first.posted_at -= timedelta(days=3)
    eng.trust.store.state["texts"] = {k: [iso(first.posted_at), v[1]] for k, v in eng.trust.store.state["texts"].items()}
    again = x(5, "a5", first.text, 1)
    await eng.ingest(eng.sources[0], [again])
    assert again.old and "same words" in again.old_why
    eng.write_feeds()
    assert not [e for e in eng.feedlog.since("damage-events", None)["items"] if "Wahoo" in e["text"]]
    assert newest_date("until 1/5/2027, first seen Dec. 3, 2026").year == 2027
    assert not eng.ntfy.sent or all(m["topic"] != "p" for m in eng.ntfy.sent)      # old posts never ping


async def test_track_record_needs_ten_and_your_answer_wins(eng):
    items = [x(100 + n, "chaser1", f"Hail in Wahoo, NE report number {n}00 of the evening {w}") for n, w in
             enumerate("alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo".split())]
    await eng.ingest(eng.sources[0], items)
    for i in items[:9]:
        assert eng.vote(i.id, "true")
    assert items[0].track is None and items[0].verdict == "true" and items[10].verdict is None
    eng.vote(items[9].id, "false")
    assert items[0].to_feed()["trackRecord"] == {"checked": 10, "right": 9}
    eng.vote(items[9].id, "true")
    assert items[0].track == {"checked": 10, "right": 10}
    eng.vote(items[9].id, "")
    assert items[0].track is None and items[9].verdict is None
    assert not eng.vote("nope", "true")


async def test_road_event_reopens_and_stays_apart_from_another_stretch(eng):
    a = x(1, "iowadot", "I-29 is closed between Sloan and Onawa because of a crash", 90)
    b = x(2, "omaha_scanner", "Interstate 29 closed from Onawa to Sloan, multiple vehicles", 80)
    c = x(3, "iowadot", "I-29 is closed between Council Bluffs and Missouri Valley", 70)
    d = x(4, "iowadot", "I-29 between Sloan and Onawa has reopened", 5)
    await eng.ingest(eng.sources[0], [a, b, c, d])
    assert a.cluster_id == b.cluster_id == d.cluster_id != c.cluster_id
    assert d.road["status"] == "reopened" and d.urgency <= 1


async def test_list_pings_are_off_until_turned_on(eng):
    eng.positions.update(Position(41.1, -98.5, utcnow(), True, "app"))
    it = x(1, "HowardSO", "Two people trapped, power lines down across Highway 281 near St. Libory, NE")
    it.from_list = True
    await eng.ingest(eng.sources[0], [it])
    assert it.urgency == 3 and not [m for m in eng.ntfy.sent if m["topic"] == "p"]
    eng.pinger.cfg["types"]["trusted-urgent"]["on"] = True
    it2 = x(2, "HowardSO", "Rollover with injuries on Highway 11 near St. Paul, NE")
    it2.from_list = True
    await eng.ingest(eng.sources[0], [it2])
    assert len([m for m in eng.ntfy.sent if m["topic"] == "p"]) == 1


async def test_which_listed_sources_are_followed(eng):
    howard = lambda: [w for e, w in eng.listed_sources()
                      if e.name == "Howard County Sheriff" and e.platform == "x"]  # noqa: E731
    assert howard() == []
    eng.positions.update(Position(41.2, -98.4, utcnow(), True, "app"))
    assert howard() == ["near"]
    # From York, driving west: ahead. Driving east: not followed.
    eng.positions.last = eng.positions._from = None
    eng.positions.update(Position(40.87, -96.9, utcnow() - timedelta(minutes=10), True, "app"))
    assert howard() == []
    eng.positions.update(Position(40.9, -97.1, utcnow(), True, "app"))
    assert 250 < eng.positions.heading < 300 and howard() == ["ahead"]
    eng.positions.heading = 90
    assert howard() == []


def test_storm_day_starts_the_evening_before():
    ring = [[-100, 40], [-95, 40], [-95, 43], [-100, 43], [-100, 40]]
    data = {"features": [{"properties": {"LABEL": "SLGT", "VALID": "202605181200", "EXPIRE": "202605191200"},
                          "geometry": {"type": "MultiPolygon", "coordinates": [[ring]]}},
                         {"properties": {"LABEL": "TSTM", "VALID": "202605181200", "EXPIRE": "202605191200"},
                          "geometry": {"type": "Polygon", "coordinates": [[[-120, 30], [-80, 30], [-80, 49], [-120, 30]]]}}]}
    s = StormDay()
    s.outlooks = [parse_outlook(data, 2)]
    assert s.reason(41.2, -96, now=parse_iso("2026-05-17T12:00:00Z")) is None        # the morning before: too early
    assert s.reason(41.2, -96, now=parse_iso("2026-05-17T23:00:00Z")) == "SPC Slight risk tomorrow"
    assert s.reason(41.2, -96, now=parse_iso("2026-05-18T18:00:00Z")) == "SPC Slight risk today"
    assert s.reason(47.9, -97, now=parse_iso("2026-05-18T18:00:00Z")) is None        # only general thunder there
    assert s.reason(41.2, -96, now=parse_iso("2026-05-19T13:00:00Z")) is None


async def test_storm_day_follows_official_sources_only(eng):
    eng.trust.registry.entries.append(entry("Howard Radio", "https://x.com/howardradio", "radio", counties=["Howard"],
                                            center=(41.22, -98.52)))
    eng.cfg.data["trusted_sources"]["home_radius_miles"] = 200
    eng.warnings.update([ActiveAlert("1", "Winter Storm Watch", "", "", "", {"31093"}, [], [], utcnow() + timedelta(hours=30),
                                     extra={"onset": iso(utcnow() + timedelta(hours=10))})], set())
    eng.trust.registry.entries[0].fips = {"31093"}
    eng.trust.registry.entries[-1].fips = {"31093"}
    assert {(e.name, w) for e, w in eng.listed_sources()} == {("Howard County Sheriff", "storm day")}


async def test_real_posts_become_events(eng):
    posts = json.loads((FIXTURES / "real_posts_bluesky.json").read_text())["posts"]
    tornado = [p for p in posts if "Libory" in p["record"]["text"]]
    last = max(parse_iso(p["record"]["createdAt"]) for p in tornado)
    shift = utcnow() - timedelta(minutes=5) - last
    items = []
    for p in tornado:
        it = post_to_item(p, "test")
        it.posted_at = parse_iso(p["record"]["createdAt"]) + shift
        items.append(it)
    await eng.ingest(eng.sources[0], items)
    assert all(i.place and i.place.state == "NE" and i.place.county == "Howard" for i in items if i.damage)
    eng.write_feeds()
    events = eng.feedlog.since("damage-events", None)["items"]
    assert sum(e["posts"] for e in events) == 4 and all("Libory" in e["place"]["name"] for e in events)
