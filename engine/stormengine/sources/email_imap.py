"""County alert emails (CodeRED, Everbridge, Alert Iowa/Rave, Nixle, Hyper-Reach, Civic Ready…) from a mailbox.

Use a separate mailbox just for alerts (for example a new Gmail with 2-Step Verification and an app password) and
sign it up for each county's alerts by email. Login details go in .env (EMAIL_IMAP_HOST, EMAIL_USER,
EMAIL_PASSWORD), never in config.yaml. Messages are only read, never deleted.
"""
from __future__ import annotations

import asyncio
import email
import email.policy
import imaplib
import logging
import re
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from email.utils import parseaddr, parsedate_to_datetime
from typing import Any

from ..models import Item
from ..util import clean_text, short_hash, strip_html, utcnow
from .base import Source, SourceProblem, register

log = logging.getLogger("engine.email")

VENDORS = [  # (address or domain contains, name)
    ("everbridge", "Everbridge alert"), ("codered", "CodeRED alert"), ("onsolve", "CodeRED alert"),
    ("getrave", "Rave alert"), ("ravemobilesafety", "Rave alert"), ("smart911", "Smart911 alert"),
    ("alert.iowa", "Alert Iowa"), ("nixle", "Nixle alert"), ("hyper-reach", "Hyper-Reach alert"),
    ("hyperreach", "Hyper-Reach alert"), ("civicready", "Civic Ready alert"), ("civicplus", "Civic Ready alert"),
    ("pubwarn", "PubWarn alert"), ("reachwell", "ReachWell alert"), ("nebraska.gov", "Nebraska State Patrol"),
    ("weather.gov", "N W S"), ("noaa.gov", "N W S"),
]
FOOTER = re.compile(
    r"(?im)^\s*(?:-{2,}\s*$|to (?:unsubscribe|stop receiving|manage)|you (?:are receiving|received) this|"
    r"reply stop|this (?:message|email) was sent|click here to|powered by|unsubscribe|"
    r"manage your (?:subscription|preferences)|privacy policy|do not reply).*", re.DOTALL)


def is_alert_sender(from_header: str) -> bool:
    """The address (not just the name shown) belongs to an alert service or agency."""
    domain = parseaddr(from_header or "")[1].lower().rsplit("@", 1)[-1]
    return any(key in domain for key, _ in VENDORS)


def vendor_name(from_header: str) -> str:
    name, addr = parseaddr(from_header or "")
    low = (addr + " " + name).lower()
    for key, label in VENDORS:
        if key in low:
            return f"{name} ({label})" if name and label.lower() not in name.lower() else label
    return name or addr or "Email alert"


def body_text(msg: EmailMessage) -> str:
    part = msg.get_body(preferencelist=("plain", "html"))
    if part is None:
        return ""
    try:
        content = part.get_content()
    except (LookupError, ValueError):
        payload = part.get_payload(decode=True) or b""
        content = payload.decode("utf-8", "replace")
    if part.get_content_type() == "text/html":
        content = re.sub(r"(?is)<(style|script)[^>]*>.*?</\1>", " ", content)
        content = strip_html(content)
    return content


def message_to_item(raw: bytes, source_id: str, now: datetime | None = None) -> Item | None:
    now = now or utcnow()
    msg = email.message_from_bytes(raw, policy=email.policy.default)
    subject = str(msg.get("Subject") or "").strip()
    text = FOOTER.split(body_text(msg), maxsplit=1)[0]
    text = clean_text(text)
    if subject and not text.lower().startswith(subject.lower()[:40]):
        text = clean_text(f"{subject}\n{text}")
    if not text:
        return None
    try:
        unknown = False
        posted = parsedate_to_datetime(msg.get("Date")).astimezone(timezone.utc)
    except (TypeError, ValueError):
        posted, unknown = now, True
    mid = str(msg.get("Message-ID") or "") or subject + str(msg.get("Date"))
    has_photo = any(p.get_content_maintype() == "image" for p in msg.walk() if p.get_content_disposition() == "attachment")
    return Item(id=f"email:{short_hash(mid)}", source=vendor_name(str(msg.get("From") or "")), source_kind="email",
                source_id=source_id, text=text[:2000], posted_at=min(posted, now), fetched_at=now, has_photo=has_photo,
                time_unknown=unknown,
                trust="official" if is_alert_sender(str(msg.get("From") or "")) else "")


@register("email")
class EmailSource(Source):
    default_every = 1.0
    default_active_when = "always"

    def check_config(self) -> None:
        env = self.engine.cfg
        self.host = env.secret("EMAIL_IMAP_HOST") or "imap.gmail.com"
        self.port = int(env.secret("EMAIL_IMAP_PORT") or 993)
        self.user = env.secret("EMAIL_USER")
        self.password = env.secret("EMAIL_PASSWORD")
        self.folder = str(self.cfg.get("folder") or "INBOX")
        if not self.user or not self.password:
            raise SourceProblem("Put EMAIL_USER and EMAIL_PASSWORD (an app password) in the .env file.")

    async def poll(self) -> list[Item]:
        key = f"imap-uid:{self.id}:{self.user}:{self.folder}"
        last = self.engine.store.bookmark(key)
        validity_key = key + ":validity"
        items, newest, validity = await asyncio.to_thread(self._fetch, last,
                                                          self.engine.store.bookmark(validity_key))
        if newest is not None:
            self.engine.store.set_bookmark(key, newest)
        if validity is not None:
            self.engine.store.set_bookmark(validity_key, validity)
        self.note = f"{len(items)} new messages" if items else "no new messages"
        return items

    def _fetch(self, last_uid: int | None, old_validity: Any) -> tuple[list[Item], int | None, Any]:
        items: list[Item] = []
        conn = imaplib.IMAP4_SSL(self.host, self.port, timeout=30)
        try:
            conn.login(self.user, self.password)
            typ, _ = conn.select(f'"{self.folder}"', readonly=True)
            if typ != "OK":
                raise RuntimeError(f"couldn't open the mail folder '{self.folder}'")
            validity = None
            typ, data = conn.response("UIDVALIDITY")
            if data and data[0]:
                validity = data[0].decode() if isinstance(data[0], bytes) else str(data[0])
            if validity and old_validity and validity != old_validity:
                last_uid = None  # the mailbox was rebuilt; start over from the last day
            if last_uid:
                typ, data = conn.uid("SEARCH", None, f"UID {int(last_uid) + 1}:*")
            else:
                since = (utcnow() - timedelta(days=1)).strftime("%d-%b-%Y")
                typ, data = conn.uid("SEARCH", None, f"SINCE {since}")
            uids = [int(u) for u in (data[0] or b"").split()] if typ == "OK" and data else []
            uids = sorted(u for u in uids if not last_uid or u > int(last_uid))[-50:]
            newest = last_uid
            for uid in uids:
                typ, msg_data = conn.uid("FETCH", str(uid), "(BODY.PEEK[])")
                if typ != "OK" or not msg_data:
                    continue
                raw = next((part[1] for part in msg_data if isinstance(part, tuple)), None)
                if raw:
                    it = message_to_item(raw, self.id)
                    if it:
                        items.append(it)
                newest = max(int(newest or 0), uid)
            if newest is None:
                typ, data = conn.uid("SEARCH", None, "ALL")
                all_uids = [int(u) for u in (data[0] or b"").split()] if typ == "OK" and data else []
                newest = max(all_uids) if all_uids else 0
            return items, newest, validity
        except imaplib.IMAP4.error as e:
            msg = str(e)
            if "AUTHENTICATIONFAILED" in msg.upper() or "invalid credentials" in msg.lower():
                raise RuntimeError("the mailbox refused the login. Check EMAIL_USER and the app password in .env.")
            raise RuntimeError(f"mail server problem: {msg[:200]}")
        finally:
            try:
                conn.logout()
            except Exception:
                pass
