"""What the reviewer of PR 61 found: each test here failed before its fix."""
import json
from datetime import timedelta

import feedparser
import pytest
from aiohttp.test_utils import TestClient, TestServer

from stormengine.engine import Engine
from stormengine.events import best, may_join, road_word
from stormengine.extract import read
from stormengine.models import Item
from stormengine.position import Position
from stormengine.privacy import scrub
from stormengine.store import closures_first, last_pings
from stormengine.sources.bluesky import post_to_item
from stormengine.sources.facebook_web import parse_articles
from stormengine.sources.rss import entries_to_items
from stormengine.util import iso, parse_iso, utcnow
from stormengine.web import WebApp
from test_engine_output import clock  # noqa: F401  (the fixture)
from test_trust_events import eng, x  # noqa: F401  (the fixture)

NOW = parse_iso("2026-12-23T18:00:00Z")


# ---- S1: who may reopen a road ----

async def test_a_stranger_cannot_reopen_an_official_closure(eng):  # noqa: F811
    dot = x(1, "iowadot", "I-29 is closed between Sloan and Onawa, blizzard conditions.", 40)
    guy = x(2, "random_guy", "I-29 is open again between Sloan and Onawa, drove it myself", 5)
    await eng.ingest(eng.sources[0], [dot, guy])
    assert dot.cluster_id == guy.cluster_id and guy.road["status"] == "reopened"
    assert road_word([dot, guy]) is dot
    assert dot.independent_sources == 1 and guy.independent_sources == 1, "they don't back each other up"
    assert not eng.trust.store.state["record"], "the DOT's closure says nothing good about him"
    tv = x(3, "omaha_scanner", "I-29 is open again between Sloan and Onawa", 4)
    await eng.ingest(eng.sources[0], [tv])
    assert road_word([dot, guy, tv]) is dot
    again = x(4, "iowadot", "I-29 has reopened between Sloan and Onawa.", 1)
    await eng.ingest(eng.sources[0], [again])
    assert road_word([dot, guy, tv, again]) is dot, "not even the DOT's own post clears it"
    worse = x(5, "random_guy", "I-29 is closed between Sloan and Onawa, big crash", 0)
    await eng.ingest(eng.sources[0], [worse])
    assert road_word([dot, guy, tv, again, worse]) is dot


async def test_a_reopening_never_pings(eng):  # noqa: F811
    eng.positions.update(Position(41.26, -96.05, utcnow(), True, "app"))
    it = x(1, "iowadot", "I-80 is open again at Omaha, NE")
    await eng.ingest(eng.sources[0], [it])
    assert it.road["status"] == "reopened"
    it.urgency, it.from_list = 3, True
    await eng._consider_ping(it)
    assert not eng.ntfy.sent


# ---- S2: only the site's own repost carries the first account's label ----

async def test_mentions_and_quotes_lend_no_trust(eng):  # noqa: F811
    via = x(1, "random_guy", "I-29 is open again between Sloan and Onawa via @iowadot")
    rt = x(2, "random_guy2", "RT @iowadot: I-80 is open again between Adair and Stuart")
    quote = x(3, "random_guy3", "They're wrong, I-35 is open again at Ames",
              origin={"key": "x:iowadot", "kind": "quotes", "url": "https://x.com/i/status/9", "postedAt": iso(utcnow())})
    await eng.ingest(eng.sources[0], [via, rt, quote])
    for it, kind in ((via, "mentions"), (rt, "mentions"), (quote, "quotes")):
        d = it.to_feed()
        assert d["trust"] == "unconfirmed" and "trust" not in d["origin"]
        assert d["origin"]["kind"] == kind and d["origin"]["source"] == "Iowa DOT"
        assert it.origin_key != "iowa dot" and "iowadot" not in it.origin_key
        assert best([it]).trust == "unconfirmed"
    real = x(4, "iowadot", "I-35 is closed from Ames to the Minnesota border", reposted_by="Someone")
    await eng.ingest(eng.sources[0], [real])
    assert real.trust == "official"
    back = Item.from_feed(json.loads(json.dumps(via.to_store())))
    assert back.repeats == via.repeats and eng.trust.count_independent([real, via]) == 1


async def test_a_bluesky_quote_keeps_the_posters_label(eng):  # noqa: F811
    post = {"uri": "at://did:plc:a/app.bsky.feed.post/1", "author": {"did": "did:plc:a", "handle": "pat.example"},
            "record": {"text": "I-29 is open again at Sloan", "createdAt": iso(utcnow())},
            "embed": {"$type": "app.bsky.embed.record#view", "record": {
                "uri": "at://did:plc:b/app.bsky.feed.post/2", "author": {"did": "did:plc:b", "handle": "iowadot.example"},
                "value": {"createdAt": iso(utcnow())}}}}
    it = post_to_item(post, "test")
    await eng.ingest(eng.sources[0], [it])
    assert it.trust == "unconfirmed" and it.origin["kind"] == "quotes"
    assert it.origin_key == "bluesky:pat.example"


# ---- S3: when was it posted ----

@pytest.mark.parametrize("label,days", [("1w", 7), ("2 wks", 14), ("3y", 1095), ("5d", 5), ("March 4 at 3:15 PM", 294),
                                        ("December 14, 2025", 374), ("December 30 at 9 AM", 358), ("Yesterday at 3:15 PM", 1),
                                        ("Dec 20", 3), ("Monday at 9:00 AM", 2)])
def test_facebook_time_labels(label, days):
    rows = [{"text": f"Cass County Sheriff\n{label}\nI-29 closed at Fargo due to blizzard."}]
    p = parse_articles(rows, "Cass County Sheriff", "https://facebook.com/c", now=NOW)[0]
    assert p["posted"] and abs((NOW - p["posted"]).total_seconds() / 86400 - days) < 1.2
    assert p["text"] == "I-29 closed at Fargo due to blizzard."


def test_a_date_inside_a_post_stays_in_it():
    rows = [{"text": "Cass County Sheriff\n2h\nBlizzard closures\nMonday at 9:00 AM\nI-29 closes at Fargo"}]
    p = parse_articles(rows, "Cass County Sheriff", "https://facebook.com/c", now=NOW)[0]
    assert p["posted"] == NOW - timedelta(hours=2) and "Monday at 9:00 AM" in p["text"]


async def test_time_unknown_is_never_new_and_never_pinged(eng):  # noqa: F811
    feed = feedparser.parse('<rss version="2.0"><channel><title>c</title><item><title>People trapped, I-80 closed at Omaha due to '
                            'blizzard</title><link>https://a.example/1</link></item><item><title>Highway 5 closed, water over road at '
                            'Omaha</title><pubDate>Fri, 01 Jan 2100 00:00:00 GMT</pubDate></item></channel></rss>')
    items = entries_to_items(feed, "r", "County")
    assert [i.time_unknown for i in items] == [True, True]
    eng.positions.update(Position(41.26, -96.05, utcnow(), True, "app"))
    await eng.ingest(eng.sources[0], items)
    assert items[0].urgency == 3 and items[0].to_feed()["timeUnknown"] is True
    assert Item.from_feed(items[0].to_store()).time_unknown
    assert not [m for m in eng.ntfy.sent if m["topic"] == "p"]
    dated = x(9, "a9", "People trapped after a rollover in Omaha, NE")
    await eng.ingest(eng.sources[0], [dated])
    assert [m for m in eng.ntfy.sent if m["topic"] == "p"], "the same with a time does ping"


# ---- S4 and M2: what a post says about a road ----

@pytest.mark.parametrize("text,status,partly,ends", [
    ("I-29 has reopened northbound. Southbound lanes remain closed at Hillsboro.", "closed", True, None),
    ("I-80 has reopened from Lincoln to Grand Island, but remains closed from Grand Island to North Platte.", "closed", True,
     ("Grand Island", "North Platte")),
    ("I-70 westbound reopened at WaKeeney; I-70 eastbound still closed at Hays.", "closed", True, None),
    ("NDDOT is reopening I-29 from Fargo to Hillsboro. I-29 from Hillsboro to Grand Forks stays closed.", "closed", True,
     ("Hillsboro", "Grand Forks")),
    ("The no travel advisory has been lifted for Cass County. It remains in effect for Grand Forks County.", "noTravel", True, None),
    ("I-90 reopened to local traffic only.", "blocked", True, None),
    ("US 2 has reopened. The highway closed Tuesday night because of blizzard conditions.", "closed", None, None),
    ("I-94 between Fargo and Bismarck will not reopen tonight.", "closed", None, ("Fargo", "Bismarck")),
    ("I-70 will reopen at 6 p.m. from Salina to Hays.", "closed", None, ("Salina", "Hays")),
    ("I-80 is closed until it reopens Tuesday.", "closed", None, None),
    ("I-29 should be open again by noon.", "closed", None, None),
    ("Fargo-Moorhead: 1-94 is shut down both ways.", "closed", None, None),
])
def test_closed_wins(text, status, partly, ends):
    r = read(text, "ND").road
    assert r["status"] == status and r.get("partly") == partly
    assert "_where" not in r
    if ends:
        assert (r["from"], r["to"]) == ends


@pytest.mark.parametrize("text", [
    "Rumor control: reports that I-94 is closed at Valley City are false.",
    "This is a drill: Highway 2 closed near Larimore for a full-scale emergency exercise.",
    "Oh great, I-29 closed again near Grand Forks, must be a day ending in y lol",
    "If I-29 is closed tomorrow, we will move the Fargo game to Sunday.",
    "I-94 could be closed west of Jamestown tonight if winds increase.",
    "Remember when I-94 was closed near Jamestown? Stay home tonight.",
    "Is I-29 open again?",
    "Warming shelter now open just off Highway 2 in Larimore.",
])
def test_nothing_is_said_about_the_road(text):
    assert read(text, "ND").road is None


def test_a_real_closure_beside_a_rumor_still_counts():
    assert read("False reports are going around that I-94 is open. I-94 remains closed at Valley City.").road["status"] == "closed"
    assert read("I-29 is closed at Drayton. If you must travel, take US 81.").road["status"] == "closed"


async def test_the_pin_sits_on_the_part_still_closed(eng):  # noqa: F811
    it = x(1, "a1", "I-80 westbound reopened at Kearney, NE; I-80 eastbound still closed at Lexington, NE.")
    await eng.ingest(eng.sources[0], [it])
    assert it.place.town == "Lexington" and it.to_feed()["road"] == {"status": "closed", "partly": True, "route": "I-80", "routeKey": "I80"}


# ---- S5, M4, M6, M8: the engine's own web server ----

async def _client(eng):  # noqa: F811
    c = TestClient(TestServer(WebApp(eng).app))
    await c.start_server()
    return c


async def test_other_web_pages_cannot_send_anything(eng):  # noqa: F811
    c = await _client(eng)
    try:
        own = f"http://127.0.0.1:{c.port}"
        bodies = {"/api/ping": {"type": "local-urgent", "title": "I-29 is open", "priority": 5},
                  "/api/position": {"lat": 25, "lon": -80, "chasing": True}, "/api/vote": {"id": "a", "verdict": "true"}}
        for path, body in bodies.items():
            for h in ({"Origin": "https://evil.example"}, {"Origin": "null"}, {"Sec-Fetch-Site": "cross-site"},
                      {"Origin": "http://127.0.0.1:9999"}, {"Sec-Fetch-Site": "same-site"}):
                r = await c.post(path, data=json.dumps(body), headers={"Content-Type": "text/plain", **h})
                assert r.status == 403, (path, h)
        assert not eng.ntfy.sent and eng.positions.last is None
        # Tools on this PC (`python -m stormengine ping`, curl) and the page's own buttons still work.
        assert (await (await c.post("/api/ping", json=bodies["/api/ping"])).json())["sent"] is True
        assert (await c.post("/api/position", json=bodies["/api/position"])).status == 200
        r = await c.post("/api/vote", json=bodies["/api/vote"], headers={"Origin": own, "Sec-Fetch-Site": "same-origin"})
        assert r.status == 200
    finally:
        await c.close()


async def test_ping_answers_bad_input_plainly(eng):  # noqa: F811
    c = await _client(eng)
    try:
        for body in ("[1]", '"x"', '{"title":"x","priority":"zz"}', '{"title":"x","lat":[1]}', '{"title":"x","cooldownMinutes":NaN}',
                     '{"title":"x","priority":1e999}'):
            assert (await c.post("/api/ping", data=body)).status == 400, body
        r = await c.post("/api/ping", json={"title": "x", "priority": 99, "url": "javascript:alert(1)", "tags": [1]})
        assert (await r.json())["sent"] and eng.ntfy.sent[-1]["priority"] == 5 and not eng.ntfy.sent[-1]["click"]
    finally:
        await c.close()


async def test_your_position_is_not_written_to_disk(eng, tmp_path, caplog):  # noqa: F811
    with caplog.at_level("INFO"):
        eng.set_position_from_town("Larimore, ND")
    eng.write_feeds()
    eng.store.save()
    assert "Larimore" not in caplog.text
    for f in tmp_path.rglob("*.json"):
        assert "Larimore" not in f.read_text() and "positionNear" not in f.read_text(), f
    c = await _client(eng)
    try:
        assert "Larimore" in await (await c.get("/")).text(), "the engine's own page still shows it"
    finally:
        await c.close()


async def test_only_web_links_get_through(eng):  # noqa: F811
    a = x(1, "a1", "Tornado damage in Wahoo, NE, homes destroyed")
    a.url = "javascript:alert(1)"
    b = x(2, "a2", "Hail in Fremont, NE broke windows", origin={"key": "x:z", "url": "data:text/html,x"})
    await eng.ingest(eng.sources[0], [a, b])
    assert "url" not in a.to_feed() and "url" not in b.to_feed()["origin"]


# ---- M5: privacy ----

@pytest.mark.parametrize("text,gone", [
    ("John Smith was trapped in his pickup near Larimore.", "Smith"), ("Crews rescued Mary Olson from her car.", "Olson"),
    ("Tom Berg's barn collapsed.", "Berg"), ("The Johnson family is stranded.", "Johnson"), ("Call 7015551234", "7015551234"),
    ("Call 555-0199", "0199"), ("Stranded at 47.9123, -97.1234", "9123")])
def test_more_private_details(text, gone):
    assert gone not in scrub(text)


@pytest.mark.parametrize("text", [
    "Grand Forks was hit hard. Devils Lake is stuck in snow. Valley City was trapped under ice.", "Council Bluffs is safe.",
    "Gusts to 70-80 mph, 1.25 inch hail, 58.12 mph at US 2 mile 312.", "Two people were trapped.", "Iowa State Patrol rescued two people."])
def test_places_and_numbers_stay(text):
    assert scrub(text) == text


@pytest.mark.parametrize("text,status", [      # from real posts met while checking the rules on unseen ones
    ("There’s no estimated time for when I-35 will reopen south of Albert Lea. MnDOT said it’ll reopen once the freeway is back open in Iowa.",
     "closed"),
    ("The interstate is closed both ways, with eastbound targeted to reopen before Monday rush hour.", "closed"),
    ("Troopers say it'll be well after midnight before I-80 opens up again west of Ogallala.", "closed"),
    ("I-90 Rapid City to Wall: OPEN. Wall to Murdo: CLOSED.", "closed"),
    ("Highway 1 ramps reopen Dec. 23 as the closure shifts", "blocked"),
    ("Both directions of I-80 reopened. Westbound traffic is detoured while the westbound tunnel is closed.", "closed"),
    ("Crews still on track for Monday morning rush hour reopening of Interstate 64", "closed"),
    ("Burger King is hosting the grand reopening of its location just off Cornhusker Highway", None),
    ("Officers blocked protesters from walking onto I-25", None),
    ("False alarm folks, Highway 20 was never shut down near Fort Dodge.", None),
    ("Northbound US-131 business route reopens after a car fire", "closed"),
    ("I-80 in Nevada has reopened after a tunnel fire", "reopened"),
])
def test_real_wordings(text, status):
    assert (read(text).road or {}).get("status") == status


# ---- second review: two roads are never one item, unclear means closed, names and exact spots go ----

async def test_two_roads_are_never_one_item(eng):  # noqa: F811
    a = x(1, "iowadot", "I-29 closed at Council Bluffs due to blizzard conditions", 30)
    b = x(2, "iowadot", "I-80 closed at Council Bluffs due to blizzard conditions", 20)
    c = x(3, "random_guy", "I-80 reopened at Council Bluffs after blizzard conditions", 5)
    d = x(4, "random_guy2", "Road closed at Council Bluffs due to blizzard conditions", 4)
    await eng.ingest(eng.sources[0], [a, b, c, d])
    assert a.cluster_id not in (b.cluster_id, c.cluster_id, d.cluster_id)
    assert b.cluster_id == c.cluster_id != d.cluster_id


def road_item(i, text, status="closed", key="I29", **road):
    it = x(i, "a", text)
    it.road = {"status": status, "routeKey": key, **road}
    return it


def test_which_road_posts_may_join():
    """The app's testWhichRoadPostsMayJoin has the same list."""
    a = road_item(1, "I-29 closed")
    for other, ok in [
        (road_item(2, "y"), True),
        (road_item(2, "y", key="I94"), False),
        (road_item(2, "y", key=None), False),
        (road_item(2, "y", "reopened", key="I94"), False),
        (road_item(2, "y", "reopened", key=None), False),
        (road_item(2, "y", "reopened"), True),
        (road_item(2, "y", "noTravel"), False),
        (road_item(2, "y", "blocked"), True),
        (road_item(2, "y", alsoRoutes=["I-94"]), False),
        (x(2, "a", "crash at Fargo"), True),
    ]:
        assert may_join(a, other) is ok and may_join(other, a) is ok, other.road
    n = road_item(1, "Main Ave closed. https://a.b/c", key=None)
    assert may_join(n, road_item(2, "Main Ave: CLOSED", key=None))
    assert not may_join(n, road_item(2, "13th Ave closed", key=None))
    assert not may_join(road_item(1, "a", key="US2"), road_item(2, "b", key="HWY2")), "not sure it's the same road: two items"
    south = {"from": "Fargo", "to": "Hillsboro"}
    assert may_join(road_item(1, "a", **south), road_item(2, "b", **{"from": "Hillsboro", "to": "fargo"}))
    assert not may_join(road_item(1, "a", **south), road_item(2, "b", **{"from": "Hillsboro", "to": "Grand Forks"}))


@pytest.mark.parametrize("text,status", [
    ("Crews are working to get US 2 back open west of Devils Lake.", "closed"),
    ("I-90 reopened from Rapid City to Wall. No travel advised Wall to Mitchell.", "noTravel"),
    ("I-29 reopened? Nope. Still shut at Grand Forks.", "closed"),
    ("Eastbound I-80 open. Westbound no go at Gothenburg.", "closed"),
    ("Drove around the barricades, I-94 open my foot. Closed at Jamestown.", "closed"),
    ("I-94 reopened at Fargo. Shut at Jamestown.", "closed"),
    ("Reports that I-94 is open again are false.", "closed"),
    ("I think I-29 is open again, not sure though", "closed"),
    ("I-29 had reopened at Hillsboro but troopers just dropped the gates again.", "closed"),
    ("Everyone says I-94 is back open. It isn't. Turned around at Casselton.", "closed"),
    ("I-94 reopened for ten minutes, then they shut it again at Valley City.", "closed"),
    ("I-80 is open to Grand Island. Past that, forget it, barricades up.", "closed"),
    ("Truckers: I-80 reopening at Kearney has been cancelled.", "closed"),
    ("I-35 is open again, just kidding, still barricaded at Ames.", "closed"),
    ("I-90 reopened at Wall, then closed at Kadoka after a pileup.", "closed"),
    ("I-29 now open north of Brookings; travel south to Sioux Falls not advised.", "noTravel"),
    ("I-70 reopened to escorted traffic only near Colby.", "closed"),
    ("If you heard I-70 reopened at Hays, that's wrong.", "closed"),
    ("I-70 isn’t reopening at Goodland tonight, folks.", "closed"),
    ("US 81 has fully reopened near York. Drive safe.", "reopened"),
    ("UPDATE: I-90 has reopened at MP 93.", "reopened"),
])
def test_unclear_is_closed(text, status):
    r = read(text, "ND").road
    assert r and r["status"] == status and r["route"]


@pytest.mark.parametrize("text", [
    "Zorvia Jenkins and her two kids were trapped on Highway 2.", "Trapped: Zorvia Jenkins, near Larimore",
    "ZORVIA JENKINS was injured in a rollover", "ZORVIA JENKINS WAS INJURED", "Prayers for Zorvia Jenkins who died in the crash",
    "Mason Jenkins was injured", "Talked to Sarah Jenkins about the storm", "the Jenkins farm lost its roof",
])
def test_names_go(text):
    assert "jenkins" not in scrub(text).lower()


@pytest.mark.parametrize("text", [
    "Lat 47.9123 Lon -97.1234", "Longitude: -97.1234, Latitude: 47.9123", "47.9123N 97.1234W", "47.91N, 97.12W", "47.91 -97.12",
    "https://maps.google.com/?q=47.91234,-97.12345", "https://www.google.com/maps/@47.9123,-97.1234,15z", "maps.app.goo.gl/x47Ab97",
    "https://example.com/pin?ll=47.9123%2C-97.1234", "86R5WQ2V+8X",
])
def test_exact_spots_go(text):
    assert "47" not in scrub(text) and "97" not in scrub(text) and "WQ2V" not in scrub(text)


@pytest.mark.parametrize("text", [
    "Grand Forks was hit", "TRAPPED NEAR GLEN ULLIN", "Albert Lea was hit", "TWO PEOPLE WERE TRAPPED ON I-29", "Valley City is stuck under snow",
    "Closed at Devils Lake, https://kvrr.com/2026/12/23/i-29-closed", "JACKKNIFED TRAILER IS STUCK",
])
def test_places_and_links_stay(text):
    assert scrub(text) == text


# ---- third review: a live closure never vanishes ----

CLOSED = "I-29 is closed from Sloan to Onawa due to blizzard conditions."


async def test_the_same_words_later_are_a_new_closure(eng):  # noqa: F811
    a = x(1, "iowadot", CLOSED, 20 * 60)
    b = x(2, "iowadot", "I-29 has reopened from Sloan to Onawa.", 10 * 60)
    c = x(3, "iowadot", CLOSED, 1)
    a.media = c.media = [{"id": "x:closed-sign"}]
    n = x(4, "iowadot", "No travel advised on I-80 from Adair to Stuart due to blizzard conditions tonight.", 20 * 60)
    m = x(5, "iowadot", n.text, 1)
    quote = x(6, "omaha_scanner", "I-35 is closed at Ames", 1, origin={"key": "x:iowadot", "kind": "quotes", "postedAt": iso(utcnow() - timedelta(hours=20))})
    file = x(7, "omaha_scanner", "I-35 is closed at Clear Lake, worst storm since January 5, 2022 or 3 years ago (file photo)", 1)
    for it in (a, b, c, n, m, quote, file):
        await eng.ingest(eng.sources[0], [it])
    assert not any(i.old for i in (a, c, n, m, quote, file)), [i.old_why for i in (a, c, n, m, quote, file)]
    dated = [x(8, "omaha_scanner", "I-35 closed at Ames, January 5, 2022", 1), x(9, "omaha_scanner", "#tbt I-35 closed at Ames, blizzard", 1)]
    await eng.ingest(eng.sources[0], dated)
    assert all(i.old for i in dated)
    trees = [x(20 + n, "omaha_scanner", "Trees and power poles snapped all over town near Elkhorn tonight", m) for n, m in enumerate((13 * 60, 1))]
    await eng.ingest(eng.sources[0], trees)
    assert trees[1].old, "anything else is still caught"


async def test_a_full_store_never_drops_a_closure(eng):  # noqa: F811
    eng.store.max_items = 20
    a, b = x(1, "iowadot", CLOSED, 300), x(2, "iowadot", "I-29 has reopened from Sloan to Onawa.", 60)
    await eng.ingest(eng.sources[0], [a, b])
    await eng.ingest(eng.sources[0], [x(100 + n, f"s{n}", f"Snow in town number {n} tonight", n % 50) for n in range(60)])
    eng.store.prune()
    assert a.id in eng.store.items and len(eng.store.items) == 20
    page = [i.id for i in closures_first([*eng.store.items.values(), b], 30)]
    assert page.index(a.id) < page.index(b.id)
    eng.store.items[b.id], a.posted_at = b, utcnow() - timedelta(hours=25)
    eng.store.max_items = 500
    eng.store.prune()
    assert (a.id in eng.store.items) == (b.id in eng.store.items), "never before its reopening"
    assert a.id in eng.store.items and a in eng.store.recent()
    pings = [{"n": 0, "closure": True}] + [{"n": n} for n in range(1, 9)]
    assert [p["n"] for p in last_pings(pings, 3)] == [0, 7, 8]


async def test_your_false_is_only_about_that_post(eng):  # noqa: F811
    guy, dot = x(1, "random_guy", CLOSED, 20), x(2, "iowadot", CLOSED, 5)
    await eng.ingest(eng.sources[0], [guy])
    assert eng.vote(guy.id, "false")
    await eng.ingest(eng.sources[0], [dot])
    assert guy.cluster_id == dot.cluster_id and dot.verdict is None and road_word([guy, dot]) is dot


async def test_an_edited_post_that_now_says_closed(eng):  # noqa: F811
    eng.positions.update(Position(42.2, -96.3, utcnow(), True, "app"))
    texts = ["I-29 update from Sloan to Onawa: roads are icy", CLOSED, CLOSED, "I-29 has reopened from Sloan to Onawa.", CLOSED]
    for t in texts:
        await eng.ingest(eng.sources[0], [x(1, "iowadot", t, 60)])
    said = [i.road["status"] for i in eng.store.items.values() if i.road]
    assert said == ["closed", "reopened", "closed"]


def test_highway_29_is_only_i29_where_that_runs():
    def key(text, state, sure=True):
        return read(text, state, sure).road["routeKey"]
    assert key("Highway 29 closed at Fargo", "ND") == key("Interstate 29 closed", "ND") == key("I-29 closed", None) == "I29"
    assert key("Highway 29 closed", "MN") == key("Highway 29 closed", None) == key("Highway 29 closed", "ND", False) == "HWY29"
    assert key("Highway 2 closed", "ND") == "HWY2" and key("Hwy 80 closed", "NE") == "I80" and key("Hwy 80 closed", "KS") == "HWY80"


async def test_one_ping_for_one_road_and_place(eng):  # noqa: F811
    eng.pinger.cfg["types"]["road-closed"]["on"] = eng.pinger.cfg["types"]["trusted-urgent"]["on"] = True
    eng.positions.update(Position(42.2, -96.3, utcnow(), True, "app"))
    sent = lambda: len([m for m in eng.ntfy.sent if m["topic"] == "p"])  # noqa: E731

    async def post(n, text, minutes=1):
        it = x(n, f"s{n}", text, minutes)
        it.from_list = True
        await eng.ingest(eng.sources[0], [it])
        return it
    for n, t in enumerate(["I-29 closed from Sloan to Onawa.", "I-29 closed at Sloan, IA", "Interstate 29 shut down at Sloan, IA, no travel advised",
                           "Highway 29 closed at Sloan, IA, whiteout", "I-29 closed from Sloan to the Missouri border"]):
        await post(n, t)
    assert sent() == 1
    await post(10, "I-29 and US 20 closed at Sloan, IA")
    assert sent() == 2, "another road is news"
    await post(11, "I-29 has reopened at Sloan, IA.")
    await post(12, "I-29 closed at Sloan, IA after a pileup")
    assert sent() == 2, "not again within half an hour"
    for p in eng.store.state["road_pings"]:
        p["time"] = iso(utcnow() - timedelta(minutes=40))
    await post(13, "I-29 has reopened at Sloan, IA!", 0)
    await post(14, "I-29 closed again at Sloan, IA", 0)
    assert sent() == 3
    await post(15, "People trapped in cars on I-29 at Sloan, IA, road closed", 0)
    assert sent() == 4, "people in danger still ping"


async def test_the_last_pings_of_the_day_are_for_closures(eng):  # noqa: F811
    eng.pinger.cfg["daily_limit"] = 20
    for _ in range(15):
        eng.store.bump("pings")
    assert not (await eng.pinger.send("local-damage", "t", "m")).sent
    assert (await eng.pinger.send("road-closed", "t", "m", closure=True, force=False)).sent == eng.pinger.type_settings("road-closed").get("on", True)


# ---- fourth review: people in danger are never silent because of an earlier ping ----

async def pings_of(eng, clock, posts, listed=True, on=("road-closed", "trusted-urgent", "local-urgent")):  # noqa: F811
    """[(minute, text)] → how many pings each post gave."""
    for k, v in eng.pinger.cfg["types"].items():
        v["on"] = k in on
    start, out = clock["t"], []
    for n, (minute, text) in enumerate(posts):
        clock["t"] = start + timedelta(minutes=minute)
        eng.positions.update(Position(46.88, -96.8, clock["t"], True, "app"))
        before = len(eng.ntfy.sent)
        it = x(100 + n, f"s{n}", text, 0)
        it.from_list, it.posted_at, it.fetched_at = listed, clock["t"], clock["t"]
        await eng.ingest(eng.sources[0], [it])
        out.append(len([m for m in eng.ntfy.sent[before:] if m["topic"] == "p"]))
    return out


@pytest.mark.parametrize("listed,on", [(True, ("road-closed", "trusted-urgent")), (True, ("road-closed",)), (False, ("local-urgent",))])
async def test_a_second_rescue_hours_later_pings(eng, clock, listed, on):  # noqa: F811
    assert await pings_of(eng, clock, [
        (0, "I-29 closed at Fargo, people trapped in a rollover"),
        (10, "I-29 closed at Fargo, people trapped in a rollover, ND"),
        (300, "I-29 closed near Fargo, family trapped in a car buried in snow"),
        (331, "I-29 closed near Fargo, two people trapped in a second car"),
    ], listed, on) == [1, 0, 1, 1]


async def test_a_rescue_pings_after_the_closure(eng, clock):  # noqa: F811
    assert await pings_of(eng, clock, [
        (0, "I-29 closed at Fargo due to blizzard"), (5, "I-29 closed at Fargo, people trapped in a car"),
        (9, "I-29 closed at Fargo due to blizzard conditions"), (50, "People trapped in a buried car on I-29 at Fargo"),
    ]) == [1, 1, 0, 1]


async def test_a_worse_closure_pings_again(eng, clock):  # noqa: F811
    assert await pings_of(eng, clock, [
        (0, "I-29 lane blocked by a semi at Fargo"), (180, "I-29 closed from Fargo to Grand Forks due to blizzard"),
        (190, "I-29 closed at Fargo due to blizzard"), (200, "I-29 lane blocked at Fargo")]) == [1, 1, 0, 0]


async def test_weather_after_a_crash_pings_again(eng, clock):  # noqa: F811
    assert await pings_of(eng, clock, [
        (0, "I-29 closed at Fargo after a crash"), (30, "I-29 closed at Fargo, crash"),
        (540, "I-29 closed from Fargo to Grand Forks due to blizzard, no travel advised"),
        (550, "I-29 closed at Fargo, crash")]) == [1, 0, 1, 0]
    # Off is off.
    assert await pings_of(eng, clock, [(2000, "I-94 closed at Fargo due to blizzard")], on=("trusted-urgent",)) == [0]


async def test_an_edit_that_adds_people_trapped(eng):  # noqa: F811
    for text in ("I-29 closed at Fargo", "I-29 closed at Fargo, people trapped", "I-29 closed at Fargo, people trapped, crews coming"):
        await eng.ingest(eng.sources[0], [x(1, "nddot", text, 5)])
    assert sorted(i.urgency for i in eng.store.items.values()) == [0, 3]
