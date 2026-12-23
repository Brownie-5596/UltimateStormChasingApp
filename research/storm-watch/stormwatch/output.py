"""Map files (GeoJSON) and plain-words messages.

debris.geojson is read by the damage finder (spec 16): each feature has time, confidence (high / medium / low), radar
and beamHeightM. Nothing but debris goes in that file.
"""
from __future__ import annotations

import json
import math
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
from scipy import ndimage

from . import geo

NEVER = ("No debris signature never means no tornado: far from the radar the beam is too high, and weak tornadoes may "
         "lift nothing.")
EXPERIMENTAL = "Experimental. Not a warning. Only the N W S issues tornado warnings."


def z(t: float) -> str:
    return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _feature(geometry, **props):
    return {"type": "Feature", "geometry": geometry, "properties": props}


def _collection(features, **more):
    return {"type": "FeatureCollection", **more, "features": features}


def area_radius_km(s) -> float:
    """How far from a debris point the damage may be: 2 km, plus 1 km for each km of beam height."""
    return 2.0 + max(0.0, s.beam_agl_km)


def search_area(path) -> dict:
    """The outline of all circles around a debris path, joined scan to scan. An area to search, not a tornado track."""
    pts = sorted(path.spots, key=lambda s: s.time)
    f = geo.Flat(pts[0].lat, pts[0].lon)
    xy = [tuple(map(float, f.xy(s.lon, s.lat))) for s in pts]
    r = max(area_radius_km(s) for s in pts)
    # paint the shape on a fine grid and trace its edge: simple, and never self-crossing
    a = np.array(xy)
    step = 0.2
    x = np.arange(a[:, 0].min() - r - 3 * step, a[:, 0].max() + r + 3 * step, step)
    y = np.arange(a[:, 1].min() - r - 3 * step, a[:, 1].max() + r + 3 * step, step)
    gx, gy = np.meshgrid(x, y)
    d = np.full(gx.shape, 1e9)
    for (x0, y0), (x1, y1) in zip(xy, xy[1:] or xy):
        dx, dy = x1 - x0, y1 - y0
        k = np.clip(((gx - x0) * dx + (gy - y0) * dy) / max(dx * dx + dy * dy, 1e-9), 0, 1)
        d = np.minimum(d, np.hypot(gx - x0 - k * dx, gy - y0 - k * dy))
    rings = contours(d * -1, x, y, -r)
    ring = max(rings, key=len)
    lon, lat = f.lonlat(ring[:, 0], ring[:, 1])
    line = [[round(float(p), 4), round(float(q), 4)] for p, q in zip(lon[::4], lat[::4])]
    return {"type": "Polygon", "coordinates": [line + [line[0]]]}


def contours(values, x, y, level) -> list[np.ndarray]:
    """Closed outlines where values rise above level, counterclockwise."""
    import contourpy
    v = np.pad(values, 1, constant_values=float(np.min(values)) - 1)
    px = np.concatenate([[2 * x[0] - x[1]], x, [2 * x[-1] - x[-2]]])
    py = np.concatenate([[2 * y[0] - y[1]], y, [2 * y[-1] - y[-2]]])
    out = []
    for r in contourpy.contour_generator(px, py, v).lines(level):
        if len(r) >= 4:
            r = r[:-1] if np.allclose(r[0], r[-1]) else r
            area = 0.5 * np.sum(r[:, 0] * np.roll(r[:, 1], -1) - np.roll(r[:, 0], -1) * r[:, 1])
            out.append(r if area > 0 else r[::-1])
    return out


def debris_file(paths, info) -> dict:
    feats = []
    for n, p in enumerate(sorted(paths, key=lambda p: p.spots[0].time), 1):
        ss = sorted(p.spots, key=lambda s: s.time)
        known = max(s.ready for s in ss)
        best = max(ss, key=lambda s: ["low", "medium", "high"].index(s.confidence))
        low = min(ss, key=lambda s: s.beam_agl_km)
        feats.append(_feature(search_area(p), id=f"debris-{n}", kind="debris-search-area", time=z(ss[0].time),
                              endTime=z(ss[-1].time), detected=z(known), radar=best.site, confidence=p.confidence,
                              beamHeightM=round(low.beam_agl_km * 1000), ccMin=round(min(s.cc_min for s in ss), 2),
                              reflectivityDbz=round(max(s.dbz for s in ss), 1), rotationPerS=round(max(s.shear for s in ss), 4),
                              rotationalVelocityMps=round(max(s.vrot for s in ss), 1), looks=len(ss),
                              note="Search area, not an exact line. Debris drifts downwind. " + NEVER))
        for s in ss:
            feats.append(_feature({"type": "Point", "coordinates": [round(s.lon, 4), round(s.lat, 4)]}, id=f"debris-{n}",
                                  kind="debris-point", time=z(s.time), detected=z(s.ready), radar=s.site,
                                  confidence=s.confidence, tiltDeg=s.elev, beamHeightM=round(s.beam_agl_km * 1000),
                                  beamHeightSeaLevelM=round(s.beam_km * 1000), rangeKm=round(s.range_km, 1),
                                  cc=round(s.cc, 2), ccMin=round(s.cc_min, 2), reflectivityDbz=round(s.dbz, 1),
                                  rotationPerS=round(s.shear, 4), rotationalVelocityMps=round(s.vrot, 1),
                                  areaKm2=round(s.area_km2, 1)))
    return _collection(feats, title="Possible debris signatures", warning=NEVER, **info)


def rotation_file(grid_max, info, levels=(5, 8, 12)) -> dict:
    """Outlines of the strongest low-level rotation over the period (in 0.001 per second)."""
    feats = []
    if grid_max is not None:
        g = grid_max
        v = ndimage.maximum_filter(g.values, 3)
        lab, n = ndimage.label(v >= levels[0])
        size = ndimage.sum_labels(np.ones_like(lab), lab, range(1, n + 1)) if n else []
        v = np.where(np.isin(lab, [i for i, s in enumerate(size, 1) if s >= 60]), v, 0)  # drop specks
        x, y = g.lon(np.arange(v.shape[1])), g.lat(np.arange(v.shape[0]))
        for lv in levels:
            if (v >= lv).any():
                for r in contours(v[::-1], x, y[::-1], lv - 0.5):
                    if len(r) >= 8:
                        line = [[round(float(a), 3), round(float(b), 3)] for a, b in r]
                        feats.append(_feature({"type": "Polygon", "coordinates": [line + [line[0]]]}, kind="rotation-track",
                                              rotationPerS=lv / 1000))
    return _collection(feats, title="Strongest low-level rotation (M R M S)", **info)


def _per_s(v):
    """M R M S rotation in 0.001 per second to per second; None when unknown."""
    return None if v is None or not math.isfinite(v) else round(v / 1000, 4)


def storms_file(turns, rises, info) -> dict:
    feats = []
    for c in turns:
        f = geo.Flat(c.lat, c.lon)
        ends = [f.lonlat(m.u * 1.8 * k, m.v * 1.8 * k) for m, k in ((c.before, -1), (c.after, 1))]
        feats.append(_feature({"type": "LineString", "coordinates": [[round(float(ends[0][0]), 4), round(float(ends[0][1]), 4)],
                                                                     [round(c.lon, 4), round(c.lat, 4)],
                                                                     [round(float(ends[1][0]), 4), round(float(ends[1][1]), 4)]]},
                              kind="turn", time=z(c.time), side="right" if c.turn > 0 else "left", degrees=round(abs(c.turn)),
                              beforeToward=round(c.before.toward), beforeMph=round(c.before.speed / geo.MPH),
                              afterToward=round(c.after.toward), afterMph=round(c.after.speed / geo.MPH),
                              confidence=c.confidence, methods=c.methods, probTor=c.probtor, stormId=c.storm_id, note=c.note,
                              neighborsTurned=None if c.neighbors is None else round(c.neighbors),
                              offRightMover=None if c.from_right_mover is None else round(c.from_right_mover),
                              text=c.message()))
    for r in rises:
        feats.append(_feature({"type": "Point", "coordinates": [round(r["lon"], 4), round(r["lat"], 4)]}, kind="rotation",
                              time=z(r["time"]), probTor=r["probtor"], trend=r["trend"],
                              lowLevelRotationPerS=_per_s(r.get("shear")), lowLevelRotationChangePerS=_per_s(r.get("rise")),
                              text=r["text"]))
    return _collection(feats, title="Turning storms and rotation", warning=EXPERIMENTAL, **info)


def rotation_text(lat, lon, probtor, trend, now, here=None) -> str:
    where = "Storm"
    if here:
        f = geo.Flat(*here)
        x, y = f.xy(lon, lat)
        where = f"Storm {max(1, round(math.hypot(x, y) / 1.609344))} mi {geo.compass(float(geo.toward(x, y)))} of you"
    return (f"Rotation increasing. {where}: ProbTor {round(probtor)} percent, {trend}. "
            f"{datetime.fromtimestamp(now, timezone.utc):%H:%M} UTC. Experimental, not a warning.")


def write(path: Path, d: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".part")
    tmp.write_text(json.dumps(d, separators=(",", ":"), allow_nan=False), encoding="utf-8")
    tmp.replace(path)
