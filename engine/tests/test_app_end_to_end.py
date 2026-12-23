"""The app's own code (Swift) talking to this engine's real web server: key, only what's new, position, true/false.

Needs Swift, so it only runs when asked:
    APP_TEST="swift test --package-path ../Packages/LocalCore --filter testLiveEngine" python -m pytest tests/test_app_end_to_end.py
"""
import asyncio
import os
import shlex

import pytest
from aiohttp.test_utils import TestServer

from stormengine.web import WebApp
from test_engine_web import _engine, _item

KEY = "abcd-efgh-jkmn-pqrs-tuvw"


@pytest.mark.skipif(not os.environ.get("APP_TEST"), reason="set APP_TEST to the Swift test command")
async def test_app_reads_this_engine(tmp_path):
    eng, _ = await _engine(tmp_path)
    eng.cfg.env["ENGINE_APP_KEY"] = KEY
    await eng.ingest(eng.sources[0], [_item(1, "US 77 closed between Fremont and Winslow, water over the road", 12),
                                      _item(2, "Barn destroyed near Waterloo, trees down", 3)])
    server = TestServer(WebApp(eng).app)
    await server.start_server()
    try:
        env = {**os.environ, "ENGINE_URL": f"http://127.0.0.1:{server.port}/feeds", "ENGINE_KEY": KEY}
        p = await asyncio.create_subprocess_exec(*shlex.split(os.environ["APP_TEST"]), env=env, stdout=asyncio.subprocess.PIPE,
                                                 stderr=asyncio.subprocess.STDOUT)
        out = (await p.communicate())[0].decode(errors="replace")
        assert p.returncode == 0 and "Executed 1 test, with 0 failures" in out, out[-3000:]
        assert "skipped" not in out
        # Only the rounded position arrived, and the answer counted.
        assert (eng.positions.last.lat, eng.positions.last.lon) == (41.26, -96.01)
        assert "true" in {i.verdict for i in eng.store.recent()}
    finally:
        await server.close()
        await eng.stop()
