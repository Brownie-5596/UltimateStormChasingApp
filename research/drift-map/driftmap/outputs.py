"""Files made by a run: the driftability grid (GeoTIFF), the road layer (GeoJSON lines and PMTiles), the ping item
(JSON) and a picture."""
from __future__ import annotations

import json
import shutil
import subprocess
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import numpy as np

from . import hrrr, risk
from .places import TOWNS, near

CENTRAL = ZoneInfo("America/Chicago")
LABEL = "Experimental model output, not an official forecast"
TREE_CREDIT = " · canopy height (Meta/WRI, CC BY 4.0)"
CREDIT = ("HRRR (NOAA) · blowing-snow model after Baggaley & Hanesiak 2005 as coded by NWS Aberdeen · NLCD 2021 (USGS)" +
          TREE_CREDIT + " · roads and borders (U.S. Census)")
STATES_URL = "https://www2.census.gov/geo/tiger/GENZ2023/shp/cb_2023_us_state_5m.zip"
ODDS = 0.50           # chance of under 1/2 mile, open country, that makes a cell part of the area
ODDS_LONG = (0.25, 3)  # or this chance for this many hours


def z(t: datetime) -> str:
    return f"{t:%Y-%m-%dT%H:%M:%SZ}"


def local(t: datetime, fmt="%a %-I %p") -> str:
    from datetime import timezone
    return t.replace(tzinfo=timezone.utc).astimezone(CENTRAL).strftime(fmt.replace("%-I", "%I")).replace(" 0", " ")


def write_grid(path: Path, w, hours=slice(None)):
    """Bands: peak chance of <1/2 mile over open ground; the ground-blizzard part of it; hour of the peak (hours after
    the forecast cycle); loose snow at the end (in); peak wind (kt)."""
    import rasterio
    from rasterio.transform import from_origin
    win = w.window
    p = w.p_half[hours]
    lead = np.arange(1, len(w.times) + 1)[hours]
    peak = np.where(p.max(0) > 0, lead[p.argmax(0)], np.nan)
    bands = [("Peak chance of visibility under 1/2 mile (open country)", p.max(0)),
             ("Peak chance from snow already on the ground", w.p_ground[hours].max(0)),
             ("Forecast hour of the peak", peak), ("Loose snow at the end, inches", w.loose_in[hours][-1]),
             ("Peak sustained wind, knots", w.wind[hours].max(0) * risk.KNOTS)]
    tr = from_origin(hrrr.X0 + (win.i0 - .5) * hrrr.DX, hrrr.Y0 + (win.j1 - .5) * hrrr.DX, hrrr.DX, hrrr.DX)
    with rasterio.open(path, "w", driver="GTiff", dtype="float32", count=len(bands), height=win.shape[0],
                       width=win.shape[1], crs=hrrr.CRS, transform=tr, compress="deflate", nodata=np.nan) as d:
        for n, (name, a) in enumerate(bands, 1):
            d.write(a[::-1].astype("f4"), n)
            d.set_band_description(n, name)
        d.update_tags(cycle=z(w.cycle), label=LABEL)


def road_properties(w, roads, rr, i, hours) -> dict:
    lv = rr.level[:, i]
    top = int(lv.max())
    if top < 0:
        return {}
    r, c = rr.cell[0][i], rr.cell[1][i]
    k = int(rr.vis[:, i].argmax())
    p = {"risk": top, "name": roads.name[i] or "Unnamed road", "vis": round(float(rr.vis[:, i].max()) * 100),
         "load": round(float(rr.load[-1, i])), "peak": z(rr.times[k]), "fetch": round(float(rr.fetch[k, i]) / 100) * 100,
         "wind": round(float(w.wind[hours][k, r, c]) * risk.KNOTS), "gust": round(float(w.gust[hours][k, r, c]) * risk.KNOTS)}
    if top:
        on = np.flatnonzero(lv >= max(1, top))
        p["start"], p["end"] = z(rr.times[on[0]]), z(rr.times[on[-1]])
        what = "whiteouts" if rr.vis_level[:, i].max() >= rr.drift_level[:, i].max() else "drifting across the road"
        p["why"] = f"{risk.NAMES[top]}: {what}, {p['fetch']} m of open ground upwind"
    return p


def write_roads(path: Path, w, roads, rr, hours):
    """One line per piece of road, and a PMTiles copy when tippecanoe is installed."""
    with open(path, "w", encoding="utf-8") as f:
        for i in range(len(roads)):
            p = road_properties(w, roads, rr, i, hours)
            if not p:
                continue
            f.write(json.dumps({"type": "Feature", "properties": p,
                                "tippecanoe": {"minzoom": 5 if roads.rank[i] <= 1 else 7},
                                "geometry": {"type": "LineString", "coordinates": roads.lines[i]}},
                               separators=(",", ":"), ensure_ascii=False) + "\n")
    if not shutil.which("tippecanoe"):
        return None
    out = path.with_suffix(".pmtiles")
    subprocess.run(["tippecanoe", "-o", str(out), "--force", "--quiet", "-Z5", "-z12", "-l", "drift_roads",
                    "--drop-densest-as-needed", "-n", f"Drift risk, HRRR {z(w.cycle)}", "-A", CREDIT, "-N", LABEL,
                    str(path)], check=True)
    return out


def areas(w, hours, min_cells=40):
    """[(mask, polygon in lon/lat)] of blowing-snow areas, biggest first. Smaller than about 360 km2 is left out."""
    from rasterio.features import shapes
    from rasterio.transform import from_origin
    from scipy import ndimage
    from shapely.geometry import shape
    from shapely import transform
    p = w.p_half[hours]
    hot = (p >= ODDS).any(0) | ((p >= ODDS_LONG[0]).sum(0) >= ODDS_LONG[1])
    hot = ndimage.binary_closing(hot, iterations=2) | hot
    lab, n = ndimage.label(hot)
    win = w.window
    # Rows run south to north here, so the y step is positive.
    tr = from_origin(hrrr.X0 + (win.i0 - .5) * hrrr.DX, hrrr.Y0 + (win.j0 - .5) * hrrr.DX, hrrr.DX, -hrrr.DX)
    out = []
    for k in range(1, n + 1):
        m = lab == k
        if m.sum() < min_cells:
            continue
        geo = max((shape(g) for g, v in shapes(m.astype("u1"), mask=m, transform=tr)), key=lambda g: g.area)
        geo = transform(geo.simplify(6000), lambda xy: np.column_stack(hrrr._TO_LL.transform(xy[:, 0], xy[:, 1])))
        out.append((m, geo))
    return sorted(out, key=lambda t: -t[0].sum())


def ping_items(w, roads, rr, hours, made: datetime) -> dict:
    """Same envelope as engine/FEED_FORMAT.md, feed name "ground-blizzard"."""
    times = w.times[hours]
    p, pg = w.p_half[hours], w.p_ground[hours]
    items = []
    for m, geo in areas(w, hours):
        share = (p[:, m] >= ODDS_LONG[0]).mean(1)      # part of the area with a 25 % chance or more, each hour
        on = np.flatnonzero(share >= 0.10)
        if not len(on):
            continue
        r, c = rr.cell
        inside = (r >= 0) & m[np.maximum(r, 0), np.maximum(c, 0)]
        # "Ground blizzard" only when snow already down is what does it, not heavy falling snow.
        bad = p[:, m] >= ODDS_LONG[0]
        ground = bool((pg[:, m][bad] >= ODDS_LONG[0]).mean() >= 0.5)
        items.append({
            "id": f"blsn-{w.cycle:%Y%m%d%H}-{len(items) + 1}", "kind": "ground-blizzard" if ground else "blowing-snow",
            "experimental": True, "cycle": z(w.cycle), "start": z(times[on[0]]), "end": z(times[on[-1]]),
            "stillGoingAtEnd": bool(on[-1] == len(times) - 1),   # the run stops there, the storm may not
            "peak": z(times[int(share.argmax())]), "peakChance": round(float(p[:, m].max()), 2),
            "near": near(geo.representative_point().x, geo.representative_point().y),
            "topRoads": top_roads(roads, rr, inside),
            "polygon": [[round(x, 3), round(y, 3)] for x, y in geo.exterior.coords]})
    return {"format": "ultimate-chase-feed", "version": 1, "feed": "ground-blizzard", "generated": z(made), "items": items}


def top_roads(roads, rr, inside, count=5):
    """Numbered roads with the most miles at High or above (or at the worst level reached)."""
    best = rr.level.max(0)
    cut = min(3, int(best[inside].max())) if inside.any() else 0
    if cut < 1:
        return []
    groups = {}
    for i in np.flatnonzero(inside & (best >= cut) & (roads.rank <= 2)):
        groups.setdefault((roads.name[i], roads.state[i]), []).append(i)
    rows = []
    for (name, state), idx in groups.items():
        idx = np.array(idx)
        worst = idx[rr.vis[:, idx].max(0).argmax()]
        k = int(rr.vis[:, worst].argmax())
        rows.append({"road": name, "state": state, "miles": round(float(roads.miles[idx].sum())),
                     "risk": int(best[idx].max()), "worstNear": near(roads.lon[worst], roads.lat[worst]),
                     "peak": z(rr.times[k]), "chance": round(float(rr.vis[k, worst]), 2)})
    rows.sort(key=lambda d: (-d["miles"], d["road"]))
    return rows[:count]


# One hue, light to dark, plus width, so the order reads without relying on colour alone.
COLORS = ("#c9c9c4", "#f0a45d", "#dd6b1f", "#a83c0e", "#5e1506")
WIDTHS = (0.5, 1.1, 1.8, 2.6, 3.4)


def picture(path: Path, w, roads, rr, hours, box, work: Path, trees=True):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import shapefile
    from matplotlib.collections import LineCollection
    from matplotlib.lines import Line2D

    from .land import download
    west, south, east, north = box
    states = []
    with shapefile.Reader(str(download(STATES_URL, work / "tiger" / "states.zip"))) as sf:
        for s in sf.shapes():
            if s.bbox[0] > east or s.bbox[2] < west or s.bbox[1] > north or s.bbox[3] < south:
                continue
            cut = list(s.parts) + [len(s.points)]
            states += [s.points[a:b] for a, b in zip(cut, cut[1:])]
    aspect = 1 / np.cos(np.radians((south + north) / 2))
    order = np.argsort(rr.level.max(0), kind="stable")

    def draw(ax, level, scale=1.0, towns=True):
        ax.set_xlim(west, east)
        ax.set_ylim(south, north)
        ax.set_aspect(aspect)
        ax.set_xticks([])
        ax.set_yticks([])
        for s in ax.spines.values():
            s.set_color("#d5d5d0")
        for k in range(5):
            i = order[level[order] == k]
            ax.add_collection(LineCollection([roads.lines[j] for j in i], colors=COLORS[k], linewidths=WIDTHS[k] * scale,
                                             zorder=2 + k, capstyle="round"))
        ax.add_collection(LineCollection(states, colors="#55554f", linewidths=1.0 * scale, zorder=1.9))
        if towns:
            for n, st, la, lo in TOWNS:
                if n != "Council Bluffs" and west + .1 < lo < east - .5 and south + .08 < la < north - .08:
                    ax.plot(lo, la, "o", ms=4, mfc="white", mec="#1f1f1c", mew=1, zorder=8)
                    ax.annotate(n, (lo, la), xytext=(5, 4), textcoords="offset points", fontsize=8.5, color="#1f1f1c",
                                zorder=9, bbox=dict(boxstyle="round,pad=0.12", fc="white", ec="none", alpha=0.75))

    fig = plt.figure(figsize=(15, 21), facecolor="white")
    gs = fig.add_gridspec(3, 2, height_ratios=[2.02, 1, 1], left=.03, right=.97, top=.895, bottom=.04, hspace=.08,
                          wspace=.04)
    times = w.times[hours]
    fig.text(.03, .975, "Where blowing and drifting snow should hit roads hardest", fontsize=22, weight="bold",
             color="#1f1f1c", va="top")
    fig.text(.03, .952, f"{local(times[0] - timedelta(hours=1))} to {local(times[-1], '%a %-I %p')} Central, "
             f"{local(times[0], '%b %d, %Y')}  ·  HRRR forecast from {w.cycle:%H}Z {w.cycle:%b %d} "
             f"({local(w.cycle)} Central)", fontsize=14, color="#1f1f1c", va="top")
    fig.text(.03, .934, f"{LABEL}. Go by the state 511 sites and the NWS when deciding to travel, not by this map.",
             fontsize=13, color="#8a2b0a", weight="bold", va="top")
    ax = fig.add_subplot(gs[0, :])
    draw(ax, rr.level.max(0))
    ax.set_title(f"Worst risk at any time (whiteouts or drifts). Roads shown: {', '.join(sorted(set(roads.state)))} "
                 "interstates, U.S. and state highways", loc="left", fontsize=13, color="#1f1f1c")
    fig.legend(handles=[Line2D([], [], color=COLORS[k], lw=WIDTHS[k] * 1.6, label=risk.NAMES[k]) for k in range(5)],
               loc="upper left", bbox_to_anchor=(.025, .925), ncol=5, fontsize=12.5, frameon=False, handlelength=2.6)
    parts = np.array_split(np.arange(len(times)), 4)
    for n, idx in enumerate(parts):
        a = fig.add_subplot(gs[1 + n // 2, n % 2])
        draw(a, rr.vis_level[idx].max(0), .75, towns=False)
        a.set_title(f"Whiteout risk only: {local(times[idx[0]] - timedelta(hours=1))} to {local(times[idx[-1]])}",
                    loc="left", fontsize=12.5, color="#1f1f1c")
        for nme, la, lo in (("Omaha", 41.26, -95.94), ("Des Moines", 41.59, -93.62), ("Sioux City", 42.5, -96.4)):
            if west < lo < east and south < la < north:
                a.plot(lo, la, "o", ms=4, mfc="white", mec="#1f1f1c", zorder=8)
                a.annotate(nme, (lo, la), xytext=(5, 4), textcoords="offset points", fontsize=8.5, zorder=9,
                           bbox=dict(boxstyle="round,pad=0.12", fc="white", ec="none", alpha=.75))
    fig.text(.03, .018, CREDIT if trees else CREDIT.replace(TREE_CREDIT, "") + " · no tree-row data used", fontsize=8.5, color="#55554f")
    fig.savefig(path, dpi=110)
    plt.close(fig)
