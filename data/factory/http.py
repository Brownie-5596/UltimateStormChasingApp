"""Downloads with retries and polite timeouts. Everything a pipeline fetches goes through here."""
from __future__ import annotations

import json
import logging
import time
from pathlib import Path

import os

import requests
import urllib3.util.connection

log = logging.getLogger("factory")

# GitHub's runners have no IPv6 route, and some servers (Geofabrik) sometimes fail there with "Network is unreachable"
# instead of falling back to IPv4. Use IPv4 only unless DATA_FACTORY_IPV6=1.
if os.environ.get("DATA_FACTORY_IPV6") != "1":
    urllib3.util.connection.HAS_IPV6 = False

USER_AGENT = "UltimateChase-data-factory/1 (personal storm-chasing map layers)"
_session = requests.Session()
_session.headers["User-Agent"] = USER_AGENT


def get(url: str, params: dict | None = None, *, tries: int = 5, timeout: float = 120) -> requests.Response:
    """GET with retries (backoff 2, 4, 8… s) on network errors and 429/5xx."""
    delay = 2.0
    last: Exception | None = None
    for attempt in range(1, tries + 1):
        try:
            r = _session.get(url, params=params, timeout=timeout)
            if r.status_code in (429, 500, 502, 503, 504):
                raise requests.HTTPError(f"HTTP {r.status_code}", response=r)
            r.raise_for_status()
            return r
        except (requests.RequestException, ValueError) as e:  # noqa: PERF203
            last = e
            if attempt == tries:
                break
            log.warning("GET %s failed (%s), retry %d/%d in %.0f s", url, e, attempt, tries - 1, delay)
            time.sleep(delay)
            delay *= 2
    raise RuntimeError(f"Download failed after {tries} tries: {url}: {last}")


def get_json(url: str, params: dict | None = None, **kw) -> object:
    r = get(url, params, **kw)
    try:
        return r.json()
    except json.JSONDecodeError as e:
        raise RuntimeError(f"Not JSON from {url}: {r.text[:200]}") from e


def download(url: str | list[str], dest: Path, *, tries: int = 5, max_age_hours: float | None = None) -> Path:
    """Streams a big file to `dest` (kept and reused when younger than `max_age_hours`).

    `url` may be a list of mirrors: each is tried in turn, and the whole list again after a pause
    (backoff 15, 30, 60… s), because a runner sometimes can't reach one server for a minute or two."""
    urls = [url] if isinstance(url, str) else list(url)
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and max_age_hours is not None and (time.time() - dest.stat().st_mtime) < max_age_hours * 3600:
        log.info("Using cached %s", dest.name)
        return dest
    tmp = dest.with_suffix(dest.suffix + ".part")
    delay = 15.0
    errors: list[str] = []
    for attempt in range(1, tries + 1):
        for u in urls:
            try:
                with _session.get(u, stream=True, timeout=300) as r:
                    r.raise_for_status()
                    with open(tmp, "wb") as f:
                        for chunk in r.iter_content(1 << 20):
                            f.write(chunk)
                tmp.replace(dest)
                log.info("Downloaded %s from %s (%.1f MB)", dest.name, u, dest.stat().st_size / 1e6)
                return dest
            except requests.RequestException as e:
                errors.append(f"{u}: {e}")
                log.warning("Download %s failed (%s)", u, e)
        if attempt < tries:
            log.warning("Retrying in %.0f s (%d/%d)", delay, attempt, tries - 1)
            time.sleep(delay)
            delay *= 2
    raise RuntimeError("Download failed: " + " | ".join(errors[-len(urls):]))
