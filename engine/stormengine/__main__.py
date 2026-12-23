"""Command line: python -m stormengine <command>

  run          start the engine (default)
  login        open the watcher browser to log in to X and Facebook (once)
  init         make config.yaml and .env if missing, with random private ntfy topics
  check        check settings and connections (ntfy, Bluesky, NWS, mailbox) without starting
  test-ping    send a test ping to the phone
  ping         send a ping (for other tools): --title "…" [--message "…"] [--type first-storm] [--priority 4]
  phone-setup  print what to type into the ntfy app and the iPad app
  check-sources  test every link in the source lists (slowly) and say which are dead, renamed or long silent
  x-list       print the confirmed X accounts to add to your X List
  stop         stop a running engine
"""
from __future__ import annotations

import argparse
import asyncio
import json
import logging
import logging.handlers
import signal
import sys
import urllib.request
import webbrowser

from . import __version__
from .config import ENV_FILE, ConfigError, init_files, load_config
from .util import ENGINE_DIR


def setup_logging(level: str = "INFO") -> None:
    logs = ENGINE_DIR / "data" / "logs"
    logs.mkdir(parents=True, exist_ok=True)
    fmt = logging.Formatter("%(asctime)s %(levelname)-7s %(name)s: %(message)s", "%Y-%m-%d %H:%M:%S")
    root = logging.getLogger()
    root.setLevel(getattr(logging, level.upper(), logging.INFO))
    fh = logging.handlers.RotatingFileHandler(logs / "engine.log", maxBytes=2_000_000, backupCount=3,
                                              encoding="utf-8")
    fh.setFormatter(fmt)
    root.addHandler(fh)
    if sys.stdout:  # pythonw has no console
        sh = logging.StreamHandler(sys.stdout)
        sh.setFormatter(logging.Formatter("%(asctime)s  %(message)s", "%H:%M:%S"))
        root.addHandler(sh)
    for noisy in ("aiohttp.access", "asyncio"):
        logging.getLogger(noisy).setLevel(logging.WARNING)


def _load():
    try:
        return load_config()
    except ConfigError as e:
        print(f"\n{e}\nFix config.yaml (or copy config.example.yaml over it) and try again.")
        sys.exit(2)


async def run_engine(open_page: bool) -> None:
    from .engine import Engine
    from .tray import Tray
    from .web import WebApp

    cfg = _load()
    engine = Engine(cfg)
    stop = asyncio.Event()
    web = WebApp(engine, on_quit=stop.set)
    await engine.start()
    try:
        url = await web.start()
    except OSError as e:
        print(f"The engine's web page couldn't start on port {cfg.get('web', 'port')}: {e}\n"
              "Is the engine already running? Close the other window first.")
        await engine.stop()
        return
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop.set)
        except (NotImplementedError, RuntimeError):
            pass  # Windows: Ctrl+C arrives as KeyboardInterrupt
    tray = None
    if cfg.get("tray", default=True):
        tray = Tray(engine, loop, url, stop.set)
        if not tray.start():
            tray = None
    print(f"\nStorm chase engine {__version__} is running. Status page: {url}")
    print("Leave this window open (minimize it). Press Ctrl+C or close the window to stop.\n")
    if open_page and cfg.get("web", "open_browser", default=True):
        try:
            webbrowser.open(url)
        except Exception:
            pass
    try:
        while not stop.is_set():
            try:
                await asyncio.wait_for(stop.wait(), timeout=10)
            except asyncio.TimeoutError:
                pass
            if tray:
                tray.refresh()
    finally:
        if tray:
            tray.stop()
        await web.stop()
        await engine.stop()


async def check() -> int:
    import aiohttp

    from .ntfy import Ntfy
    cfg = _load()
    bad = 0
    print(f"Settings file: {cfg.path} ({len(cfg.sources)} sources)")
    for w in cfg.warnings:
        print(f"  ! {w}")
    print(f".env file: {'found' if ENV_FILE.exists() else 'MISSING (run setup)'}")
    for k in ("NTFY_PING_TOPIC", "NTFY_FEED_TOPIC", "NTFY_POSITION_TOPIC"):
        if not cfg.secret(k):
            print(f"  ! {k} is empty in .env")
            bad += 1
    async with aiohttp.ClientSession() as s:
        n = Ntfy(s, cfg.secret("NTFY_SERVER"), cfg.secret("NTFY_TOKEN"))
        rem = await n.messages_remaining()
        print(f"ntfy: {'reachable, ' + str(rem) + ' messages left today' if rem is not None else 'NOT reachable'}")
        bad += rem is None
        try:
            async with s.get("https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed",
                             params={"actor": "bsky.app", "limit": "1"}) as r:
                print(f"Bluesky: {'OK' if r.status == 200 else r.status}")
        except Exception as e:
            print(f"Bluesky: not reachable ({e})")
        try:
            async with s.get("https://api.weather.gov/alerts/active", params={"area": "ND"},
                             headers={"User-Agent": "(UltimateStormChasingApp engine, check)"}) as r:
                print(f"NWS: {'OK' if r.status == 200 else r.status}")
        except Exception as e:
            print(f"NWS: not reachable ({e})")
    from .engine import Engine
    engine = Engine(cfg)
    for src in engine._build_sources():
        flag = "OK " if not src.problem else "!! "
        print(f"  {flag}{src.name} ({src.kind}){': ' + src.problem if src.problem else ''}")
        for w in src.config_warnings:
            print(f"     ! {w}")
        bad += bool(src.problem) and src.cfg.get("enabled", True)
        if src.kind == "email" and not src.problem:
            try:
                items = await src.poll()
                print(f"     mailbox login OK ({len(items)} messages from the last day)")
            except Exception as e:
                print(f"     mailbox: {e}")
                bad += 1
    print("\nAll good." if not bad else f"\n{bad} thing(s) to fix above.")
    return 1 if bad else 0


async def send_ping(kind: str, title: str, message: str, priority: int, force: bool) -> int:
    """Through the running engine if there is one (so quiet hours and limits apply), else straight to ntfy."""
    cfg = _load()
    port = int(cfg.get("web", "port", default=8765))
    body = json.dumps({"type": kind, "title": title, "message": message, "priority": priority}).encode()
    req = urllib.request.Request(f"http://127.0.0.1:{port}/api/ping", data=body, method="POST",
                                 headers={"Content-Type": "application/json",
                                          "Authorization": f"Bearer {cfg.secret('ENGINE_API_TOKEN')}"})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            res = json.loads(r.read().decode())
            print(f"Engine: {res.get('reason')}")
            return 0 if res.get("sent") else 1
    except Exception:
        pass
    import aiohttp

    from .ntfy import Ntfy
    async with aiohttp.ClientSession() as s:
        n = Ntfy(s, cfg.secret("NTFY_SERVER"), cfg.secret("NTFY_TOKEN"))
        ok = await n.publish(cfg.secret("NTFY_PING_TOPIC"), message or title, title=title, priority=priority)
        print("Sent straight to ntfy (the engine isn't running)." if ok else f"Not sent: {n.last_error}")
        return 0 if ok else 1


def _engine_running(cfg) -> bool:
    port = int(cfg.get("web", "port", default=8765))
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/feeds/engine-status.json", timeout=3):
            return True
    except Exception:
        return False


def stop_engine() -> int:
    cfg = _load()
    port = int(cfg.get("web", "port", default=8765))
    req = urllib.request.Request(f"http://127.0.0.1:{port}/api/quit", data=b"{}", method="POST",
                                 headers={"Authorization": f"Bearer {cfg.secret('ENGINE_API_TOKEN')}"})
    try:
        with urllib.request.urlopen(req, timeout=10):
            print("The engine is stopping.")
            return 0
    except Exception:
        print("The engine doesn't seem to be running.")
        return 1


def phone_setup() -> None:
    cfg = _load()
    server = cfg.secret("NTFY_SERVER") or "https://ntfy.sh"
    print(f"""
iPhone (pings):
  1. Install "ntfy" from the App Store (free).
  2. Open it, tap +, and type this topic name exactly:
       {cfg.secret('NTFY_PING_TOPIC') or '(not set: run setup)'}
     Server: {'leave the default' if server == 'https://ntfy.sh' else server}
  3. Allow notifications, and allow "Time Sensitive" notifications in Settings > Notifications > ntfy.

iPad app (Settings > Chasing > Background engine):
  Address:      https://<this PC's Tailscale name>/feeds   (README, "Read the feed over Tailscale")
  App key:      {cfg.secret('ENGINE_APP_KEY') or '(not set: run setup)'}
  Backup topic: {cfg.secret('NTFY_FEED_TOPIC') or '(not set)'}
  ntfy server:  {server}

Keep these private: with the key someone could read your engine's feed, with a topic name your reports.
""")


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="stormengine", description="Storm chase background engine")
    p.add_argument("command", nargs="?", default="run",
                   choices=["run", "login", "init", "check", "test-ping", "ping", "phone-setup", "check-sources", "x-list", "stop",
                            "version"])
    p.add_argument("--state", action="append", default=[], help="check-sources / x-list: only this state")
    p.add_argument("--no-page", action="store_true", help="don't open the status page in a browser")
    p.add_argument("--title", default="")
    p.add_argument("--message", default="")
    p.add_argument("--type", default="module")
    p.add_argument("--priority", type=int, default=3)
    args = p.parse_args(argv)

    if args.command == "version":
        print(__version__)
        return 0
    if args.command == "init":
        for line in init_files() or ["Nothing to do: config.yaml and .env already exist."]:
            print(line)
        return 0
    if args.command == "stop":
        return stop_engine()
    if args.command == "check-sources":
        from .check_sources import run as check_lists
        return asyncio.run(check_lists([s.upper() for s in args.state]))
    if args.command == "x-list":
        from .registry import SourceRegistry
        for e in SourceRegistry.load().x_handles([s.upper() for s in args.state]):
            print(f"@{(e.key or '').split(':', 1)[-1]:<20} {e.name}" + ("" if e.name.endswith(f", {e.state}") else f", {e.state}"))
        return 0
    if args.command == "phone-setup":
        phone_setup()
        return 0
    if args.command == "check":
        return asyncio.run(check())
    if args.command == "login":
        from .browser import login_session
        cfg = _load()
        if _engine_running(cfg):
            print("The engine is running and using the browser. Stop it first (Stop Engine.bat, or the tray icon's"
                  " Quit), then run this again.")
            return 1
        asyncio.run(login_session(cfg.get("browser")))
        return 0
    if args.command == "test-ping":
        return asyncio.run(send_ping("test", "Test ping from the storm chase engine",
                                     "If you can read this on your phone, pings work.", 4, True))
    if args.command == "ping":
        if not args.title:
            print("Give a --title.")
            return 2
        return asyncio.run(send_ping(args.type, args.title, args.message, args.priority, False))
    setup_logging(_load().get("engine", "log_level", default="INFO") or "INFO")
    try:
        asyncio.run(run_engine(open_page=not args.no_page))
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
