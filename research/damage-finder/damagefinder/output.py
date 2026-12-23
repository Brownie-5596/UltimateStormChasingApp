"""Write the ranked list as GeoJSON (for a map), plain text and a picture."""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

import numpy as np

CAUTION = ("Ranked guesses from radar and reports, not a survey. Real damage can be missing from this list. Ask before "
           "going onto private land, and stay clear of emergency crews and downed power lines.")
# In a check of 40 spots against OpenStreetMap, 3 of the 7 unnamed ones had no mapped road close by (0 of 33 named).
NO_NAME = "road without a name (check the map, it may be a field track or gone)"
COLORS = {"strong": "#c1121f", "fair": "#e07a00", "long shot": "#6b7280"}


CENTRAL = ZoneInfo("America/Chicago")


def clock(t: datetime | None) -> str:
    if t is None:
        return "time unknown"
    c = t.astimezone(CENTRAL)
    return f"{c.hour % 12 or 12}:{c:%M %p} Central, {c:%b} {c.day} ({t.astimezone(timezone.utc):%H:%M} UTC)"


def _z(t: datetime | None) -> str | None:
    return None if t is None else t.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def spot_props(i: int, s) -> dict:
    return dict(rank=i, hazard=s.kind, confidence=s.group, points=round(s.score, 1), time=_z(s.time), timeWithinMinutes=20,
                why=s.why, pointsBy={k: round(v, 1) for k, v in s.parts.items()},
                road=s.road and s.road["name"], roadKind=s.road and s.road["kind"],
                kmFromRadarPeak=s.road and round(s.road["km"], 2),
                radarPeak=[round(s.lon, 4), round(s.lat, 4)],
                **{k: v for k, v in s.facts.items() if not k.startswith("_")})


def geojson(res, start, end, title="", hail=()) -> dict:
    feats = []
    for i, s in enumerate(res.spots, 1):
        lat, lon = (s.road["lat"], s.road["lon"]) if s.road else (s.lat, s.lon)
        feats.append(dict(type="Feature", geometry=dict(type="Point", coordinates=[round(lon, 5), round(lat, 5)]),
                          properties=dict(kind="damage-spot", **spot_props(i, s))))
    for s in res.no_road:
        feats.append(dict(type="Feature", geometry=dict(type="Point", coordinates=[round(s.lon, 5), round(s.lat, 5)]),
                          properties=dict(kind="damage-spot-no-road", **{**spot_props(0, s), "rank": None})))
    for h in hail:
        feats.append(dict(type="Feature", geometry=dict(type="Point", coordinates=[round(h["lon"], 5), round(h["lat"], 5)]),
                          properties=dict(kind="hail-swath-spot", **{k: v for k, v in h.items() if k not in ("lat", "lon")})))
    return dict(type="FeatureCollection", title=title, experimental=True, caution=CAUTION, windowStart=_z(start), windowEnd=_z(end),
                generated=_z(datetime.now(timezone.utc)), notes=res.notes,
                sources="NOAA MRMS and ProbSevere, NEXRAD Level II, N W S storm reports via Iowa Environmental Mesonet, U.S. Census TIGER roads",
                features=feats)


def write_geojson(path: Path, res, start, end, title="", hail=()):
    path.write_text(json.dumps(geojson(res, start, end, title, hail), indent=1), encoding="utf-8")


def text(res, start, end, hail=()) -> str:
    out = [f"Places to check for damage, storms from {clock(start)} to {clock(end)}", CAUTION, ""]
    for i, s in enumerate(res.spots, 1):
        rd = s.road or dict(name="", lat=s.lat, lon=s.lon)
        out.append(f"{i:2d}. {s.group.upper()} ({s.kind}), {rd['lat']:.4f}, {rd['lon']:.4f}, {rd['name'] or NO_NAME}, "
                   f"about {clock(s.time)}")
        out += [f"      - {w}" for w in s.why]
    if not res.spots:
        out.append("Nothing stood out in this area and time.")
    if hail:
        out += ["", "Biggest hail by radar (an estimate that often runs too big):"]
        out += [f"{h['rank']:2d}. {h['radarHailInches']:.2f} in, {h['lat']:.4f}, {h['lon']:.4f}, {h['road'] or NO_NAME}, about "
                + clock(datetime.fromisoformat(h["time"].replace("Z", "+00:00"))) for h in hail]
    return "\n".join(out + [""] + [f"Note: {n}" for n in res.notes]) + "\n"


def draw_map(path: Path, res, area, title="", survey=None):
    """The rotation field with the numbered spots. survey (checking only) is drawn on top in blue."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.lines import Line2D
    w, s, e, n = area.bounds
    k = 1 / np.cos(np.radians((s + n) / 2))
    fig, ax = plt.subplots(figsize=(11, min(13, max(6, 11 * (n - s) * k / (e - w)))))
    if res.field is not None:
        g = res.field.rot
        ny, nx = g.values.shape
        ext = (g.lon0 - g.step / 2, g.lon0 + (nx - .5) * g.step, g.lat0 - (ny - .5) * g.step, g.lat0 + g.step / 2)
        im = ax.imshow(np.ma.masked_less(g.values, 3), extent=ext, cmap="Greys", vmin=1, vmax=16, interpolation="nearest")
        cb = fig.colorbar(im, ax=ax, shrink=.6, pad=.01)
        cb.set_label("Low-level rotation along the storm track, above its surroundings (0.001 per second)")
    for p in getattr(area, "geoms", [area]):
        ax.plot(*p.exterior.xy, color="#374151", lw=.8)
    keys = []
    if survey:
        for r in survey["polygons"]:
            for p in getattr(r["geom"], "geoms", [r["geom"]]):
                ax.fill(*p.exterior.xy, color="#1d4ed8", alpha=.15, lw=0)
        for r in survey["lines"]:
            for p in getattr(r["geom"], "geoms", [r["geom"]]):
                ax.plot(*p.xy, color="#1d4ed8", lw=2.2, solid_capstyle="round", zorder=4)
        if survey["points"]:
            ax.plot([r["geom"].x for r in survey["points"]], [r["geom"].y for r in survey["points"]], ".", color="#1d4ed8", ms=2.5, zorder=4)
        keys.append(Line2D([], [], color="#1d4ed8", lw=2.2, label="N W S survey (checking only)"))
    for kind, mk in (("tornado", "v"), ("wind damage", "s"), ("gust", "s")):
        q = [r for r in res.reports if r.kind == kind]
        ax.plot([r.lon for r in q], [r.lat for r in q], mk, mfc="none", mec="#047857", ms=6, mew=1)
    keys += [Line2D([], [], marker="v", ls="", mfc="none", mec="#047857", label="Tornado report"),
             Line2D([], [], marker="s", ls="", mfc="none", mec="#047857", label="Wind report")]
    for i, sp in reversed(list(enumerate(res.spots, 1))):
        lat, lon = (sp.road["lat"], sp.road["lon"]) if sp.road else (sp.lat, sp.lon)
        ax.plot(lon, lat, "o", ms=13, color=COLORS[sp.group], mec="white", mew=1, zorder=3)
        ax.text(lon, lat, str(i), color="white", ha="center", va="center", fontsize=8, weight="bold", zorder=5)
    keys += [Line2D([], [], marker="o", ls="", ms=10, color=c, label=f"Spot, {g}") for g, c in COLORS.items()]
    ax.legend(handles=keys, loc="lower left", fontsize=8, framealpha=.95)
    pad = .08
    ax.set(xlim=(w - pad, e + pad), ylim=(s - pad, n + pad), title=title, xlabel="Longitude", ylabel="Latitude")
    ax.set_aspect(k)
    fig.tight_layout()
    fig.savefig(path, dpi=90)
    plt.close(fig)
