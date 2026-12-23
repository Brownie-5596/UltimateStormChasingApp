"""The app's side of the engine's web server: the key, "only what's new", positions and votes."""
from aiohttp.test_utils import TestClient, TestServer

from stormengine.config import app_key, init_files, parse_env
from stormengine.feedlog import FeedLog
from stormengine.web import WebApp
from test_engine_web import _engine, _item

KEY = "abcd-efgh-jkmn-pqrs-tuvw"
AWAY = {"X-Forwarded-For": "100.1.2.3"}          # what Tailscale's serve adds to a request from another device
APP = {**AWAY, "Authorization": f"Bearer {KEY}"}


def test_feedlog_changes_removals_and_restarts():
    log = FeedLog()
    log.update("f", [{"id": "a", "n": 1}, {"id": "b", "n": 1}])
    first = log.since("f", None)
    assert first["full"] and len(first["items"]) == 2 and "removed" not in first
    assert log.since("f", first["cursor"]) == {"cursor": first["cursor"], "full": False, "items": [], "removed": []}
    log.update("f", [{"id": "c"}, {"id": "a", "n": 2}])
    d = log.since("f", first["cursor"])
    assert [i["id"] for i in d["items"]] == ["c", "a"] and d["removed"] == ["b"] and not d["full"]
    log.update("f", [{"id": "c"}, {"id": "a", "n": 2}, {"id": "b", "n": 1}])     # back again
    again = log.since("f", d["cursor"])
    assert [i["id"] for i in again["items"]] == ["b"] and again["removed"] == []
    for bad in ("zzz-1", FeedLog().cursor("f"), log.epoch + "-99", "x", log.epoch + "-"):
        assert log.since("f", bad)["full"]


async def _client(tmp_path):
    eng, fake = await _engine(tmp_path)
    eng.cfg.env["ENGINE_APP_KEY"] = KEY
    client = TestClient(TestServer(WebApp(eng).app))
    await client.start_server()
    return eng, client


async def test_strangers_cannot_read_anything(tmp_path):
    eng, client = await _client(tmp_path)
    try:
        for headers in (AWAY, {**AWAY, "Authorization": "Bearer wrong"}, {"Tailscale-User-Login": "x@example.com"},
                        {"Host": "evil.example"}, {"Host": "192.168.1.20:8765"}, {**AWAY, "Authorization": "Bearer "},
                        {**AWAY, "Authorization": "Bearer ключ"}):
            for path in ("/feeds/local-reports.json", "/feeds/engine-status.json", "/", "/config", "/api/status"):
                assert (await client.get(path, headers=headers)).status == 401, (path, headers)
            assert (await client.post("/api/position", json={"lat": 1, "lon": 1}, headers=headers)).status == 401
            assert (await client.post("/api/vote", json={"id": "x"}, headers=headers)).status == 401
        assert (await client.get(f"/feeds/local-reports.json?key={KEY}", headers=AWAY)).status == 401  # header only
        assert eng.positions.last is None
        # The app's key opens the feeds, not the control page.
        assert (await client.get("/feeds/local-reports.json", headers=APP)).status == 200
        for path in ("/", "/config", "/api/status"):
            assert (await client.get(path, headers=APP)).status == 401
        assert (await client.post("/api/ping", json={"title": "x"}, headers=APP)).status == 401
        eng.cfg.env["ENGINE_APP_KEY"] = ""                       # no key made yet: closed, not open
        assert (await client.get("/feeds/local-reports.json", headers={**AWAY, "Authorization": "Bearer "})).status == 401
    finally:
        await client.close()
        await eng.stop()


async def test_only_whats_new_position_and_vote(tmp_path):
    eng, client = await _client(tmp_path)
    try:
        await eng.ingest(eng.sources[0], [_item(1, "Trees down in Fremont, NE"), _item(2, "Hail in Wahoo, NE")])
        r = await client.get("/feeds/local-reports.json", headers=APP)
        assert r.headers["Content-Encoding"] in ("gzip", "deflate")
        full = await r.json()
        assert full["full"] and full["format"] == "ultimate-chase-feed" and len(full["items"]) == 2
        url = f"/feeds/local-reports.json?since={full['cursor']}"
        d = await (await client.get(url, headers=APP)).json()
        assert d["items"] == [] and d["removed"] == [] and not d["full"]
        await eng.ingest(eng.sources[0], [_item(3, "Highway 30 closed near Blair, NE by power lines")])
        assert (await (await client.post("/api/vote", json={"id": "rss:2", "verdict": "false"}, headers=APP)).json())["known"]
        d = await (await client.get(url, headers=APP)).json()
        assert {i["id"] for i in d["items"]} == {"rss:3", "rss:2"}
        assert next(i for i in d["items"] if i["id"] == "rss:2")["verdict"] == "false"
        assert (await client.post("/api/vote", json={"id": "x", "verdict": "maybe"}, headers=APP)).status == 400
        r = await client.post("/api/position", json={"lat": 41.26271, "lon": -96.05354, "chasing": True}, headers=APP)
        assert r.status == 200 and (eng.positions.last.lat, eng.positions.last.lon) == (41.26, -96.05)
        assert eng.positions.is_chasing()
        assert (await client.post("/api/position", json={"lat": 999, "lon": 1}, headers=APP)).status == 400
        st = await (await client.get("/feeds/engine-status.json", headers=APP)).json()
        assert "41.26" not in str(st) and eng.app_seen
    finally:
        await client.close()
        await eng.stop()
    assert "41.26" not in "".join(p.read_text() for p in tmp_path.rglob("*.json"))     # never on disk


def test_setup_makes_a_key_once(tmp_path):
    init_files(tmp_path)
    first = parse_env((tmp_path / ".env").read_text())
    assert len(first["ENGINE_APP_KEY"]) == 24 and first["ENGINE_APP_KEY"] != app_key()
    init_files(tmp_path)
    assert parse_env((tmp_path / ".env").read_text()) == first
