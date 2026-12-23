"""Commands: now, watch, day, backtest."""
from __future__ import annotations

import argparse
import base64
import json
import os
import sys
import time
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from .forecast import Settings
from .geo import find_place
from .live import WindowOver, chase_day, check, iso

HERE = Path(__file__).resolve().parent.parent
ENGINE_DATA = HERE.parents[1] / "engine" / "data"
FEED = "initiation-timing"


def write(path: Path, data: bytes) -> None:
    """Never leaves a half-written file for the app to read."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".part")
    temp.write_bytes(data)
    os.replace(temp, path)


def publish(item: dict, picture: bytes, out: Path, feed_dir: Path | None) -> None:
    write(out / "initiation_timing.json", json.dumps(item, indent=1).encode())
    write(out / "initiation_timing.png", picture)
    if feed_dir:
        # The picture travels inside the feed: the engine's web server only hands out feed files.
        sent = dict(item, image_url="data:image/png;base64," + base64.b64encode(picture).decode())
        envelope = {"format": "ultimate-chase-feed", "version": 1, "feed": FEED, "generated": item["generated_at"],
                    "items": [sent]}
        write(feed_dir / f"{FEED}.json", json.dumps(envelope, separators=(",", ":")).encode())


def tidy(cache: Path, days: float = 2) -> None:
    for f in cache.glob("*.npz"):
        if time.time() - f.stat().st_mtime > days * 86400:
            f.unlink(missing_ok=True)


def one(a, when: datetime, replay: bool) -> dict:
    from .chart import png
    name, lat, lon = a.place
    day = date.fromisoformat(a.date) if getattr(a, "date", None) else chase_day(when)
    item = check(name, lat, lon, a.box_km, day, when, HERE / "cache", Settings.load(), a.until, replay)
    publish(item, png(item), Path(a.out), None if replay else a.feed_dir)
    print(item["summary"])
    for p in item["problems"]:
        print("  Note:", p)
    return item


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="run.py", description="When do the models put the first storm over your target?")
    sub = p.add_subparsers(dest="command", required=True)

    def common(q):
        q.add_argument("--target", required=True, help='a town like "Norfolk, NE", or a position like 42.03,-97.42')
        q.add_argument("--box-km", type=float, default=100, help="width of the target box (default 100)")
        q.add_argument("--until", type=int, default=4, choices=range(0, 13), metavar="HOUR",
                       help="last hour looked at, in Z the next night (default 4 = 11 PM CDT)")
        q.add_argument("--out", default=str(HERE / "output"), help="folder for the picture and the JSON")
        q.add_argument("--feed-dir", type=Path, default=ENGINE_DATA / "feeds" if ENGINE_DATA.exists() else None,
                       help="the background engine's feeds folder (found by itself when the engine has run here)")

    common(sub.add_parser("now", help="check once for today"))
    w = sub.add_parser("watch", help="check now and then every hour until the window ends")
    common(w)
    w.add_argument("--minutes", type=int, default=60)
    d = sub.add_parser("day", help="replay a past day with only the files that were up at that time")
    common(d)
    d.add_argument("--date", required=True, help="chase day, like 2026-07-19")
    d.add_argument("--as-of", type=int, default=15, metavar="HOUR", help="pretend it's this hour, in Z (default 15)")
    b = sub.add_parser("backtest", help="the archived test in cases/PROTOCOL.md")
    b.add_argument("step", choices=["tune", "test", "rrfs"])
    b.add_argument("--reuse", action="store_true", help="score the saved numbers again without downloading")
    a = p.parse_args(argv)

    if a.command == "backtest":
        return _backtest(a)
    try:
        a.place = find_place(a.target)
        if not 30 <= a.box_km <= 400:
            raise ValueError("The box has to be 30 to 400 km wide.")
        if a.command == "day":
            one(a, datetime.fromisoformat(a.date).replace(tzinfo=timezone.utc) + timedelta(hours=a.as_of), True)
        elif a.command == "now":
            one(a, datetime.now(timezone.utc).replace(microsecond=0), False)
        else:
            _watch(a)
    except ValueError as e:
        print(e, file=sys.stderr)
        return 2
    return 0


def _watch(a) -> None:
    day = chase_day(datetime.now(timezone.utc))
    while True:
        now = datetime.now(timezone.utc).replace(microsecond=0)
        a.date = day.isoformat()
        try:
            one(a, now, False)
        except WindowOver:
            print("The window is over. Stopping.")
            return
        except Exception as e:      # keep watching: the next hour may work
            print(f"{iso(now)}: that check failed ({type(e).__name__}: {e}). Trying again next time.", file=sys.stderr)
        tidy(HERE / "cache")
        time.sleep(max(60, a.minutes * 60))


def _backtest(a) -> int:
    from . import backtest as bt
    cache = HERE / "cache"
    if a.step == "tune":
        if not a.reuse:
            bt.collect("tune", cache, bt.RULES)
        s, table = bt.choose(bt.rows_of("tune"))
        s.save()
        write(bt.RESULTS / "tuning.json", json.dumps({"chosen": s.__dict__, "table": table,
              "tune_scores": bt.evaluate("tune", s)}, indent=1).encode())
        print("Chosen:", s)
    else:
        s = Settings.load()
        if not a.reuse:
            bt.collect(a.step, cache, [s.rule])
        result = bt.evaluate(a.step, s)
        write(bt.RESULTS / f"{a.step}-scores.json", json.dumps(result, indent=1).encode())
        print(json.dumps(result, indent=1))
    return 0
