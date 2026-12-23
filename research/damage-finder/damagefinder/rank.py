"""Find and rank places worth checking for tornado and wind damage. Only uses what existed at `as_of`.

1. Every half hour, average the low-level rotation along each storm's own motion. A real rotation track is long in that
   direction; radar spikes and squall-line stripes are not. Keep it only near a ProbSevere storm.
2. Take the strongest places, plus places with storm reports, debris or damage posts.
3. Add up points for each kind of evidence, move each place to the nearest public road, and sort.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from shapely import STRtree, contains_xy
from shapely.geometry import Point

from . import area as ar
from . import inputs, mrms, net, reports, storms
from .roads import Roads
from .settings import DEFAULT, Settings
from .velocity import Radar

MPH = 2.23694
KTS = 1.94384


@dataclass
class Field:
    """Per cell over the whole window: rotation along the track, chance of a tornado, and when."""
    rot: mrms.Grid          # rotation averaged along the track, above its surroundings, 0.001/s
    prob: np.ndarray        # ProbTor percent at that time
    raw: np.ndarray         # strongest single value near it
    when: np.ndarray        # index into times
    east: np.ndarray        # storm motion, m/s
    south: np.ndarray
    times: list[datetime]
    plain: np.ndarray       # strongest single value anywhere, storm or not (the "rotation alone" comparison)


@dataclass
class Spot:
    lat: float
    lon: float
    time: datetime | None
    score: float = 0.0
    parts: dict = field(default_factory=dict)   # points by kind of evidence
    facts: dict = field(default_factory=dict)
    why: list = field(default_factory=list)
    kind: str = ""
    group: str = ""
    road: dict | None = None


@dataclass
class Result:
    spots: list[Spot]
    no_road: list[Spot]
    field: Field | None
    hail: mrms.Peak | None
    reports: list
    notes: list[str]
    candidates: list[Spot]


def _max3(v: np.ndarray, n: int = 1) -> np.ndarray:
    p = np.pad(v, n, mode="edge")
    return np.max([p[i:i + v.shape[0], j:j + v.shape[1]] for i in range(2 * n + 1) for j in range(2 * n + 1)], axis=0)


def surroundings(v: np.ndarray, rows: int, cols: int) -> np.ndarray:
    """Mean over a box rows/cols to each side (less at the edges)."""
    c = np.pad(np.cumsum(np.cumsum(v, 0, dtype=np.float64), 1), ((1, 0), (1, 0)))
    r, k = np.arange(v.shape[0])[:, None], np.arange(v.shape[1])[None, :]
    r0, r1 = np.maximum(r - rows, 0), np.minimum(r + rows + 1, v.shape[0])
    k0, k1 = np.maximum(k - cols, 0), np.minimum(k + cols + 1, v.shape[1])
    return ((c[r1, k1] - c[r0, k1] - c[r1, k0] + c[r0, k0]) / ((r1 - r0) * (k1 - k0))).astype(np.float32)


def along_track(v: np.ndarray, ue: np.ndarray, un: np.ndarray, lat: float, step: float, km: float, mask: np.ndarray) -> np.ndarray:
    """Mean of v along the unit direction (east, north) for km each way, on the masked cells."""
    out = np.zeros(v.shape, np.float32)
    r, c = np.nonzero(mask)
    if not len(r):
        return out
    dy = step * ar.KM_PER_DEG
    dx = dy * math.cos(math.radians(lat))
    n = max(1, int(round(km / dy)))
    tot = np.zeros(len(r), np.float32)
    offs = np.linspace(-km, km, 2 * n + 1)
    for o in offs:
        rr = np.clip(np.rint(r - o * un[r, c] / dy).astype(int), 0, v.shape[0] - 1)
        cc = np.clip(np.rint(c + o * ue[r, c] / dx).astype(int), 0, v.shape[1] - 1)
        tot += v[rr, cc]
    out[r, c] = tot / len(offs)
    return out


def rotation_field(start, end, box, cache, cfg: Settings, storm_list, log) -> tuple[Field | None, list]:
    times, missing, f = mrms.half_hours(start, end), [], None
    by_half = [[] for _ in times]
    for s in storm_list or []:
        i = min(len(times) - 1, int((s.time - start) / mrms.STEP))
        by_half[i].append(s)
    for i, t in enumerate(times):
        g = mrms.fetch(mrms.ROT_LOW, t, cache, box)
        if g is None:
            missing.append(t)
            continue
        v = np.clip(g.values, 0, 60)  # cyclonic only; anything above 0.06/s is bad data
        if f is None:
            z = lambda d=np.float32: np.zeros(v.shape, d)  # noqa: E731
            f = Field(mrms.Grid(z(), g.lat0, g.lon0, g.step), z(), z(), np.full(v.shape, -1, np.int16), z(), z(), times, z())
        np.maximum(f.plain, v, out=f.plain)
        prob, ue, un = np.zeros(v.shape, np.float32), np.zeros(v.shape, np.float32), np.zeros(v.shape, np.float32)
        near = np.zeros(v.shape, bool)
        pad = cfg.storm_buffer_km / ar.KM_PER_DEG / g.step
        for s in sorted(by_half[i], key=lambda s: s.prob_tor):  # strongest drawn last, so it wins
            im = Image.new("1", (v.shape[1], v.shape[0]))
            xy = [((x - g.lon0) / g.step, (g.lat0 - y) / g.step) for x, y in s.ring]
            dr = ImageDraw.Draw(im)
            dr.polygon(xy, fill=1)
            dr.line(xy + xy[:1], fill=1, width=int(2 * pad))
            m = np.asarray(im)
            near |= m
            prob[m] = s.prob_tor
            sp = math.hypot(s.east, s.south)
            if sp > 2:
                ue[m], un[m] = s.east / sp, -s.south / sp
        fat = _max3(v)
        if storm_list is None:  # ProbSevere was down: no storm outlines, so no mask and a guessed direction
            near[:] = True
            ue[:], un[:] = math.sqrt(.5), math.sqrt(.5)
        mask = near & (fat >= cfg.rot_min) & ((ue != 0) | (un != 0))
        midlat = g.lat0 - v.shape[0] / 2 * g.step
        nb = int(cfg.background_km / (g.step * ar.KM_PER_DEG))
        a = along_track(fat, ue, un, midlat, g.step, cfg.along_km, mask)
        a = np.where(mask, np.maximum(a - surroundings(fat, nb, int(nb / math.cos(math.radians(midlat)))), 0), 0)
        # Compare half hours by rotation and tornado chance together, so a noisy moment can't hide a real one.
        strength = a * (1 + prob / 100)
        m = strength > f.rot.values * (1 + f.prob / 100)
        f.rot.values[m], f.prob[m], f.raw[m], f.when[m] = a[m], prob[m], fat[m], i
        f.east[m], f.south[m] = (ue * 1)[m], (-un)[m]
    return f, missing


def peaks(f: Field, area, cfg: Settings, n: int) -> list[Spot]:
    """The strongest separate places, at least spacing_km apart."""
    s = f.rot.values * (1 + f.prob / 100)
    s = np.where(f.rot.values >= cfg.rot_min, s, 0)
    rows, cols = np.nonzero((s > 0) & (s >= _max3(s, 3)))
    lat, lon = f.rot.lat(rows), f.rot.lon(cols)
    keep = contains_xy(area, lon, lat)
    rows, cols, lat, lon = rows[keep], cols[keep], lat[keep], lon[keep]
    out = []
    for i in np.argsort(-s[rows, cols], kind="stable"):
        if len(out) >= n:
            break
        if all(ar.km(o.lat, o.lon, lat[i], lon[i]) >= cfg.spacing_km for o in out):
            out.append(Spot(float(lat[i]), float(lon[i]), f.times[f.when[rows[i], cols[i]]] - mrms.STEP / 2))
    return out


def ramp(x: float, lo: float, hi: float) -> float:
    return min(1.0, max(0.0, (x - lo) / (hi - lo)))


def _mins(a, b) -> float:
    return abs((a - b).total_seconds()) / 60


def _around(f: Field, lat, lon, km_r, t=None, minutes=0.0):
    """Row and column of the strongest rotation within km_r (near time t, if given)."""
    r, c = (int(x) for x in f.rot.cell(lat, lon))
    k = int(math.ceil(km_r / (f.rot.step * ar.KM_PER_DEG)))
    kc = int(math.ceil(k / math.cos(math.radians(lat))))
    r0, r1, c0, c1 = max(0, r - k), r + k + 1, max(0, c - kc), c + kc + 1
    s = (f.rot.values * (1 + f.prob / 100))[r0:r1, c0:c1]
    if not s.size:
        return None
    if t is not None:
        w = f.when[r0:r1, c0:c1]
        mid = np.array([_mins(x - mrms.STEP / 2, t) for x in f.times] + [1e9])
        s = np.where(mid[w] <= minutes, s, 0)
    i = np.unravel_index(np.argmax(s), s.shape)
    return (r0 + int(i[0]), c0 + int(i[1])) if s[i] > 0 else None


def score(sp: Spot, f: Field | None, reps, debris, posts, cfg: Settings, vel: dict | None = None) -> None:
    p, w, fact = {}, [], {}
    if f is not None and (rc := _around(f, sp.lat, sp.lon, 1.5, sp.time, cfg.report_min)):
        a, pt = float(f.rot.values[rc]), float(f.prob[rc])
        if a >= cfg.rot_min:
            p["rotation"] = cfg.pts_rotation * ramp(a, cfg.rot_min, cfg.rot_full)
            fact["rotation_per_s"] = round(a / 1000, 4)
            w.append(f"rotation track, {a / 1000:.3f} per second above its surroundings, averaged along "
                     f"{2 * cfg.along_km:.0f} km")
        if f.east[rc] or f.south[rc]:
            fact["storm_heading"] = round(math.degrees(math.atan2(f.east[rc], -f.south[rc])) % 360)
        if pt:
            p["tornado chance"] = cfg.pts_probtor * ramp(pt, 0, cfg.probtor_full)
            fact["probtor_pct"] = round(pt)
            if pt >= 10:
                w.append(f"radar tornado chance (ProbTor) reached {pt:.0f}%")
    if vel:
        fact |= dict(radar=vel["radar"], beam_height_km=round(vel["beam_km"], 1), vrot_kt=round(vel["vrot"] * KTS),
                     radar_wind_mph=round(vel["top"] * MPH))
        if vel["beam_km"] <= cfg.beam_max_km:
            if (x := ramp(vel["vrot"], cfg.vrot_min, cfg.vrot_full)) > 0:
                p["radar rotation"] = cfg.pts_vrot * x
                w.append(f"{vel['radar']} saw {vel['vrot'] * KTS:.0f} kt of rotation, {vel['beam_km'] * 3281:.0f} ft up")
            elif "rotation" in p and vel["scans"] >= 3:
                p["rotation"] *= cfg.unconfirmed
                w.append(f"{vel['radar']} did not see clear rotation there")
            if (x := ramp(vel["top"] * MPH, 58, 90)) > 0:
                p["radar wind"] = cfg.pts_top_wind * x
                w.append(f"radar wind up to {vel['top'] * MPH:.0f} mph, {vel['beam_km'] * 3281:.0f} ft up")
    sums, counts = {}, {}
    for r in reps:
        if r.kind == "hail" or (sp.time and _mins(r.time, sp.time) > cfg.report_min):
            continue
        d = float(ar.km(sp.lat, sp.lon, r.lat, r.lon))
        if d <= cfg.report_km:
            k = "wind" if r.kind in ("wind damage", "gust") else r.kind
            sums[k] = sums.get(k, 0) + 1 - 0.5 * d / cfg.report_km
            counts[k] = counts.get(k, 0) + 1
    for k, pts in (("tornado", cfg.pts_tornado_report), ("wind", cfg.pts_wind_report), ("funnel", cfg.pts_funnel_report)):
        if k in sums:
            p[f"{k} reports"] = pts * 1.5 * (1 - math.exp(-1.1 * sums[k]))  # one close report is about full points
            name = {"wind": "wind damage or gust", "funnel": "funnel cloud"}.get(k, k)
            w.append(f"{counts[k]} {name} report{'s' if counts[k] > 1 else ''} within {cfg.report_km:.0f} km")
            fact[f"{k}_reports"] = counts[k]
    flat = ar.Flat(sp.lat, sp.lon)
    best = 0.0
    for d in debris:
        if sp.time is None or d.minutes_from(sp.time) <= cfg.report_min:
            dist = flat.geom(d.geom).distance(Point(0, 0))
            best = max(best, d.weight * max(0.0, 1 - dist / 8))  # debris drifts, so the match is loose
    if best > 0:
        p["debris"] = cfg.pts_debris * best
        w.append("possible debris signature on radar")
    got = [(e, float(ar.km(sp.lat, sp.lon, e.lat, e.lon))) for e in posts]
    got = [(e.weight * (1.15 if e.sources > 1 else 1), e) for e, d in got
           if d <= (3 if e.precision == "exact" else cfg.report_km) and (sp.time is None or -30 <= (e.time - sp.time).total_seconds() / 60 <= 720)]
    if got:
        x, e = max(got, key=lambda q: q[0])
        p["damage post"] = cfg.pts_damage_post * min(1.0, x)
        w.append(f"damage post, {e.trust}" + (f", {e.sources} independent sources" if e.sources > 1 else ""))
        fact["links"] = e.links
    sp.parts, sp.why, sp.facts, sp.score = p, w, fact, sum(p.values())
    spin = p.get("rotation", 0) + p.get("radar rotation", 0)
    if p.get("tornado reports") or p.get("debris") or (fact.get("probtor_pct", 0) >= cfg.label_probtor and spin >= 15):
        sp.kind = "tornado"
    else:
        sp.kind = "wind" if any(k in p for k in ("wind reports", "radar wind")) else "rotation"
    sp.group = "strong" if sp.score >= cfg.strong else "fair" if sp.score >= cfg.fair else "long shot"


def to_roads(spots: list[Spot], roads: Roads | None, cfg: Settings, want: int, spread: bool = False) -> tuple[list[Spot], list[Spot]]:
    """Best first: move to the nearest public road, keep spacing, and set aside places with no road close by.
    spread = give other storms a turn: a place near ones already listed counts less for each of them."""
    kept, off, left = [], [], list(spots)
    weight = {id(sp): 1.0 for sp in left}
    while left and len(kept) < want:
        i = max(range(len(left)), key=lambda j: left[j].score * weight[id(left[j])]) if spread else 0
        sp = left.pop(i)
        if any(ar.km(k.lat, k.lon, sp.lat, sp.lon) < cfg.spacing_km for k in kept):
            continue
        if roads is not None:
            rd = roads.nearest(sp.lat, sp.lon, cfg.road_km)
            if rd is None:
                off.append(sp)
                continue
            if any(ar.km(k.road["lat"], k.road["lon"], rd["lat"], rd["lon"]) < cfg.spacing_km * 0.6 for k in kept if k.road):
                continue
            sp.road = rd
        kept.append(sp)
        if spread:
            for o in left:
                if ar.km(o.lat, o.lon, sp.lat, sp.lon) < cfg.same_storm_km and (
                        o.time is None or sp.time is None or _mins(o.time, sp.time) < 60):
                    weight[id(o)] *= cfg.same_storm_keep
    return kept, off


def find(area, start: datetime, end: datetime, cache: Path | None, *, as_of: datetime | None = None, top: int = 20,
         debris_file: Path | None = None, damage_file: Path | None = None, cfg: Settings = DEFAULT,
         use_radar: bool = True, use_reports: bool = True, log=lambda s: None) -> Result:
    as_of = as_of or end
    if end > as_of:
        raise ValueError("the window can't end after the as-of time")
    box, notes = ar.bounds(area), []
    try:
        storm_list, got, wanted = storms.load(start, end, box, cache, log)
        if got < 0.8 * wanted:
            notes.append(f"Only {got} of about {wanted} ProbSevere files were there, so some storms may be missing.")
            if got == 0:
                storm_list = None
    except net.SourceDown as e:
        storm_list = None
        log(str(e))
    if storm_list is None:
        notes.append("ProbSevere could not be read: rotation is not limited to storms and is less reliable.")
    f = None
    try:
        f, missing = rotation_field(start, end, box, cache, cfg, storm_list, log)
        if missing or f is None:
            notes.append(f"{len(missing)} of {len(mrms.half_hours(start, end))} rotation files were missing.")
    except net.SourceDown as e:
        notes.append(f"Rotation tracks could not be read ({e}). The list is from reports alone.")
    hail = None
    try:
        hail = mrms.peak(mrms.HAIL, start, end, box, cache, log)
        if hail.missing:
            notes.append(f"{len(hail.missing)} hail files were missing.")
    except net.SourceDown as e:
        notes.append(f"Hail size could not be read ({e}).")
    reps = []
    if use_reports:
        try:
            reps, skipped = reports.load(start, end, as_of, box, cache, log)
            notes.append(f"{len(reps)} storm reports used. {skipped['survey']} written by or quoting a survey were left "
                         f"out, and {skipped['too_late']} came after the cutoff time."
                         + (f" {skipped['unread']} could not be read." if skipped["unread"] else ""))
        except net.SourceDown as e:
            notes.append(f"Storm reports could not be read ({e}).")
    debris, n1 = inputs.load_debris(debris_file, as_of)
    posts, n2 = inputs.load_damage(damage_file, as_of)
    notes += [n1, n2]

    cand = peaks(f, area, cfg, cfg.pool) if f is not None else []
    # Evidence without rotation still gets a place of its own.
    extra = [(r.lat, r.lon, r.time) for r in sorted(reps, key=lambda r: r.kind != "tornado") if r.kind in ("tornado", "wind damage", "gust")]
    extra += [(d.geom.centroid.y, d.geom.centroid.x, d.time) for d in debris] + [(e.lat, e.lon, e.time) for e in posts]
    inside = [x for x in extra if area.contains(Point(x[1], x[0]))]
    for lat, lon, t in inside:
        if f is not None and (rc := _around(f, lat, lon, 3.0, t, cfg.report_min)):
            lat, lon = float(f.rot.lat(rc[0])), float(f.rot.lon(rc[1]))
        if not any(ar.km(c.lat, c.lon, lat, lon) < 1.0 and (c.time is None or _mins(c.time, t) < cfg.report_min) for c in cand):
            cand.append(Spot(float(lat), float(lon), t))
    for c in cand:
        score(c, f, reps, debris, posts, cfg)
    cand.sort(key=lambda c: -c.score)
    if f is not None and (f.when >= 0).any():
        notes.append(f"Newest rotation file used: {f.times[-1] if f.times[-1] not in missing else max(t for t in f.times if t not in missing):%Y-%m-%d %H:%M} UTC.")
    if use_radar and cand:
        radar, bad = Radar(cache, log), 0
        for c in cand[:cfg.vel_checks]:
            try:
                v = radar.check(c.lat, c.lon, c.time - timedelta(minutes=20), min(as_of, c.time + timedelta(minutes=20)))
                if v:
                    c.facts["_vel"] = v
                    score(c, f, reps, debris, posts, cfg, v)
                    c.facts["_vel"] = v
            except net.SourceDown as e:
                bad += 1
                log(str(e))
        if bad:
            notes.append(f"The radar check failed for {bad} places.")
        log(f"radar: {radar.bytes / 1e6:.0f} MB read")
        cand.sort(key=lambda c: -c.score)
    roads = Roads(cache, log)
    spots, off = to_roads([c for c in cand if c.score >= cfg.min_points], roads, cfg, top, spread=True)
    if roads.failed:
        notes.append(f"Road files for {len(roads.failed)} counties could not be read, so spots there may be missing.")
    if off:
        notes.append(f"{len(off)} places had no public road within {cfg.road_km:.0f} km and are listed separately.")
    return Result(spots, off, f, hail, reps, notes, cand)
