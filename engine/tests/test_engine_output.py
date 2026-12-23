"""The engine's real output, kept in tests/fixtures/engine_output/ and read by the app's own tests
(Packages/LocalCore/Tests/LocalCoreTests/EngineFeedTests.swift), so both sides are tested on the same bytes.

Real public posts go through the whole engine (labels, places, roads, damage, grouping, web server, backup topic) at
three moments of one evening; the April road posts are moved 27 days so they fall on it. If the engine's output changes
on purpose, write the files again:  UPDATE_ENGINE_OUTPUT=1 python -m pytest tests/test_engine_output.py
"""
import json
import os
import sys
from datetime import timedelta

import pytest
from aiohttp.test_utils import TestClient, TestServer

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.position import Position
from stormengine.registry import SourceRegistry
from stormengine.sources.bluesky import post_to_item
from stormengine.util import parse_iso
from stormengine.web import WebApp

OUT = FIXTURES / "engine_output"
KEY = "abcd-efgh-jkmn-pqrs-tuvw"
CFG = """
home: {places: ["Omaha, NE"]}
publish: {min_seconds_between_ntfy: 0}
sources:
  - {kind: bluesky, name: KTIV News 4, accounts: [ktiv.com], trust: known, area: {near: "Sioux City, IA"}}
  - {kind: bluesky, name: 10/11 News, accounts: [1011now.com], trust: known, area: {near: "Lincoln, NE"}}
"""
ENV = {"NTFY_PING_TOPIC": "p", "NTFY_FEED_TOPIC": "f", "NTFY_POSITION_TOPIC": "", "ENGINE_API_TOKEN": "", "ENGINE_APP_KEY": KEY}


@pytest.fixture
def clock(monkeypatch):
    now = {"t": parse_iso("2026-05-17T22:30:00Z")}
    for name, mod in list(sys.modules.items()):
        if name.startswith("stormengine") and hasattr(mod, "utcnow"):
            monkeypatch.setattr(mod, "utcnow", lambda: now["t"])
    return now


def _same(name: str, data) -> None:
    text = json.dumps(data, ensure_ascii=False, indent=1, sort_keys=True) + "\n"
    path = OUT / name
    if os.environ.get("UPDATE_ENGINE_OUTPUT"):
        OUT.mkdir(exist_ok=True)
        path.write_text(text, encoding="utf-8")
    assert json.loads(path.read_text(encoding="utf-8")) == json.loads(text), \
        f"{name} changed: if that's right, run with UPDATE_ENGINE_OUTPUT=1 and run the app's LocalCore tests"


async def test_engine_output_files(tmp_path, clock):
    posts = {p["uri"][-13:]: p for p in json.loads((FIXTURES / "real_posts_bluesky.json").read_text())["posts"]}

    def item(key: str, days: int = 0):
        p = posts[key]
        it = post_to_item(p, "test")
        it.posted_at = parse_iso(p["record"]["createdAt"]).replace(microsecond=0) + timedelta(days=days)
        it.fetched_at = clock["t"]
        return it

    eng = Engine(make_config(CFG, ENV), data_dir=tmp_path)
    await eng.start()
    for t in eng.tasks:
        t.cancel()
    fake = FakeNtfy()
    eng.ntfy = eng.pinger.ntfy = eng.publisher.ntfy = fake
    eng.feedlog.epoch = "abc123"
    ktiv, news = eng.sources
    eng.trust.registry = SourceRegistry()       # so edits to the source lists don't change these files
    client = TestClient(TestServer(WebApp(eng).app))
    await client.start_server()
    app = {"X-Forwarded-For": "100.1.2.3", "Authorization": f"Bearer {KEY}"}

    async def get(feed: str, since: str = "") -> dict:
        r = await client.get(f"/feeds/{feed}.json" + (f"?since={since}" if since else ""), headers=app)
        assert r.status == 200
        return await r.json()

    try:
        eng.positions.update(Position(42.2, -96.3, clock["t"], True, "app"))
        await eng.ingest(ktiv, [item("3mjximvg6du2g", 27)])
        first = await get("local-reports")
        _same("1-road-blocked.json", first)

        clock["t"] = parse_iso("2026-05-18T00:30:00Z")
        again = item("3mjxmilo5k52n", 27)
        again.text = "I-29 has reopened near Sloan after a grass fire."     # reworded: "reopens" alone doesn't count any more
        await eng.ingest(ktiv, [again])
        await eng.ingest(news, [item("3mm3lu7mbse2h")])
        second = await get("local-reports", first["cursor"])
        assert second["full"] is False
        _same("2-reopened-and-damage.json", second)
        await eng.publisher.flush(force=True)
        # What ntfy hands the app: one JSON object per line.
        _same("2-backup-topic.json", [{"id": f"m{i}", "event": "message", "message": m["message"]}
                                      for i, m in enumerate((m for m in fake.sent if m["topic"] == "f"), 1)])

        clock["t"] = parse_iso("2026-05-18T18:30:00Z")
        await eng.ingest(ktiv, [item("3mm5hep4utw2j")])
        _same("3-another-source.json", await get("local-reports", second["cursor"]))
        _same("damage-events.json", await get("damage-events"))
    finally:
        await client.close()
        await eng.stop()
