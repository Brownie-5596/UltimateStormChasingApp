"""The one logged-in Chrome window the X and Facebook watchers share.

- Uses its own profile folder (engine/.profile, git-ignored); the owner logs in once with `Log In To X and Facebook`.
- One page load at a time, at least `min_seconds_between_loads` apart (plus random extra), like a person
  clicking between tabs. Each site gets its own tab, reused.
- Closes itself after `idle_close_minutes` with nothing to do, and opens again when needed.
"""
from __future__ import annotations

import asyncio
import logging
import random
import time as _time
from pathlib import Path
from typing import Any

from .util import ENGINE_DIR

log = logging.getLogger("engine.browser")


class BrowserUnavailable(Exception):
    pass


class BrowserManager:
    def __init__(self, cfg: dict[str, Any]):
        self.cfg = cfg
        profile = Path(str(cfg.get("profile_dir") or ".profile"))
        self.profile_dir = profile if profile.is_absolute() else ENGINE_DIR / profile
        self.min_gap = float(cfg.get("min_seconds_between_loads", 75))
        self.idle_close = float(cfg.get("idle_close_minutes", 20)) * 60
        self._pw = None
        self._ctx = None
        self._pages: dict[str, Any] = {}
        self._lock = asyncio.Lock()
        self._last_load = 0.0
        self._last_use = 0.0
        self.loads = 0
        self.open = False

    async def _ensure(self):
        if self._ctx is not None:
            return self._ctx
        try:
            from playwright.async_api import async_playwright
        except ImportError as e:
            raise BrowserUnavailable("Playwright isn't installed. Run setup again.") from e
        self.profile_dir.mkdir(parents=True, exist_ok=True)
        self._pw = await async_playwright().start()
        opts: dict[str, Any] = {"headless": bool(self.cfg.get("headless", False)),
                                "viewport": {"width": 1280, "height": 900}, "locale": "en-US"}
        channel = str(self.cfg.get("channel") or "").strip()
        exe = str(self.cfg.get("executable_path") or "").strip()  # advanced: a specific Chrome/Chromium file
        if exe:
            opts["executable_path"] = exe
            channel = ""
        try:
            self._ctx = await self._pw.chromium.launch_persistent_context(
                str(self.profile_dir), channel=channel or None, **opts)
        except Exception as e:  # Chrome not installed: use Playwright's own Chromium
            if not channel:
                raise BrowserUnavailable(f"Couldn't open the browser: {e}") from e
            log.info("Chrome (%s) didn't start (%s); using Playwright's Chromium.", channel, str(e)[:120])
            try:
                self._ctx = await self._pw.chromium.launch_persistent_context(str(self.profile_dir), **opts)
            except Exception as e2:
                raise BrowserUnavailable(
                    "Couldn't open a browser. Install Google Chrome, or run setup again "
                    f"(it installs Playwright's Chromium). Details: {e2}") from e2
        self._ctx.on("close", lambda *_: self._forget())
        self.open = True
        log.info("Browser opened (profile %s).", self.profile_dir)
        return self._ctx

    def _forget(self) -> None:
        self._ctx = None
        self._pages = {}
        self.open = False

    async def page(self, site: str):
        ctx = await self._ensure()
        page = self._pages.get(site)
        if page is None or page.is_closed():
            existing = [p for p in ctx.pages if not p.is_closed() and p not in self._pages.values()]
            page = existing[0] if existing and not self._pages else await ctx.new_page()
            self._pages[site] = page
        return page

    async def visit(self, site: str, url: str, settle_seconds: tuple[float, float] = (4, 8), on_page=None):
        """Loads `url` in the site's tab, politely spaced from the last load. `on_page(page)` runs before the
        load (to attach listeners). Returns the page after it has settled."""
        async with self._lock:
            wait = self._last_load + self.min_gap * random.uniform(1.0, 1.4) - _time.monotonic()
            if wait > 0:
                await asyncio.sleep(wait)
            page = await self.page(site)
            if on_page:
                on_page(page)
            try:
                await page.bring_to_front()
            except Exception:
                pass
            await page.goto(url, wait_until="domcontentloaded", timeout=45000)
            self.loads += 1
            self._last_load = _time.monotonic()
            await page.wait_for_timeout(random.uniform(*settle_seconds) * 1000)
            try:  # a person's mouse drifts a little; no scrolling past the first screen
                await page.mouse.move(random.randint(300, 900), random.randint(200, 700), steps=random.randint(5, 15))
                if random.random() < 0.5:
                    await page.mouse.wheel(0, random.randint(80, 300))
                    await page.wait_for_timeout(random.uniform(800, 2000))
            except Exception:
                pass
            self._last_use = _time.monotonic()
            return page

    async def close_if_idle(self) -> None:
        if self._ctx is not None and self._last_use and _time.monotonic() - self._last_use > self.idle_close:
            log.info("Browser idle; closing it until it's needed again.")
            await self.close()

    async def close(self) -> None:
        ctx, pw = self._ctx, self._pw
        self._forget()
        self._pw = None
        try:
            if ctx is not None:
                await ctx.close()
        except Exception:
            pass
        try:
            if pw is not None:
                await pw.stop()
        except Exception:
            pass


async def login_session(cfg: dict[str, Any]) -> None:
    """Opens the watcher's browser on the X and Facebook login pages and waits for the owner to finish."""
    mgr = BrowserManager({**cfg, "headless": False})
    ctx = await mgr._ensure()
    x = ctx.pages[0] if ctx.pages else await ctx.new_page()
    await x.goto("https://x.com/login", wait_until="domcontentloaded")
    fb = await ctx.new_page()
    await fb.goto("https://www.facebook.com/", wait_until="domcontentloaded")
    print()
    print("A browser window opened with two tabs: X and Facebook.")
    print("  1. In the X tab, log in with the separate watcher X account.")
    print("  2. In the Facebook tab, log in with the gaming Facebook account.")
    print("  3. Tick 'remember me' / 'trust this browser' if asked.")
    print("When both show your home timeline, come back here and press Enter.")
    loop = asyncio.get_running_loop()
    await loop.run_in_executor(None, input)
    await mgr.close()
    print("Saved. The engine will use these logins. You don't need to do this again unless a site logs you out.")
