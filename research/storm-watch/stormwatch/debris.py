"""Rotation couplets and possible debris signatures from one pair of low sweeps, then followed from scan to scan.

A debris signature is low correlation coefficient (CC) with enough echo right at a rotation couplet. Low CC alone is
not debris. No signature never means no tornado: the beam may pass over the debris, and weak tornadoes may lift none.
"""
from __future__ import annotations

import math
from dataclasses import asdict, dataclass, field

import numpy as np
from scipy import ndimage
from scipy.spatial import cKDTree

from .geo import Flat
from .level2 import GATE_KM, GATES, RAYS, Pair, beam_height_km


@dataclass(frozen=True)
class DebrisSettings:
    cc_max: float = 0.80
    dbz_min: float = 20.0
    shear_min: float = 0.008       # azimuthal shear, per second
    vrot_min: float = 12.0         # half of the in/out difference, m/s
    couplet_km: float = 2.5        # low CC must be this close to the couplet
    area_min_km2: float = 0.4
    gates_min: int = 5
    area_max_km2: float = 60.0
    ring_low_max: float = 0.35     # share of the surroundings that may also have low CC
    zdr_max: float = 3.5
    fixed_max: float = 0.35        # share of earlier scans with low CC at the same gates (wind farms, clutter)
    streak_max: float = 6.0        # a long thin spoke away from the radar is a hail artifact
    rays_min: int = 2              # one ray alone is interference
    rain_min: float = 0.25         # share of the surroundings that is good rain or hail echo (high CC)
    line_max_km2: float = 40.0     # tight shear covering more than this is a gust front, not a couplet
    noise_max: float = 6.0         # typical jump between neighboring gates, m/s
    range_min: float = 8.0
    range_max: float = 120.0
    turbines_max: int = 2          # more wind turbines than this within 2 km: never rated above low
    link_km: float = 6.0           # next-scan match after allowing for storm motion


def wind_fit(p: Pair):
    """One average wind that best explains the folded velocities, m/s toward east and north."""
    v = p.vel[::6, 24:360:8]
    az = np.radians(np.arange(0, RAYS, 6) / 2 + 0.25)[:, None] * np.ones(v.shape[1])
    ok = np.isfinite(v)
    if ok.sum() < 150:
        return None
    v, az, k = v[ok], az[ok], math.pi / p.nyquist
    best = (-1, 0, 0)
    for step, span, (cu, cv) in ((4, 44, (0, 0)), (1, 4, (None, None))):
        cu, cv = (best[1], best[2]) if cu is None else (cu, cv)
        us, vs = np.arange(cu - span, cu + span + 1, step), np.arange(cv - span, cv + span + 1, step)
        uu, vv = (a.ravel() for a in np.meshgrid(us, vs))
        model = np.outer(uu, np.sin(az)) + np.outer(vv, np.cos(az))
        score = np.cos(k * (v[None, :] - model)).mean(1) - 0.002 * np.hypot(uu, vv)
        i = int(np.argmax(score))
        best = (float(score[i]), float(uu[i]), float(vv[i]))
    return best[1], best[2]


def unfold(p: Pair) -> np.ndarray:
    """Velocity with folding removed: each gate is moved to the fold nearest its surroundings' average."""
    k = math.pi / p.nyquist
    ok = np.isfinite(p.vel) & (np.nan_to_num(p.dbz, nan=-30) >= 10)  # clear-air velocity is noise at storm edges
    z = np.where(ok, np.exp(1j * k * np.nan_to_num(p.vel)), 0)
    r = p.range_km
    smooth = np.zeros_like(z)
    for lo, hi in _bands():  # about 6 km across at every range
        ra = max(2, int(round(3.0 / (r[(lo + hi) // 2] * math.radians(0.5)))))
        a, b = max(0, lo - 12), min(GATES, hi + 12)
        part = ndimage.uniform_filter1d(z[:, a:b], min(2 * ra + 1, 121), axis=0, mode="wrap")
        smooth[:, lo:hi] = ndimage.uniform_filter1d(part, 25, axis=1, mode="constant")[:, lo - a:hi - a]
    ref = np.angle(smooth) / k
    w = wind_fit(p)
    if w:
        az = np.radians(np.arange(RAYS) / 2 + 0.25)[:, None]
        model = w[0] * np.sin(az) + w[1] * np.cos(az)
        ref = ref + 2 * p.nyquist * np.rint((model - ref) / (2 * p.nyquist))
    v = p.vel + 2 * p.nyquist * np.rint((ref - p.vel) / (2 * p.nyquist))
    return np.where(ok, v, np.nan)


def _bands():
    edges = [0, 40, 60, 80, 110, 150, 200, 270, 360, 440, GATES]
    return list(zip(edges[:-1], edges[1:]))


def azimuthal_shear(v: np.ndarray, range_km: np.ndarray) -> np.ndarray:
    """Slope of velocity across the beam (per second, positive = turning left / cyclonic), least squares over about
    1.6 km across and 0.75 km along the beam."""
    ok = np.isfinite(v)
    v0 = np.where(ok, v, 0.0)
    out = np.full(v.shape, np.nan, np.float32)
    dphi = math.radians(0.5)
    for lo, hi in _bands():
        n = int(np.clip(round(0.8 / (range_km[(lo + hi) // 2] * dphi)), 1, 12))
        s0 = s1 = s2 = sv = ssv = 0
        for j in range(-n, n + 1):
            o, q = np.roll(ok[:, lo:hi], -j, 0).astype(np.float32), np.roll(v0[:, lo:hi], -j, 0)
            s0, s1, s2, sv, ssv = s0 + o, s1 + j * o, s2 + j * j * o, sv + q, ssv + j * q
        f = [ndimage.uniform_filter1d(a, 3, axis=1, mode="nearest") for a in (s0, s1, s2, sv, ssv)]
        s0, s1, s2, sv, ssv = f
        den = s0 * s2 - s1 * s1
        with np.errstate(divide="ignore", invalid="ignore"):
            slope = (s0 * ssv - s1 * sv) / den
        good = (s0 >= 0.6 * (2 * n + 1)) & (den > 1e-3)
        out[:, lo:hi] = np.where(good, slope / (range_km[lo:hi] * 1000 * dphi), np.nan)
    return out


def _disk(center_ray, center_gate, radius_km):
    """Slice-friendly index arrays of the gates within radius of one gate."""
    r = (center_gate + 0.5) * GATE_KM
    dg = int(math.ceil(radius_km / GATE_KM))
    da = min(180, int(math.ceil(radius_km / max(r - radius_km, 1.0) / math.radians(0.5))))
    rays = np.arange(int(center_ray) - da, int(center_ray) + da + 1)
    gates = np.arange(max(0, int(center_gate) - dg), min(GATES, int(center_gate) + dg + 1))
    a = np.radians((rays - center_ray) / 2)[:, None]
    q = ((gates + 0.5) * GATE_KM)[None, :]
    d = np.sqrt(np.maximum(q * q + r * r - 2 * q * r * np.cos(a), 0))
    return rays % RAYS, gates, d <= radius_km


def couplet(v, shear, ray, gate, radius_km=2.5):
    """Strongest shear and rotational velocity (m/s) within radius of a gate."""
    rr, gg, near = _disk(ray, gate, radius_km)
    s = shear[np.ix_(rr, gg)][near]
    w = v[np.ix_(rr, gg)][near]
    w = w[np.isfinite(w)]
    if w.size < 12 or not np.isfinite(s).any():
        return 0.0, 0.0
    lo, hi = np.percentile(w, [3, 97])
    return float(np.nanmax(s)), float((hi - lo) / 2)


@dataclass
class Spot:
    """One low-CC cluster at a couplet in one sweep. x, y: km east and north of the radar."""
    time: float
    ready: float
    site: str
    elev: float
    x: float
    y: float
    lat: float
    lon: float
    range_km: float
    beam_km: float            # above sea level
    beam_agl_km: float        # above the radar's own ground
    area_km2: float
    gates: int
    cc_min: float
    cc: float
    dbz: float
    zdr: float
    shear: float
    vrot: float
    ring_low: float
    fixed: float
    streak: float
    rays: int
    rain: float
    line_km2: float
    noise: float
    turbines: int = 0
    reject: str = ""
    confidence: str = ""
    matches: int = 0


class Clutter:
    """How often each gate had low CC with echo in earlier scans of this radar and tilt."""

    def __init__(self):
        self.n, self.hits = {}, {}

    def share(self, p: Pair):
        k = (p.site, round(p.elev, 1) > 0.7)
        n = self.n.get(k)
        return np.where(n >= 4, self.hits[k] / np.maximum(n, 1), 0) if n is not None else np.zeros((RAYS, GATES))

    def add(self, p: Pair, low):
        k = (p.site, round(p.elev, 1) > 0.7)
        if k not in self.n:
            self.n[k], self.hits[k] = np.zeros((RAYS, GATES), np.int16), np.zeros((RAYS, GATES), np.int16)
        self.n[k] += np.isfinite(p.dbz)
        self.hits[k] += low


@dataclass
class Couplet:
    """The strongest cyclonic shear of one storm-scale rotation in one sweep."""
    time: float
    ready: float
    site: str
    elev: float
    lat: float
    lon: float
    range_km: float
    beam_agl_km: float
    shear: float
    vrot: float


def couplets(p: Pair, v, shear, shear_min=0.004, apart_km=8.0) -> list[Couplet]:
    """Rotation couplets inside real echo (35 dBZ or more within about 3 km), strongest first, none closer than apart_km."""
    r = p.range_km
    s = np.where(np.isfinite(shear) & (r >= 10) & (r <= 120), shear, 0)
    s = ndimage.uniform_filter1d(s, 3, axis=1)
    cand = np.argwhere(s >= shear_min)
    if not len(cand):
        return []
    cand = cand[np.argsort(-s[cand[:, 0], cand[:, 1]])]
    flat, out = Flat(p.lat, p.lon), []
    x, y = p.ground(cand[:, 0], cand[:, 1])
    free = np.ones(len(cand), bool)
    while free.any() and len(out) < 40:
        k = int(np.argmax(free))
        ray, gate = cand[k]
        free &= np.hypot(x - x[k], y - y[k]) > apart_km
        rr, gg, near = _disk(ray, gate, 3.0)
        z = p.dbz[np.ix_(rr, gg)][near]
        if not np.isfinite(z).any() or np.nanpercentile(np.where(np.isfinite(z), z, -30), 90) < 35:
            continue
        sh, vr = couplet(v, shear, ray, gate)
        lon, lat = flat.lonlat(x[k], y[k])
        rng = float(r[gate])
        out.append(Couplet(p.time, p.ready, p.site, round(p.elev, 2), float(lat), float(lon), rng,
                           float(beam_height_km(rng, p.elev)), sh, vr))
    return out


def rotation_field(p: Pair):
    """Unfolded velocity and azimuthal shear."""
    v = unfold(p)
    return v, azimuthal_shear(v, p.range_km)


def find(p: Pair, st: DebrisSettings, clutter: Clutter | None = None, freezing_km: float | None = None,
         field2=None, farms=None) -> list[Spot]:
    """All low-CC clusters at couplets, with a reason in .reject when something other than debris explains one."""
    v, shear = field2 or rotation_field(p)
    low = (p.cc < st.cc_max) & (p.dbz >= st.dbz_min)
    share = clutter.share(p) if clutter else np.zeros(low.shape)
    if clutter:
        clutter.add(p, low)
    r = p.range_km
    usable = (r >= st.range_min) & (r <= st.range_max)
    strong = np.nan_to_num(shear) >= st.shear_min
    strong[:, ~usable] = False
    if not (strong.any() and low.any()):
        return []
    lab, n = ndimage.label(np.concatenate([low, low[:8]]), structure=np.ones((3, 3)))  # wrap past north
    out, taken = [], np.zeros(low.shape, bool)
    cell = r * math.radians(0.5) * GATE_KM
    flat = Flat(p.lat, p.lon)
    for i, sl in enumerate(ndimage.find_objects(lab), 1):
        rows, cols = np.nonzero(lab[sl] == i)
        rows, cols = (rows + sl[0].start), cols + sl[1].start
        if len(rows) < st.gates_min or taken[rows % RAYS, cols].any() or not usable[cols].any():
            continue
        taken[rows % RAYS, cols] = True
        area = float(cell[cols].sum())
        if area < st.area_min_km2:
            continue
        # keep only the part of the cluster near a couplet
        near = _near(strong, rows, cols, st.couplet_km)
        if near.sum() < st.gates_min or cell[cols[near]].sum() < st.area_min_km2:
            continue
        rn, cn = rows[near], cols[near]
        w = np.clip(1 - p.cc[rn % RAYS, cn], 0.01, 1)
        cr, cg = float((rn * w).sum() / w.sum()), float((cn * w).sum() / w.sum())
        s, vr = couplet(v, shear, cr, cg, st.couplet_km)
        x, y = p.ground(cr, cg)
        rng = (cg + 0.5) * GATE_KM
        rr, gg, inside = _disk(cr, cg, 8.0)
        _, _, core = _disk(cr, cg, 3.0)
        ring = inside & ~_pad(core, inside.shape)
        zz, cc = p.dbz[np.ix_(rr, gg)][ring], p.cc[np.ix_(rr, gg)][ring]
        echo = zz >= 10
        ring_low = float((cc[echo] < st.cc_max + 0.05).mean()) if echo.sum() > 30 else 1.0
        along, across = (np.ptp(cols) + 1) * GATE_KM, (np.ptp(rows) + 1) * rng * math.radians(0.5)
        whole = p.dbz[np.ix_(rr, gg)], p.cc[np.ix_(rr, gg)]
        rain = float((ring & (np.nan_to_num(whole[0], nan=-30) >= 20) & (np.nan_to_num(whole[1]) >= 0.9)).sum() / ring.sum())
        r5, g5, in5 = _disk(cr, cg, 5.0)
        s5 = np.where(in5, np.nan_to_num(shear[np.ix_(r5, g5)]), 0)
        line = float(((s5 >= max(0.5 * s, 0.004)) * cell[g5]).sum())
        r2, g2, in2 = _disk(cr, cg, st.couplet_km)
        jump = np.abs(np.diff(v[np.ix_(r2, g2)], axis=1))[in2[:, 1:]]
        noise = float(np.nanmedian(jump)) if np.isfinite(jump).sum() > 10 else 99.0
        lon, lat = flat.lonlat(x, y)
        agl = float(beam_height_km(rng, p.elev))
        d = Spot(p.time, p.ready, p.site, round(p.elev, 2), float(x), float(y), float(lat), float(lon), rng,
                 agl + p.height_m / 1000, agl, area, len(rows), float(np.nanmin(p.cc[rn % RAYS, cn])),
                 float(np.nanmedian(p.cc[rn % RAYS, cn])), float(np.nanmax(p.dbz[rn % RAYS, cn])),
                 float(np.nanmedian(p.zdr[rn % RAYS, cn])) if np.isfinite(p.zdr[rn % RAYS, cn]).any() else float("nan"),
                 s, vr, ring_low, float(share[rn % RAYS, cn].mean()), float(along / max(across, 0.3)),
                 len(np.unique(rn)), rain, line, noise)
        d.turbines = farms.near(d.lat, d.lon) if farms else 0
        d.reject = reason(d, st, freezing_km)
        out.append(d)
    return out


def _near(strong, rows, cols, km):
    """Which gates lie within km of a strong-shear gate."""
    ok = np.zeros(len(rows), bool)
    rng = (np.median(cols) + 0.5) * GATE_KM
    dg, da = int(math.ceil(km / GATE_KM)), int(math.ceil(km / (rng * math.radians(0.5))))
    r0, r1 = rows.min() - da, rows.max() + da + 1
    if r1 - r0 >= RAYS:
        r0, r1 = 0, RAYS
    c0, c1 = max(0, cols.min() - dg), min(GATES, cols.max() + dg + 1)
    box = strong[np.arange(r0, r1) % RAYS][:, c0:c1]
    sr, sc = np.nonzero(box)
    if not len(sr):
        return ok
    if len(sr) > 4000:
        k = np.linspace(0, len(sr) - 1, 4000).astype(int)
        sr, sc = sr[k], sc[k]
    sr, sc = sr + r0, sc + c0
    a, b = np.radians(rows / 2), np.radians(sr / 2)
    x, y = (cols + .5) * GATE_KM * np.sin(a), (cols + .5) * GATE_KM * np.cos(a)
    u, w = (sc + .5) * GATE_KM * np.sin(b), (sc + .5) * GATE_KM * np.cos(b)
    d, _ = cKDTree(np.column_stack([u, w])).query(np.column_stack([x, y]))
    return d <= km


def _pad(small, shape):
    """Center a smaller mask inside a bigger one (same middle gate)."""
    out = np.zeros(shape, bool)
    r, c = (shape[0] - small.shape[0]) // 2, (shape[1] - small.shape[1]) // 2
    out[r:r + small.shape[0], c:c + small.shape[1]] = small[:shape[0] - r, :shape[1] - c]
    return out


def reason(d: Spot, st: DebrisSettings, freezing_km) -> str:
    """Why this is probably not debris, or an empty string."""
    if d.shear < st.shear_min or d.vrot < st.vrot_min:
        return "weak rotation"
    if d.range_km > st.range_max:
        return "too far from the radar"
    if d.fixed > st.fixed_max:
        return "same spot in earlier scans (wind farm or clutter)"
    if d.ring_low > st.ring_low_max:
        return "low CC all around (dust, insects, birds or weak echo)"
    if d.area_km2 > st.area_max_km2:
        return "too big an area"
    if d.zdr == d.zdr and d.zdr > st.zdr_max:
        return "looks like insects or big wet hail (high ZDR)"
    if d.streak > st.streak_max:
        return "long spoke away from the radar (hail artifact)"
    if d.rays < st.rays_min:
        return "one ray only (interference)"
    if d.rain < st.rain_min:
        return "at the edge of the storm, too little rain echo around it"
    if d.line_km2 > st.line_max_km2:
        return "long line of shear (gust front), not a couplet"
    if d.noise > st.noise_max:
        return "velocity too noisy"
    if freezing_km is not None and d.beam_km > freezing_km - 0.7:
        return "beam in or near the melting layer"
    return ""


@dataclass
class DebrisPath:
    """The same possible debris followed through scans and tilts."""
    spots: list = field(default_factory=list)

    @property
    def confidence(self):
        return max((s.confidence for s in self.spots), key=["", "low", "medium", "high"].index)


def follow(spots: list[Spot], motion, st: DebrisSettings, gap_s=720) -> list[DebrisPath]:
    """Join detections into paths, in the order they became available, and rate each with what was known then.

    motion(lat, lon, time) gives the storm motion in km/s. low = one look only; medium = seen again on another scan
    or tilt; high = seen again and a strong couplet with very low CC.
    """
    paths: list[DebrisPath] = []
    for s in sorted((q for q in spots if not q.reject), key=lambda q: (q.ready, q.time)):
        best = None
        for p in paths:
            for q in reversed(p.spots):
                dt = s.time - q.time
                if abs(dt) > gap_s or (dt == 0 and q.elev == s.elev and q.site == s.site):
                    continue
                f = Flat(q.lat, q.lon)
                x, y = f.xy(s.lon, s.lat)
                u, v = motion(q.lat, q.lon, q.time)
                d = math.hypot(x - u * dt, y - v * dt)
                if math.hypot(u, v) * abs(dt) > 3 and math.hypot(x, y) < d:
                    continue  # it stayed put while the storm moved on: a wind farm or clutter, not debris
                if d <= st.link_km and (best is None or d < best[0]):
                    best = d, p
        path = best[1] if best else DebrisPath()
        if not best:
            paths.append(path)
        path.spots.append(s)
        s.matches = len(path.spots)
        strong = s.shear >= 1.5 * st.shear_min and s.vrot >= 1.4 * st.vrot_min and s.cc_min < st.cc_max - 0.1
        s.confidence = "low" if len(path.spots) == 1 else "high" if strong else "medium"
        if s.turbines > st.turbines_max:
            s.confidence = "low"
    return paths


def as_dict(s: Spot):
    return asdict(s)
