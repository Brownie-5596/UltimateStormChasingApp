"""ProbSevere storm objects (NOAA/CIMSS) from the MRMS archive: storm outline, tornado and wind chance, motion.

One file every 2 minutes; every third is read. Motion is in meters per second (east, south).
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

from . import net
from .mrms import BUCKET

EVERY = timedelta(minutes=6)


@dataclass
class Storm:
    time: datetime
    id: str
    ring: list            # [(lon, lat), ...]
    prob_tor: float       # percent
    prob_wind: float
    east: float           # m/s
    south: float


def _num(x) -> float:
    try:
        return float(x)
    except (TypeError, ValueError):
        return 0.0


def parse(d: dict, t: datetime, box) -> list[Storm]:
    w, s, e, n = box
    out = []
    for f in d.get("features", []):
        g = f.get("geometry") or {}
        rings = {"Polygon": lambda c: [c[0]], "MultiPolygon": lambda c: [p[0] for p in c]}.get(g.get("type"), lambda c: [])(
            g.get("coordinates") or [])
        p, m = f.get("properties", {}), f.get("models", {})

        def prob(model, flat):
            return _num(m[model].get("PROB")) if model in m else _num(p.get(flat))
        for ring in rings:
            xs, ys = [q[0] for q in ring], [q[1] for q in ring]
            if len(ring) < 3 or max(xs) < w or min(xs) > e or max(ys) < s or min(ys) > n:
                continue
            out.append(Storm(t, str(p.get("ID", "")), [(q[0], q[1]) for q in ring], prob("probtor", "ProbTor"),
                             prob("probwind", "ProbWind"), _num(p.get("MOTION_EAST")), _num(p.get("MOTION_SOUTH"))))
    return out


def _keys(day, cache):
    """A day has about 720 files, under the 1,000 one listing can hold."""
    done = datetime.now(timezone.utc) > datetime(day.year, day.month, day.day, tzinfo=timezone.utc) + timedelta(hours=26)
    body = net.get(BUCKET, {"list-type": "2", "prefix": f"ProbSevere/{day:%Y%m%d}/"},
                   cache / "probsevere" / f"list-{day:%Y%m%d}.xml" if cache and done else None).decode()
    out = []
    for key in re.findall(r"<Key>([^<]+\.json)</Key>", body):
        m = re.search(r"_(\d{8}_\d{6})\.json$", key)
        if m:
            out.append((datetime.strptime(m[1], "%Y%m%d_%H%M%S").replace(tzinfo=timezone.utc), key))
    return out


def load(start: datetime, end: datetime, box, cache: Path | None, log=lambda s: None) -> tuple[list[Storm], int, int]:
    """Storms, files read, files wanted. Only the part inside the box is kept on disk (the files cover the country)."""
    keys, d = [], start.date()
    while d <= end.date():
        keys += _keys(d, cache)
        d += timedelta(days=1)
    keys = [k for k in sorted(keys) if start <= k[0] <= end]
    wanted = int((end - start) / EVERY)
    picked, nxt = [], start
    for k in keys:
        if k[0] >= nxt:
            picked.append(k)
            nxt = k[0] + EVERY - timedelta(seconds=90)
    storms, tag = [], "_".join(f"{v:.2f}" for v in box)
    for t, key in picked:
        c = cache / "probsevere" / tag / key.rsplit("/", 1)[1] if cache else None
        if c and c.exists():
            storms += [Storm(t, *r) for r in json.loads(c.read_text())]
            continue
        raw = net.get(BUCKET + key, missing_ok=True)
        if raw is None:
            continue
        try:
            got = parse(json.loads(raw), t, box)
        except ValueError:
            continue
        storms += got
        if c:
            c.parent.mkdir(parents=True, exist_ok=True)
            c.write_text(json.dumps([[s.id, s.ring, s.prob_tor, s.prob_wind, s.east, s.south] for s in got]))
    log(f"ProbSevere: {len(picked)} files (about {wanted} expected), {len(storms)} storm outlines")
    return storms, len(picked), wanted
