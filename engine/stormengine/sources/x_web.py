"""X (Twitter) watcher: reloads one X List (or one account's page) in the logged-in browser, slowly.

Best set-up: make an X List on the watcher account holding every account to watch (Omaha Scanner, sheriffs…),
and put the List's address here. One page load then covers them all.

Posts are read from the page's own data as it loads (the timeline JSON the site fetches), with the visible posts on
screen as a fallback. Any warning, login or "something went wrong" page stops X for a while (browser
pause_hours_on_warning) and pings the owner.
"""
from __future__ import annotations

import asyncio
import logging
import re
from datetime import datetime, timezone
from typing import Any, Iterator

from ..models import Item
from ..util import clean_text, iso, parse_iso, utcnow
from .base import SiteWarning, Source, SourceProblem, register

log = logging.getLogger("engine.x")

TIMELINE_KEYS = ("ListLatestTweetsTimeline", "UserTweets", "HomeLatestTimeline", "HomeTimeline", "SearchTimeline",
                 "ListTimeline")
SOFT_WARNING_TEXTS = ("something went wrong. try reloading",)  # only counts when no posts loaded
WARNING_TEXTS = ("rate limit exceeded", "unusual activity",
                 "verify your identity", "your account is suspended", "your account has been locked",
                 "help us keep x secure", "are you a robot", "authenticate your account")
LOGGED_OUT_URLS = ("/i/flow/login", "/login", "/account/access", "/i/flow/signup", "/account/suspended")

DOM_SCRIPT = """
() => Array.from(document.querySelectorAll('article[data-testid="tweet"]')).slice(0, 25).map(a => {
  const t = a.querySelector('[data-testid="tweetText"]');
  const time = a.querySelector('time');
  const link = time ? time.closest('a') : a.querySelector('a[href*="/status/"]');
  const user = a.querySelector('[data-testid="User-Name"]');
  return {
    text: t ? t.innerText : '',
    datetime: time ? time.getAttribute('datetime') : null,
    href: link ? link.href : null,
    user: user ? user.innerText : '',
    photos: a.querySelectorAll('[data-testid="tweetPhoto"]').length,
    video: !!a.querySelector('[data-testid="videoPlayer"], video'),
    social: (a.querySelector('[data-testid="socialContext"]') || {}).innerText || ''
  };
})
"""


def _walk(obj: Any) -> Iterator[dict[str, Any]]:
    """Every object, except the posts inside a repost or a quote (those are read together with it)."""
    if isinstance(obj, dict):
        yield obj
        for k, v in obj.items():
            if k not in ("retweeted_status_result", "quoted_status_result"):
                yield from _walk(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from _walk(v)


def _tweet_from(node: dict[str, Any]) -> dict[str, Any] | None:
    if node.get("__typename") == "TweetWithVisibilityResults" and isinstance(node.get("tweet"), dict):
        node = node["tweet"]
    if node.get("__typename") not in ("Tweet", None) or "legacy" not in node or "rest_id" not in node:
        return None
    legacy = node.get("legacy") or {}
    if "full_text" not in legacy and "created_at" not in legacy:
        return None
    rt = (legacy.get("retweeted_status_result") or {}).get("result")
    if isinstance(rt, dict):  # a repost: use the original post
        inner = _tweet_from(rt)
        if inner:
            by = ((node.get("core") or {}).get("user_results") or {}).get("result") or {}
            inner["reposted_by"] = (by.get("core") or {}).get("name") or (by.get("legacy") or {}).get("name") or \
                (by.get("core") or {}).get("screen_name") or (by.get("legacy") or {}).get("screen_name") or "a repost"
            return inner
    note = (((node.get("note_tweet") or {}).get("note_tweet_results") or {}).get("result") or {}).get("text")
    text = note or legacy.get("full_text") or ""
    user = ((node.get("core") or {}).get("user_results") or {}).get("result") or {}
    ucore = user.get("core") or {}
    ulegacy = user.get("legacy") or {}
    handle = ucore.get("screen_name") or ulegacy.get("screen_name") or ""
    name = ucore.get("name") or ulegacy.get("name") or handle
    media = ((legacy.get("extended_entities") or {}).get("media") or (legacy.get("entities") or {}).get("media")
             or [])
    types = {m.get("type") for m in media if isinstance(m, dict)}
    for u in (legacy.get("entities") or {}).get("urls") or []:  # show real links instead of t.co
        if u.get("url") and u.get("expanded_url"):
            text = text.replace(u["url"], u["expanded_url"])
    for m in media:
        if isinstance(m, dict) and m.get("url"):
            text = text.replace(m["url"], "").strip()
    try:
        posted = datetime.strptime(legacy.get("created_at", ""), "%a %b %d %H:%M:%S %z %Y").astimezone(timezone.utc)
    except ValueError:
        posted = None
    quoted = node.get("quoted_status_result")
    q = _tweet_from(quoted["result"]) if isinstance(quoted, dict) and isinstance(quoted.get("result"), dict) else None
    return {"id": str(node["rest_id"]), "text": text, "handle": handle, "name": name, "posted": posted,
            "photo": "photo" in types, "video": bool(types & {"video", "animated_gif"}),
            "media": [m for m in (media_made(x) for x in media if isinstance(x, dict)) if m],
            "quotes": {"handle": q["handle"], "id": q["id"], "posted": q["posted"]} if q else None}


def media_made(m: dict[str, Any]) -> dict[str, str] | None:
    """X's photo and video numbers hold the moment they were uploaded, so a reused old photo shows its real age."""
    mid = str(m.get("id_str") or "")
    if not mid.isdigit() or len(mid) < 17:
        return None
    made = datetime.fromtimestamp(((int(mid) >> 22) + 1288834974657) / 1000, tz=timezone.utc)
    return {"id": f"x:{mid}", "made": iso(made) or ""}


def parse_timeline(payloads: list[Any]) -> list[dict[str, Any]]:
    """Every post found in X's timeline JSON responses (newest first, no repeats)."""
    seen: dict[str, dict[str, Any]] = {}
    for p in payloads:
        for node in _walk(p):
            if node.get("__typename") in ("Tweet", "TweetWithVisibilityResults"):
                t = _tweet_from(node)
                if t and (t["id"] not in seen or seen[t["id"]].get("reposted_by") and not t.get("reposted_by")):
                    seen[t["id"]] = t
    return sorted(seen.values(), key=lambda t: t["posted"] or utcnow(), reverse=True)


def parse_dom(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    for r in rows or []:
        href = r.get("href") or ""
        m = re.search(r"/([A-Za-z0-9_]{1,30})/status/(\d+)", href)
        if not m:
            continue
        user_lines = [ln.strip() for ln in (r.get("user") or "").splitlines() if ln.strip()]
        name = user_lines[0] if user_lines else m.group(1)
        out.append({"id": m.group(2), "text": r.get("text") or "", "handle": m.group(1), "name": name,
                    "posted": parse_iso(r.get("datetime")), "photo": bool(r.get("photos")),
                    "video": bool(r.get("video")), "reposted_by": _reposter(r.get("social"))})
    return out


def _reposter(social: str | None) -> str | None:
    m = re.match(r"(.+?)\s+(?:reposted|retweeted)\b", (social or "").strip(), re.IGNORECASE)
    return m.group(1).strip() if m else None


def check_page(url: str, body_text: str, statuses: list[int], posts_found: int = 0) -> None:
    low_url = (url or "").lower()
    if any(p in low_url for p in LOGGED_OUT_URLS):
        raise SiteWarning("x", "X is showing its login page: the watcher account is logged out.", logged_out=True)
    low = (body_text or "").lower()
    for w in WARNING_TEXTS:
        if w in low:
            raise SiteWarning("x", f"X showed a warning (\"{w}\").")
    if 429 in statuses:
        raise SiteWarning("x", "X said too many requests (429).")
    if not posts_found:
        for w in SOFT_WARNING_TEXTS:
            if w in low:
                raise SiteWarning("x", f"X showed \"{w}\" and no posts.")


@register("x")
class XWebSource(Source):
    default_every = 5.0
    default_active_when = "chasing_or_warnings"
    site = "x"
    uses_browser = True

    def check_config(self) -> None:
        url = str(self.cfg.get("url") or "").strip()
        account = str(self.cfg.get("account") or "").strip().lstrip("@")
        if not url and account:
            url = f"https://x.com/{account}"
        if not url:
            raise SourceProblem("Add 'url' (an X List address like https://x.com/i/lists/123…) or 'account'.")
        if "PUT-" in url:
            raise SourceProblem("Paste your X List's address after 'url:' (it still has the example text).")
        self.url = url.replace("twitter.com", "x.com")
        self.daily_limit = int(self.cfg.get("daily_limit", 150))

    async def poll(self) -> list[Item]:
        store = self.engine.store
        if store.count(f"loads:{self.id}") >= self.daily_limit:
            self.note = f"daily limit of {self.daily_limit} page loads reached; resumes tomorrow"
            return []
        payloads: list[Any] = []
        statuses: list[int] = []
        pending: list[asyncio.Task] = []

        async def grab(resp) -> None:
            try:
                payloads.append(await resp.json())
            except Exception:
                pass

        def on_response(resp) -> None:
            if any(k in resp.url for k in TIMELINE_KEYS):
                statuses.append(resp.status)
                if resp.status == 200:
                    pending.append(asyncio.ensure_future(grab(resp)))

        def attach(page) -> None:
            page.on("response", on_response)

        browser = self.engine.get_browser()
        page = await browser.visit("x", self.url, settle_seconds=(5, 9), on_page=attach)
        try:
            store.bump(f"loads:{self.id}")
            store.bump("loads:x")
            if pending:
                await asyncio.wait(pending, timeout=10)
            body = ""
            try:
                body = await page.inner_text("body", timeout=5000)
            except Exception:
                pass
            posts = parse_timeline(payloads)
            if not posts:
                posts = parse_dom(await page.evaluate(DOM_SCRIPT))
            check_page(page.url, body, statuses, len(posts))
        finally:
            try:
                page.remove_listener("response", on_response)
            except Exception:
                pass
        self.note = f"{len(posts)} posts on screen"
        now = utcnow()
        items = []
        for p in posts:
            if not p["text"].strip() and not (p["photo"] or p["video"]):
                continue
            q = p.get("quotes")
            listed = self.engine.trust.registry.find(f"x:{p['handle'].lower()}") if p["handle"] else None
            hide = bool(p.get("reposted_by")) and not listed   # a repost of someone who may be a private person
            items.append(Item(
                id=f"x:{p['id']}", source="A post on X" if hide else p["name"] or p["handle"], source_kind="x", source_id=self.id,
                text=clean_text(p["text"]), posted_at=p["posted"] or now, fetched_at=now,
                url=f"https://x.com/{'i' if hide else p['handle'] or 'i'}/status/{p['id']}",
                author=f"@{p['handle']}" if p["handle"] and not hide else None,
                reposted_by=p.get("reposted_by"), media=p.get("media") or [],
                source_key=f"x:post-{p['id']}" if hide else None,
                origin={"key": f"x:{q['handle'].lower()}", "url": f"https://x.com/i/status/{q['id']}",
                        "kind": "quotes", "postedAt": iso(q["posted"])} if q else None,
                has_photo=p["photo"], has_video=p["video"], time_unknown=p["posted"] is None))
        return items
