"""Command line. See README.md for plain-words instructions.

    python -m damagefinder run --office OAX --date 2023-05-12
    python -m damagefinder run --office FGF --hours 12
    python -m damagefinder hail-now --office OAX
    python -m damagefinder satellite --spots out/spots.geojson
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

from . import area as ar
from . import hail, net, output, rank
from .roads import Roads


def when(s: str) -> datetime:
    t = datetime.fromisoformat(s.replace("Z", "+00:00"))
    return (t if t.tzinfo else t.replace(tzinfo=timezone.utc)).astimezone(timezone.utc)


def parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="damagefinder", description="Where storm damage most likely is, near public roads.")
    sub = p.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run", help="ranked list of places to check")
    r.add_argument("--date", help="storm day, YYYY-MM-DD: 7 AM Central that day (12:00 UTC) to the next morning")
    r.add_argument("--start", type=when, help="UTC, like 2023-05-12T18:00")
    r.add_argument("--end", type=when)
    r.add_argument("--hours", type=float, help="the last this many hours, up to now")
    r.add_argument("--top", type=int, default=20)
    r.add_argument("--debris", type=Path, help="debris file from the storm watch tool (optional)")
    r.add_argument("--damage", type=Path, help="damage posts file from the background engine (optional)")
    r.add_argument("--no-radar", action="store_true", help="skip the radar wind check (faster, much less to download)")
    h = sub.add_parser("hail-now", help="where big hail may still be on the ground")
    h.add_argument("--at", type=when, help="UTC; default now")
    for q in (r, h):
        g = q.add_mutually_exclusive_group(required=True)
        g.add_argument("--office", help="N W S office, like FGF, OAX or FSD")
        g.add_argument("--box", help="west,south,east,north in degrees")
        q.add_argument("--out", type=Path, default=Path("out"))
        q.add_argument("--cache", type=Path, default=Path("work"), help="downloads; safe to delete any time")
    s = sub.add_parser("satellite", help="days later: look for a fresh streak near each spot")
    s.add_argument("--spots", type=Path, required=True)
    s.add_argument("--top", type=int, default=20)
    return p


def window(a, now: datetime) -> tuple[datetime, datetime]:
    if sum(x is not None for x in (a.date, a.start, a.hours)) != 1:
        raise SystemExit("Give one of --date, --start (with --end) or --hours.")
    if a.date:
        s = datetime.strptime(a.date, "%Y-%m-%d").replace(hour=12, tzinfo=timezone.utc)
        e = s + timedelta(days=1)
    elif a.hours:
        s, e = now - timedelta(hours=a.hours), now
    else:
        s, e = a.start, a.end or now
    e = min(e, now - timedelta(minutes=5))  # files take a few minutes to appear
    if not s < e:
        raise SystemExit("That time is in the future, or the end is before the start.")
    if e - s > timedelta(hours=36):
        raise SystemExit("Ask for 36 hours or less at a time.")
    return s.replace(second=0, microsecond=0), e.replace(second=0, microsecond=0)


def main(argv=None) -> int:
    a = parser().parse_args(argv)
    say = lambda m: print("  " + m, file=sys.stderr, flush=True)  # noqa: E731
    now = datetime.now(timezone.utc)
    try:
        if a.cmd == "satellite":
            return satellite(a, say)
        area = ar.office_area(a.office, a.cache) if a.office else ar.box_area(a.box)
        a.out.mkdir(parents=True, exist_ok=True)
        roads = Roads(a.cache, say)
        if a.cmd == "hail-now":
            t = min(a.at or now, now) if a.at else now - timedelta(minutes=2)
            rows, notes = hail.on_the_ground(area, t, a.cache, roads, log=say)
            lines = [f"Big hail that may still be on the ground at {output.clock(t)}", ""]
            lines += [f"{r['rank']}. {r['lat']:.4f}, {r['lon']:.4f}, {r['road'] or output.NO_NAME}: radar said {r['radarHailInches']:.2f} in, "
                      f"{r['minutesSincePeak']} minutes ago, {r['surfaceTempF']} F. Rough guess left: {r['roughGuessInchesLeft']:.2f} in" for r in rows]
            lines += [] if rows else ["Nothing big enough in the last 90 minutes."]
            txt = "\n".join(lines + [""] + [f"Note: {n}" for n in notes]) + "\n"
            (a.out / "hail-now.txt").write_text(txt, encoding="utf-8")
            (a.out / "hail-now.geojson").write_text(json.dumps(dict(
                type="FeatureCollection", experimental=True, asOf=output._z(t), notes=notes, features=[dict(
                    type="Feature", geometry=dict(type="Point", coordinates=[round(r["lon"], 5), round(r["lat"], 5)]),
                    properties=dict(kind="hail-on-ground", **{k: v for k, v in r.items() if k not in ("lat", "lon")})) for r in rows]),
                indent=1), encoding="utf-8")
            print(txt)
            return 0
        start, end = window(a, now)
        res = rank.find(area, start, end, a.cache, top=a.top, debris_file=a.debris, damage_file=a.damage,
                        use_radar=not a.no_radar, log=say)
        big = hail.biggest(res.hail, area, roads) if res.hail else []
        txt = output.text(res, start, end, big)
        (a.out / "spots.txt").write_text(txt, encoding="utf-8")
        output.write_geojson(a.out / "spots.geojson", res, start, end, hail=big)
        output.draw_map(a.out / "map.png", res, area, title=f"Places to check, storms ending {output.clock(end)}")
        print(txt)
        print(f"Saved spots.txt, spots.geojson and map.png in {a.out.resolve()}")
        return 0
    except net.SourceDown as e:
        print(f"Could not finish, a source did not answer: {e}", file=sys.stderr)
        return 2


def satellite(a, say) -> int:
    from . import satellite as sat
    d = json.loads(a.spots.read_text(encoding="utf-8"))
    for f in d["features"]:
        p = f["properties"]
        if p["kind"] != "damage-spot" or p["rank"] > a.top or not p["time"]:
            continue
        lon, lat = p["radarPeak"]
        r = p["satellite"] = sat.check(lat, lon, when(p["time"]), p.get("storm_heading"))
        say(f"{p['rank']}: {r['result']}")
    d["satelliteNote"] = "A streak is a hint, not proof: harvest, haying and hail leave streaks too. No streak means nothing."
    a.spots.write_text(json.dumps(d, indent=1), encoding="utf-8")
    print(f"Added what the satellite shows to {a.spots}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
