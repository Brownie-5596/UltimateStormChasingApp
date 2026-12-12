"""A small paged client for public ArcGIS REST layers (MapServer / FeatureServer `query`).

Fetches every feature matching `where` as GeoJSON in WGS84, a page at a time, and caches the result as one
GeoJSON-lines file so a re-run doesn't fetch again.
"""
from __future__ import annotations

import json
import logging
from pathlib import Path
from typing import Iterator

from . import http

log = logging.getLogger("factory")


def layer_info(url: str) -> dict:
    return http.get_json(url, {"f": "json"})  # type: ignore[return-value]


def count(url: str, where: str = "1=1") -> int:
    d = http.get_json(f"{url}/query", {"where": where, "returnCountOnly": "true", "f": "json"})
    return int(d.get("count", 0))  # type: ignore[union-attr]


def features(url: str, where: str = "1=1", out_fields: list[str] | str = "*", *, page: int | None = None,
             cache: Path | None = None, precision: int = 6) -> Iterator[dict]:
    """Every feature (GeoJSON dict) of the layer at `url` matching `where`."""
    if cache and cache.exists():
        with open(cache) as f:
            for line in f:
                yield json.loads(line)
        return
    if page is None:
        page = int(layer_info(url).get("maxRecordCount") or 1000)
        page = max(100, min(page, 5000))
    fields = out_fields if isinstance(out_fields, str) else ",".join(out_fields)
    total = count(url, where)
    log.info("ArcGIS %s: %d features (where %s)", url.rsplit("/services/", 1)[-1], total, where)
    out = None
    tmp = None
    if cache:
        cache.parent.mkdir(parents=True, exist_ok=True)
        tmp = cache.with_suffix(".part")
        out = open(tmp, "w")
    try:
        offset = 0
        while True:
            params = {"where": where, "outFields": fields, "returnGeometry": "true", "outSR": "4326",
                      "f": "geojson", "resultOffset": offset, "resultRecordCount": page,
                      "orderByFields": "OBJECTID", "geometryPrecision": precision}
            d = http.get_json(f"{url}/query", params, timeout=300)
            if not isinstance(d, dict) or "error" in d:
                raise RuntimeError(f"ArcGIS error from {url}: {str(d)[:300]}")
            batch = d.get("features") or []
            for feat in batch:
                if out:
                    out.write(json.dumps(feat, separators=(",", ":")) + "\n")
                yield feat
            offset += len(batch)
            if not batch or (offset >= total and not d.get("exceededTransferLimit")):
                break
            if offset % (page * 10) == 0:
                log.info("  … %d / %d", offset, total)
    finally:
        if out:
            out.close()
    if cache and tmp:
        tmp.replace(cache)
