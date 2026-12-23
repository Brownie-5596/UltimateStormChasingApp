"""Facebook Pages watcher (county sheriffs, emergency management…) in the logged-in browser, very slowly.

One source holds a list of Pages. Each check opens just one Page (the one waited on longest), reads the posts on
the first screen, and moves on; a Page is never opened more often than every `page_min_minutes`. Checkpoints,
"temporarily blocked", "going too fast" or a login wall stop Facebook for a while and ping the owner.
Facebook hides exact post times, so times come from the "2h" / "15m" labels when visible, else the time it was seen.
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta
from typing import Any
from urllib.parse import parse_qs, urlencode, urlparse

from ..models import Item
from ..registry import account_key
from ..util import clean_text, iso, parse_iso, short_hash, utcnow
from .base import SiteWarning, Source, SourceProblem, register, resolve_area

log = logging.getLogger("engine.facebook")

WARNING_TEXTS = ("you're temporarily blocked", "you’re temporarily blocked", "temporarily blocked",
                 "you're going too fast", "you’re going too fast", "we suspended your account",
                 "confirm your identity", "suspicious activity", "your account has been locked",
                 "we limit how often you can post")
LOGIN_TEXTS = ("log in to continue", "log into facebook", "you must log in", "see more on facebook")
LOGGED_OUT_URLS = ("/login", "login.php", "/checkpoint", "/recover")

DOM_SCRIPT = """
() => Array.from(document.querySelectorAll('[role="article"]'))
  .filter(a => !(a.parentElement && a.parentElement.closest('[role="article"]')))
  .slice(0, 8).map(a => {
    const inner = Array.from(a.querySelectorAll('[role="article"]'));  // comments: leave them out
    const saved = inner.map(n => n.style.display);
    inner.forEach(n => { n.style.display = 'none'; });
    const text = a.innerText || '';
    inner.forEach((n, i) => { n.style.display = saved[i]; });
    return {
      text,
      links: Array.from(a.querySelectorAll('a[href]')).map(x => x.href).slice(0, 60),
      photos: Array.from(a.querySelectorAll('img')).filter(i => (i.naturalWidth || i.width) >= 200).length,
      video: !!a.querySelector('video')
    };
  })
"""

UI_LINES = {"like", "comment", "share", "send", "follow", "see more", "see less", "write a comment…",
            "write a comment...", "most relevant", "all reactions:", "top fan", "author", "reply", "edited",
            "view more comments", "view all comments", "see translation", "· ", "·", "shared with public",
            "public", "pinned post", "reels", "admin"}
POST_LINK = re.compile(r"/(posts|permalink|videos|reel|photo|photos)/|story_fbid=|/permalink\.php|fbid=")
REL_TIME = re.compile(r"^(?:(\d+)\s*(m|min|mins|h|hr|hrs|d)|just now|yesterday at .+)$", re.IGNORECASE)


def _clean_link(href: str) -> str:
    u = urlparse(href)
    q = parse_qs(u.query)
    keep = {k: v[0] for k, v in q.items() if k in ("story_fbid", "id", "fbid", "v")}
    return u._replace(query=urlencode(keep), fragment="").geturl()


def parse_articles(rows: list[dict[str, Any]], page_name: str, page_url: str, now: datetime | None = None
                   ) -> list[dict[str, Any]]:
    now = now or utcnow()
    out = []
    for r in rows or []:
        lines = [ln.strip() for ln in (r.get("text") or "").splitlines()]
        posted: datetime | None = None
        body: list[str] = []
        for ln in lines:
            low = ln.lower()
            if not ln or low in UI_LINES or low == page_name.lower():
                continue
            m = REL_TIME.match(low)
            if m:
                if posted is None:
                    if low == "just now":
                        posted = now
                    elif low.startswith("yesterday"):
                        posted = now - timedelta(days=1)
                    else:
                        n, unit = int(m.group(1)), m.group(2)[0]
                        posted = now - {"m": timedelta(minutes=n), "h": timedelta(hours=n),
                                        "d": timedelta(days=n)}[unit]
                continue
            if re.fullmatch(r"[\d.,]+[km]?|\d+ (comments?|shares?|reactions?)|all reactions:.*", low):
                continue
            body.append(ln)
        text = clean_text("\n".join(body))
        if len(text) < 8:
            continue
        link = next((_clean_link(h) for h in r.get("links") or [] if POST_LINK.search(h)), None)
        m = re.search(r"/posts/([^/?#]+)|story_fbid=(\w+)|fbid=(\w+)|/videos/(\d+)|/reel/(\d+)", link or "")
        pid = next((g for g in m.groups() if g), None) if m else None
        out.append({"id": pid or short_hash(page_url, text[:200]), "text": text, "url": link or page_url,
                    "posted": posted, "photo": bool(r.get("photos")), "video": bool(r.get("video"))})
    return out


def check_page(url: str, body_text: str, articles: int) -> None:
    low_url = (url or "").lower()
    if "checkpoint" in low_url:
        raise SiteWarning("facebook", "Facebook is asking for a security check (checkpoint).")
    if any(p in low_url for p in LOGGED_OUT_URLS):
        raise SiteWarning("facebook", "Facebook is showing its login page: the account is logged out.",
                          logged_out=True)
    low = (body_text or "").lower()
    for w in WARNING_TEXTS:
        if w in low:
            raise SiteWarning("facebook", f"Facebook showed a warning (\"{w}\").")
    if not articles and any(w in low for w in LOGIN_TEXTS):
        raise SiteWarning("facebook", "Facebook wants a login to show the page.", logged_out=True)


@register("facebook")
class FacebookSource(Source):
    default_every = 3.0
    default_active_when = "chasing_or_warnings"
    site = "facebook"
    uses_browser = True

    def check_config(self) -> None:
        pages = self.cfg.get("pages") or []
        if isinstance(pages, (str, dict)):
            pages = [pages]
        self.pages: list[dict[str, Any]] = []
        for p in pages:
            if isinstance(p, str):
                p = {"url": p}
            if not isinstance(p, dict) or not p.get("url"):
                continue
            url = str(p["url"]).strip()
            if "PUT-" in url:
                continue  # the example placeholder
            if not url.startswith("http"):
                url = "https://www.facebook.com/" + url.lstrip("/")
            area = resolve_area(p.get("area"), self.engine, self.config_warnings) if p.get("area") else self.area
            name = str(p.get("name") or urlparse(url).path.strip("/").split("/")[0] or url)
            self.pages.append({"url": url, "name": name, "area": area})
        self.use_lists = bool(self.cfg.get("trusted_pages", False))
        if not self.pages and not self.use_lists:
            raise SourceProblem("Add one or more 'pages' (Facebook Page addresses).")
        self.page_min = float(self.cfg.get("page_min_minutes", 25))
        self.daily_limit = int(self.cfg.get("daily_limit", 150))

    def _listed(self) -> list[dict[str, Any]]:
        """Confirmed Facebook pages near you, ahead of you or under a warning, from the source lists."""
        if not self.use_lists:
            return []
        from .trusted import entry_area
        have = {account_key(p["url"]) for p in self.pages}
        out = [{"url": e.url, "name": e.name, "area": entry_area(e, self.engine.gazetteer), "listed": True}
               for e, _ in self.engine.listed_sources() if e.platform == "facebook" and e.key not in have]
        return out[: int(self.engine.cfg.get("trusted_sources", "max_facebook_pages", default=12))]

    def is_active(self) -> tuple[bool, str]:
        if self._listed():
            return True, ""
        if any(self.area_active(p["area"])[0] for p in self.pages):
            return True, ""
        return self.area_active(self.area) if not self.pages else (False, "waiting: not chasing near these "
                                                                         "pages and no warnings there")

    def _next_page(self) -> dict[str, Any] | None:
        store = self.engine.store
        now = utcnow()
        best = None
        for p in self.pages + self._listed():
            if not p.get("listed") and not self.area_active(p["area"])[0]:
                continue
            last = parse_iso(store.bookmark(f"fb-visit:{p['url']}"))
            if last and now - last < timedelta(minutes=self.page_min):
                continue
            if best is None or (last or datetime.min.replace(tzinfo=now.tzinfo)) < best[0]:
                best = (last or datetime.min.replace(tzinfo=now.tzinfo), p)
        return best[1] if best else None

    async def poll(self) -> list[Item]:
        store = self.engine.store
        if store.count(f"loads:{self.id}") >= self.daily_limit:
            self.note = f"daily limit of {self.daily_limit} page loads reached; resumes tomorrow"
            return []
        page_cfg = self._next_page()
        if page_cfg is None:
            self.note = "every page was checked recently"
            return []
        browser = self.engine.get_browser()
        page = await browser.visit("facebook", page_cfg["url"], settle_seconds=(5, 10))
        store.bump(f"loads:{self.id}")
        store.bump("loads:facebook")
        store.set_bookmark(f"fb-visit:{page_cfg['url']}", iso(utcnow()))
        rows = await page.evaluate(DOM_SCRIPT)
        body = ""
        try:
            body = await page.inner_text("body", timeout=5000)
        except Exception:
            pass
        check_page(page.url, body, len(rows or []))
        posts = parse_articles(rows, page_cfg["name"], page_cfg["url"])
        self.note = f"{page_cfg['name']}: {len(posts)} posts on screen"
        now = utcnow()
        items = []
        hint = page_cfg["area"].hint()
        for p in posts:
            item = Item(id=f"facebook:{p['id']}", source=page_cfg["name"], source_kind="facebook",
                        source_id=self.id, text=p["text"], posted_at=p["posted"] or now, fetched_at=now,
                        url=p["url"], has_photo=p["photo"], has_video=p["video"],
                        time_approximate=True, source_key=account_key(page_cfg["url"]),
                        from_list=bool(page_cfg.get("listed")))
            item.place = self.engine.locate(item.text, hint, self)
            items.append(item)
        return items
