"""Downloads: small byte-range reads with retries, and a running total of what was downloaded."""
from __future__ import annotations

import re
import time
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from threading import Lock

import requests

_session = requests.Session()
_session.headers["User-Agent"] = "initiation-timing (weather research script)"
_lock = Lock()
bytes_read = 0


class NotThere(Exception):
    """The file isn't on the server (yet)."""


class NoConnection(Exception):
    """The server couldn't be reached, or kept failing. Never treat this as 'no storms'."""


def fetch(url: str, params: dict | None = None, start: int | None = None, end: int | None = None,
          tries: int = 4) -> tuple[bytes, datetime | None]:
    """The bytes from start to end (inclusive; end None = to the end of the file) and the file's upload time (UTC)."""
    global bytes_read
    headers = {} if start is None else {"Range": f"bytes={start}-{'' if end is None else end}"}
    problem = ""
    for attempt in range(tries):
        if attempt:
            time.sleep(2 ** attempt)
        try:
            r = _session.get(url, params=params, headers=headers, timeout=60)
        except requests.RequestException as e:
            problem = type(e).__name__
            continue
        if r.status_code in (403, 404):
            raise NotThere(url)
        if r.status_code == (200 if start is None else 206):
            if start is not None and end is not None and len(r.content) != end - start + 1:
                problem = "cut off"
                continue
            with _lock:
                bytes_read += len(r.content)
            stamp = r.headers.get("Last-Modified")
            return r.content, parsedate_to_datetime(stamp).astimezone(timezone.utc) if stamp else None
        problem = f"HTTP {r.status_code}"
    raise NoConnection(f"{url}: {problem}")


def list_keys(bucket: str, prefix: str, after: str = "") -> list[str]:
    """File names in a public Amazon S3 bucket that start with prefix."""
    keys: list[str] = []
    while True:
        params = {"list-type": "2", "prefix": prefix}
        if after:
            params["start-after"] = after
        text = fetch(f"https://{bucket}.s3.amazonaws.com/", params)[0].decode()
        page = re.findall(r"<Key>([^<]+)</Key>", text)
        keys += page
        if "<IsTruncated>true" not in text or not page:
            return keys
        after = page[-1]
