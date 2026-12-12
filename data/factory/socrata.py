"""A small paged client for Socrata open-data APIs (data.transportation.gov)."""
from __future__ import annotations

import json
import logging
from pathlib import Path
from typing import Iterator

from . import http

log = logging.getLogger("factory")


def rows(url: str, where: str, *, page: int = 50_000, cache: Path | None = None, select: str | None = None) -> Iterator[dict]:
    if cache and cache.exists():
        with open(cache) as f:
            yield from json.load(f)
        return
    got: list[dict] = []
    offset = 0
    while True:
        params = {"$where": where, "$limit": page, "$offset": offset, "$order": ":id"}
        if select:
            params["$select"] = select
        batch = http.get_json(url, params, timeout=300)
        if not isinstance(batch, list):
            raise RuntimeError(f"Socrata error from {url}: {str(batch)[:300]}")
        got.extend(batch)
        offset += len(batch)
        if len(batch) < page:
            break
    log.info("Socrata %s: %d rows", url.rsplit("/", 1)[-1], len(got))
    if cache:
        cache.parent.mkdir(parents=True, exist_ok=True)
        cache.write_text(json.dumps(got))
    yield from got
