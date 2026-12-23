"""Downloads: cached on disk, retried, with a plain User-Agent that says nothing about the person running it."""
from __future__ import annotations

import json
import time
from pathlib import Path

import requests

_session = requests.Session()
_session.headers["User-Agent"] = "damage-finder-research/1.0"


class SourceDown(RuntimeError):
    """A source could not be reached. Callers say so in the output; they never fill the gap with a guess."""


def get(url: str, params: dict | None = None, cache: Path | None = None, headers: dict | None = None,
        missing_ok: bool = False, tries: int = 4) -> bytes | None:
    """The body, or None when missing_ok and the server says 404. Raises SourceDown otherwise."""
    if cache and cache.exists():
        return cache.read_bytes()
    err = ""
    for i in range(tries):
        try:
            r = _session.get(url, params=params, headers=headers, timeout=(15, 120))
            if r.status_code == 404 and missing_ok:
                return None
            if r.status_code in (200, 206):
                if cache:
                    cache.parent.mkdir(parents=True, exist_ok=True)
                    tmp = cache.with_name(cache.name + ".part")
                    tmp.write_bytes(r.content)
                    tmp.replace(cache)
                return r.content
            err = f"HTTP {r.status_code}"
            if r.status_code in (400, 401, 403, 404):
                break
        except requests.RequestException as e:
            err = type(e).__name__
        if i < tries - 1:
            time.sleep(2 ** (i + 1))
    raise SourceDown(f"{url.split('?')[0]}: {err}")


def get_json(url: str, params: dict | None = None, cache: Path | None = None) -> dict:
    """JSON with a check: ArcGIS answers 200 with an "error" body, which must not be cached as data."""
    d = json.loads(get(url, params, cache))
    if isinstance(d, dict) and "error" in d:
        if cache:
            cache.unlink(missing_ok=True)
        raise SourceDown(f"{url}: {d['error']}")
    return d
