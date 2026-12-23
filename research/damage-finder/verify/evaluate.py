"""Run the finder and the simple comparisons on the test days, and score them against the N W S surveys.

    python -m verify.evaluate --cache work --split tuning
    python -m verify.evaluate --cache work --split held-out      # once, after the settings were frozen

The survey is read here, after the lists are made. Nothing in damagefinder/ can see it.
"""
from __future__ import annotations

import argparse
import json
import random
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
from shapely import contains_xy
from shapely.geometry import Point

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from damagefinder import area as ar  # noqa: E402
from damagefinder import hail, output, rank  # noqa: E402
from damagefinder.roads import Roads  # noqa: E402
from damagefinder.settings import DEFAULT  # noqa: E402
from verify import truth  # noqa: E402

HERE = Path(__file__).resolve().parents[1]
RADII = (1, 3, 5)
DRAWS = 40


def place(sp) -> tuple[float, float]:
    return (sp.road["lat"], sp.road["lon"]) if sp.road else (sp.lat, sp.lon)


def score(spots: list[tuple[float, float]], survey: dict, office: str, flat: ar.Flat) -> dict:
    """spots in rank order, as (lat, lon)."""
    pts = [Point(*flat.xy(lon, lat)) for lat, lon in spots]
    tracks = [r for r in survey["lines"] if truth.is_tornado(r) and office in r["office"].split(",")]
    geoms = [flat.geom(r["geom"]) for r in tracks]
    anything = [flat.geom(r["geom"]) for k in ("points", "lines", "polygons") for r in survey[k]]
    out = dict(tracks=len(tracks), tracks_ef1=sum(map(truth.is_ef1plus, tracks)), listed=len(pts))
    near = [min((g.distance(p) for p in pts), default=None) for g in geoms]
    for n in (10, 20):
        d = [min((g.distance(p) for p in pts[:n]), default=1e9) for g in geoms]
        for km in RADII:
            out[f"found_top{n}_{km}km"] = sum(x <= km for x in d)
            out[f"found_ef1_top{n}_{km}km"] = sum(x <= km for x, r in zip(d, tracks) if truth.is_ef1plus(r))
        s = [min((g.distance(p) for g in anything), default=None) for p in pts[:n]]
        out[f"no_survey_top{n}"] = sum(x is None or x > 3 for x in s)
        if n == 20:
            ok = [x for x in d if x <= 3]
            out["found_median_km"] = round(float(np.median(ok)), 2) if ok else None
            s = [x for x in s if x is not None]
            out["spot_to_survey_km"] = [round(x, 1) for x in s]
    out["track_detail"] = [dict(rating=r["rating"], time=f"{r['time']:%Y-%m-%dT%H:%MZ}", length_mi=round(r["length_mi"] or 0, 1),
                                nearest_spot_km=None if x is None else round(x, 1)) for r, x in zip(tracks, near)]
    return out


def reports_alone(res, area, roads, n):
    """Tornado reports first, then wind; within each, the place with the most reports nearby."""
    c = [r for r in res.reports if r.kind in ("tornado", "wind damage", "gust") and area.contains(Point(r.lon, r.lat))]

    def crowd(r):
        return sum(q.kind != "hail" and q.kind != "funnel" and ar.km(q.lat, q.lon, r.lat, r.lon) <= 5 for q in res.reports)
    c.sort(key=lambda r: (r.kind != "tornado", -crowd(r), r.time))
    return rank.to_roads([rank.Spot(r.lat, r.lon, r.time) for r in c], roads, DEFAULT, n)[0]


def rotation_alone(res, area, roads, n):
    f = res.field
    rows, cols = np.nonzero((f.plain >= 6) & (f.plain <= 60) & (f.plain >= rank._max3(f.plain, 3)))
    lat, lon = f.rot.lat(rows), f.rot.lon(cols)
    keep = contains_xy(area, lon, lat)
    rows, cols, lat, lon = rows[keep], cols[keep], lat[keep], lon[keep]
    order = np.argsort(-f.plain[rows, cols], kind="stable")[:3000]
    return rank.to_roads([rank.Spot(float(lat[i]), float(lon[i]), None) for i in order], roads, DEFAULT, n)[0]


def chance(res, area, roads, n, rng):
    f = res.field
    rows, cols = np.nonzero(f.plain >= 6)
    lat, lon = f.rot.lat(rows), f.rot.lon(cols)
    keep = np.nonzero(contains_xy(area, lon, lat))[0]
    pick = [int(i) for i in rng.sample(list(keep), min(len(keep), 6 * n))]
    return rank.to_roads([rank.Spot(float(lat[i]), float(lon[i]), None) for i in pick], roads, DEFAULT, n)[0]


HAIL_KM, HAIL_MIN = 8, 45


def hail_score(res, area, roads, rng) -> dict:
    """The day's biggest-hail list (made from radar alone) against hail reports, which it never saw."""
    reps = [r for r in res.reports if r.kind == "hail" and area.contains(Point(r.lon, r.lat))]

    def compare(rows):
        def near(h, r):
            t = datetime.fromisoformat(h["time"].replace("Z", "+00:00"))
            return ar.km(h["lat"], h["lon"], r.lat, r.lon) <= HAIL_KM and abs((r.time - t).total_seconds()) <= HAIL_MIN * 60
        hits = [max((r.size for r in reps if near(h, r)), default=None) for h in rows]
        big = [r for r in reps if r.size >= 1.75]
        return dict(listed=len(rows), with_1in_report=sum(x is not None and x >= 1 for x in hits),
                    with_175in_report=sum(x is not None and x >= 1.75 for x in hits), reports_175in=len(big),
                    reports_175in_found=sum(any(near(h, r) for h in rows) for r in big),
                    radar_vs_report_inches=[[h["radarHailInches"], x] for h, x in zip(rows, hits) if x is not None])
    out = compare(hail.biggest(res.hail, area, roads, 10)) if res.hail else {}
    g = res.hail.grid
    rows, cols = np.nonzero(g.values >= hail.MIN_IN * hail.INCH)
    keep = np.nonzero(contains_xy(area, g.lon(cols), g.lat(rows)))[0]
    if out and len(keep):
        ch = []
        for _ in range(DRAWS):
            pick = [int(i) for i in rng.sample(list(keep), min(len(keep), out["listed"]))]
            ch.append(compare([dict(lat=float(g.lat(rows[i])), lon=float(g.lon(cols[i])), radarHailInches=0,
                                    time=f"{res.hail.time_at(rows[i], cols[i]):%Y-%m-%dT%H:%M:%SZ}") for i in pick]))
        out["chance"] = {k: round(float(np.mean([c[k] for c in ch])), 2) for k in ("with_1in_report", "with_175in_report", "reports_175in_found")}
    return out


def run(event: dict, cache: Path, out_dir: Path, log=print, **kw) -> dict:
    t0 = time.time()
    area = ar.office_area(event["office"], cache)
    start, end = truth.day_window(event["day"])
    res = rank.find(area, start, end, cache, log=log, **kw)
    roads = Roads(cache, log)
    lists = dict(finder=res.spots, reports=reports_alone(res, area, roads, 20), rotation=rotation_alone(res, area, roads, 20),
                 radar_only=rank.find(area, start, end, cache, use_reports=False).spots)
    rng = random.Random(event["id"])
    draws = [chance(res, area, roads, 20, rng) for _ in range(DRAWS)]
    hail_row = hail_score(res, area, roads, rng)
    # Only now look at the survey.
    survey = truth.surveys(start, end, ar.bounds(area), cache)
    c = area.centroid
    flat = ar.Flat(c.y, c.x)
    row = dict(event, survey={k: len(v) for k, v in survey.items()}, notes=res.notes, hail=hail_row)
    for k, v in lists.items():
        row[k] = score([place(s) for s in v], survey, event["office"], flat)
    ch = [score([place(s) for s in v], survey, event["office"], flat) for v in draws]
    row["chance"] = {k: round(float(np.mean([c[k] for c in ch])), 2) for k in ch[0] if isinstance(ch[0][k], int)}
    det = [row[k]["track_detail"] for k in ("finder", "reports", "rotation", "radar_only")]
    row["tracks_detail"] = [dict({k: v for k, v in a.items() if k != "nearest_spot_km"}, finder_km=a["nearest_spot_km"], reports_km=b["nearest_spot_km"],
                                 rotation_km=c["nearest_spot_km"], radar_only_km=d["nearest_spot_km"]) for a, b, c, d in zip(*det)]
    for k in lists:
        row[k].pop("track_detail")
    row["groups"] = {g: sum(s.group == g for s in res.spots) for g in ("strong", "fair", "long shot")}
    row["strong_tornado"] = sum(s.group == "strong" and s.kind == "tornado" for s in res.spots)
    out_dir.mkdir(parents=True, exist_ok=True)
    output.write_geojson(out_dir / f"{event['id']}.geojson", res, start, end, title=event["id"],
                         hail=hail.biggest(res.hail, area, roads) if res.hail else [])
    output.draw_map(out_dir / f"{event['id']}.png", res, area, title=f"{event['id']} ({event['kind']} day, {event['split']})",
                    survey=survey)
    row["seconds"] = round(time.time() - t0)
    return row


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--cache", type=Path, required=True)
    p.add_argument("--split", choices=["tuning", "held-out"], required=True)
    p.add_argument("--only", default="")
    p.add_argument("--out", type=Path, default=HERE / "results")
    a = p.parse_args()
    f = a.out / f"scores-{a.split}.json"
    rows = {r["id"]: r for r in json.loads(f.read_text())["days"]} if f.exists() and a.only else {}
    for e in json.loads((HERE / "results" / "events.json").read_text()):
        if e["split"] != a.split or a.only not in e["id"]:
            continue
        rows[e["id"]] = r = run(e, a.cache, a.out)
        print(e["id"], {k: (r[k]["found_top20_3km"], r[k]["tracks"], r[k]["no_survey_top20"]) for k in
                        ("finder", "reports", "rotation", "radar_only", "chance")}, r["groups"], flush=True)
        a.out.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps(dict(made=f"{datetime.now(timezone.utc):%Y-%m-%dT%H:%MZ}", days=list(rows.values())), indent=1))


if __name__ == "__main__":
    main()
