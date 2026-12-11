"""Optional tray icon (Windows notification area): green = fine, yellow = waiting or paused, red = a problem.
Menu: open the status page, pause or resume everything, quit. Needs pystray and Pillow (setup installs them)."""
from __future__ import annotations

import asyncio
import logging
import threading
import webbrowser

log = logging.getLogger("engine.tray")


def _icon(color: str):
    from PIL import Image, ImageDraw
    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse((4, 4, 60, 60), fill=color)
    d.polygon([(34, 10), (18, 36), (30, 36), (26, 56), (46, 26), (34, 26)], fill="white")  # lightning bolt
    return img


COLORS = {"ok": "#2f8f4e", "waiting": "#c99a1a", "problem": "#b3372f"}


class Tray:
    def __init__(self, engine, loop: asyncio.AbstractEventLoop, url: str, on_quit):
        self.engine = engine
        self.loop = loop
        self.url = url
        self.on_quit = on_quit
        self.icon = None
        self.mood = "ok"

    def start(self) -> bool:
        try:
            import pystray
        except Exception as e:  # not installed, or no desktop (Linux server)
            log.info("No tray icon (%s).", e)
            return False

        def call(fn, *args):
            self.loop.call_soon_threadsafe(fn, *args)

        menu = pystray.Menu(
            pystray.MenuItem("Open status page", lambda: webbrowser.open(self.url), default=True),
            pystray.MenuItem("Pause everything", lambda: call(self.engine.set_paused_all, True)),
            pystray.MenuItem("Resume everything", lambda: call(self.engine.set_paused_all, False)),
            pystray.MenuItem("Chasing mode on", lambda: call(self.engine.set_manual_chasing, True)),
            pystray.MenuItem("Chasing mode off", lambda: call(self.engine.set_manual_chasing, False)),
            pystray.MenuItem("Quit engine", lambda: call(self.on_quit)),
        )
        try:
            self.icon = pystray.Icon("storm-engine", _icon(COLORS["ok"]), "Storm chase engine", menu)
            threading.Thread(target=self.icon.run, daemon=True, name="tray").start()
            return True
        except Exception as e:
            log.info("No tray icon (%s).", e)
            return False

    def refresh(self) -> None:
        if not self.icon:
            return
        st = self.engine.status()
        states = [s["state"] for s in st["sources"]]
        mood = "problem" if any(x in ("problem", "needs setup") for x in states) or st["sitePauses"] else \
            "waiting" if st["pausedAll"] or not any(x in ("ok", "checking") for x in states) else "ok"
        tip = f"Storm chase engine: {'chasing' if st['chasing'] else 'not chasing'}, {st['itemsLast24h']} reports today"
        try:
            if mood != self.mood:
                self.icon.icon = _icon(COLORS[mood])
                self.mood = mood
            self.icon.title = tip[:120]
        except Exception:
            pass

    def stop(self) -> None:
        if self.icon:
            try:
                self.icon.stop()
            except Exception:
                pass
