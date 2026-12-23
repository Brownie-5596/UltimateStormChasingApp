"""Who said it first, how much that counts, and whether it's really new.

- trust: official (the agency itself), known (established scanner account or media), unconfirmed (everyone else).
- reposts: only one the site itself marks as a repost carries the first account's label (the watchers hand over the
  original post). Quoting an agency or typing "via @agency" never does: anyone can type that. Those keep their own
  label, say what they quote or mention, and don't count as a separate source.
- old posts: the post's own age, an old date in the words, "throwback" wording, the same words or photo seen before.
- track record: how often a source's reports were later backed up. Shown only after CHECKED_BEFORE_SHOWN reports.
"""
from __future__ import annotations

import re
from datetime import date, datetime, timedelta
from typing import Any

from .dedupe import similarity, tokens
from .models import Item, is_closure
from .registry import TRUST_ORDER, SourceRegistry, account_key
from .store import Store
from .util import iso, parse_iso, short_hash, utcnow

CHECKED_BEFORE_SHOWN = 10
OLD_AFTER = timedelta(hours=12)
REMEMBER = timedelta(days=60)
MAX_REMEMBERED = 4000

_VIA = re.compile(r"(?:^RT\s+@|\b(?:via|from|h/t|credit:?)\s+@)([A-Za-z0-9_.\-]{2,40})", re.I)
_THROWBACK = re.compile(r"(?:#tbt\b|#throwback|\bthrowback\b|\bflashback\b|\bon\s+this\s+(?:day|date)\b|\b\d+\s+years?\s+ago\b|"
                        r"\bone\s+year\s+ago\b|\ba\s+year\s+ago\b|\banniversary\b|\blooking\s+back\b|\bfile\s+photo\b|"
                        r"\bfrom\s+last\s+(?:year|month|summer|winter|spring|fall)\b)", re.I)
_MONTHS = "jan feb mar apr may jun jul aug sep oct nov dec".split()
_DATE_WORDS = re.compile(r"\b(jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+((?:19|20)\d\d)\b", re.I)
_DATE_NUM = re.compile(r"\b(\d{1,2})/(\d{1,2})/((?:19|20)?\d\d)\b")


# For a closure only words that can't be about anything else: "worst since 2 years ago" or "(file photo)" says nothing.
_THROWBACK_ROAD = re.compile(r"#tbt\b|#throwback|\bthrowback\b|\bflashback\b|\bon\s+this\s+(?:day|date)\s+in\b|\blooking\s+back\b|"
                             r"^\W*(?:\d+|one|a|two|three|four|five|ten)\s+years?\s+ago\b|\byears?\s+ago\s+today\b", re.I)
_SINCE = re.compile(r"\b(?:since|than|like|as|from|until|before)\s+(?:\w+\s+){0,4}$", re.I)


def newest_date(text: str) -> date | None:
    """The latest full date (with a year) written in the text."""
    found: list[date] = []
    for m in _DATE_WORDS.finditer(text or ""):
        try:
            found.append(date(int(m.group(3)), _MONTHS.index(m.group(1)[:3].lower()) + 1, int(m.group(2))))
        except ValueError:
            continue
    for m in _DATE_NUM.finditer(text or ""):
        y = int(m.group(3))
        try:
            found.append(date(y + 2000 if y < 100 else y, int(m.group(1)), int(m.group(2))))
        except ValueError:
            continue
    return max(found) if found else None


def _undated(text: str) -> str:
    """Without dates that are only compared with: "the longest closure since March 14, 2019"."""
    for pat in (_DATE_WORDS, _DATE_NUM):
        text = pat.sub(lambda m: " " if _SINCE.search(m.string[:m.start()]) else m.group(0), text)
    return text


def default_trust(it: Item, cfg: dict[str, Any] | None) -> str | None:
    """Sources from older settings files that carry Weather Service text, so they needn't be labelled by hand."""
    if "weather.im/iembot-rss/" in str((cfg or {}).get("url") or ""):
        return "official"
    if it.source_kind == "bluesky" and (it.author or "").lower().endswith(".nws-bot.us"):
        return "known"        # unofficial bots that repeat it
    return None


class Trust:
    def __init__(self, registry: SourceRegistry, store: Store):
        self.registry = registry
        self.store = store
        store.state.setdefault("texts", {})     # words hash → [first seen, origin key]
        store.state.setdefault("media", {})     # photo id → first seen
        store.state.setdefault("record", {})    # origin key → {"name", "checked", "right"}
        store.state.setdefault("checks", {})    # item id → [origin key, right?, how, when]

    # ---- who ----
    def label(self, it: Item, cfg: dict[str, Any] | None = None) -> None:
        """Fills in source_key, trust and what the post quotes or mentions."""
        if not it.source_key:
            handle = (it.author or "").lstrip("@")
            it.source_key = account_key(handle, it.source_kind) if handle and it.source_kind in ("x", "bluesky") else None
        entry = self.registry.find(it.source_key)
        given = str((cfg or {}).get("trust") or "").lower()
        if entry:
            it.trust = entry.trust
            it.source = entry.name
            it.source_type = entry.type
            it.origin_key = entry.agency
        else:
            it.trust = given if given in TRUST_ORDER else default_trust(it, cfg) or it.trust or "unconfirmed"
            it.origin_key = it.source_key or f"source:{it.source_id}:{it.source}".lower()
        if not it.origin:
            m = _VIA.search(it.text or "")
            if m and it.source_kind in ("x", "bluesky"):
                key = account_key(m.group(1), it.source_kind)
                if key and key != it.source_key:
                    it.origin = {"key": key, "kind": "mentions"}
        if it.origin:
            self._label_origin(it)

    def _label_origin(self, it: Item) -> None:
        o = dict(it.origin or {})
        key = o.pop("key", None) or account_key(o.get("url") or "")
        entry = self.registry.find(key)
        o.pop("trust", None)
        o.setdefault("kind", "quotes")
        if entry:
            o["source"] = entry.name
            it.repeats = entry.agency
        else:
            o["source"] = f"a post on {'X' if it.source_kind == 'x' else it.source_kind.title()}"  # maybe a private person
            it.repeats = key or f"post:{o.get('url')}"
        it.origin = {k: v for k, v in o.items() if v}

    # ---- old posts ----
    def check_age(self, it: Item, now: datetime | None = None, text: str | None = None) -> None:
        """Marks posts and photos that were around before, and remembers this one. `text`: as posted, before names went.

        A road closure is never old because of its words or photo: agencies post the same sentence and the same picture
        for every closure. Only its own date counts."""
        words_of = text if text is not None else it.text or ""
        closure = is_closure(it)
        now = now or utcnow()
        why = None
        original = parse_iso((it.origin or {}).get("postedAt"))
        if original and it.posted_at - original > OLD_AFTER and not closure:
            why = f"the original post is from {_day(original)}"
        elif (_THROWBACK_ROAD if closure else _THROWBACK).search(words_of):
            why = "it looks back at something from the past"
        elif (d := newest_date(_undated(words_of) if closure else words_of)) and d < (it.posted_at - timedelta(days=3)).date():
            why = f"it's about {d.strftime('%B')} {d.day}, {d.year}"
        words = tokens(words_of)
        texts, media = self.store.state["texts"], self.store.state["media"]
        if len(words) >= 7:
            key = short_hash(" ".join(sorted(words)))
            first = parse_iso((texts.get(key) or [None])[0])
            if first and it.posted_at - first > OLD_AFTER and not closure:
                why = why or f"the same words were posted on {_day(first)}"
            if not first or it.posted_at < first:
                texts[key] = [iso(it.posted_at), it.origin_key or ""]
        for m in it.media:
            first = parse_iso(m.get("made")) or parse_iso(media.get(m["id"]))
            if first and it.posted_at - first > OLD_AFTER and not closure:
                why = why or f"the photo or video is from {_day(first)}"
            if not first or m["id"] not in media:
                media.setdefault(m["id"], iso(min(first or it.posted_at, it.posted_at)))
        if why:
            it.old, it.old_why = True, why

    def prune(self, now: datetime | None = None) -> None:
        cutoff = (now or utcnow()) - REMEMBER
        for name, when in (("texts", lambda v: v[0]), ("media", lambda v: v), ("checks", lambda v: v[3])):
            box = self.store.state[name]
            keep = {k: v for k, v in box.items() if (parse_iso(when(v)) or cutoff) > cutoff}
            if len(keep) > MAX_REMEMBERED:
                keep = dict(sorted(keep.items(), key=lambda kv: str(when(kv[1])))[-MAX_REMEMBERED:])
            self.store.state[name] = keep

    # ---- independent sources ----
    @staticmethod
    def count_independent(items: list[Item]) -> int:
        """How many separate sources a group of posts really has. Copies count as the first one."""
        origins: list[tuple[set[str], set[str]]] = []
        for it in sorted(items, key=lambda i: i.posted_at):
            if it.old or it.time_unknown:
                continue
            words = tokens(it.text)
            mine = {k for k in (it.origin_key or it.id, it.repeats) if k}
            for keys, seen in origins:
                if keys & mine or (len(words) >= 6 and len(words & seen) >= 6 and similarity(words, seen) >= 0.92
                                            and len(words & seen) / max(len(words), len(seen)) >= 0.8):
                    keys |= mine
                    break
            else:
                origins.append((mine, words))
        return max(1, len(origins)) if items else 0

    # ---- track record ----
    def record(self, it: Item, right: bool, how: str) -> None:
        """Counts one report once. The owner's own answer replaces an earlier automatic one."""
        if not it.origin_key or it.trust == "official" and how != "owner":
            return
        checks, book = self.store.state["checks"], self.store.state["record"]
        before = checks.get(it.id)
        if before and (before[2] == "owner" and how != "owner" or before[1] == right):
            if before[2] != how and how == "owner":
                checks[it.id] = [before[0], right, how, iso(utcnow())]
            return
        r = book.setdefault(it.origin_key, {"name": it.source, "checked": 0, "right": 0})
        if before:
            r["checked"] -= 1
            r["right"] -= int(bool(before[1]))
        r["checked"] += 1
        r["right"] += int(right)
        checks[it.id] = [it.origin_key, right, how, iso(utcnow())]

    def forget(self, it: Item) -> None:
        """The owner took his answer back."""
        before = self.store.state["checks"].pop(it.id, None)
        r = self.store.state["record"].get(before[0]) if before else None
        if r:
            r["checked"] = max(0, r["checked"] - 1)
            r["right"] = max(0, r["right"] - int(bool(before[1])))

    def track_record(self, it: Item) -> dict[str, int] | None:
        r = self.store.state["record"].get(it.origin_key or "")
        if not r or r["checked"] < CHECKED_BEFORE_SHOWN:
            return None
        return {"checked": r["checked"], "right": r["right"]}

    def verdict(self, it: Item) -> str | None:
        """"true"/"false" from the owner, "backed" by another source, or None (not confirmed)."""
        c = self.store.state["checks"].get(it.id)
        if not c:
            return None
        return ("true" if c[1] else "false") if c[2] == "owner" else "backed"


def _day(dt: datetime) -> str:
    local = dt.astimezone()
    return f"{local.strftime('%B')} {local.day}, {local.year}"
