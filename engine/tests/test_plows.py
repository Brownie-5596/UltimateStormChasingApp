"""The plow recorder: each state's answer, which pieces of road count as driven, restarts, gaps and the feed."""
import json
import time

import pytest
from aiohttp.test_utils import TestClient, TestServer

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine import plowlog
from stormengine.config import load_config
from stormengine.engine import Engine
from stormengine.plowlog import NO_ROUTE, BadAnswer, Fix, PlowLog, Roads, route_name
from stormengine.sources.plows import PlowSource
from stormengine.web import WebApp

REAL = json.loads((FIXTURES / "plow_feeds.json").read_text())
T = 1_798_050_000
MI = 1 / 69.05                     # a mile in degrees latitude
ME = MI / 0.7431                   # and longitude, at 42 N


def road(route, *points):
    """Miles east and north of 42 N 96 W."""
    return route, [[-96 + x * ME, 42 + y * MI] for x, y in points]


def at(minutes, x, y, route=None, **k):
    return Fix(T + minutes * 60, 42 + y * MI, -96 + x * ME, route, **k)


def roads(*lines):
    r = Roads()
    r.add(list(lines))
    return r


US20 = road("US 20", (-10, 0), (10, 0))
IA31 = road("IA 31", (0, -10), (0, 10))


def drove(r, a, b):
    return sorted((p.route, round((p.mid[0] + 96) / ME, 1), round((p.mid[1] - 42) / MI, 1), d) for p, d, _ in r.passes(a, b))


# ---- each state's answer ----
def test_north_dakota():
    t = plowlog.parse_nd(REAL["ND"])
    (fixes,) = t.values()
    truck = fixes[0]
    assert len(fixes) == 4 and (truck.lat, truck.lon, truck.heading, truck.speed) == (46.86183, -100.94479, 299, 63)
    assert truck.t == 1798048559       # 17:55:59 UTC from messageTime, not the 6 hours later of messageTimeTS
    ((route, line),) = plowlog.road_lines("ND", REAL["ND_roads"])
    assert route == "I-194" and len(line) > 2


def test_minnesota():
    fixes = plowlog.parse_mn(REAL["MN"])["b4E2-i"]
    assert len(fixes) == 4 and {f.route for f in fixes} == {"MN 25"}
    assert fixes[0][:3] == (1798048086, 46.0938683, -94.1034241) and fixes[1].t == 1798047027
    assert [r for r, _ in plowlog.road_lines("MN", REAL["MN_roads"])] == ["MN 210"]     # not the road work


def test_iowa():
    t = plowlog.parse_ia(REAL["IA"])
    assert t["A31381"][0] == Fix(1798049456.516, 42.471873, -95.144382, "US 71", 297, 29.818)
    assert t["A32827"][0].route == "I-80" and t["A32834"][0].route.startswith("RAMP")
    p = plowlog.parse_ia_photos(REAL["IA_photos"])["A35801"][0]
    assert (p.t, p.lat, p.route, p.heading) == (1798048498.994, 41.027965, "JEFFEREYS DR", 253)
    assert plowlog.road_lines("IA", REAL["IA_roads"])[0][0] == "I-129"


def test_nebraska_and_kansas():
    ne, ks = plowlog.parse_511(REAL["NE"], "NE"), plowlog.parse_511(REAL["KS"], "KS")
    assert ne["avl/22079"] == [Fix(1798048287, 41.19931, -95.94918, "US 75")]
    assert ks["avl/2644138"][0].route == "I-35" and ks["avl/2644138"][0].t == 1798049473
    lines = plowlog.road_lines("NE", REAL["NE_roads"])
    assert [r for r, _ in lines] == ["NE 2", "NE 2"] and lines[0][1][0] == [-98.26456, 40.87101]    # Grand Island
    assert plowlog.road_lines("KS", REAL["KS_roads"])[0][0] == "KS 173"
    # The two directions of a highway become one piece of road.
    assert len(roads(*lines).pieces) == 4 == len(roads(lines[0]).pieces)
    # Hidden detour lines aren't the highway.
    REAL_ = json.loads(json.dumps(REAL["KS_roads"]))
    REAL_["data"]["mapFeaturesQuery"]["mapFeatures"][0]["features"][0]["properties"]["strokeColor"] = "#4287F5"
    assert plowlog.road_lines("KS", REAL_) == []


def test_broken_answers_say_so():
    for parse in (plowlog.parse_nd, plowlog.parse_mn, plowlog.parse_ia, lambda d: plowlog.parse_511(d, "NE")):
        for bad in (None, [], {}, {"error": {"code": 400}}, {"data": None}):
            with pytest.raises(BadAnswer):
                parse(bad)
        # Half-empty rows are skipped.
        assert plowlog.parse_mn({"features": [{"properties": None}, {"properties": {"vehicleName": "a", "statuses": None}}]}) == {}


def test_route_names():
    assert [route_name(s, "KS") for s in ("I 35", "K-96", "US 81 Business", "Abie Spur", "", None)] == \
        ["I-35", "KS 96", "US 81 Business", "Abie Spur", None, None]
    assert route_name("I 94B", "ND") == "I-94B"


# ---- what counts as driven ----
def test_road_is_cut_into_pieces_of_a_mile():
    r = roads(US20)
    assert len(r.pieces) == 20
    r.add([road("US 20", (10, 0.05), (-10, 0.05))])     # the other side of the highway, and tomorrow's refresh
    assert len(r.pieces) == 20
    assert {p.key for p in Roads.load(json.loads(json.dumps(r.dump()))).pieces.values()} == set(r.pieces)


def test_drives_east_past_a_crossing_road():
    r = roads(US20, IA31)
    got = drove(r, at(0, -2, 0), at(4, 2, 0))
    assert got == [("US 20", x, 0, "E") for x in (-1.5, -.5, .5, 1.5)]
    times = sorted(t - T for _, _, t in r.passes(at(0, -2, 0), at(4, 2, 0)))
    assert times == pytest.approx([30, 90, 150, 210], abs=2)
    assert {d for *_, d in drove(r, at(0, 2, 0), at(4, -2, 0))} == {"W"}
    # Never past the last position, though the next piece's middle is close.
    assert [g[1] for g in drove(r, at(0, 0, 0), at(3, 2.4, 0))] == [.5, 1.5]


def test_crossing_or_turning_is_not_driving_along():
    r = roads(US20, IA31)
    assert drove(r, at(0, 0, -2, "IA 31"), at(4, 0, 2, "IA 31")) == [("IA 31", 0, y, "N") for y in (-1.5, -.5, .5, 1.5)]
    assert drove(r, at(0, -2, 0, "US 20"), at(4, 0, 2, "IA 31")) == []      # turned the corner: which way isn't known
    assert drove(r, at(0, -2, 0), at(4, 0, 2)) == []
    # Between two crossings, heading across the highway at both ends.
    assert drove(r, at(0, 2, 0, heading=0, speed=30), at(4, 4, 0, heading=180, speed=30)) == []


def test_parallel_and_unknown_roads():
    near = roads(US20, road("IA 5", (-10, .12), (10, .12)))
    assert drove(near, at(0, -2, .06), at(4, 2, .06)) == []                 # could be either
    assert {g[0] for g in drove(near, at(0, -2, .06, "IA 5"), at(4, 2, .06, "IA 5"))} == {"IA 5"}
    r = roads(US20)
    assert drove(r, at(0, -2, .5), at(4, 2, .5)) == []                      # a county road half a mile north
    assert drove(r, at(0, -2, .5, "US 20"), at(4, 2, .5, "US 20")) == []
    assert drove(r, at(0, -2, 0, NO_ROUTE), at(4, 2, 0, NO_ROUTE)) == []    # the state says: a street
    assert drove(r, at(0, -2, 0, "RAMP: I 80 W TO US 20"), at(4, 2, 0, "US 20")) == []
    # One route on two roads side by side (an old and a new alignment): not known which.
    two = roads(US20, road("US 20", (-2, .5), (2, .5)))
    assert drove(two, at(0, -2, 0, "US 20"), at(4, 2, 0, "US 20")) == []


def test_steps_that_say_nothing():
    r = roads(US20)
    a = at(0, -2, 0)
    assert drove(r, a, at(16, 2, 0)) == []          # 16 minutes apart
    assert drove(r, a, at(14, -1.5, 0)) == []       # 2 mph
    assert drove(r, a, at(12, 0, 0)) == []          # 10 mph for 12 minutes: it may have been elsewhere in between
    assert drove(r, a, at(2, 2, 0)) == []           # 120 mph: a wrong position
    assert drove(r, a, at(1, -1.9, 0)) == []        # hardly moved
    assert drove(r, a, at(0, 2, 0)) == [] and drove(r, at(4, 2, 0), a) == []


def test_without_a_road_map_only_short_straight_bits():
    (p, d, t), = Roads().passes(at(0, 0, 0, "US 20"), at(2, 1, 0, "US 20"))
    assert (p.route, d, t, len(p.line)) == ("US 20", "E", T + 60, 2)
    assert Roads().passes(at(0, 0, 0, "US 20"), at(4, 2, 0, "US 20")) == []
    assert Roads().passes(at(0, 0, 0), at(2, 1, 0)) == []


def test_real_minnesota_truck_that_turned_around():
    lon = -94.1040
    r = roads(("MN 25", [[lon, 46.02], [lon, 46.12]]))
    fixes = sorted(plowlog.parse_mn(REAL["MN"])["b4E2-i"], key=lambda f: f.t)
    south, still, north = [[(d, t) for _, d, t in r.passes(a, b)] for a, b in zip(fixes, fixes[1:])]
    assert {d for d, _ in south} == {"S"} and {d for d, _ in north} == {"N"} and len(south) >= 3 and still == []
    assert all(1798047027 < t < 1798047336 for _, t in south) and all(1798047752 < t < 1798048086 for _, t in north)


# ---- the log ----
def logged(log, state="IA"):
    return {round((r["l"][0][0] + 96) / ME): r["p"] for r in log.states[state]["passes"].values()}


def test_log_keeps_the_latest_per_direction_and_survives_a_restart(tmp_path):
    r, log = roads(US20), PlowLog(tmp_path, ["IA"])
    got = log.record("IA", {"a": [at(0, 0, 0), at(2, 2, 0)]}, r, T + 130)
    assert got["passes"] == 2 and got["seen"] == 1 and got["moved"]
    first = logged(log)
    assert set(first) == {0, 1} and set(first[0]) == {"E"}
    # U-turn, with the engine restarted in between: the last position is remembered.
    log = PlowLog(tmp_path, ["IA"])
    assert logged(log) == first
    log.record("IA", {"a": [at(0, 0, 0), at(2, 2, 0), at(5, 0, 0)]}, r, T + 310)
    assert set(logged(log)[0]) == {"E", "W"} and logged(log)[0]["E"] == first[0]["E"]
    log.record("IA", {"b": [at(10, 0, 0), at(12, 2, 0)]}, r, T + 730)
    assert logged(log)[0]["E"] == T + 10 * 60 + 30
    # An older answer arriving later never takes it back.
    log.record("IA", {"c": [at(6, 0, 0), at(8, 2, 0)]}, r, T + 740)
    assert logged(log)[0]["E"] == T + 10 * 60 + 30
    # After 72 hours it's gone.
    log.record("IA", {}, r, T + 73 * 3600)
    assert logged(log) == {} and log.states["IA"]["last"] == {}


def test_parked_trucks_wrong_clocks_and_missing_times(tmp_path):
    r, log = roads(US20), PlowLog(tmp_path, ["IA"])
    for m in range(0, 12, 3):
        got = log.record("IA", {"parked": [at(m, 0, 0)], "ahead": [at(m + 360, m, 0)]}, r, T + m * 60)
        assert got == {"seen": 1, "moved": 0, "passes": 0}
    # No time given: the time of asking counts, when it moved.
    log.record("IA", {"n": [at(0, 0, 0)._replace(t=None)]}, r, T + 700)
    assert log.record("IA", {"n": [at(0, 2, 0)._replace(t=None)]}, r, T + 880)["passes"] == 2


def test_gaps(tmp_path):
    log = PlowLog(tmp_path, ["IA", "KS"])
    assert log.feed(T)["recordingSince"] == {} and log.feed(T)["gaps"] == {}
    for m in (0, 19, 60, 64):
        log.record("IA", {}, Roads(), T + m * 60)
    f = log.feed(T + 65 * 60)
    assert f["recordingSince"] == {"IA": plowlog.iso(plowlog.datetime.fromtimestamp(T, plowlog.timezone.utc))}
    assert len(f["gaps"]["IA"]) == 1 and f["gaps"]["IA"][0][0].endswith("Z") and "KS" not in f["gaps"]
    # The PC was off, and nothing has come in yet: that gap shows right away.
    f = PlowLog(tmp_path, ["IA", "KS"]).feed(T + 200 * 60)
    assert len(f["gaps"]["IA"]) == 2 and f["gaps"]["IA"][1][1] == f["generatedAt"]
    assert log.feed(T + 200 * 3600)["gaps"]["IA"][0][1] == log.feed(T + 200 * 3600)["generatedAt"]   # only the open one
    log.record("IA", {}, Roads(), T + 200 * 3600)       # off for longer than it remembers: starts over
    assert log.states["IA"]["since"] == T + 200 * 3600 and log.states["IA"]["gaps"] == []


def test_feed_filters(tmp_path):
    r, log = roads(US20), PlowLog(tmp_path, ["IA"])
    log.record("IA", {"a": [at(0, -9, 0), at(5, -5, 0)], "b": [at(20, 5, 0), at(25, 9, 0)]}, r, T + 1600)
    f = log.feed(T + 1600)
    assert len(f["pieces"]) == 8
    p = f["pieces"][0]
    assert set(p) == {"s", "r", "l", "p"} and (p["s"], p["r"]) == ("IA", "US 20") and set(p["p"]) == {"E"}
    assert all(c == round(c, 5) for xy in p["l"] for c in xy)
    assert len(log.feed(T + 1600, near=(42, -96 + 9 * ME), miles=6)["pieces"]) == 4
    assert len(log.feed(T + 1600, after=T + 600)["pieces"]) == 4
    assert log.feed(T + 80 * 3600)["pieces"] == []


# ---- the source ----
class Quiet(PlowSource):
    """The real source with made-up answers."""
    answers: dict = {}

    async def _trucks(self, state):
        a = self.answers.get(state, {})
        if isinstance(a, Exception):
            raise a
        return a

    async def _road_answers(self, state):
        return [US20]


async def test_one_broken_state_does_not_stop_the_others(tmp_path):
    eng = Engine(make_config(""), data_dir=tmp_path)
    src = Quiet({"id": "plows", "name": "Plow recorder"}, eng)
    now = time.time()
    moving = [at(0, 0, 0)._replace(t=now - 130), at(0, 2, 0)._replace(t=now - 10)]
    src.answers = {"IA": {"a": moving}, "KS": TimeoutError(), "NE": BadAnswer()}
    await src.poll()
    st = src.feed()["states"]
    assert st["IA"]["trucks"] == 1 and st["IA"]["okAt"] and st["IA"]["error"] is None
    assert st["KS"] == {"okAt": None, "error": "Kansas's plow list didn't answer in time", "trucks": 0}
    assert "doesn't understand" in st["NE"]["error"] and st["SD"]["error"].startswith("South Dakota doesn't publish")
    assert len(src.feed()["pieces"]) == 2
    assert 180 <= src.due["IA"] - now <= 240 and 1000 <= src.due["ND"] - now <= 1200 and src.due["KS"] - now > 380
    # Only what's due is asked again, and the back-off grows.
    src.due["KS"] = 0
    src.answers["IA"] = RuntimeError("not due")
    await src.poll()
    assert src.log.states["IA"]["error"] is None and src.due["KS"] - now > 760
    src.answers["KS"] = {}
    src.due["KS"] = 0
    await src.poll()
    assert src.log.states["KS"]["error"] is None and src.fails["KS"] == 0
    assert (tmp_path / "plows" / "roads-IA.json").exists()
    src.answers = dict.fromkeys(src.states, TimeoutError())
    src.due = dict.fromkeys(src.states, 0)
    with pytest.raises(RuntimeError):
        await src.poll()


async def test_feed_over_the_web(tmp_path):
    eng = Engine(make_config("sources: [{kind: plows}]", {"ENGINE_APP_KEY": "abcd-efgh-jkmn-pqrs"}), data_dir=tmp_path)
    await eng.start()
    for t in eng.tasks:
        t.cancel()
    eng.ntfy = eng.pinger.ntfy = eng.publisher.ntfy = FakeNtfy()
    src, now = eng.sources[0], time.time()
    src.log.record("IA", {"a": [at(0, 0, 0)._replace(t=now - 130), at(0, 2, 0)._replace(t=now - 10)]}, roads(US20), now)
    client = TestClient(TestServer(WebApp(eng).app))
    await client.start_server()
    far, key = {"X-Forwarded-For": "100.1.2.3"}, {"Authorization": "Bearer abcd-efgh-jkmn-pqrs"}
    try:
        url = "/feeds/plow-log.json"
        assert (await client.get(url, headers=far)).status == 401
        assert (await client.get(url, headers={**far, "Authorization": "Bearer wrong"})).status == 401
        r = await client.get(url, headers={**far, **key})
        d = await r.json()
        assert r.status == 200 and set(d) == {"generatedAt", "recordingSince", "gaps", "states", "pieces"}
        assert r.headers.get("Content-Encoding") in ("gzip", "deflate") and len(d["pieces"]) == 2
        assert len((await (await client.get(url + "?near=42,-96&miles=5")).json())["pieces"]) == 2
        assert (await (await client.get(url + "?near=47,-97")).json())["pieces"] == []
        assert (await (await client.get(f"{url}?after={int(now)}")).json())["pieces"] == []
        for bad in ("near=home", "near=42", "near=nan,1", "after=soon"):
            assert (await client.get(f"{url}?{bad}")).status == 400
        page = await (await client.get("/")).text()
        assert "Plow recorder" in page and "Iowa" in page and "Recording since" in page
        assert not (tmp_path / "feeds" / "plow-log.json").exists()      # nor on ntfy
    finally:
        await client.close()
        await eng.stop()


def test_older_settings_get_it_too(tmp_path):
    f = tmp_path / "config.yaml"
    f.write_text("sources:\n  - {kind: rss, url: 'https://example.com/a'}\n")
    kinds = lambda: [(s["kind"], s["enabled"]) for s in load_config(f, tmp_path / ".env").sources]   # noqa: E731
    assert kinds() == [("rss", True), ("plows", True), ("nws_graphics", True)]
    f.write_text("sources:\n  - {kind: plows, enabled: false}\n")
    assert kinds() == [("plows", False), ("nws_graphics", True)]
