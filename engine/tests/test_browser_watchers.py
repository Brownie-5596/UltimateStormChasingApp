"""End-to-end: the X and Facebook watchers drive a real (headless) browser against fake pages served locally.
Skipped when Playwright or a browser isn't available."""
import os
from pathlib import Path

import pytest
from aiohttp import web

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.sources import SiteWarning

pytest.importorskip("playwright")

X_PAGE = """<!doctype html><html><body><div id="tl"></div><script>
fetch('/i/api/graphql/abc/ListLatestTweetsTimeline?variables=1').then(r => r.json()).then(d => {
  document.getElementById('tl').innerHTML = '<article data-testid="tweet"><div data-testid="tweetText">loaded</div></article>';
});
</script></body></html>"""

X_DOM_ONLY = """<!doctype html><html><body>
<article data-testid="tweet"><div data-testid="User-Name"><div>Sheriff Bob</div><div>@SheriffBob</div></div>
<a href="/SheriffBob/status/42"><time datetime="2026-12-11T20:00:00.000Z">2m</time></a>
<div data-testid="tweetText">Trees down on Highway 2 near Larimore</div>
<div data-testid="tweetPhoto"><img src="data:image/gif;base64,R0lGODlhAQABAAAAACw="></div></article>
</body></html>"""

FB_PAGE = """<!doctype html><html><body>
<div role="article"><div>Douglas County Sheriff</div>
<div><a href="https://www.facebook.com/DouglasCountySheriff/posts/pfbid0xyz?__cft__=1">15m</a></div>
<div>Deputies at a rollover with injuries on Highway 6.</div><div>Like</div><div>Comment</div>
<div role="article">A comment: stay safe</div></div>
</body></html>"""

BLOCKED = "<html><body><h1>You're Temporarily Blocked</h1></body></html>"


def _browser_cfg():
    exe = os.environ.get("PW_CHROMIUM") or ("/opt/pw-browsers/chromium" if Path("/opt/pw-browsers/chromium").exists()
                                            else "")
    return f'{{channel: "", headless: true, min_seconds_between_loads: 0, executable_path: "{exe}"}}'


@pytest.fixture
async def site():
    timeline = (FIXTURES / "x_list_timeline.json").read_text()

    def page(text, ctype="text/html"):
        async def handler(request):
            return web.Response(text=text, content_type=ctype)
        return handler

    app = web.Application()
    app.router.add_get("/i/lists/1", page(X_PAGE))
    app.router.add_get("/i/api/graphql/abc/ListLatestTweetsTimeline", page(timeline, "application/json"))
    app.router.add_get("/dom", page(X_DOM_ONLY))
    app.router.add_get("/fb", page(FB_PAGE))
    app.router.add_get("/blocked", page(BLOCKED))
    runner = web.AppRunner(app)
    await runner.setup()
    s = web.TCPSite(runner, "127.0.0.1", 0)
    await s.start()
    port = s._server.sockets[0].getsockname()[1]
    yield f"http://127.0.0.1:{port}"
    await runner.cleanup()


async def _engine(tmp_path, base):
    cfg = make_config(f"""
browser: {_browser_cfg()}
sources:
  - {{kind: x, name: X list, url: "{base}/i/lists/1", active_when: always}}
  - {{kind: x, name: X dom, url: "{base}/dom", active_when: always}}
  - kind: facebook
    name: FB
    active_when: always
    pages: [{{name: Douglas County Sheriff, url: "{base}/fb", area: {{near: "Omaha, NE"}}}},
            {{name: Blocked, url: "{base}/blocked"}}]
""", {"NTFY_PING_TOPIC": "p"})
    eng = Engine(cfg, data_dir=tmp_path / "data")
    eng.cfg.data["browser"]["profile_dir"] = str(tmp_path / "profile")
    eng.sources = eng._build_sources()
    return eng


async def test_watchers_in_a_real_browser(tmp_path, site):
    eng = await _engine(tmp_path, site)
    import aiohttp
    eng.session = aiohttp.ClientSession()
    from stormengine.pings import Pinger
    eng.pinger = Pinger(eng.cfg.get("pings"), FakeNtfy(), eng.store, eng.budget, "p")
    try:
        try:
            xs = await eng.sources[0].poll()
        except Exception as e:  # no usable browser here
            pytest.skip(f"browser not available: {e}")
        assert [i.id for i in xs] == ["x:1866000000000000001", "x:1866000000000000002"]
        assert xs[0].source == "Omaha Scanner" and xs[0].has_photo
        dom = await eng.sources[1].poll()
        assert [i.id for i in dom] == ["x:42"] and dom[0].source == "Sheriff Bob" and dom[0].has_photo
        assert dom[0].url == "https://x.com/SheriffBob/status/42"
        fb = await eng.sources[2].poll()
        assert len(fb) == 1 and fb[0].id == "facebook:pfbid0xyz"
        assert fb[0].text.startswith("Deputies at a rollover") and "A comment" not in fb[0].text
        assert fb[0].place.name == "near Omaha, NE" and fb[0].urgency == 0  # urgency is set by the engine
        assert (fb[0].fetched_at - fb[0].posted_at).total_seconds() > 14 * 60  # from the "15m" label
        assert eng.store.count("loads:x") == 2 and eng.store.count("loads:facebook") == 1
        with pytest.raises(SiteWarning):  # the next page in the rotation is the blocked one
            await eng.sources[2].poll()
        # The page just visited is skipped until page_min_minutes have passed.
        assert eng.sources[2]._next_page() is None
    finally:
        if eng.browser:
            await eng.browser.close()
        await eng.session.close()
