"""The engine's local web page (http://127.0.0.1:8765): status, what it found, pings, settings editor, and the
feed files for the app (/feeds/<feed>.json, or only what's new with ?since=<cursor>).

Who can do what:
- By default the engine only listens on this PC (127.0.0.1). Tailscale's `serve` passes on requests from the owner's
  own devices, and those need the app key as well.
- /feeds/…, POST /api/position and POST /api/vote from anywhere else need ENGINE_APP_KEY from .env.
- Everything else only from this PC, or with the ENGINE_WEB_PASSWORD from .env (user name "owner" or anything).
- Buttons carry a secret form code so a web site open in another tab can't press them.
- Other programs (spec 14's storm detector) send pings with POST /api/ping and the ENGINE_API_TOKEN.
"""
from __future__ import annotations

import base64
import html
import json
import logging
import math
import secrets
from typing import Any
from urllib.parse import quote, urlsplit

from aiohttp import web

from .config import CONFIG_FILE, ConfigError, load_config, parse_config_text
from .position import Position
from .publish import compact, envelope
from .store import closures_first, last_pings
from .util import iso, parse_iso, read_json, utcnow, web_link

log = logging.getLogger("engine.web")
FEEDS = ("local-reports", "engine-status", "engine-pings", "damage-events", "lightning", "initiation-timing")

STYLE = """
body{font-family:system-ui,Segoe UI,sans-serif;margin:0;background:#101418;color:#e8eef2;font-size:17px}
header{background:#1b2630;padding:14px 20px;display:flex;gap:16px;align-items:center;flex-wrap:wrap}
header h1{font-size:22px;margin:0 12px 0 0}
a{color:#7cc4ff}
main{padding:16px 20px;max-width:1300px}
section{background:#18212a;border-radius:10px;padding:14px 18px;margin-bottom:16px}
h2{margin:0 0 10px;font-size:19px}
table{border-collapse:collapse;width:100%}
td,th{padding:7px 8px;border-bottom:1px solid #26323d;text-align:left;vertical-align:top}
button,.btn{background:#2d6cdf;color:#fff;border:0;border-radius:8px;padding:10px 16px;font-size:16px;
 cursor:pointer;min-height:44px;text-decoration:none;display:inline-block}
button.grey{background:#3a4652} button.red{background:#b3372f} button.green{background:#2f8f4e}
button.small{padding:6px 10px;min-height:34px;font-size:14px}
form{display:inline}
.pill{display:inline-block;padding:2px 9px;border-radius:12px;font-size:14px;background:#33414e}
.ok{background:#2f8f4e}.waiting{background:#56626e}.paused{background:#a86f12}.problem,.needs{background:#b3372f}
.u3{border-left:6px solid #ff4d4d}.u2{border-left:6px solid #ffb02e}.u1{border-left:6px solid #4da3ff}
.u0{border-left:6px solid #3a4652}
.muted{color:#9aa8b4;font-size:14px}
textarea{width:100%;height:65vh;background:#0c1014;color:#e8eef2;font:14px Consolas,monospace;border-radius:8px;padding:10px}
input[type=text]{font-size:16px;padding:9px;border-radius:8px;border:1px solid #3a4652;background:#0c1014;color:#e8eef2}
.msg{background:#24405e;padding:10px 14px;border-radius:8px;margin-bottom:12px}
.err{background:#5e2424}
code{background:#0c1014;padding:2px 6px;border-radius:5px;user-select:all}
"""


def esc(x: Any) -> str:
    return html.escape("" if x is None else str(x))


def ago(iso_text: str | None) -> str:
    dt = parse_iso(iso_text)
    if not dt:
        return "never"
    s = int((utcnow() - dt).total_seconds())
    if s < 0:
        s2 = -s
        return f"in {s2 // 60} min" if s2 >= 60 else f"in {s2} s"
    if s < 60:
        return f"{s} s ago"
    if s < 3600:
        return f"{s // 60} min ago"
    if s < 86400:
        return f"{s // 3600} h {s % 3600 // 60} min ago"
    return f"{s // 86400} days ago"


class WebApp:
    def __init__(self, engine, on_quit=None):
        self.engine = engine
        self.on_quit = on_quit
        self.form_token = secrets.token_urlsafe(16)
        self.app = web.Application(middlewares=[self.guard])
        r = self.app.router
        r.add_get("/", self.page_home)
        r.add_get("/config", self.page_config)
        r.add_post("/config", self.save_config)
        r.add_get("/feeds/{name}.json", self.feed)
        r.add_get("/api/status", self.api_status)
        r.add_post("/api/ping", self.api_ping)
        r.add_post("/api/position", self.api_position)
        r.add_post("/api/vote", self.api_vote)
        r.add_post("/api/quit", self.api_quit)
        r.add_post("/do/{action}", self.do_action)
        self.runner: web.AppRunner | None = None

    # ---- access ----
    def _is_local(self, request: web.Request) -> bool:
        if request.headers.get("X-Forwarded-For") or request.headers.get("Tailscale-User-Login"):
            return False
        # A web site can point its own name at this PC to get past the browser's rules; our own page never does.
        try:
            host = urlsplit(f"//{request.host or ''}").hostname
        except ValueError:
            return False
        if host not in ("127.0.0.1", "localhost", "::1"):
            return False
        return request.remote in ("127.0.0.1", "::1", "localhost")

    def _password_ok(self, request: web.Request) -> bool:
        pw = self.engine.cfg.secret("ENGINE_WEB_PASSWORD")
        auth = request.headers.get("Authorization", "")
        if not pw or not auth.startswith("Basic "):
            return False
        try:
            given = base64.b64decode(auth[6:]).decode().split(":", 1)[1]
        except (ValueError, IndexError):
            return False
        return secrets.compare_digest(given.encode(), pw.encode())

    def _key_ok(self, request: web.Request, name: str = "ENGINE_APP_KEY") -> bool:
        """The app's key, in the header only, so it never ends up in an address or a log."""
        key = self.engine.cfg.secret(name)
        given = request.headers.get("Authorization", "")
        return len(key) >= 16 and given.startswith("Bearer ") and \
            secrets.compare_digest(given[7:].strip().encode(), key.encode())

    def _token_ok(self, request: web.Request) -> bool:
        tok = self.engine.cfg.secret("ENGINE_API_TOKEN")
        given = request.headers.get("Authorization", "").removeprefix("Bearer ").strip() or \
            request.query.get("key", "")
        return bool(tok) and secrets.compare_digest(given.encode(), tok.encode())

    @staticmethod
    def _foreign(request: web.Request) -> bool:
        """Sent by a web page that isn't the engine's own. Browsers always say so on a POST; the app, the other tools
        and `python -m stormengine ping` aren't browsers and send neither header."""
        if request.headers.get("Sec-Fetch-Site", "none").lower() not in ("none", "same-origin"):
            return True
        origin = request.headers.get("Origin")
        return origin is not None and urlsplit(origin).netloc.lower() != request.host.lower()

    @web.middleware
    async def guard(self, request: web.Request, handler):
        path = request.path
        if request.method not in ("GET", "HEAD") and self._foreign(request):
            return web.json_response({"error": "other site", "reason": "Another web page may not send this."}, status=403)
        for_app = path.startswith("/feeds/") and request.method == "GET" or path in ("/api/position", "/api/vote")
        if for_app and self._key_ok(request):
            self.engine.app_seen = utcnow()
            return await handler(request)
        if (for_app or path == "/api/ping") and self._token_ok(request):
            return await handler(request)
        wrong_key = for_app and request.headers.get("Authorization", "").startswith("Bearer ")
        if not wrong_key and (self._is_local(request) or self._password_ok(request)):
            return await handler(request)
        if for_app:   # no password box for the app: say what's missing
            return web.json_response({"error": "app key", "reason": "The app key is missing or wrong."}, status=401)
        return web.Response(status=401, text="This page only opens on the engine's own PC (or with its password).",
                            headers={"WWW-Authenticate": 'Basic realm="storm engine"'})

    async def _check_form(self, request: web.Request) -> dict[str, Any]:
        data = dict(await request.post())
        if not secrets.compare_digest(str(data.get("form", "")), self.form_token):
            raise web.HTTPForbidden(text="This button expired. Reload the page and try again.")
        return data

    # ---- pages ----
    def _layout(self, title: str, body: str, refresh: bool = False) -> web.Response:
        meta = '<meta http-equiv="refresh" content="20">' if refresh else ""
        page = f"""<!doctype html><html><head><meta charset="utf-8"><meta name="viewport"
content="width=device-width,initial-scale=1">{meta}<title>{esc(title)}</title><style>{STYLE}</style></head><body>
<header><h1>Storm chase engine</h1><a class="btn" href="/">Status</a> <a class="btn" href="/config">Settings</a>
<span class="muted">Feeds: {" · ".join(f'<a href="/feeds/{f}.json">{f}</a>' for f in (*FEEDS, 'plow-log'))}</span></header>
<main>{body}</main></body></html>"""
        return web.Response(text=page, content_type="text/html")

    def _button(self, action: str, label: str, cls: str = "", **fields: str) -> str:
        hidden = "".join(f'<input type="hidden" name="{esc(k)}" value="{esc(v)}">' for k, v in fields.items())
        return (f'<form method="post" action="/do/{esc(action)}"><input type="hidden" name="form" '
                f'value="{self.form_token}">{hidden}<button class="{cls}">{esc(label)}</button></form>')

    async def page_home(self, request: web.Request) -> web.Response:
        eng = self.engine
        st = {**eng.status(), **eng.whereabouts()}
        msg = request.query.get("msg")
        out = [f'<div class="msg">{esc(msg)}</div>' if msg else ""]

        chasing = st["chasing"]
        pos_line = "No position from the app yet."
        if st["positionAgeMinutes"] is not None:
            pos_line = f"Last position from the app: {esc(st['positionNear'])}, {st['positionAgeMinutes']:.0f} min ago."
        out.append(f"""<section><h2>Chasing mode: <span class="pill {'ok' if chasing else 'waiting'}">
{'ON' if chasing else 'off'}</span></h2><p>{pos_line} The X and Facebook watchers only run while chasing, or when a
warning covers their area (unless set otherwise).</p>
{self._button('chasing', 'Turn chasing mode off' if st['manualChasing'] else 'Turn chasing mode on',
              'grey' if st['manualChasing'] else 'green', on='0' if st['manualChasing'] else '1')}
<form method="post" action="/do/where"><input type="hidden" name="form" value="{self.form_token}">
<input type="text" name="town" placeholder="I'm near… (Town, ST)" size="24"> <button class="grey">Set</button></form>
</section>""")

        pauses = "".join(
            f"<p>{esc(site.title())} stopped until {esc(parse_iso(until).astimezone().strftime('%a %H:%M') if parse_iso(until) else until)} "
            f"after a warning. {self._button('resume-site', 'Resume ' + site.title() + ' now', 'small', site=site)}</p>"
            for site, until in st["sitePauses"].items())
        out.append(f"""<section><h2>Engine</h2>
<p>Running since {esc(ago(st['startedAt']))}. {st['itemsLast24h']} reports in the last 24 h. Pings today:
{st['pingsToday']}. ntfy messages left today: about {st['ntfyMessagesLeftToday']}. Warnings waking the watchers:
{st['activeWarnings']}.</p>{pauses}
{self._button('test-ping', 'Send a test ping to my phone', 'green')}
{self._button('pause-all', 'Resume everything' if st['pausedAll'] else 'Pause everything',
              'grey' if st['pausedAll'] else 'red', on='0' if st['pausedAll'] else '1')}
{self._button('reload', 'Reload settings', 'grey')}</section>""")

        rows = []
        for s in st["sources"]:
            state = s["state"]
            cls = "ok" if state in ("ok", "checking") else "paused" if state == "paused" else \
                "problem" if state in ("problem", "needs setup") else "waiting"
            detail = esc(s.get("lastError") or s.get("note") or "")
            if s.get("configWarnings"):
                detail += "<br><span class='muted'>" + esc("; ".join(s["configWarnings"])) + "</span>"
            rows.append(f"""<tr><td><b>{esc(s['name'])}</b><br><span class="muted">{esc(s['kind'])}
{(' · ' + esc(s['area'])) if s.get('area') else ''}</span></td>
<td><span class="pill {cls}">{esc(state)}</span></td><td>{detail}</td>
<td class="muted">last OK {esc(ago(s['lastOk']))}<br>next {esc(ago(s['nextRun']))}<br>found {s['foundTotal']}</td>
<td>{self._button('run', 'Check now', 'small', id=s['id'])}
{self._button('toggle', 'Resume' if s['paused'] else 'Pause', 'small grey', id=s['id'])}</td></tr>""")
        out.append("<section><h2>Sources</h2><table><tr><th>Source</th><th>State</th><th>Details</th><th></th>"
                   f"<th></th></tr>{''.join(rows) or '<tr><td>No sources yet: add some in Settings.</td></tr>'}"
                   "</table></section>")

        plows = next((s for s in eng.sources if s.kind == "plows" and s.state != "off"), None)
        if plows:
            rows = "".join(f"<tr><td>{esc(p['state'])}</td><td>{p['trucks']}</td><td>{p['pieces']}</td>"
                           f"<td>{esc(ago(p['since']) if p['since'] else 'not yet')}{', with gaps' if p['gaps'] else ''}</td>"
                           f"<td>{esc(ago(p['okAt']))}</td><td>{esc(p['error'])}</td></tr>" for p in plows.overview())
            out.append("<section><h2>Plow recorder</h2><table><tr><th>State</th><th>Trucks seen</th><th>Miles of road with a pass"
                       f"</th><th>Recording since</th><th>Last check</th><th></th></tr>{rows}</table></section>")

        items = closures_first(eng.store.recent(), 60)
        irows = []
        for it in items:
            place = esc(it.place.name) if it.place else "<span class='muted'>place unknown</span>"
            link = f' <a href="{esc(it.url)}" target="_blank" rel="noopener">open</a>' if web_link(it.url) else ""
            tag = {"official": "official", "known": "known"}.get(it.trust, "unconfirmed")
            if it.old:
                tag += f", OLD: {it.old_why}"
            media = (" 📷" if it.has_photo else "") + (" 🎥" if it.has_video else "")
            dup = f" <span class='muted'>(+{len(it.also_from)} more sources)</span>" if it.also_from else ""
            irows.append(f"""<tr class="u{it.urgency}"><td class="muted">{'time unknown' if it.time_unknown else esc(ago(it.posted_at.isoformat()))}
{'≈' if it.time_approximate and not it.time_unknown else ''}</td><td><b>{esc(it.source)}</b>{media}<br><span class="muted">{esc(tag)} · {place}</span></td>
<td>{esc(it.text[:400])}{link}{dup}<br><span class="muted">{esc(', '.join(it.keywords_matched))}</span></td></tr>""")
        out.append("<section><h2>What it found (last 24 hours)</h2><table>"
                   f"{''.join(irows) or '<tr><td>Nothing yet.</td></tr>'}</table></section>")

        pings = list(reversed(last_pings(eng.store.state["pings"], 25)))
        prow = "".join(f"<tr><td class='muted'>{esc(ago(p.get('time')))}</td><td>{esc(p.get('type'))}</td>"
                       f"<td>{esc(p.get('title'))}</td><td>{'sent' if p.get('sent') else 'held: ' + esc(p.get('held'))}"
                       "</td></tr>" for p in pings)
        out.append(f"<section><h2>Pings</h2><table>{prow or '<tr><td>No pings yet.</td></tr>'}</table></section>")

        ev = "<br>".join(esc(e) for e in reversed(eng.events[-25:]))
        out.append(f"<section><h2>Log</h2><div class='muted'>{ev}</div></section>")

        server = eng.cfg.secret("NTFY_SERVER") or "https://ntfy.sh"
        out.append(f"""<section><h2>Phone and iPad setup</h2>
<p>App key (type it in the app under Background engine): <code>{esc(eng.cfg.secret('ENGINE_APP_KEY') or 'not set: run setup')}</code></p>
<p>{'The app last asked for news ' + esc(ago(eng.app_seen.isoformat())) + '.' if eng.app_seen else 'The app has not connected since the engine started.'}</p>
<p>ntfy server: <code>{esc(server)}</code></p>
<p>Pings topic (subscribe to this in the ntfy app on the iPhone): <code>{esc(eng.cfg.secret('NTFY_PING_TOPIC') or 'not set')}</code></p>
<p>Backup topic (for the iPad app, when it can't reach this PC): <code>{esc(eng.cfg.secret('NTFY_FEED_TOPIC') or 'not set')}</code></p>
<p class="muted">Keep these private: anyone who knows a topic name can read it. They live in the .env file.</p>
</section>""")
        return self._layout("Storm chase engine", "".join(out), refresh=True)

    async def page_config(self, request: web.Request, text: str | None = None, message: str = "",
                          error: bool = False) -> web.Response:
        if text is None:
            try:
                text = CONFIG_FILE.read_text(encoding="utf-8")
            except OSError:
                text = ""
        note = f'<div class="msg {"err" if error else ""}">{esc(message)}</div>' if message else ""
        body = f"""<section><h2>Settings (config.yaml)</h2>{note}
<p class="muted">Edit and press Save: the engine checks it, keeps a backup (config.yaml.bak) and reloads. Passwords and
topic names are not here; they're in the .env file next to it.</p>
<form method="post" action="/config"><input type="hidden" name="form" value="{self.form_token}">
<textarea name="text" spellcheck="false">{esc(text)}</textarea><br><br>
<button class="green">Save and reload</button></form></section>"""
        return self._layout("Engine settings", body)

    async def save_config(self, request: web.Request) -> web.Response:
        data = await self._check_form(request)
        text = str(data.get("text", "")).replace("\r\n", "\n")
        try:
            _, warnings = parse_config_text(text)
        except ConfigError as e:
            return await self.page_config(request, text, f"Not saved: {e}", error=True)
        try:
            if CONFIG_FILE.exists():
                CONFIG_FILE.with_suffix(".yaml.bak").write_text(CONFIG_FILE.read_text(encoding="utf-8"),
                                                               encoding="utf-8")
            CONFIG_FILE.write_text(text, encoding="utf-8")
        except OSError as e:
            return await self.page_config(request, text, f"Couldn't save: {e}", error=True)
        await self.engine.reload(load_config())
        msg = "Saved and reloaded." + (" Check: " + " ".join(warnings) if warnings else "")
        return await self.page_config(request, None, msg, error=bool(warnings))

    async def feed(self, request: web.Request) -> web.StreamResponse:
        name = request.match_info["name"]
        if name == "plow-log":
            return self.plow_log(request)
        if name not in FEEDS:
            raise web.HTTPNotFound()
        log_ = self.engine.feedlog
        if self.engine._dirty or name not in log_.generated and name != "initiation-timing":
            self.engine.write_feeds()
        out: dict[str, Any] = envelope(name, [])
        if name == "initiation-timing":   # written by research/initiation-timing, not by the engine
            data = read_json(self.engine.publisher.dir / f"{name}.json", None)
            if not isinstance(data, dict) or not isinstance(data.get("items"), list):
                raise web.HTTPNotFound()
            log_.update(name, data["items"])
            out.update(data)
        else:
            out["generated"] = log_.generated.get(name) or out["generated"]
        out.update(log_.since(name, request.query.get("since")))
        resp = web.json_response(out, headers={"Cache-Control": "no-store"}, dumps=compact)
        resp.enable_compression()
        return resp

    def plow_log(self, request: web.Request) -> web.StreamResponse:
        """Which highways a plow drove, and when: ?near=lat,lon&miles=120, ?after=<unix seconds>."""
        q, want = request.query, {}
        try:
            if q.get("near"):
                lat, lon = (float(x) for x in q["near"].split(","))
                want = {"near": (lat, lon), "miles": float(q.get("miles") or 120)}
            if q.get("after"):
                want["after"] = float(q["after"])
            if not all(math.isfinite(x) for v in want.values() for x in (v if isinstance(v, tuple) else (v,))):
                raise ValueError
        except ValueError:
            return web.json_response({"error": "bad request", "reason": "near is lat,lon; miles and after are numbers."}, status=400)
        src = next((s for s in self.engine.sources if s.kind == "plows"), None)
        out = src.feed(**want) if src else {"generatedAt": iso(utcnow()), "recordingSince": {}, "gaps": {}, "states": {}, "pieces": []}
        resp = web.json_response(out, headers={"Cache-Control": "no-store"}, dumps=compact)
        resp.enable_compression()
        return resp

    async def api_status(self, request: web.Request) -> web.Response:
        return web.json_response(self.engine.status())

    async def api_ping(self, request: web.Request) -> web.Response:
        """POST {"type":"first-storm","title":"…","message":"…","priority":4,"url":"…","key":"…",
        "cooldownMinutes":30,"lat":..,"lon":..}"""
        try:
            d = await request.json()
        except (ValueError, json.JSONDecodeError):
            return web.json_response({"sent": False, "reason": "send JSON"}, status=400)
        if not isinstance(d, dict):
            return web.json_response({"sent": False, "reason": "send one JSON object"}, status=400)
        try:
            priority = min(5, max(1, int(d.get("priority") or 3)))
            cooldown = float(d.get("cooldownMinutes") or 0)
            lat, lon = (None if d.get(k) is None else float(d[k]) for k in ("lat", "lon"))
            if not all(v is None or math.isfinite(v) for v in (cooldown, lat, lon)):
                raise ValueError
        except (TypeError, ValueError, OverflowError):
            return web.json_response({"sent": False, "reason": "priority, cooldownMinutes, lat and lon are numbers"}, status=400)
        title = str(d.get("title") or "").strip()
        if not title:
            return web.json_response({"sent": False, "reason": "a title is needed"}, status=400)
        kind = str(d.get("type") or "module")
        r = await self.engine.pinger.send(
            kind, title, str(d.get("message") or ""), priority=priority,
            click=web_link(d.get("url")), tags=[str(t) for t in d["tags"]] if isinstance(d.get("tags"), list) else None,
            key=f"api:{d['key']}" if d.get("key") else None, cooldown_minutes=max(0.0, cooldown),
            lat=lat, lon=lon, force=kind == "test")
        return web.json_response({"sent": r.sent, "reason": r.reason})

    async def api_position(self, request: web.Request) -> web.Response:
        try:
            d = await request.json()
            pos = Position(round(float(d["lat"]), 2), round(float(d["lon"]), 2), utcnow(),
                           bool(d.get("chasing", True)), "app")
        except (ValueError, KeyError, TypeError, json.JSONDecodeError):
            return web.json_response({"ok": False, "reason": "send {\"lat\":..,\"lon\":..}"}, status=400)
        if not (-90 <= pos.lat <= 90 and -180 <= pos.lon <= 180):
            return web.json_response({"ok": False, "reason": "not a position"}, status=400)
        was = self.engine.positions.is_chasing()
        self.engine.positions.update(pos)
        if self.engine.positions.is_chasing() and not was:
            self.engine.note("Chasing mode on (position from the app).")
            for s in self.engine.sources:
                s.wake.set()
        return web.json_response({"ok": True})

    async def api_vote(self, request: web.Request) -> web.Response:
        """POST {"id": "<report id>", "verdict": "true" | "false" | ""} from the app's true / false buttons."""
        try:
            d = await request.json()
            item_id, verdict = str(d["id"]), str(d.get("verdict") or "")
        except (ValueError, KeyError, TypeError):
            return web.json_response({"ok": False, "reason": "send {\"id\":..,\"verdict\":..}"}, status=400)
        if verdict not in ("true", "false", ""):
            return web.json_response({"ok": False, "reason": "verdict is true, false or empty"}, status=400)
        return web.json_response({"ok": True, "known": self.engine.vote(item_id, verdict)})

    async def api_quit(self, request: web.Request) -> web.Response:
        if not self._token_ok(request):
            return web.json_response({"ok": False, "reason": "needs ENGINE_API_TOKEN"}, status=401)
        if self.on_quit:
            self.on_quit()
        return web.json_response({"ok": True})

    async def do_action(self, request: web.Request) -> web.Response:
        data = await self._check_form(request)
        action = request.match_info["action"]
        eng = self.engine
        msg = ""
        if action == "chasing":
            eng.set_manual_chasing(data.get("on") == "1")
        elif action == "where":
            msg = eng.set_position_from_town(str(data.get("town", "")))
        elif action == "test-ping":
            msg = "Test ping: " + await eng.test_ping()
        elif action == "pause-all":
            eng.set_paused_all(data.get("on") == "1")
        elif action == "reload":
            await eng.reload(load_config())
            msg = "Settings reloaded."
        elif action == "run":
            eng.run_now(str(data.get("id")))
            msg = "Checking now (browser sources still wait their polite gap)."
        elif action == "toggle":
            eng.toggle_source(str(data.get("id")))
        elif action == "resume-site":
            eng.resume_site(str(data.get("site")))
        else:
            raise web.HTTPNotFound()
        raise web.HTTPSeeOther("/" + (f"?msg={quote(msg)}" if msg else ""))

    # ---- start / stop ----
    async def start(self) -> str:
        host = str(self.engine.cfg.get("web", "host", default="127.0.0.1"))
        port = int(self.engine.cfg.get("web", "port", default=8765))
        if host not in ("127.0.0.1", "localhost", "::1"):
            self.engine.note(f"Settings: web.host is {host}, so other devices on this network can reach the engine. "
                             "They still need the app key. 127.0.0.1 with Tailscale is safer.")
        self.runner = web.AppRunner(self.app, access_log=None)
        await self.runner.setup()
        site = web.TCPSite(self.runner, host, port)
        await site.start()
        return f"http://{'127.0.0.1' if host in ('0.0.0.0', '::') else host}:{port}/"

    async def stop(self) -> None:
        if self.runner:
            await self.runner.cleanup()
