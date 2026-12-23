"""How much data the iPad uses reading the engine for an 8-hour chase, counted on the wire."""
import asyncio
import json
from datetime import timedelta

from aiohttp import ClientSession, web

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.position import Position
from stormengine.registry import SourceRegistry
from stormengine.sources.bluesky import post_to_item
from stormengine.util import parse_iso, utcnow
from stormengine.web import WebApp

KEY = "abcd-efgh-jkmn-pqrs-tuvw"
HOURS, POSTS_AN_HOUR = 8, 30          # a very busy day: a listed source posting every 2 minutes
PER_REQUEST = 700                     # TLS records, TCP acknowledgements and Tailscale's own wrapping, per request


async def test_eight_hours_stay_under_5_mb(tmp_path):
    texts = [p for p in json.loads((FIXTURES / "real_posts_bluesky.json").read_text())["posts"]]
    eng = Engine(make_config('home: {places: ["Omaha, NE"]}\nsources: [{kind: bluesky, name: Test, accounts: [a.example]}]',
                             {"NTFY_PING_TOPIC": "", "NTFY_FEED_TOPIC": "", "NTFY_POSITION_TOPIC": "",
                              "ENGINE_API_TOKEN": "", "ENGINE_APP_KEY": KEY}), data_dir=tmp_path)
    await eng.start()
    for t in eng.tasks:
        t.cancel()
    eng.ntfy = eng.pinger.ntfy = eng.publisher.ntfy = FakeNtfy()
    eng.trust.registry = SourceRegistry()
    runner = web.AppRunner(WebApp(eng).app)
    await runner.setup()
    site = web.TCPSite(runner, "127.0.0.1", 0)
    await site.start()
    port = site._server.sockets[0].getsockname()[1]
    count = {"bytes": 0, "requests": 0}

    async def relay(reader, writer):
        up_r, up_w = await asyncio.open_connection("127.0.0.1", port)

        async def pump(r, w):
            while data := await r.read(65536):
                count["bytes"] += len(data)
                w.write(data)
                await w.drain()
            w.close()
        await asyncio.gather(pump(reader, up_w), pump(up_r, writer), return_exceptions=True)

    counter = await asyncio.start_server(relay, "127.0.0.1", 0)
    base = f"http://127.0.0.1:{counter.sockets[0].getsockname()[1]}"
    headers = {"X-Forwarded-For": "100.1.2.3", "Authorization": f"Bearer {KEY}", "Accept-Encoding": "gzip"}
    cursors, n = {}, 0
    try:
        async with ClientSession(headers=headers) as s:
            async def feed(name):
                q = f"?since={cursors[name]}" if name in cursors else ""
                async with s.get(f"{base}/feeds/{name}.json{q}") as r:
                    assert r.status == 200
                    cursors[name] = (await r.json())["cursor"]
                count["requests"] += 1

            for minute in range(0, HOURS * 60, 2):         # the app's normal pace: every 2 minutes
                if minute % 10 == 0:
                    batch = []
                    for _ in range(POSTS_AN_HOUR // 6):
                        p = texts[n % len(texts)]
                        it = post_to_item(p, "t")
                        it.id, n = f"bluesky:{n}", n + 1
                        it.text = f"{n}. {it.text}"
                        it.fetched_at = utcnow()
                        it.posted_at = utcnow() - timedelta(minutes=1)
                        batch.append(it)
                    await eng.ingest(eng.sources[0], batch)
                    eng.positions.update(Position(41.3, -96.1, utcnow(), True, "app"))
                    async with s.post(f"{base}/api/position", json={"lat": 41.3, "lon": -96.1, "chasing": True}) as r:
                        assert r.status == 200
                    count["requests"] += 2                  # sent every 5 minutes; counted twice
                for name in ("local-reports", "engine-status", "engine-pings"):
                    await feed(name)
    finally:
        counter.close()
        await runner.cleanup()
        await eng.stop()
    total = count["bytes"] + PER_REQUEST * count["requests"]
    print(f"\n{HOURS} h, {n} posts, {count['requests']} requests: {total / 1e6:.2f} MB")
    assert n == HOURS * POSTS_AN_HOUR and total < 5e6
